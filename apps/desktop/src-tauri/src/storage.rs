use crate::{is_zh, logging, msg};
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};
use tauri::{AppHandle, Manager};

#[derive(Serialize)]
pub struct LoadResult {
    db: Option<serde_json::Value>,
    path: String,
    warning: Option<String>,
}

pub(crate) fn data_dir(app: &AppHandle) -> Result<PathBuf, String> {
    let dir = app.path().app_data_dir().map_err(|e| {
        format!(
            "{}: {e}",
            msg("无法定位数据目录", "Failed to locate data directory")
        )
    })?;
    fs::create_dir_all(&dir).map_err(|e| {
        format!(
            "{}: {e}",
            msg("无法创建数据目录", "Failed to create data directory")
        )
    })?;
    Ok(dir)
}

fn load_db_from_dir(dir: &Path) -> Result<LoadResult, String> {
    let path = dir.join("todo-data.json");
    if !path.exists() {
        return Ok(LoadResult {
            db: None,
            path: path.to_string_lossy().into_owned(),
            warning: None,
        });
    }
    let text = fs::read_to_string(&path)
        .map_err(|e| format!("{}: {e}", msg("读取数据失败", "Failed to read data")))?;
    match serde_json::from_str::<serde_json::Value>(&text) {
        Ok(db) => Ok(LoadResult {
            db: Some(db),
            path: path.to_string_lossy().into_owned(),
            warning: None,
        }),
        Err(err) => {
            // 保留损坏文件，避免丢失用户数据
            let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
            let corrupt = dir.join(format!("todo-data.corrupt-{stamp}.json"));
            let _ = fs::copy(&path, &corrupt);
            logging::error(
                None,
                "rust.storage",
                &format!(
                    "Corrupt todo-data.json ({err}); backed up to {}",
                    corrupt.to_string_lossy()
                ),
            );
            let warning = if is_zh() {
                format!(
                    "数据文件解析失败（{err}），已备份到 {}。",
                    corrupt.to_string_lossy()
                )
            } else {
                format!(
                    "Failed to parse data file ({err}). A backup was saved to {}.",
                    corrupt.to_string_lossy()
                )
            };
            Ok(LoadResult {
                db: None,
                path: path.to_string_lossy().into_owned(),
                warning: Some(warning),
            })
        }
    }
}

#[tauri::command]
pub fn load_db(app: AppHandle) -> Result<LoadResult, String> {
    let dir = data_dir(&app)?;
    load_db_from_dir(&dir)
}

/// 原子写入：先写临时文件，再替换目标文件。
pub(crate) fn write_atomic(path: &Path, content: &str) -> Result<(), String> {
    let tmp = path.with_extension("json.tmp");
    fs::write(&tmp, content).map_err(|e| {
        format!(
            "{}: {e}",
            msg("写入临时文件失败", "Failed to write temp file")
        )
    })?;
    match fs::rename(&tmp, path) {
        Ok(()) => Ok(()),
        Err(_) => {
            // Windows 上 rename 不能覆盖已有文件
            if path.exists() {
                let _ = fs::remove_file(path);
            }
            fs::rename(&tmp, path).map_err(|e| {
                let _ = fs::remove_file(&tmp);
                format!(
                    "{}: {e}",
                    msg("替换数据文件失败", "Failed to replace data file")
                )
            })
        }
    }
}

fn daily_backup(dir: &Path, current: &Path) -> Result<(), String> {
    if !current.exists() {
        return Ok(());
    }
    let backups = dir.join("backups");
    fs::create_dir_all(&backups).map_err(|e| {
        format!(
            "{}: {e}",
            msg("创建备份目录失败", "Failed to create backup directory")
        )
    })?;
    let day = chrono::Local::now().format("%Y-%m-%d").to_string();
    let target = backups.join(format!("todo-{day}.json"));
    if !target.exists() {
        fs::copy(current, &target).map_err(|e| {
            format!(
                "{}: {e}",
                msg("创建每日备份失败", "Failed to create daily backup")
            )
        })?;
        prune_backups(&backups, 21);
    }
    Ok(())
}

fn prune_backups(dir: &Path, keep: usize) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    let mut files: Vec<PathBuf> = entries
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.extension().map(|e| e == "json").unwrap_or(false))
        .collect();
    files.sort();
    if files.len() > keep {
        for old in &files[..files.len() - keep] {
            let _ = fs::remove_file(old);
        }
    }
}

#[tauri::command]
pub fn save_db(app: AppHandle, db: serde_json::Value) -> Result<(), String> {
    let dir = data_dir(&app)?;
    let path = dir.join("todo-data.json");
    daily_backup(&dir, &path)?;
    let text = serde_json::to_string(&db)
        .map_err(|e| format!("{}: {e}", msg("序列化失败", "Serialization failed")))?;
    write_atomic(&path, &text)
}

#[tauri::command]
pub fn data_dir_path(app: AppHandle) -> Result<String, String> {
    Ok(data_dir(&app)?.to_string_lossy().into_owned())
}

#[tauri::command]
pub fn export_data(path: String, content: String) -> Result<(), String> {
    fs::write(&path, content).map_err(|e| format!("{}: {e}", msg("导出失败", "Export failed")))
}

#[tauri::command]
pub fn import_data(path: String) -> Result<String, String> {
    fs::read_to_string(&path)
        .map_err(|e| format!("{}: {e}", msg("读取失败", "Failed to read file")))
}

#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AttachmentInfo {
    id: String,
    name: String,
    size: u64,
    mime: String,
    rel_path: String,
}

fn guess_mime(name: &str) -> &'static str {
    let ext = name.rsplit('.').next().unwrap_or("").to_ascii_lowercase();
    match ext.as_str() {
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "bmp" => "image/bmp",
        "svg" => "image/svg+xml",
        "pdf" => "application/pdf",
        "txt" | "md" => "text/plain",
        "json" => "application/json",
        "zip" => "application/zip",
        "doc" => "application/msword",
        "docx" => "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        "xls" => "application/vnd.ms-excel",
        "xlsx" => "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        _ => "application/octet-stream",
    }
}

#[tauri::command]
pub fn attachment_add(app: AppHandle, src_path: String) -> Result<AttachmentInfo, String> {
    let src = Path::new(&src_path);
    if !src.is_file() {
        return Err(msg("所选文件不存在", "Selected file does not exist").into());
    }
    let name = src
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| "file".into());
    let id = uuid::Uuid::new_v4().to_string();
    let ext = src
        .extension()
        .map(|e| format!(".{}", e.to_string_lossy()))
        .unwrap_or_default();
    let rel_path = format!("attachments/{id}{ext}");
    let dir = data_dir(&app)?;
    let dest = dir.join(&rel_path);
    if let Some(parent) = dest.parent() {
        fs::create_dir_all(parent).map_err(|e| {
            format!(
                "{}: {e}",
                msg("创建附件目录失败", "Failed to create attachments directory")
            )
        })?;
    }
    fs::copy(src, &dest)
        .map_err(|e| format!("{}: {e}", msg("复制附件失败", "Failed to copy attachment")))?;
    let size = fs::metadata(&dest).map(|m| m.len()).unwrap_or(0);
    Ok(AttachmentInfo {
        id,
        name: name.clone(),
        size,
        mime: guess_mime(&name).to_string(),
        rel_path,
    })
}

fn resolve_safe_attachment_path(dir: &Path, rel_path: &str) -> Result<PathBuf, String> {
    if rel_path.contains("..") || !rel_path.starts_with("attachments/") {
        return Err(msg("非法的附件路径", "Invalid attachment path").into());
    }
    let p = dir.join(rel_path);
    if !p.starts_with(dir.join("attachments")) {
        return Err(msg("非法的附件路径", "Invalid attachment path").into());
    }
    Ok(p)
}

fn safe_attachment_path(app: &AppHandle, rel_path: &str) -> Result<PathBuf, String> {
    let dir = data_dir(app)?;
    resolve_safe_attachment_path(&dir, rel_path)
}

#[tauri::command]
pub fn attachment_save(app: AppHandle, rel_path: String, base64: String) -> Result<(), String> {
    use base64::{engine::general_purpose::STANDARD, Engine as _};
    let p = safe_attachment_path(&app, &rel_path)?;
    if let Some(parent) = p.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let bytes = STANDARD.decode(base64).map_err(|e| {
        format!(
            "{}: {e}",
            msg("附件解码失败", "Failed to decode attachment")
        )
    })?;
    fs::write(&p, bytes)
        .map_err(|e| format!("{}: {e}", msg("保存附件失败", "Failed to save attachment")))
}

#[tauri::command]
pub fn attachment_read(app: AppHandle, rel_path: String) -> Result<String, String> {
    use base64::{engine::general_purpose::STANDARD, Engine as _};
    let p = safe_attachment_path(&app, &rel_path)?;
    let bytes = fs::read(p)
        .map_err(|e| format!("{}: {e}", msg("读取附件失败", "Failed to read attachment")))?;
    Ok(STANDARD.encode(bytes))
}

#[tauri::command]
pub fn attachment_exists(app: AppHandle, rel_path: String) -> Result<bool, String> {
    Ok(safe_attachment_path(&app, &rel_path)?.exists())
}

#[tauri::command]
pub fn attachment_delete(app: AppHandle, rel_path: String) -> Result<(), String> {
    let p = safe_attachment_path(&app, &rel_path)?;
    if p.exists() {
        fs::remove_file(p).map_err(|e| {
            format!(
                "{}: {e}",
                msg("删除附件失败", "Failed to delete attachment")
            )
        })?;
    }
    Ok(())
}

#[tauri::command]
pub fn attachment_reveal(app: AppHandle, rel_path: String) -> Result<(), String> {
    let p = safe_attachment_path(&app, &rel_path)?;
    #[cfg(target_os = "windows")]
    {
        std::process::Command::new("explorer.exe")
            .arg(format!("/select,{}", p.to_string_lossy()))
            .spawn()
            .map_err(|e| {
                format!(
                    "{}: {e}",
                    msg("无法打开资源管理器", "Failed to open File Explorer")
                )
            })?;
    }
    #[cfg(target_os = "macos")]
    {
        std::process::Command::new("open")
            .arg("-R")
            .arg(&p)
            .spawn()
            .map_err(|e| {
                format!(
                    "{}: {e}",
                    msg("无法在访达中显示文件", "Failed to reveal in Finder")
                )
            })?;
    }
    #[cfg(target_os = "linux")]
    {
        let target = p.parent().unwrap_or(&p);
        std::process::Command::new("xdg-open")
            .arg(target)
            .spawn()
            .map_err(|e| {
                format!(
                    "{}: {e}",
                    msg("无法打开文件管理器", "Failed to open file manager")
                )
            })?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    struct TempDir(PathBuf);

    impl TempDir {
        fn new(tag: &str) -> Self {
            let path =
                std::env::temp_dir().join(format!("mht-storage-{tag}-{}", uuid::Uuid::new_v4()));
            fs::create_dir_all(&path).expect("create temp test dir");
            Self(path)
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
    fn write_atomic_creates_and_replaces_without_leaving_temp_file() {
        let dir = TempDir::new("atomic");
        let target = dir.path().join("todo-data.json");

        write_atomic(&target, r#"{"v":1}"#).expect("initial write");
        assert_eq!(fs::read_to_string(&target).unwrap(), r#"{"v":1}"#);
        assert!(!target.with_extension("json.tmp").exists());

        write_atomic(&target, r#"{"v":2}"#).expect("overwrite");
        assert_eq!(fs::read_to_string(&target).unwrap(), r#"{"v":2}"#);
        assert!(!target.with_extension("json.tmp").exists());
    }

    #[test]
    fn load_db_handles_missing_valid_and_corrupt_files() {
        let dir = TempDir::new("load");

        // Missing file -> Ok(db: None, warning: None)
        let missing = load_db_from_dir(dir.path()).expect("missing load");
        assert!(missing.db.is_none());
        assert!(missing.warning.is_none());

        // Valid JSON -> Ok(db: Some(...))
        let path = dir.path().join("todo-data.json");
        fs::write(&path, r#"{"schemaVersion":1,"tasks":[]}"#).unwrap();
        let valid = load_db_from_dir(dir.path()).expect("valid load");
        assert_eq!(valid.db.unwrap()["schemaVersion"], 1);
        assert!(valid.warning.is_none());

        // Corrupt JSON -> preserves backup and returns warning
        fs::write(&path, "{not valid json").unwrap();
        let corrupt = load_db_from_dir(dir.path()).expect("corrupt load");
        assert!(corrupt.db.is_none());
        assert!(corrupt.warning.is_some());
        let backups: Vec<_> = fs::read_dir(dir.path())
            .unwrap()
            .flatten()
            .filter(|e| {
                e.file_name()
                    .to_string_lossy()
                    .starts_with("todo-data.corrupt-")
            })
            .collect();
        assert_eq!(backups.len(), 1);
        assert_eq!(
            fs::read_to_string(backups[0].path()).unwrap(),
            "{not valid json"
        );
    }

    #[test]
    fn daily_backup_creates_once_per_day_and_prunes_oldest_files() {
        let dir = TempDir::new("backup");
        let current = dir.path().join("todo-data.json");
        let backups = dir.path().join("backups");
        fs::create_dir_all(&backups).unwrap();

        // Seed 23 old backups; keep=21 should keep newest 21 after creating today's backup
        for day in 1..=23 {
            let name = format!("todo-2025-01-{day:02}.json");
            fs::write(backups.join(name), format!("{day}")).unwrap();
        }
        fs::write(&current, r#"{"fresh":true}"#).unwrap();

        daily_backup(dir.path(), &current).expect("daily backup");
        let remaining: Vec<String> = fs::read_dir(&backups)
            .unwrap()
            .flatten()
            .map(|e| e.file_name().to_string_lossy().into_owned())
            .collect();
        assert_eq!(remaining.len(), 21);
        assert!(!remaining.contains(&"todo-2025-01-01.json".to_string()));
        assert!(!remaining.contains(&"todo-2025-01-02.json".to_string()));
        assert!(!remaining.contains(&"todo-2025-01-03.json".to_string()));

        // Calling daily_backup again on the same day must not overwrite today's snapshot
        fs::write(&current, r#"{"later":true}"#).unwrap();
        daily_backup(dir.path(), &current).expect("second daily backup");
        let today = chrono::Local::now().format("%Y-%m-%d").to_string();
        let today_backup = backups.join(format!("todo-{today}.json"));
        assert_eq!(
            fs::read_to_string(today_backup).unwrap(),
            r#"{"fresh":true}"#
        );
    }

    #[test]
    fn resolve_safe_attachment_path_blocks_traversal_and_invalid_prefixes() {
        let dir = TempDir::new("attach");

        let ok = resolve_safe_attachment_path(dir.path(), "attachments/abc-123.png")
            .expect("valid attachment path");
        assert!(ok.starts_with(dir.path().join("attachments")));

        for bad in [
            "../todo-data.json",
            "attachments/../todo-data.json",
            "attachments/sub/../../secret.txt",
            "attachments\\..\\todo-data.json",
            "todo-data.json",
            "/etc/passwd",
            "other/file.png",
        ] {
            assert!(
                resolve_safe_attachment_path(dir.path(), bad).is_err(),
                "expected path to be rejected: {bad}"
            );
        }
    }

    #[test]
    fn guess_mime_maps_known_extensions_case_insensitively() {
        assert_eq!(guess_mime("photo.PNG"), "image/png");
        assert_eq!(guess_mime("pic.jpeg"), "image/jpeg");
        assert_eq!(guess_mime("avatar.BMP"), "image/bmp");
        assert_eq!(guess_mime("report.PDF"), "application/pdf");
        assert_eq!(guess_mime("notes.md"), "text/plain");
        assert_eq!(guess_mime("archive.zip"), "application/zip");
        assert_eq!(guess_mime("unknown.xyz"), "application/octet-stream");
        assert_eq!(guess_mime("noext"), "application/octet-stream");
    }
}
