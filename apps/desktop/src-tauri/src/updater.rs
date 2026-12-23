use crate::{logging, msg};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::fs::{self, File};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::Duration;
use tauri::{AppHandle, Emitter};

const LATEST_RELEASE_URL: &str =
    "https://api.github.com/repos/lei-ctyh/MacroHardTodo/releases/latest";
const RELEASES_LIST_URL: &str =
    "https://api.github.com/repos/lei-ctyh/MacroHardTodo/releases?per_page=10";

const ALLOWED_DOWNLOAD_HOSTS: &[&str] = &[
    "github.com",
    "api.github.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
];

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RuntimePlatformInfo {
    pub os: String,
    pub arch: String,
    pub install_kind: String,
}

#[derive(Debug, Clone, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DownloadUpdateRequest {
    pub download_url: String,
    pub file_name: String,
    pub checksums_url: Option<String>,
    pub launch_installer: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DownloadUpdateResult {
    pub path: String,
    pub sha256: String,
    pub verified: bool,
    pub launched: bool,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct DownloadProgressPayload {
    downloaded: u64,
    total: u64,
    stage: &'static str,
}

fn build_http_client(timeout_secs: u64) -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .timeout(Duration::from_secs(timeout_secs))
        .user_agent(format!(
            "MacroHardTodo/{} ({}; {})",
            env!("CARGO_PKG_VERSION"),
            std::env::consts::OS,
            std::env::consts::ARCH
        ))
        .build()
        .map_err(|e| format!("{}: {e}", msg("初始化网络客户端失败", "HTTP client error")))
}

fn validate_github_url(raw: &str) -> Result<reqwest::Url, String> {
    let url = reqwest::Url::parse(raw)
        .map_err(|_| msg("无效的更新下载地址", "Invalid update download URL").to_string())?;
    if url.scheme() != "https" {
        return Err(msg("更新地址必须使用 HTTPS", "Update URL must use HTTPS").to_string());
    }
    let host = url.host_str().unwrap_or("").to_ascii_lowercase();
    if !ALLOWED_DOWNLOAD_HOSTS
        .iter()
        .any(|allowed| *allowed == host)
    {
        return Err(msg(
            "拒绝从不受信任的域名下载更新",
            "Refusing to download update from an untrusted host",
        )
        .to_string());
    }
    Ok(url)
}

fn sanitize_asset_name(raw: &str) -> Result<String, String> {
    let trimmed = raw.trim();
    if trimmed.is_empty()
        || trimmed.contains('/')
        || trimmed.contains('\\')
        || trimmed.contains("..")
        || trimmed.starts_with('.')
    {
        return Err(msg("无效的安装包文件名", "Invalid update asset filename").to_string());
    }
    if !trimmed
        .chars()
        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '_' | '-' | ' '))
    {
        return Err(msg(
            "文件名包含非法字符",
            "Filename contains unsupported characters",
        )
        .to_string());
    }
    Ok(trimmed.to_string())
}

fn parse_sha256_for_asset(sums_content: &str, asset_name: &str) -> Option<String> {
    for raw_line in sums_content.lines() {
        let line = raw_line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let mut parts = line.splitn(2, char::is_whitespace);
        let hash = parts.next()?.trim();
        let rest = parts.next()?.trim().trim_start_matches('*');
        if hash.len() == 64 && hash.bytes().all(|b| b.is_ascii_hexdigit()) && rest == asset_name {
            return Some(hash.to_ascii_lowercase());
        }
    }
    None
}

fn encode_hex_lower(bytes: &[u8]) -> String {
    let mut out = String::with_capacity(bytes.len() * 2);
    for b in bytes {
        use std::fmt::Write;
        let _ = write!(out, "{b:02x}");
    }
    out
}

fn detect_install_kind() -> &'static str {
    #[cfg(target_os = "windows")]
    {
        if let Ok(exe) = std::env::current_exe() {
            if let Some(dir) = exe.parent() {
                if dir.join("uninstall.exe").exists() {
                    return "installer";
                }
            }
        }
        return "portable";
    }
    #[cfg(target_os = "macos")]
    {
        return "dmg";
    }
    #[cfg(target_os = "linux")]
    {
        if std::env::var_os("APPIMAGE").is_some() {
            return "appimage";
        }
        return "deb";
    }
    #[cfg(not(any(target_os = "windows", target_os = "macos", target_os = "linux")))]
    {
        "installer"
    }
}

fn reveal_path(path: &Path) -> Result<(), String> {
    #[cfg(target_os = "windows")]
    {
        std::process::Command::new("explorer.exe")
            .arg(format!("/select,{}", path.to_string_lossy()))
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
            .arg(path)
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
        let target = path.parent().unwrap_or(path);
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

#[tauri::command]
pub fn get_runtime_platform() -> RuntimePlatformInfo {
    let os = match std::env::consts::OS {
        "windows" => "windows",
        "macos" => "macos",
        _ => "linux",
    };
    let arch = match std::env::consts::ARCH {
        "aarch64" => "arm64",
        _ => "x64",
    };
    RuntimePlatformInfo {
        os: os.to_string(),
        arch: arch.to_string(),
        install_kind: detect_install_kind().to_string(),
    }
}

#[tauri::command]
pub async fn check_latest_release(
    include_prerelease: Option<bool>,
) -> Result<serde_json::Value, String> {
    let client = build_http_client(15)?;
    let url = if include_prerelease.unwrap_or(false) {
        RELEASES_LIST_URL
    } else {
        LATEST_RELEASE_URL
    };
    let resp = client
        .get(url)
        .header("Accept", "application/vnd.github+json")
        .send()
        .await
        .map_err(|e| {
            format!(
                "{}: {e}",
                msg("无法连接 GitHub 检查更新", "Failed to reach GitHub")
            )
        })?;

    if !resp.status().is_success() {
        return Err(format!(
            "{} (HTTP {})",
            msg("GitHub 接口返回异常", "GitHub API error"),
            resp.status().as_u16()
        ));
    }

    resp.json::<serde_json::Value>().await.map_err(|e| {
        format!(
            "{}: {e}",
            msg("解析版本信息失败", "Failed to parse release JSON")
        )
    })
}

#[tauri::command]
pub async fn download_update_asset(
    app: AppHandle,
    req: DownloadUpdateRequest,
) -> Result<DownloadUpdateResult, String> {
    let url = validate_github_url(&req.download_url)?;
    let safe_name = sanitize_asset_name(&req.file_name)?;
    let checksums_url = match req.checksums_url.as_deref() {
        Some(raw) if !raw.trim().is_empty() => Some(validate_github_url(raw)?),
        _ => None,
    };

    let updates_dir: PathBuf = std::env::temp_dir().join("macrohard-todo-updates");
    fs::create_dir_all(&updates_dir).map_err(|e| {
        format!(
            "{}: {e}",
            msg("创建临时目录失败", "Failed to create temp directory")
        )
    })?;
    let dest_path = updates_dir.join(&safe_name);
    let tmp_path = updates_dir.join(format!("{safe_name}.part"));

    let client = build_http_client(300)?;
    let mut resp = client.get(url).send().await.map_err(|e| {
        format!(
            "{}: {e}",
            msg("下载安装包失败", "Failed to download update")
        )
    })?;

    if !resp.status().is_success() {
        return Err(format!(
            "{} (HTTP {})",
            msg("下载安装包失败", "Download failed"),
            resp.status().as_u16()
        ));
    }

    let total = resp.content_length().unwrap_or(0);
    let mut downloaded: u64 = 0;
    let mut hasher = Sha256::new();
    let mut file = File::create(&tmp_path).map_err(|e| {
        format!(
            "{}: {e}",
            msg("无法创建临时文件", "Failed to create temp file")
        )
    })?;

    while let Some(chunk) = resp.chunk().await.map_err(|e| {
        let _ = fs::remove_file(&tmp_path);
        format!("{}: {e}", msg("下载中断", "Download interrupted"))
    })? {
        file.write_all(&chunk).map_err(|e| {
            let _ = fs::remove_file(&tmp_path);
            format!("{}: {e}", msg("写入文件失败", "Failed to write file"))
        })?;
        hasher.update(&chunk);
        downloaded += chunk.len() as u64;
        let _ = app.emit(
            "update:download-progress",
            DownloadProgressPayload {
                downloaded,
                total,
                stage: "downloading",
            },
        );
    }
    file.flush()
        .map_err(|e| format!("{}: {e}", msg("写入文件失败", "Failed to flush file")))?;
    drop(file);

    let actual_sha = encode_hex_lower(&hasher.finalize());
    let mut verified = false;

    if let Some(cs_url) = checksums_url {
        let _ = app.emit(
            "update:download-progress",
            DownloadProgressPayload {
                downloaded,
                total,
                stage: "verifying",
            },
        );
        let sums_resp = client.get(cs_url).send().await.map_err(|e| {
            let _ = fs::remove_file(&tmp_path);
            format!(
                "{}: {e}",
                msg("获取 SHA256SUMS.txt 失败", "Failed to fetch SHA256SUMS.txt")
            )
        })?;
        if !sums_resp.status().is_success() {
            let _ = fs::remove_file(&tmp_path);
            return Err(format!(
                "{} (HTTP {})",
                msg("获取 SHA256SUMS.txt 失败", "Failed to fetch SHA256SUMS.txt"),
                sums_resp.status().as_u16()
            ));
        }
        let sums_text = sums_resp.text().await.map_err(|e| {
            let _ = fs::remove_file(&tmp_path);
            format!(
                "{}: {e}",
                msg("读取校验文件失败", "Failed to read checksums")
            )
        })?;
        let Some(expected_sha) = parse_sha256_for_asset(&sums_text, &safe_name) else {
            let _ = fs::remove_file(&tmp_path);
            return Err(msg(
                "SHA256SUMS.txt 中未找到该安装包的校验值",
                "Expected SHA-256 entry was not found in SHA256SUMS.txt",
            )
            .to_string());
        };
        if actual_sha != expected_sha {
            let _ = fs::remove_file(&tmp_path);
            logging::error(
                Some(&app),
                "rust.updater",
                &format!(
                    "SHA-256 mismatch for {safe_name}: expected {expected_sha}, got {actual_sha}"
                ),
            );
            return Err(msg(
                "安装包 SHA-256 校验不匹配，已中止并删除下载文件",
                "SHA-256 checksum mismatch; downloaded file was removed",
            )
            .to_string());
        }
        verified = true;
    }

    if dest_path.exists() {
        let _ = fs::remove_file(&dest_path);
    }
    fs::rename(&tmp_path, &dest_path).map_err(|e| {
        format!(
            "{}: {e}",
            msg("保存安装包失败", "Failed to finalize update file")
        )
    })?;

    logging::info(
        Some(&app),
        "rust.updater",
        &format!("Update asset ready: {safe_name} (verified={verified})"),
    );

    #[cfg(target_os = "windows")]
    let launched = if req.launch_installer && safe_name.to_ascii_lowercase().ends_with(".exe") {
        std::process::Command::new(&dest_path)
            .spawn()
            .map_err(|e| {
                format!(
                    "{}: {e}",
                    msg("启动安装向导失败", "Failed to launch installer")
                )
            })?;
        true
    } else {
        false
    };
    #[cfg(not(target_os = "windows"))]
    let launched = false;

    if !launched {
        reveal_path(&dest_path)?;
    }

    Ok(DownloadUpdateResult {
        path: dest_path.to_string_lossy().to_string(),
        sha256: actual_sha,
        verified,
        launched,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_github_download_urls_only() {
        assert!(validate_github_url(
            "https://github.com/lei-ctyh/MacroHardTodo/releases/download/v0.3.0/app.exe"
        )
        .is_ok());
        assert!(validate_github_url(
            "https://objects.githubusercontent.com/github-production-release-asset/123"
        )
        .is_ok());
        assert!(validate_github_url("http://github.com/lei-ctyh/MacroHardTodo").is_err());
        assert!(validate_github_url("https://evil.example.com/app.exe").is_err());
        assert!(validate_github_url("not-a-url").is_err());
    }

    #[test]
    fn sanitizes_asset_filenames() {
        assert_eq!(
            sanitize_asset_name("MacroHard.Todo_0.3.0_x64-setup.exe").unwrap(),
            "MacroHard.Todo_0.3.0_x64-setup.exe"
        );
        assert!(sanitize_asset_name("../evil.exe").is_err());
        assert!(sanitize_asset_name("sub/app.exe").is_err());
        assert!(sanitize_asset_name("sub\\app.exe").is_err());
        assert!(sanitize_asset_name(".hidden").is_err());
        assert!(sanitize_asset_name("").is_err());
    }

    #[test]
    fn parses_sha256sums_and_hashes_bytes() {
        let digest = encode_hex_lower(&Sha256::digest(b"hello"));
        assert_eq!(
            digest,
            "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824"
        );
        let sums = format!(
            "# sha256\n{digest}  MacroHard.Todo_0.3.0_x64-setup.exe\n{} *other.zip\n",
            "A".repeat(64)
        );
        assert_eq!(
            parse_sha256_for_asset(&sums, "MacroHard.Todo_0.3.0_x64-setup.exe").as_deref(),
            Some(digest.as_str())
        );
        assert_eq!(
            parse_sha256_for_asset(&sums, "other.zip").as_deref(),
            Some("a".repeat(64).as_str())
        );
        assert!(parse_sha256_for_asset(&sums, "missing.exe").is_none());
    }
}
