use crate::{
    logging,
    model::{new_db, normalize_db},
};
use chrono::{Local, NaiveDate};
use serde_json::{json, Value};
#[cfg(unix)]
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt, PermissionsExt};
use std::{
    fs::{self, Metadata, OpenOptions},
    io::{self, Write},
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};

const DATA: &str = "todo-data.json";
const SECRETS: &str = "secrets.json";
const SCOPE: &str = "rust.storage";

#[derive(Clone)]
pub struct Storage {
    root: PathBuf,
    // Serialize snapshot + replace across the API and WebDAV worker clones.
    warning: Arc<Mutex<Option<String>>>,
}

fn io_error(e: io::Error) -> String {
    e.to_string()
}

fn metadata(path: &Path) -> Result<Option<Metadata>, String> {
    match fs::symlink_metadata(path) {
        Ok(m) => {
            #[cfg(windows)]
            {
                use std::os::windows::fs::MetadataExt;
                if m.file_attributes() & 0x400 != 0 {
                    return Err("UNSAFE_LINK".into());
                }
            }
            if m.is_symlink() {
                return Err("UNSAFE_LINK".into());
            }
            Ok(Some(m))
        }
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(None),
        Err(e) => Err(io_error(e)),
    }
}

pub(crate) fn regular_file(path: &Path) -> Result<Option<Metadata>, String> {
    let meta = metadata(path)?;
    if let Some(m) = &meta {
        if !m.is_file() {
            return Err("UNSAFE_FILE".into());
        }
        #[cfg(unix)]
        if m.nlink() != 1 {
            return Err("UNSAFE_LINK".into());
        }
    }
    Ok(meta)
}

pub(crate) fn private_dir(path: &Path) -> Result<(), String> {
    let mut builder = fs::DirBuilder::new();
    #[cfg(unix)]
    builder.mode(0o700);
    builder.recursive(true).create(path).map_err(io_error)?;
    if !metadata(path)?.is_some_and(|m| m.is_dir()) {
        return Err("UNSAFE_DIRECTORY".into());
    }
    Ok(())
}

fn read(path: &Path) -> Result<Option<Vec<u8>>, String> {
    if regular_file(path)?.is_none() {
        return Ok(None);
    }
    fs::read(path).map(Some).map_err(io_error)
}

fn atomic(path: &Path, bytes: &[u8]) -> Result<(), String> {
    regular_file(path)?;
    let parent = path.parent().ok_or("INVALID_PATH")?;
    let name = path
        .file_name()
        .and_then(|s| s.to_str())
        .ok_or("INVALID_PATH")?;
    // Hidden attachment staging names are outside the accepted relPath namespace.
    let tmp = parent.join(if name == DATA {
        format!("{DATA}.tmp")
    } else {
        format!(".{name}.tmp")
    });
    if regular_file(&tmp)?.is_some() {
        fs::remove_file(&tmp).map_err(io_error)?;
    }
    let mut opts = OpenOptions::new();
    #[cfg(unix)]
    opts.mode(0o600);
    let mut file = opts
        .create_new(true)
        .write(true)
        .open(&tmp)
        .map_err(io_error)?;
    let result = file.write_all(bytes).and_then(|_| file.sync_all());
    drop(file);
    if let Err(e) = result.and_then(|_| fs::rename(&tmp, path)) {
        let _ = fs::remove_file(tmp);
        return Err(io_error(e));
    }
    #[cfg(unix)]
    fs::File::open(parent)
        .and_then(|d| d.sync_all())
        .map_err(io_error)?;
    Ok(())
}

fn decode(bytes: &[u8]) -> Result<Value, String> {
    let mut db: Value = serde_json::from_slice(bytes).map_err(|_| "INVALID_DB")?;
    normalize_db(&mut db)?;
    Ok(db)
}

// Inspect configuration, not arbitrary task text or business objects. Unknown
// structured metadata such as token:{label:...} is not a credential string.
fn private_config(value: &Value, nested: bool) -> bool {
    match value {
        Value::Array(items) => items.iter().any(|v| private_config(v, true)),
        Value::Object(fields) => fields.iter().any(|(key, v)| {
            let name = key.replace(['_', '-'], "").to_ascii_lowercase();
            match name.as_str() {
                "webdavpassword"
                | "webdavpassphrase"
                | "webdavallowinsecure"
                | "lastetag"
                | "uploadedattachments"
                | "syncscope"
                | "syncfingerprint"
                | "syncencrypted" => true,
                "webdavurl" => v.as_str().is_some_and(|s| {
                    !s.trim().is_empty()
                        && (s.contains(['?', '#', '\\'])
                            || url::Url::parse(s.trim()).map_or(true, |u| {
                                u.host().is_none()
                                    || !u.username().is_empty()
                                    || u.password().is_some()
                            }))
                }),
                "token" | "authorization" | "password" | "passphrase" | "secret" | "secrets"
                | "accesstoken" | "refreshtoken" | "cookie" | "apikey" | "privatekey"
                | "credential" => (!v.is_null() && !v.is_object()) || private_config(v, true),
                _ => nested && private_config(v, true),
            }
        }),
        _ => false,
    }
}

pub(crate) fn validate_db(db: &Value) -> Result<(), String> {
    if private_config(db, false) || private_config(&db["settings"], true) {
        return Err("SECRET_IN_DB".into());
    }
    Ok(())
}

pub fn valid_attachment_path(rel: &str) -> bool {
    let Some(name) = rel.strip_prefix("attachments/") else {
        return false;
    };
    // Existing desktop attachments may have no extension.
    let mut parts = name.split('.');
    let id = parts.next().unwrap_or_default();
    let ext = parts.next();
    !id.is_empty()
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_'))
        && ext.is_none_or(|s| !s.is_empty() && s.bytes().all(|b| b.is_ascii_alphanumeric()))
        && parts.next().is_none()
        && !matches!(
            id.to_ascii_uppercase().as_bytes(),
            b"CON"
                | b"PRN"
                | b"AUX"
                | b"NUL"
                | [b'C', b'O', b'M', b'0'..=b'9']
                | [b'L', b'P', b'T', b'0'..=b'9']
        )
}

impl Storage {
    pub fn new(root: PathBuf) -> Result<Self, String> {
        private_dir(&root)?;
        Ok(Self {
            root,
            warning: Default::default(),
        })
    }

    pub fn root(&self) -> &Path {
        &self.root
    }

    /// After load(), pass this code to the UI. It remains available across clones.
    pub fn recovery_warning(&self) -> Option<String> {
        self.warning
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .clone()
    }

    fn run<T>(
        &self,
        operation: impl FnOnce(&mut Option<String>) -> Result<T, String>,
    ) -> Result<T, String> {
        let mut warning = self.warning.lock().map_err(|_| "STORAGE_LOCK_FAILED")?;
        if !metadata(&self.root)?.is_some_and(|m| m.is_dir()) {
            return Err("UNSAFE_DIRECTORY".into());
        }
        let result = operation(&mut warning);
        if let Err(e) = &result {
            logging::error(&self.root, SCOPE, e);
        }
        result
    }

    fn backups(&self) -> Result<Vec<PathBuf>, String> {
        let dir = self.root.join("backups");
        private_dir(&dir)?;
        let mut files = Vec::new();
        for entry in fs::read_dir(dir).map_err(io_error)? {
            let path = entry.map_err(io_error)?.path();
            let Some(date) = path
                .file_name()
                .and_then(|n| n.to_str())
                .and_then(|n| n.strip_prefix("todo-"))
                .and_then(|n| n.strip_suffix(".json"))
            else {
                continue;
            };
            if date.len() == 10
                && NaiveDate::parse_from_str(date, "%Y-%m-%d").is_ok()
                && regular_file(&path)?.is_some()
            {
                files.push(path);
            }
        }
        files.sort();
        Ok(files)
    }

    fn snapshot(&self, old: &[u8]) -> Result<(), String> {
        let dir = self.root.join("backups");
        private_dir(&dir)?;
        let today = dir.join(format!("todo-{}.json", Local::now().date_naive()));
        if regular_file(&today)?.is_none() {
            atomic(&today, old)?;
        }
        let files = self.backups()?;
        for path in files.iter().take(files.len().saturating_sub(21)) {
            fs::remove_file(path).map_err(io_error)?;
        }
        Ok(())
    }

    pub fn load(&self) -> Result<Value, String> {
        self.run(|warning| {
            let path = self.root.join(DATA);
            let old = read(&path)?;
            if let Some(bytes) = &old {
                if let Ok(mut db) = serde_json::from_slice::<Value>(bytes) {
                    if db["schemaVersion"].as_u64().is_some_and(|v| v > 1) {
                        return Err("UNSUPPORTED_SCHEMA".into());
                    }
                    if normalize_db(&mut db).is_ok() {
                        validate_db(&db)?;
                        return Ok(db);
                    }
                }
                logging::error(
                    &self.root,
                    SCOPE,
                    "Corrupt todo-data.json; preserving original before recovery",
                );
                let stamp = Local::now().format("%Y%m%d-%H%M%S").to_string();
                let mut copy = self.root.join(format!("todo-data.corrupt-{stamp}.json"));
                let mut n = 0;
                while regular_file(&copy)?.is_some() {
                    n += 1;
                    copy = self
                        .root
                        .join(format!("todo-data.corrupt-{stamp}-{n}.json"));
                }
                atomic(&copy, bytes)?;
            }
            let backups = self.backups()?;
            for backup in backups.iter().rev() {
                let bytes = fs::read(backup).map_err(io_error)?;
                if let Ok(db) = decode(&bytes) {
                    validate_db(&db)?;
                    atomic(&path, &bytes)?;
                    *warning = Some("DB_RESTORED".into());
                    logging::warn(&self.root, SCOPE, "Restored last valid daily backup");
                    return Ok(db);
                }
                logging::warn(&self.root, SCOPE, "Skipping invalid daily backup");
            }
            if old.is_some() || !backups.is_empty() {
                *warning = Some("DB_CORRUPT".into());
                logging::error(
                    &self.root,
                    SCOPE,
                    "No valid backup; initializing a new database",
                );
            }
            let db = new_db();
            atomic(&path, &serde_json::to_vec(&db).map_err(|_| "INVALID_DB")?)?;
            Ok(db)
        })
    }

    pub fn save(&self, db: &Value) -> Result<(), String> {
        self.run(|_| {
            validate_db(db)?;
            let bytes = serde_json::to_vec(db).map_err(|_| "INVALID_DB")?;
            decode(&bytes)?;
            let path = self.root.join(DATA);
            if let Some(old) = read(&path)? {
                // Never promote corrupt bytes into today's snapshot or overwrite
                // a damaged primary without going through load's quarantine.
                validate_db(&decode(&old)?)?;
                self.snapshot(&old)?;
            }
            atomic(&path, &bytes)
        })
    }

    pub fn load_secrets(&self) -> Result<Value, String> {
        self.run(|_| {
            let path = self.root.join(SECRETS);
            if regular_file(&path)?.is_none() {
                return Ok(json!({"webdavAllowInsecure":false,"uploadedAttachments":[]}));
            }
            #[cfg(unix)]
            fs::set_permissions(&path, fs::Permissions::from_mode(0o600)).map_err(io_error)?;
            let bytes = fs::read(path).map_err(io_error)?;
            serde_json::from_slice::<Value>(&bytes)
                .ok()
                .filter(Value::is_object)
                .ok_or_else(|| "INVALID_SECRETS".into())
        })
    }

    pub fn save_secrets(&self, secrets: &Value) -> Result<(), String> {
        self.run(|_| {
            if !secrets.is_object() {
                return Err("INVALID_SECRETS".into());
            }
            atomic(
                &self.root.join(SECRETS),
                &serde_json::to_vec(secrets).map_err(|_| "INVALID_SECRETS")?,
            )
        })
    }

    pub fn attachment_path(&self, rel: &str) -> Result<PathBuf, String> {
        if !valid_attachment_path(rel) {
            return Err("INVALID_ATTACHMENT_PATH".into());
        }
        if !metadata(&self.root)?.is_some_and(|m| m.is_dir()) {
            return Err("UNSAFE_DIRECTORY".into());
        }
        private_dir(&self.root.join("attachments"))?;
        let path = self.root.join(rel);
        regular_file(&path)?;
        Ok(path)
    }

    pub fn write_attachment(&self, rel: &str, bytes: &[u8]) -> Result<(), String> {
        self.run(|_| atomic(&self.attachment_path(rel)?, bytes))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn setup() -> (tempfile::TempDir, Storage) {
        let dir = tempfile::tempdir().unwrap();
        let store = Storage::new(dir.path().to_owned()).unwrap();
        (dir, store)
    }

    #[test]
    fn daily_backup_preserves_first_snapshot_and_restores() {
        let (dir, s) = setup();
        let mut db = s.load().unwrap();
        let original = fs::read(dir.path().join(DATA)).unwrap();
        let backups = dir.path().join("backups");
        for i in 1..=25 {
            fs::write(backups.join(format!("todo-2000-01-{i:02}.json")), b"old").unwrap();
        }
        fs::write(backups.join("keep.json"), b"keep").unwrap();
        db["settings"]["desktopWidgets"] = json!([{"future":true}]);
        s.save(&db).unwrap();
        s.save(&db).unwrap();
        assert_eq!(
            s.load().unwrap()["settings"]["desktopWidgets"],
            db["settings"]["desktopWidgets"]
        );
        let files = s.backups().unwrap();
        assert_eq!(files.len(), 21);
        assert!(backups.join("keep.json").exists());
        assert_eq!(fs::read(files.last().unwrap()).unwrap(), original);
        fs::write(backups.join("todo-2999-01-01.json"), b"invalid").unwrap();
        let path = dir.path().join(DATA);
        fs::write(&path, b"broken").unwrap();
        assert!(s.save(&db).is_err());
        assert_eq!(fs::read(&path).unwrap(), b"broken");
        s.load().unwrap();
        assert_eq!(s.clone().recovery_warning().as_deref(), Some("DB_RESTORED"));
        assert_eq!(fs::read(path).unwrap(), original);
        assert!(fs::read_to_string(dir.path().join("logs/app.log"))
            .unwrap()
            .contains("[ERROR]"));
    }

    #[test]
    fn quarantine_without_snapshot_and_failed_replace() {
        let (dir, s) = setup();
        let path = dir.path().join(DATA);
        fs::write(&path, b"\xff").unwrap();
        let db = s.load().unwrap();
        assert_eq!(s.recovery_warning().as_deref(), Some("DB_CORRUPT"));
        let copy = fs::read_dir(dir.path())
            .unwrap()
            .flatten()
            .find(|e| {
                e.file_name()
                    .to_string_lossy()
                    .starts_with("todo-data.corrupt-")
            })
            .unwrap();
        assert_eq!(fs::read(copy.path()).unwrap(), b"\xff");
        let old = fs::read(&path).unwrap();
        fs::create_dir(dir.path().join("todo-data.json.tmp")).unwrap();
        assert!(s.save(&db).is_err());
        assert_eq!(fs::read(path).unwrap(), old);
    }

    #[test]
    fn duplicate_entities_are_quarantined_before_any_merge() {
        let (dir, s) = setup();
        let mut db = new_db();
        db["tasks"] = json!([{"id":"t","title":"first"},{"id":"t","title":"second"}]);
        let original = db.to_string();
        fs::write(dir.path().join(DATA), &original).unwrap();
        assert_eq!(s.load().unwrap()["tasks"], json!([]));
        assert_eq!(s.recovery_warning().as_deref(), Some("DB_CORRUPT"));
        let file = fs::read_dir(dir.path())
            .unwrap()
            .flatten()
            .find(|e| {
                e.file_name()
                    .to_string_lossy()
                    .starts_with("todo-data.corrupt-")
            })
            .unwrap();
        assert_eq!(fs::read_to_string(file.path()).unwrap(), original);
    }

    #[test]
    fn credentials_are_separate_and_private() {
        let (dir, s) = setup();
        let mut db = s.load().unwrap();
        let mut secrets = s.load_secrets().unwrap();
        assert_eq!(secrets["webdavAllowInsecure"], false);
        secrets["webdavPassword"] = json!("hidden");
        secrets["webdavPassphrase"] = json!("phrase");
        s.save_secrets(&secrets).unwrap();
        assert_eq!(s.load_secrets().unwrap(), secrets);
        #[cfg(unix)]
        assert_eq!(
            fs::metadata(dir.path().join(SECRETS)).unwrap().mode() & 0o777,
            0o600
        );
        db["settings"]["webdavUrl"] = json!("https://user:hidden@host/dav");
        assert!(s.save(&db).is_err());
        db["settings"]["webdavUrl"] = json!("https://host/dav?token=hidden");
        assert!(s.save(&db).is_err());
        db["settings"]["webdavUrl"] = json!("https://host/dav");
        db["settings"]["webdavPassword"] = json!("hidden");
        assert!(s.save(&db).is_err());
        assert!(!fs::read_to_string(dir.path().join(DATA))
            .unwrap()
            .contains("hidden"));
        fs::write(dir.path().join(SECRETS), b"invalid").unwrap();
        assert!(s.load_secrets().is_err());
    }

    #[test]
    fn binary_paths_are_flat_and_relative() {
        let (_dir, s) = setup();
        let rel = "attachments/550e8400-e29b-41d4-a716-446655440000.png";
        s.write_attachment(rel, b"\xff\0").unwrap();
        assert_eq!(
            fs::read(s.attachment_path(rel).unwrap()).unwrap(),
            b"\xff\0"
        );
        for bad in [
            "../a",
            "attachments/",
            "attachments/..",
            "attachments/../x",
            "attachments/%2e%2e",
            "attachments/a/b",
            "attachments/a\\b",
            "attachments/C:x",
            "attachments/nul.png",
            "attachments/.x",
            "attachments/a?x",
        ] {
            assert!(s.write_attachment(bad, b"oops").is_err(), "{bad}");
        }
    }

    #[cfg(unix)]
    #[test]
    fn rejects_linked_files_and_directories() {
        use std::os::unix::fs::symlink;
        let (dir, s) = setup();
        let outside = tempfile::tempdir().unwrap();
        let target = outside.path().join("data");
        fs::write(&target, b"private").unwrap();
        let folder = dir.path().join("attachments");
        symlink(outside.path(), &folder).unwrap();
        assert!(s.write_attachment("attachments/data", b"oops").is_err());
        fs::remove_file(&folder).unwrap();
        fs::create_dir(&folder).unwrap();
        symlink(&target, folder.join("data")).unwrap();
        fs::hard_link(&target, folder.join("other")).unwrap();
        assert!(s.attachment_path("attachments/data").is_err());
        assert!(s.attachment_path("attachments/other").is_err());
        symlink(&target, dir.path().join(SECRETS)).unwrap();
        assert!(s.load_secrets().is_err());
        assert!(s.save_secrets(&json!({})).is_err());
        assert_eq!(fs::read(target).unwrap(), b"private");
    }
}
