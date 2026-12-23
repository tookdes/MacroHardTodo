use super::*;
use std::{
    fs,
    io::Read,
    path::{Path, PathBuf},
};

fn local_url(storage: &Storage, rel: &str) -> Result<String, String> {
    let path = storage.attachment_path(rel)?;
    if !path.is_file() {
        return Err("ATTACHMENT_MISSING".into());
    }
    Url::from_file_path(std::path::absolute(path).map_err(|_| "ATTACHMENT_PATH")?)
        .map(String::from)
        .map_err(|_| "ATTACHMENT_PATH".into())
}
fn import_path(raw: &str) -> Result<PathBuf, String> {
    if Path::new(raw).is_absolute() {
        return Ok(raw.into());
    }
    let url = Url::parse(raw).map_err(|_| "INVALID_IMPORT")?;
    if url.scheme() != "file"
        || url.host().is_some()
        || url.query().is_some()
        || url.fragment().is_some()
    {
        return Err("INVALID_IMPORT".into());
    }
    url.to_file_path().map_err(|_| "INVALID_IMPORT".into())
}
// ContentHub returns a local file. Never accept aliases of private bridge files
// (including backups, launcher token, logs and previous attachment downloads).
pub(super) fn import(storage: &Storage, body: &Value, avatar: bool) -> Reply {
    let source = import_path(text(&body["path"]))?;
    // Do not probe UNC shares or device namespaces (including through file URLs).
    #[cfg(windows)]
    if !matches!(source.components().next(), Some(std::path::Component::Prefix(p)) if matches!(p.kind(), std::path::Prefix::Disk(_)))
    {
        return Err("INVALID_IMPORT".into());
    }
    if !source.is_absolute() || !fs::symlink_metadata(&source).is_ok_and(|m| m.is_file()) {
        return Err("INVALID_IMPORT".into());
    }
    let path = source.canonicalize().map_err(|_| "INVALID_IMPORT")?;
    let root = storage
        .root()
        .canonicalize()
        .map_err(|_| "INVALID_IMPORT")?;
    let name = path
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or("INVALID_IMPORT")?;
    if path.starts_with(&root)
        || path.iter().any(|part| {
            matches!(
                part.to_str(),
                Some(".ssh" | ".gnupg" | ".aws" | ".netrc" | ".env")
            )
        })
        || matches!(
            name.to_ascii_lowercase().as_str(),
            "secrets.json" | "todo-data.json" | "bridge.json"
        )
    {
        return Err("PRIVATE_FILE".into());
    }
    #[cfg(windows)]
    if path
        .to_string_lossy()
        .to_lowercase()
        .starts_with(&root.to_string_lossy().to_lowercase())
        || name.contains(':')
    {
        return Err("PRIVATE_FILE".into());
    }
    let mut options = fs::OpenOptions::new();
    options.read(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        if ["/proc", "/dev", "/sys", "/etc"]
            .iter()
            .any(|dir| path.starts_with(dir))
        {
            return Err("PRIVATE_FILE".into());
        }
        options.custom_flags(libc::O_NOFOLLOW | libc::O_NONBLOCK);
    }
    let file = options.open(&path).map_err(|_| "INVALID_IMPORT")?;
    let meta = file.metadata().map_err(|_| "INVALID_IMPORT")?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::MetadataExt;
        if meta.nlink() != 1 {
            return Err("PRIVATE_FILE".into());
        }
    }
    #[cfg(target_os = "linux")]
    {
        use std::os::fd::AsRawFd;
        let actual = fs::read_link(format!("/proc/self/fd/{}", file.as_raw_fd()))
            .map_err(|_| "INVALID_IMPORT")?;
        if actual != path {
            return Err("PRIVATE_FILE".into());
        }
    }
    let limit = if avatar { 8 } else { 64 } * 1024 * 1024;
    if !meta.is_file() || meta.len() > limit {
        return Err("INVALID_IMPORT".into());
    }
    let mut data = Vec::new();
    file.take(limit + 1)
        .read_to_end(&mut data)
        .map_err(|_| "INVALID_IMPORT")?;
    if data.len() as u64 > limit {
        return Err("INVALID_IMPORT".into());
    }
    // --bridge-file may point outside the data directory under any name.
    if data.len() <= 1024 * 1024 && data.iter().find(|c| !c.is_ascii_whitespace()) == Some(&b'{') {
        if let Ok(object) = serde_json::from_slice::<Value>(&data) {
            if object.get("webdavPassword").is_some()
                || object.get("webdavPassphrase").is_some()
                || (object.get("baseUrl").is_some() && object.get("token").is_some())
            {
                return Err("PRIVATE_FILE".into());
            }
        }
    }
    let ext = path
        .extension()
        .and_then(|x| x.to_str())
        .filter(|x| !x.is_empty() && x.len() <= 12 && x.bytes().all(|c| c.is_ascii_alphanumeric()))
        .unwrap_or("bin")
        .to_ascii_lowercase();
    let mime = match ext.as_str() {
        "jpg" | "jpeg" => "image/jpeg",
        "png" => "image/png",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "bmp" => "image/bmp",
        _ if avatar => return Err("INVALID_AVATAR".into()),
        "txt" => "text/plain",
        "pdf" => "application/pdf",
        _ => "application/octet-stream",
    };
    let rel = format!("attachments/{}.{}", Uuid::new_v4(), ext);
    storage.write_attachment(&rel, &data)?;
    Ok(json!({"relPath":rel,"mime":mime,"name":name,"size":data.len()}))
}
impl Api {
    pub(super) fn open(&self, task: &str, id: &str) -> Reply {
        let (db, secrets, rel, generation) = {
            let s = self.lock()?;
            let parent = find(&s.db["tasks"], task)?;
            let a = find(&parent["attachments"], id)?;
            (
                json!({"settings":s.db["settings"]}),
                s.secrets.clone(),
                text(&a["relPath"]).to_owned(),
                s.generation,
            )
        };
        webdav::ensure_attachment(&db, &secrets, &self.0.storage, &rel)?;
        if self.lock()?.generation != generation {
            return Err("CONFIG_CHANGED".into());
        }
        Ok(json!({"url":local_url(&self.0.storage,&rel)?}))
    }
    pub(super) fn profile(&self, s: &mut State) -> Value {
        let mut profile = model::profile_display(&s.db);
        let resolved = model::resolve_profile(&s.db);
        let rel = text(&resolved["avatar"]["relPath"]);
        if !crate::storage::valid_attachment_path(rel) {
            return profile;
        }
        if let Ok(url) = local_url(&self.0.storage, rel) {
            profile["avatarUrl"] = url.into();
            return profile;
        }
        if text(&s.db["settings"]["webdavUrl"]).is_empty()
            || s.avatar_attempt
                .as_ref()
                .is_some_and(|(r, when)| r == rel && when.elapsed() < Duration::from_secs(180))
        {
            return profile;
        }
        s.avatar_attempt = Some((rel.to_owned(), Instant::now()));
        let (api, db, secrets, rel, generation) = (
            self.clone(),
            json!({"settings":s.db["settings"]}),
            s.secrets.clone(),
            rel.to_owned(),
            s.generation,
        );
        thread::spawn(move || {
            if let Err(e) = webdav::ensure_attachment(&db, &secrets, &api.0.storage, &rel) {
                logging::warn(api.0.storage.root(), "rust.avatar", &e);
                return;
            }
            if let Ok(mut state) = api.lock() {
                if generation == state.generation
                    && model::resolve_profile(&state.db)["avatar"]["relPath"] == rel
                {
                    state.seq += 1;
                }
            }
        });
        profile
    }
}
