//! Synchronous, snapshot-based WebDAV sync. The API owns persistence and must
//! re-merge the result with the latest local DB under its lock before saving.
use crate::{
    crypto,
    merge::{fingerprint, merge_db},
    model::normalize_db,
    storage::{valid_attachment_path, validate_db, Storage},
};
use base64::{engine::general_purpose::STANDARD, Engine};
use rustls::{
    client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier},
    crypto::{ring, verify_tls12_signature, verify_tls13_signature},
    pki_types::{CertificateDer, ServerName, UnixTime},
    ClientConfig, DigitallySignedStruct, Error, SignatureScheme,
};
use serde_json::{json, Value};
use std::{
    collections::{hash_map::DefaultHasher, BTreeSet},
    hash::{Hash, Hasher},
    io::Read,
    sync::Arc,
    time::Duration,
};
use ureq::{Agent, AgentBuilder, Response};
use url::Url;

const PROPFIND: &[u8] = br#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>"#;
const MAX_BYTES: u64 = 64 * 1024 * 1024;

// The armhf build deliberately uses the ring backend (no AWS-LC runtime).
#[allow(deprecated)]
fn provider() -> rustls::crypto::CryptoProvider {
    ring::default_provider()
}

// Never installed globally. Only this client's exact host may use a self-signed
// certificate. The peer must still prove possession of the certificate key.
#[derive(Debug)]
struct LocalCertificate(ServerName<'static>);
impl ServerCertVerifier for LocalCertificate {
    fn verify_server_cert(
        &self,
        _: &CertificateDer<'_>,
        _: &[CertificateDer<'_>],
        name: &ServerName<'_>,
        _: &[u8],
        _: UnixTime,
    ) -> Result<ServerCertVerified, Error> {
        if *name != self.0 {
            return Err(Error::General("WEBDAV_HOST_MISMATCH".into()));
        }
        Ok(ServerCertVerified::assertion())
    }
    fn verify_tls12_signature(
        &self,
        msg: &[u8],
        cert: &CertificateDer<'_>,
        sig: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        verify_tls12_signature(
            msg,
            cert,
            sig,
            &provider().signature_verification_algorithms,
        )
    }
    fn verify_tls13_signature(
        &self,
        msg: &[u8],
        cert: &CertificateDer<'_>,
        sig: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        verify_tls13_signature(
            msg,
            cert,
            sig,
            &provider().signature_verification_algorithms,
        )
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        provider()
            .signature_verification_algorithms
            .supported_schemes()
    }
}

struct Client {
    agent: Agent,
    auth: String,
    test: String,
    base: String,
    data: String,
    scope: String,
}

fn text<'a>(obj: &'a Value, key: &str) -> &'a str {
    obj[key].as_str().unwrap_or_default()
}

fn retry_seconds(value: Option<&str>) -> u64 {
    let value = value.unwrap_or_default().trim();
    value
        .parse::<u64>()
        .ok()
        .or_else(|| {
            let date = chrono::DateTime::parse_from_rfc2822(value).ok()?;
            Some((date.timestamp() - chrono::Utc::now().timestamp()).max(0) as u64)
        })
        .unwrap_or(2)
        .clamp(2, 30)
}

impl Client {
    fn new(db: &Value, secrets: &Value) -> Result<Self, String> {
        let settings = &db["settings"];
        let user = text(settings, "webdavUser").trim();
        let password = text(secrets, "webdavPassword");
        let insecure = secrets["webdavAllowInsecure"] == true;
        let raw = text(settings, "webdavUrl").trim();
        if raw.is_empty() || user.is_empty() {
            return Err("CONFIG_MISSING".into());
        }
        let url = Url::parse(raw).map_err(|_| "WEBDAV_URL")?;
        if !url.has_host()
            || !url.username().is_empty()
            || url.password().is_some()
            || url.query().is_some()
            || url.fragment().is_some()
            || raw.contains('\\')
            || raw.chars().any(char::is_control)
        {
            return Err("WEBDAV_URL".into());
        }
        if !(url.scheme() == "https" || url.scheme() == "http" && insecure) {
            return Err("WEBDAV_HTTPS_REQUIRED".into());
        }
        let mut builder = AgentBuilder::new()
            .redirects(0)
            .timeout(Duration::from_secs(45));
        if insecure && url.scheme() == "https" {
            let host = url.host_str().ok_or("WEBDAV_URL")?.trim_matches(['[', ']']);
            let name = ServerName::try_from(host.to_owned()).map_err(|_| "WEBDAV_URL")?;
            let config = ClientConfig::builder_with_provider(Arc::new(provider()))
                .with_safe_default_protocol_versions()
                .map_err(|_| "WEBDAV_TLS")?
                .dangerous()
                .with_custom_certificate_verifier(Arc::new(LocalCertificate(name)))
                .with_no_client_auth();
            builder = builder.tls_config(Arc::new(config));
        }
        let (test, data) = if url.path().to_ascii_lowercase().ends_with(".json") {
            (
                url.join(".").map_err(|_| "WEBDAV_URL")?.to_string(),
                url.to_string(),
            )
        } else {
            let folder = format!("{}/", url.as_str().trim_end_matches('/'));
            (folder.clone(), format!("{folder}MacroHardTodo/data.json"))
        };
        let base = data[..=data.rfind('/').ok_or("WEBDAV_URL")?].to_owned();
        Ok(Self {
            agent: builder.build(),
            auth: format!("Basic {}", STANDARD.encode(format!("{user}:{password}"))),
            scope: json!([data, user]).to_string(),
            test,
            base,
            data,
        })
    }

    fn request(
        &self,
        method: &str,
        url: &str,
        body: &[u8],
        condition: Option<(&str, &str)>,
    ) -> Result<Response, String> {
        let mut req = self
            .agent
            .request(method, url)
            .set("Authorization", &self.auth)
            .set("Accept-Encoding", "identity");
        if method == "PROPFIND" {
            req = req
                .set("Depth", "0")
                .set("Content-Type", "application/xml; charset=utf-8");
        }
        if method == "PUT" {
            req = req.set(
                "Content-Type",
                if url == self.data && body.starts_with(b"{") {
                    "application/json"
                } else {
                    "application/octet-stream"
                },
            );
        }
        if let Some((key, value)) = condition {
            req = req.set(key, value);
        }
        for attempt in 0..=2 {
            let result = if body.is_empty() && method != "PUT" {
                req.clone().call()
            } else {
                req.clone().send_bytes(body)
            };
            let response = match result {
                Ok(r) | Err(ureq::Error::Status(_, r)) => r,
                Err(_) => return Err("WEBDAV_NETWORK".into()),
            };
            match response.status() {
                429 if attempt < 2 => {
                    let delay = retry_seconds(response.header("Retry-After"));
                    drop(response);
                    std::thread::sleep(Duration::from_secs(delay));
                }
                // PROPFIND uses 207, but neither 207 nor 202 confirms a PUT.
                200 | 201 | 204 => return Ok(response),
                200..=299 if method != "PUT" => return Ok(response),
                304 | 404 if method == "GET" => return Ok(response),
                412 if method == "PUT" => return Ok(response),
                400..=499 if method == "MKCOL" && response.status() != 429 => return Ok(response),
                status => return Err(format!("WebDAV HTTP {status}")),
            }
        }
        unreachable!()
    }

    fn mkcol(&self, dir: &str) -> Result<(), String> {
        self.request("MKCOL", dir, &[], None).map(|_| ())
    }

    fn create_dirs(&self) -> Result<(), String> {
        if self.test != self.base {
            self.mkcol(&self.test)?;
        }
        self.mkcol(&self.base)?;
        self.mkcol(&format!("{}attachments", self.base))
    }

    fn upload_files(
        &self,
        db: &Value,
        storage: &Storage,
        known: &mut BTreeSet<String>,
        mut folder_ready: bool,
    ) -> Result<(), String> {
        for rel in attachment_refs(db) {
            if known.contains(rel) {
                continue;
            }
            let path = storage.attachment_path(rel)?;
            let file = match std::fs::File::open(path) {
                Ok(file) => file,
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => continue,
                Err(_) => return Err("ATTACHMENT_READ".into()),
            };
            let bytes = read_limited(file)?;
            if !folder_ready {
                self.mkcol(&format!("{}attachments", self.base))?;
                folder_ready = true;
            }
            let response = self.request("PUT", &format!("{}{rel}", self.base), &bytes, None)?;
            if response.status() == 412 {
                return Err("ATTACHMENT_CONFLICT".into());
            }
            known.insert(rel.to_owned());
        }
        Ok(())
    }
}

fn attachment_refs(db: &Value) -> BTreeSet<&str> {
    let mut refs = BTreeSet::new();
    for task in db["tasks"].as_array().into_iter().flatten() {
        for a in task["attachments"].as_array().into_iter().flatten() {
            if a["deletedAt"].as_i64().unwrap_or(0) <= 0 {
                refs.insert(text(a, "relPath"));
            }
        }
    }
    for list in db["lists"].as_array().into_iter().flatten() {
        refs.insert(text(&list["theme"]["image"], "relPath"));
    }
    for entry in db["shared"]
        .as_object()
        .into_iter()
        .flatten()
        .map(|(_, v)| v)
    {
        for key in ["avatar", "image"] {
            refs.insert(text(&entry["value"][key], "relPath"));
        }
    }
    refs.retain(|r| valid_attachment_path(r));
    refs
}

fn read_limited(reader: impl Read) -> Result<Vec<u8>, String> {
    let mut bytes = Vec::new();
    reader
        .take(MAX_BYTES + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| "WEBDAV_READ")?;
    if bytes.len() as u64 > MAX_BYTES {
        return Err("WEBDAV_TOO_LARGE".into());
    }
    Ok(bytes)
}

pub fn test_connection(db: &Value, secrets: &Value) -> Result<(), String> {
    let client = Client::new(db, secrets)?;
    client
        .request("PROPFIND", &client.test, PROPFIND, None)
        .map(|_| ())
}

pub fn ensure_attachment(
    db: &Value,
    secrets: &Value,
    storage: &Storage,
    rel: &str,
) -> Result<(), String> {
    if !valid_attachment_path(rel) {
        return Err("ATTACHMENT_PATH".into());
    }
    if storage.attachment_path(rel)?.is_file() {
        return Ok(());
    }
    let client = Client::new(db, secrets)?;
    let response = client.request("GET", &format!("{}{rel}", client.base), &[], None)?;
    if response.status() != 200 {
        return Err(format!("WebDAV HTTP {}", response.status()));
    }
    storage.write_attachment(rel, &read_limited(response.into_reader())?)
}

fn validator(tag: &str) -> Option<&str> {
    let tag = tag.trim();
    let opaque = tag
        .strip_prefix("W/")
        .or_else(|| tag.strip_prefix("w/"))
        .unwrap_or(tag);
    let inner = opaque.strip_prefix('"')?.strip_suffix('"')?;
    (!inner.is_empty()
        && inner
            .bytes()
            .all(|b| b == b'!' || (b'#'..=b'~').contains(&b)))
    .then_some(tag)
}
fn strong(tag: &str) -> Option<&str> {
    validator(tag).filter(|t| !t.to_ascii_lowercase().starts_with("w/"))
}

fn decode(bytes: &[u8], passphrase: &str) -> Result<(Value, bool), String> {
    let body = std::str::from_utf8(bytes)
        .map_err(|_| "WEBDAV_INVALID_DB")?
        .trim();
    let (mut remote, encrypted): (Value, _) = match serde_json::from_str(body) {
        Ok(db) => (db, false),
        Err(_) => {
            let plain = crypto::decrypt(passphrase, body)?;
            (
                serde_json::from_slice(&plain).map_err(|_| "WEBDAV_INVALID_DB")?,
                true,
            )
        }
    };
    validate_db(&remote)?;
    normalize_db(&mut remote)?;
    Ok((remote, encrypted))
}

// This is a change detector, not an authenticator. Never persist an additional
// copy of the full task payload or a digest of the user's passphrase.
fn cache_key(db: &Value) -> String {
    let mut h = DefaultHasher::new();
    fingerprint(db).hash(&mut h);
    format!("{:016x}", h.finish())
}

/// The cache belongs only to the successfully synchronized snapshot. If the API
/// merges a concurrent edit after return, cache_key will differ on the next call.
/// Persist secrets only on success, and discard if the account changed in flight.
pub fn sync(db: &Value, secrets: &mut Value, storage: &Storage) -> Result<Value, String> {
    sync_with_peer(db, secrets, storage).map(|(merged, _)| merged)
}

// The winning peer still has the tombstones omitted from the outgoing snapshot.
// Preserve it for the live merge, replacing it on a 412 retry. 304/404 have no peer.
pub(crate) fn sync_with_peer(
    db: &Value,
    secrets: &mut Value,
    storage: &Storage,
) -> Result<(Value, Option<Value>), String> {
    validate_db(db)?;
    if !secrets.is_object() {
        return Err("INVALID_SECRETS".into());
    }
    let client = Client::new(db, secrets)?;
    let encrypt = db["settings"]["webdavEncrypt"] == true;
    let passphrase = text(secrets, "webdavPassphrase");
    if encrypt && passphrase.is_empty() {
        return Err("MHT1_PASSPHRASE_REQUIRED".into());
    }
    let same = secrets["syncScope"] == client.scope;
    let mut known = BTreeSet::new();
    if same {
        known.extend(
            secrets["uploadedAttachments"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str)
                .map(str::to_owned),
        );
    }
    // Always authenticate encrypted data: changing a passphrase must not silently
    // succeed on a cached 304. A change in wire format also forces a full GET.
    let clean = same
        && !encrypt
        && secrets["syncEncrypted"] == false
        && secrets["syncFingerprint"] == cache_key(db);
    let mut condition = validator(text(secrets, "lastEtag"))
        .filter(|_| clean)
        .map(|v| ("If-None-Match", v));
    let mut merged = db.clone();
    let mut retried = false;
    let (etag, created, peer) = loop {
        let get = client.request("GET", &client.data, &[], condition.take())?;
        let mut etag = get.header("ETag").unwrap_or_default().trim().to_owned();
        let created = get.status() == 404;
        let peer = match get.status() {
            304 if clean && !retried && validator(text(secrets, "lastEtag")).is_some() => {
                if !etag.is_empty() && etag != text(secrets, "lastEtag") {
                    return Err("WEBDAV_CONFLICT".into());
                }
                break (text(secrets, "lastEtag").to_owned(), false, None);
            }
            404 if !retried => {
                client.create_dirs()?;
                known.clear();
                None
            }
            200 if retried && strong(&etag).is_none() => return Err("WEBDAV_CONFLICT".into()),
            200 => {
                let (remote, was_encrypted) =
                    decode(&read_limited(get.into_reader())?, passphrase)?;
                // A rejected PUT never committed its snapshot. Rebase the
                // original edits, not stale rows from the failed attempt.
                merged = merge_db(db, &remote, chrono::Utc::now().timestamp_millis());
                if was_encrypted == encrypt && fingerprint(&merged) == fingerprint(&remote) {
                    break (etag, false, Some(remote));
                }
                Some(remote)
            }
            _ => return Err("WEBDAV_CONFLICT".into()),
        };
        // Never upload device-local settings. Carry the downloaded settings back
        // unchanged (including desktopWidgets and any future extensions).
        let mut wire = merged.clone();
        wire["settings"] = peer
            .as_ref()
            .map_or_else(|| json!({}), |p| p["settings"].clone());
        validate_db(&wire)?;
        let mut bytes = serde_json::to_vec(&wire).map_err(|_| "WEBDAV_INVALID_DB")?;
        if encrypt {
            bytes = crypto::encrypt(passphrase, &bytes)?.into_bytes();
        }
        if bytes.len() as u64 > MAX_BYTES {
            return Err("WEBDAV_TOO_LARGE".into());
        }
        let guard = if created {
            Some(("If-None-Match", "*"))
        } else {
            strong(&etag).map(|v| ("If-Match", v))
        };
        let put = client.request("PUT", &client.data, &bytes, guard)?;
        if put.status() == 412 {
            if retried {
                return Err("WEBDAV_CONFLICT".into());
            }
            retried = true;
            continue;
        }
        etag = put.header("ETag").unwrap_or_default().trim().to_owned();
        break (etag, created, peer);
    };
    // A binary upload failure must not block applying a successful DB merge.
    // Only completed uploads enter `known`; the next sync retries even on 304.
    if let Err(error) = client.upload_files(&merged, storage, &mut known, created) {
        crate::logging::warn(
            storage.root(),
            "rust.sync",
            &format!("Attachment upload failed: {error}"),
        );
    }
    secrets["syncScope"] = client.scope.into();
    secrets["syncFingerprint"] = cache_key(&merged).into();
    secrets["syncEncrypted"] = encrypt.into();
    secrets["lastEtag"] = etag.into();
    secrets["uploadedAttachments"] = json!(known);
    Ok((merged, peer))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{mock_webdav::MockWebDav, model::new_db};

    const DATA: &str = "/dav/MacroHardTodo/data.json";
    const AVATAR: &str = "attachments/550e8400-e29b-41d4-a716-446655440000.png";
    const FILE: &str = "attachments/550e8400-e29b-41d4-a716-446655440001.bin";

    fn setup() -> (tempfile::TempDir, Storage, MockWebDav, Value, Value) {
        let dir = tempfile::tempdir().unwrap();
        let storage = Storage::new(dir.path().to_owned()).unwrap();
        let mock = MockWebDav::start().unwrap();
        let mut local = new_db();
        local["settings"]["webdavUrl"] = json!(mock.url);
        local["settings"]["webdavUser"] = json!("local-user");
        let secrets = json!({"webdavPassword":"private-password","webdavPassphrase":"private-passphrase","webdavAllowInsecure":true});
        (dir, storage, mock, local, secrets)
    }

    fn remote(mock: &MockWebDav) -> Value {
        serde_json::from_slice(&mock.body(DATA)).unwrap()
    }

    #[test]
    fn tls_opt_in_host_scope_no_redirects_or_url_credentials() {
        let (_dir, _, mock, mut db, s) = setup();
        assert!(test_connection(&db, &json!({})).is_err());
        assert!(mock.requests().is_empty());
        mock.force("PROPFIND", 302, None);
        let error = test_connection(&db, &s).unwrap_err();
        assert_eq!(error, "WebDAV HTTP 302");
        assert_eq!(mock.requests().len(), 1);
        db["settings"]["webdavUrl"] = json!("https://user:private-password@host/dav");
        assert_eq!(test_connection(&db, &s).unwrap_err(), "WEBDAV_URL");
        db["settings"]["webdavUrl"] = json!(" https://host/dav/Custom.JSON ");
        let client = Client::new(&db, &s).unwrap();
        assert_eq!(client.test, "https://host/dav/");
        assert_eq!(client.base, client.test);
        assert_eq!(client.data, "https://host/dav/Custom.JSON");
        let verifier = LocalCertificate(ServerName::try_from("host").unwrap());
        assert!(verifier
            .verify_server_cert(
                &CertificateDer::from(vec![]),
                &[],
                &ServerName::try_from("other").unwrap(),
                &[],
                UnixTime::now()
            )
            .is_err());
    }

    #[test]
    fn create_then_conditional_get_and_concurrent_edit() {
        let (_dir, storage, mock, db, mut s) = setup();
        test_connection(&db, &s).unwrap();
        let snapshot = sync(&db, &mut s, &storage).unwrap();
        let requests = mock.requests();
        assert_eq!(
            requests
                .iter()
                .map(|r| (r.0.as_str(), r.1.as_str()))
                .collect::<Vec<_>>(),
            vec![
                ("PROPFIND", "/dav/"),
                ("GET", DATA),
                ("MKCOL", "/dav/"),
                ("MKCOL", "/dav/MacroHardTodo/"),
                ("MKCOL", "/dav/MacroHardTodo/attachments"),
                ("PUT", DATA)
            ]
        );
        assert_eq!(requests.last().unwrap().3, "*");
        assert_eq!(remote(&mock)["settings"], json!({}));
        assert!(!remote(&mock).to_string().contains("private-"));
        assert_eq!(sync(&snapshot, &mut s, &storage).unwrap(), snapshot);
        assert_eq!(mock.requests().last().unwrap().3, s["lastEtag"]);
        let mut latest = db;
        latest["tasks"] = json!([{"id":"during-sync","updatedAt":123,"title":"New"}]);
        let edited = merge_db(&latest, &snapshot, 200);
        let old_tag = s["lastEtag"].clone();
        sync(&edited, &mut s, &storage).unwrap();
        let requests = mock.requests();
        assert!(requests[requests.len() - 2].3.is_empty());
        assert_eq!(requests.last().unwrap().2, old_tag);
        assert_eq!(remote(&mock)["tasks"][0]["title"], "New");
    }

    #[test]
    fn round_trip_remote_extensions_local_settings_and_lazy_files() {
        let (_dir, storage, mock, db, mut s) = setup();
        let mut source = db.clone();
        source["settings"] =
            json!({"desktopWidgets":[{"bounds":[5,6]}],"future": {"version":2},"theme":"dark"});
        source["futureRoot"] = json!({"x":42});
        source["tasks"] = json!([{"id":"t","kind":"event","updatedAt":30,"title":"Old","timeblock":{"future":true},"reminders":[{"when":1}],"attachments":[{"id":"a","relPath":FILE,"future":1}]}]);
        source["shared"]["profile"] =
            json!({"updatedAt":31,"value":{"avatar":{"relPath":AVATAR,"future":"x"},"name":"Ada"}});
        source["lists"][0]["theme"] = json!({"accent":"cyan","future":7});
        source["lists"][0]["updatedAt"] = json!(40);
        mock.seed(DATA, serde_json::to_vec(&source).unwrap());
        let mut local = sync(&db, &mut s, &storage).unwrap();
        assert_eq!(local["settings"], db["settings"]);
        assert_eq!(mock.requests().len(), 1);
        assert!(!storage.attachment_path(AVATAR).unwrap().exists());
        local["tasks"][0]["title"] = json!("Changed");
        local["tasks"][0]["updatedAt"] = json!(50);
        let bytes = [0, 255, 1, 2, 3];
        for rel in [AVATAR, FILE] {
            storage.write_attachment(rel, &bytes).unwrap();
        }
        let updated = sync(&local, &mut s, &storage).unwrap();
        assert_eq!(updated["settings"], db["settings"]);
        let saved = remote(&mock);
        for key in ["settings", "futureRoot", "shared", "lists"] {
            assert_eq!(saved[key], source[key]);
        }
        for key in ["kind", "timeblock", "reminders", "attachments"] {
            assert_eq!(saved["tasks"][0][key], source["tasks"][0][key]);
        }
        assert_eq!(saved["tasks"][0]["title"], "Changed");
        assert!(!saved.to_string().contains("local-user"));
        assert!(!saved.to_string().contains("private-"));
        assert_eq!(s["uploadedAttachments"].as_array().unwrap().len(), 2);
        let count = mock.requests().len();
        sync(&updated, &mut s, &storage).unwrap();
        assert_eq!(mock.requests().len(), count + 1);
        for rel in [AVATAR, FILE] {
            assert_eq!(mock.body(&format!("/dav/MacroHardTodo/{rel}")), bytes);
            let path = storage.attachment_path(rel).unwrap();
            std::fs::remove_file(&path).unwrap();
            ensure_attachment(&updated, &s, &storage, rel).unwrap();
            assert_eq!(std::fs::read(&path).unwrap(), bytes);
            let count = mock.requests().len();
            ensure_attachment(&updated, &s, &storage, rel).unwrap();
            assert_eq!(mock.requests().len(), count);
        }
        assert!(ensure_attachment(&updated, &s, &storage, "attachments/../secrets.json").is_err());
    }

    #[test]
    fn unconfirmed_attachment_put_is_retried_after_304() {
        let (_dir, storage, mock, mut db, mut secrets) = setup();
        db["tasks"] = json!([{"id":"t","attachments":[{"id":"a","relPath":FILE}]}]);
        mock.seed(DATA, db.to_string().into_bytes());
        storage.write_attachment(FILE, b"attachment").unwrap();
        mock.force("PUT", 207, None);
        let merged = sync(&db, &mut secrets, &storage).unwrap();
        assert_eq!(secrets["uploadedAttachments"], json!([]));
        let count = mock.requests().len();
        sync(&merged, &mut secrets, &storage).unwrap();
        assert_eq!(mock.requests()[count].3, secrets["lastEtag"]);
        assert_eq!(
            mock.body(&format!("/dav/MacroHardTodo/{FILE}")),
            b"attachment"
        );
        assert_eq!(secrets["uploadedAttachments"], json!([FILE]));
    }

    #[test]
    fn retry_412_once_with_fresh_tag_and_settings() {
        let (_dir, storage, mock, mut db, mut s) = setup();
        let mut other = db.clone();
        other["futureRoot"] = json!({"stale":true});
        other["tasks"] = json!([{"id":"discarded"}]);
        mock.seed(DATA, serde_json::to_vec(&other).unwrap());
        db["tasks"] = json!([{"id":"local"}]);
        other["futureRoot"] = Value::Null;
        other["tasks"] = json!([{"id":"remote"}]);
        other["settings"] = json!({"desktopWidgets":[1]});
        mock.force("PUT", 412, Some(serde_json::to_vec(&other).unwrap()));
        db = sync(&db, &mut s, &storage).unwrap();
        assert_eq!(remote(&mock)["tasks"].as_array().unwrap().len(), 2);
        assert_eq!(remote(&mock).get("futureRoot"), Some(&Value::Null));
        assert_eq!(remote(&mock)["settings"], json!({"desktopWidgets":[1]}));
        let requests = mock.requests();
        assert_eq!(requests[1].2, "\"1\"");
        assert_eq!(requests[3].2, "\"2\"");
        db["tasks"][0]["updatedAt"] = json!(999);
        let before = s.clone();
        mock.force("PUT", 412, None);
        mock.force("PUT", 412, None);
        assert_eq!(sync(&db, &mut s, &storage).unwrap_err(), "WEBDAV_CONFLICT");
        assert_eq!(s, before);
        for tag in ["", "\"\"", "W/\"abc\"", " w/\"abc\"", "*"] {
            assert!(strong(tag).is_none());
        }
    }

    #[test]
    fn private_configuration_rejects_the_whole_document_without_rewriting_it() {
        let (_dir, storage, mock, mut db, mut secrets) = setup();
        let mut peer = db.clone();
        db["tasks"] = json!([{"id":"local"}]);
        let before = secrets.clone();
        for settings in [
            json!({"webdavPassword":"do-not-copy"}),
            json!({"webdavUrl":"https://alice:do-not-copy@host/dav"}),
            json!({"futureSettings":[{"access_token":"do-not-copy"}]}),
            json!({"token":"do-not-copy"}),
        ] {
            peer["settings"] = settings;
            mock.seed(DATA, peer.to_string().into_bytes());
            assert_eq!(
                sync(&db, &mut secrets, &storage).unwrap_err(),
                "SECRET_IN_DB"
            );
            assert_eq!(secrets, before);
            assert_eq!(remote(&mock), peer);
        }
        assert!(mock.requests().iter().all(|r| r.0 == "GET"));
    }

    #[test]
    fn conflict_cannot_downgrade_to_an_unconditional_put() {
        let (_dir, storage, mock, mut db, mut secrets) = setup();
        mock.seed(DATA, db.to_string().into_bytes());
        db["tasks"] = json!([{"id":"local"}]);
        let before = secrets.clone();
        mock.force("PUT", 412, None);
        mock.force("GET", 200, None);
        assert_eq!(
            sync(&db, &mut secrets, &storage).unwrap_err(),
            "WEBDAV_CONFLICT"
        );
        assert_eq!(secrets, before);
        let requests = mock.requests();
        assert_eq!(requests.len(), 3);
        assert_eq!(requests[1].2, "\"1\"");
        assert_eq!(requests[2].0, "GET");
        for tag in ["invalid", "\"a\", \"b\"", "\"space here\"", "W/\"v2\""] {
            assert!(strong(tag).is_none());
        }
    }

    #[test]
    fn encryption_transitions_and_bad_passphrase_do_not_use_304() {
        let (_dir, storage, mock, mut db, mut s) = setup();
        sync(&db, &mut s, &storage).unwrap();
        db["settings"]["webdavEncrypt"] = json!(true);
        sync(&db, &mut s, &storage).unwrap();
        let cipher = mock.body(DATA);
        assert!(cipher.starts_with(b"TUhUM"));
        let mut wrong = s.clone();
        wrong["webdavPassphrase"] = json!("wrong");
        assert!(sync(&db, &mut wrong, &storage).is_err());
        assert_eq!(mock.body(DATA), cipher);
        db["settings"]["webdavEncrypt"] = json!(false);
        sync(&db, &mut s, &storage).unwrap();
        assert_eq!(remote(&mock)["schemaVersion"], 1);
        assert!(!remote(&mock).to_string().contains("private-"));
    }

    #[test]
    fn changing_account_or_unsolicited_304_cannot_hide_local_edits() {
        let (_dir, storage, mock, mut db, mut secrets) = setup();
        sync(&db, &mut secrets, &storage).unwrap();
        db["settings"]["webdavUser"] = json!("second-user");
        sync(&db, &mut secrets, &storage).unwrap();
        assert!(mock.requests().last().unwrap().3.is_empty());
        db["tasks"] = json!([{"id":"dirty"}]);
        mock.force("GET", 304, None);
        let before = secrets.clone();
        assert!(sync(&db, &mut secrets, &storage).is_err());
        assert_eq!(secrets, before);
        sync(&db, &mut secrets, &storage).unwrap();
        assert_eq!(remote(&mock)["tasks"][0]["id"], "dirty");
    }

    #[test]
    fn rate_limit_and_bad_remote() {
        let (_dir, storage, mock, db, mut s) = setup();
        assert_eq!(retry_seconds(Some("1")), 2);
        assert_eq!(retry_seconds(Some("400")), 30);
        mock.force("GET", 429, None);
        sync(&db, &mut s, &storage).unwrap();
        assert_eq!(mock.requests()[1].0, "GET");
        mock.seed(DATA, b"{}".to_vec());
        assert!(sync(&db, &mut s, &storage).is_err());
        assert_eq!(mock.body(DATA), b"{}");
    }
}
