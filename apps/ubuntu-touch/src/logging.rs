use crate::storage::{private_dir, regular_file};
use chrono::Local;
use regex::Regex;
use std::{
    fs,
    io::Write,
    path::Path,
    sync::{LazyLock, Mutex},
};

const LIMIT: u64 = 512 * 1024;
static LOCK: Mutex<()> = Mutex::new(());
static USERINFO: LazyLock<Regex> =
    LazyLock::new(|| Regex::new(r"(?i)([a-z][a-z0-9+.-]*://)[^/\s?#]*@").unwrap());
static AUTH: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)\b(basic|bearer)\s+\S+").unwrap());
// Drop the rest of a free-form line after a sensitive assignment: values can
// contain spaces, escaped quotes, nested objects or cookie separators.
static KEY: LazyLock<Regex> = LazyLock::new(|| {
    Regex::new(r#"(?i)(password|passphrase|secret|token|authorization|cookie|api[_-]?key|private[_-]?key|credential)s?["']?\s*[:=].*"#).unwrap()
});

pub fn redact_sensitive(text: &str) -> String {
    let text = text.replace(['\r', '\n'], " ");
    let text = USERINFO.replace_all(&text, "$1");
    let text = AUTH.replace_all(&text, "$1 [REDACTED]");
    KEY.replace(&text, "$1=[REDACTED]").into_owned()
}

fn log(root: &Path, level: &str, scope: &str, message: &str) {
    let mut line = format!(
        "[{}] [{level}] [{}] {}",
        Local::now().format("%Y-%m-%d %H:%M:%S%.3f"),
        redact_sensitive(scope),
        redact_sensitive(message)
    );
    if line.chars().count() > 2000 {
        line = line.chars().take(1986).collect();
        line.push_str("...[truncated]");
    }
    line.push('\n');
    let _guard = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    // A broken diagnostic sink must not interrupt a DB save or recovery.
    let _ = append(root, &line);
}

fn append(root: &Path, line: &str) -> Result<(), String> {
    let dir = root.join("logs");
    private_dir(&dir)?;
    let path = dir.join("app.log");
    if let Some(meta) = regular_file(&path)? {
        if meta.len() + line.len() as u64 > LIMIT {
            let rotated = dir.join("app.log.1");
            regular_file(&rotated)?;
            fs::rename(&path, rotated).map_err(|e| e.to_string())?;
        }
    }
    let mut options = fs::OpenOptions::new();
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600).custom_flags(libc::O_NOFOLLOW);
    }
    options
        .create(true)
        .append(true)
        .open(path)
        .and_then(|mut file| file.write_all(line.as_bytes()))
        .map_err(|e| e.to_string())
}

pub fn info(root: &Path, scope: &str, message: &str) {
    log(root, "INFO", scope, message);
}
pub fn warn(root: &Path, scope: &str, message: &str) {
    log(root, "WARN", scope, message);
}
pub fn error(root: &Path, scope: &str, message: &str) {
    log(root, "ERROR", scope, message);
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn single_line_and_redaction() {
        let dir = tempfile::tempdir().unwrap();
        warn(
            dir.path(),
            "rust.sync",
            "https://alice:hidden@host/path\r\nBasic abc== Bearer xyz",
        );
        let text = fs::read_to_string(dir.path().join("logs/app.log")).unwrap();
        assert_eq!(text.lines().count(), 1);
        assert!(text.ends_with(
            " [WARN] [rust.sync] https://host/path  Basic [REDACTED] Bearer [REDACTED]\n"
        ));
        for key in [
            "webdavPassword",
            "webdavPassphrase",
            "access_token",
            "refreshToken",
            "Authorization",
            "Cookie",
            "api-key",
            "privateKey",
            "credential",
            "secret",
        ] {
            assert!(!redact_sensitive(&format!(r#"{{"{key}": "foo hidden"}}"#)).contains("hidden"));
        }
        assert!(!redact_sensitive("/raw?token=hidden").contains("hidden"));
    }

    #[test]
    fn rotation_and_unicode_limit() {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path();
        let path = root.join("logs/app.log");
        info(root, "rust.storage", "start");
        for byte in [1, 2] {
            fs::write(&path, vec![byte; LIMIT as usize]).unwrap();
            error(root, "rust.storage", &"\u{2603}".repeat(2100));
            assert_eq!(fs::read(root.join("logs/app.log.1")).unwrap()[0], byte);
            let line = fs::read_to_string(&path).unwrap();
            assert_eq!(line.trim_end().chars().count(), 2000);
            assert!(line.ends_with("...[truncated]\n"));
        }
        assert_eq!(fs::read_dir(root.join("logs")).unwrap().count(), 2);
    }
}
