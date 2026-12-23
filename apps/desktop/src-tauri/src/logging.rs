use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, Once, OnceLock};
use tauri::{AppHandle, Manager};

const LOG_DIR_NAME: &str = "logs";
const LOG_FILE_NAME: &str = "app.log";
const ROTATED_LOG_FILE_NAME: &str = "app.log.1";
const DEFAULT_MAX_BYTES: u64 = 512 * 1024;
const MAX_MESSAGE_CHARS: usize = 2000;

static LOG_DIR: OnceLock<PathBuf> = OnceLock::new();
static LOG_LOCK: Mutex<()> = Mutex::new(());
static PANIC_HOOK_INIT: Once = Once::new();

pub(crate) fn set_app_dir(dir: PathBuf) {
    let _ = LOG_DIR.set(dir);
}

fn fallback_app_dir() -> PathBuf {
    #[cfg(target_os = "windows")]
    if let Some(dir) = std::env::var_os("APPDATA") {
        return PathBuf::from(dir).join("com.macrohardtodo.app");
    }
    #[cfg(target_os = "macos")]
    if let Some(home) = std::env::var_os("HOME") {
        return PathBuf::from(home)
            .join("Library")
            .join("Application Support")
            .join("com.macrohardtodo.app");
    }
    #[cfg(all(unix, not(target_os = "macos")))]
    {
        if let Some(xdg) = std::env::var_os("XDG_DATA_HOME") {
            return PathBuf::from(xdg).join("com.macrohardtodo.app");
        }
        if let Some(home) = std::env::var_os("HOME") {
            return PathBuf::from(home)
                .join(".local")
                .join("share")
                .join("com.macrohardtodo.app");
        }
    }
    std::env::temp_dir().join("com.macrohardtodo.app")
}

fn resolve_app_dir(app: Option<&AppHandle>) -> PathBuf {
    if let Some(handle) = app {
        if let Ok(dir) = handle.path().app_data_dir() {
            let _ = LOG_DIR.set(dir.clone());
            return dir;
        }
    }
    if let Some(dir) = LOG_DIR.get() {
        return dir.clone();
    }
    fallback_app_dir()
}

pub(crate) fn active_log_path(app: Option<&AppHandle>) -> PathBuf {
    resolve_app_dir(app).join(LOG_DIR_NAME).join(LOG_FILE_NAME)
}

pub(crate) fn normalize_level(raw: &str) -> &'static str {
    match raw.trim().to_ascii_lowercase().as_str() {
        "debug" => "DEBUG",
        "info" => "INFO",
        "warn" | "warning" => "WARN",
        "error" => "ERROR",
        _ => "INFO",
    }
}

fn sanitize_single_line(raw: &str, max_chars: usize) -> String {
    let single = raw.replace(['\r', '\n'], " ");
    let trimmed = single.trim();
    if trimmed.chars().count() <= max_chars {
        return trimmed.to_string();
    }
    let truncated: String = trimmed.chars().take(max_chars).collect();
    format!("{truncated}...[truncated]")
}

fn redact_url_credentials(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    let mut rest = input;
    while let Some(scheme_pos) = rest.find("://") {
        let after_scheme = scheme_pos + 3;
        let tail = &rest[after_scheme..];
        let authority_end = tail
            .find(|c: char| matches!(c, '/' | '?' | '#' | ' ' | '\t' | '"' | '\'' | ')'))
            .unwrap_or(tail.len());
        let authority = &tail[..authority_end];
        if let Some(at_pos) = authority.rfind('@') {
            out.push_str(&rest[..after_scheme]);
            out.push_str(&authority[at_pos + 1..]);
            rest = &tail[authority_end..];
        } else {
            out.push_str(&rest[..after_scheme + authority_end]);
            rest = &tail[authority_end..];
        }
    }
    out.push_str(rest);
    out
}

fn redact_auth_scheme(input: &str, prefix: &str) -> String {
    let lower_prefix = prefix.to_ascii_lowercase();
    let mut out = String::with_capacity(input.len());
    let mut rest = input;
    while !rest.is_empty() {
        let lower = rest.to_ascii_lowercase();
        let Some(pos) = lower.find(&lower_prefix) else {
            out.push_str(rest);
            break;
        };
        let is_boundary = pos == 0
            || !rest[..pos]
                .chars()
                .next_back()
                .map(|c| c.is_ascii_alphanumeric() || c == '_')
                .unwrap_or(false);
        if !is_boundary {
            out.push_str(&rest[..pos + prefix.len()]);
            rest = &rest[pos + prefix.len()..];
            continue;
        }
        out.push_str(&rest[..pos + prefix.len()]);
        let after = &rest[pos + prefix.len()..];
        let ws_len = after
            .bytes()
            .take_while(|b| *b == b' ' || *b == b'\t')
            .count();
        out.push_str(&after[..ws_len]);
        let token_part = &after[ws_len..];
        let token_len = token_part
            .bytes()
            .take_while(|b| {
                b.is_ascii_alphanumeric()
                    || matches!(*b, b'.' | b'_' | b'~' | b'+' | b'/' | b'=' | b'-')
            })
            .count();
        if token_len > 0 {
            out.push_str("[REDACTED]");
            rest = &token_part[token_len..];
        } else {
            rest = token_part;
        }
    }
    out
}

/// Strip embedded URL credentials (`scheme://user:pass@host`) and
/// `Bearer`/`Basic` auth tokens before writing any diagnostic text.
pub(crate) fn redact_sensitive(input: &str) -> String {
    let step1 = redact_url_credentials(input);
    let step2 = redact_auth_scheme(&step1, "Bearer ");
    redact_auth_scheme(&step2, "Basic ")
}

fn write_line_to_dir(logs_dir: &Path, level: &str, scope: &str, message: &str, max_bytes: u64) {
    let _guard = LOG_LOCK.lock().ok();
    if fs::create_dir_all(logs_dir).is_err() {
        return;
    }

    let path = logs_dir.join(LOG_FILE_NAME);
    let should_rotate = fs::metadata(&path)
        .map(|m| m.len() >= max_bytes)
        .unwrap_or(false);
    if should_rotate {
        let rotated = logs_dir.join(ROTATED_LOG_FILE_NAME);
        let _ = fs::remove_file(&rotated);
        if fs::rename(&path, &rotated).is_err() {
            let _ = fs::copy(&path, &rotated);
            let _ = fs::remove_file(&path);
        }
    }

    let norm_level = normalize_level(level);
    let clean_scope = sanitize_single_line(scope, 64);
    let scope_label = if clean_scope.is_empty() {
        "rust"
    } else {
        clean_scope.as_str()
    };
    let clean_msg = redact_sensitive(&sanitize_single_line(message, MAX_MESSAGE_CHARS));
    let ts = chrono::Local::now().format("%Y-%m-%d %H:%M:%S%.3f");
    let line = format!("[{ts}] [{norm_level}] [{scope_label}] {clean_msg}");

    eprintln!("[MacroHard Todo] {line}");

    if let Ok(mut file) = OpenOptions::new().create(true).append(true).open(&path) {
        let _ = writeln!(file, "{line}");
    }
}

pub(crate) fn log_event(app: Option<&AppHandle>, level: &str, scope: &str, message: &str) {
    let logs_dir = resolve_app_dir(app).join(LOG_DIR_NAME);
    write_line_to_dir(&logs_dir, level, scope, message, DEFAULT_MAX_BYTES);
}

#[allow(dead_code)]
pub(crate) fn info(app: Option<&AppHandle>, scope: &str, message: &str) {
    log_event(app, "info", scope, message);
}

pub(crate) fn warn(app: Option<&AppHandle>, scope: &str, message: &str) {
    log_event(app, "warn", scope, message);
}

pub(crate) fn error(app: Option<&AppHandle>, scope: &str, message: &str) {
    log_event(app, "error", scope, message);
}

pub(crate) fn install_panic_hook() {
    PANIC_HOOK_INIT.call_once(|| {
        let prev = std::panic::take_hook();
        std::panic::set_hook(Box::new(move |info| {
            error(None, "rust.panic", &format!("PANIC: {info}"));
            prev(info);
        }));
    });
}

#[tauri::command]
pub fn log_write(app: AppHandle, level: String, scope: String, message: String) {
    log_event(Some(&app), &level, &scope, &message);
}

#[tauri::command]
pub fn log_file_path(app: AppHandle) -> String {
    active_log_path(Some(&app)).to_string_lossy().into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicU64, Ordering};

    static COUNTER: AtomicU64 = AtomicU64::new(0);

    struct TempDir(PathBuf);

    impl TempDir {
        fn new(prefix: &str) -> Self {
            let n = COUNTER.fetch_add(1, Ordering::Relaxed);
            let dir = std::env::temp_dir()
                .join(format!("mht-log-test-{prefix}-{}-{n}", std::process::id()));
            let _ = fs::remove_dir_all(&dir);
            fs::create_dir_all(&dir).expect("create temp dir");
            Self(dir)
        }

        fn path(&self) -> &Path {
            &self.0
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    #[test]
    fn redacts_url_credentials_and_auth_tokens() {
        assert_eq!(
            redact_sensitive("PUT https://alice:p@ss@dav.jianguoyun.com/dav/data.json 401"),
            "PUT https://dav.jianguoyun.com/dav/data.json 401"
        );
        assert_eq!(
            redact_sensitive("Authorization: Bearer eyJabc.def.ghi failed"),
            "Authorization: Bearer [REDACTED] failed"
        );
        assert_eq!(
            redact_sensitive("header basic dXNlcjpwYXNz rejected"),
            "header basic [REDACTED] rejected"
        );
        assert_eq!(
            redact_sensitive("plain https://dav.example.com/dav/todo ok"),
            "plain https://dav.example.com/dav/todo ok"
        );
    }

    #[test]
    fn normalizes_levels_and_strips_newlines() {
        assert_eq!(normalize_level("DEBUG"), "DEBUG");
        assert_eq!(normalize_level("warning"), "WARN");
        assert_eq!(normalize_level("ERROR"), "ERROR");
        assert_eq!(normalize_level("unknown"), "INFO");
        assert_eq!(
            sanitize_single_line("line1\r\nline2\n", 100),
            "line1  line2"
        );
    }

    #[test]
    fn writes_structured_entries_and_rotates_on_size_limit() {
        let dir = TempDir::new("rotate");
        write_line_to_dir(
            dir.path(),
            "warn",
            "sync.webdav",
            "connect https://u:pw@dav.example.com/data.json failed",
            120,
        );

        let current = dir.path().join(LOG_FILE_NAME);
        let rotated = dir.path().join(ROTATED_LOG_FILE_NAME);
        let first_content = fs::read_to_string(&current).expect("read first log");
        assert!(first_content.contains("[WARN] [sync.webdav]"));
        assert!(first_content.contains("https://dav.example.com/data.json"));
        assert!(!first_content.contains("u:pw@"));
        assert!(!rotated.exists());

        // Second write pushes over 120 bytes on the third write and rotates
        write_line_to_dir(dir.path(), "error", "storage", "disk error 1", 120);
        write_line_to_dir(dir.path(), "info", "startup", "after rotation", 120);

        assert!(
            rotated.exists(),
            "expected app.log.1 to be created on rotation"
        );
        let rotated_content = fs::read_to_string(&rotated).expect("read rotated log");
        assert!(rotated_content.contains("sync.webdav"));
        let active_content = fs::read_to_string(&current).expect("read active log");
        assert!(active_content.contains("[INFO] [startup] after rotation"));
    }
}
