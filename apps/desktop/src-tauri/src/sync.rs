use crate::{logging, msg};
use serde_json::{json, Value};
use std::time::Duration;

fn client() -> Result<reqwest::Client, String> {
    reqwest::Client::builder()
        .timeout(Duration::from_secs(40))
        .build()
        .map_err(|e| {
            format!(
                "{}: {e}",
                msg("HTTP 客户端创建失败", "Failed to create HTTP client")
            )
        })
}

#[tauri::command]
pub async fn webdav_test(url: String, username: String, password: String) -> Result<Value, String> {
    let body = r#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>"#;
    let res = client()?
        .request(
            reqwest::Method::from_bytes(b"PROPFIND").map_err(|e| e.to_string())?,
            &url,
        )
        .basic_auth(&username, Some(&password))
        .header("Depth", "0")
        .header("Content-Type", "application/xml; charset=utf-8")
        .body(body)
        .send()
        .await
        .map_err(|e| {
            logging::warn(
                None,
                "rust.sync",
                &format!("webdav_test failed for {url}: {e}"),
            );
            format!("{}: {e}", msg("连接失败", "Connection failed"))
        })?;
    let status = res.status().as_u16();
    let server = res
        .headers()
        .get("server")
        .and_then(|v| v.to_str().ok())
        .unwrap_or("")
        .to_string();
    Ok(json!({ "status": status, "server": server }))
}

fn check_rate_limit(response: &reqwest::Response) -> Result<(), String> {
    if response.status().as_u16() == 429 {
        let delay = response
            .headers()
            .get("retry-after")
            .and_then(|value| value.to_str().ok())
            .unwrap_or("");
        return Err(format!("HTTP 429 Retry-After: {delay}"));
    }
    Ok(())
}

#[tauri::command]
pub async fn webdav_download(
    url: String,
    username: String,
    password: String,
    if_none_match: Option<String>,
) -> Result<Option<Value>, String> {
    let mut request = client()?
        .get(&url)
        // Proxy gzip can weaken the ETag needed for If-Match.
        .header(reqwest::header::ACCEPT_ENCODING, "identity")
        .basic_auth(&username, Some(&password));
    if let Some(tag) = &if_none_match {
        request = request.header("If-None-Match", tag);
    }
    let res = request.send().await.map_err(|e| {
        logging::warn(
            None,
            "rust.sync",
            &format!("webdav_download failed for {url}: {e}"),
        );
        format!("{}: {e}", msg("下载失败", "Download failed"))
    })?;
    check_rate_limit(&res)?;
    if res.status().as_u16() == 304 && if_none_match.is_some() {
        return Ok(Some(
            json!({ "body": "", "etag": if_none_match, "notModified": true }),
        ));
    }
    if res.status().as_u16() == 404 {
        return Ok(None);
    }
    if !res.status().is_success() {
        return Err(format!(
            "{}: HTTP {}",
            msg("下载失败", "Download failed"),
            res.status()
        ));
    }
    let etag = res
        .headers()
        .get("etag")
        .and_then(|v| v.to_str().ok())
        .map(|s| s.to_string());
    let body = res
        .text()
        .await
        .map_err(|e| format!("{}: {e}", msg("读取响应失败", "Failed to read response")))?;
    Ok(Some(json!({ "body": body, "etag": etag })))
}

#[tauri::command]
pub async fn webdav_upload(
    url: String,
    username: String,
    password: String,
    body: String,
    if_match: Option<String>,
) -> Result<Value, String> {
    let mut req = client()?
        .put(&url)
        .basic_auth(&username, Some(&password))
        .header("Content-Type", "application/json; charset=utf-8");
    if let Some(tag) = if_match {
        if !tag.is_empty() && tag != "\"\"" {
            req = req.header("If-Match", tag);
        }
    }
    let res = req.body(body).send().await.map_err(|e| {
        logging::warn(
            None,
            "rust.sync",
            &format!("webdav_upload failed for {url}: {e}"),
        );
        format!("{}: {e}", msg("上传失败", "Upload failed"))
    })?;
    check_rate_limit(&res)?;
    let status = res.status();
    if status.as_u16() == 412 {
        logging::warn(
            None,
            "rust.sync",
            &format!("webdav_upload HTTP 412 Precondition Failed for {url}"),
        );
        return Ok(json!({ "status": 412, "precondition": true }));
    }
    if !status.is_success() {
        let code = status.as_u16();
        let hint = match code {
            401 => msg(
                "认证失败，请检查用户名与密码（坚果云需使用应用密码）",
                "Authentication failed. Check your username and password (use an app password if required).",
            ),
            403 => msg("无权限写入该目录", "No permission to write to this folder"),
            409 | 404 => msg(
                "目标目录不存在，请先在网盘中创建文件夹",
                "Target folder does not exist. Please create it on your server first.",
            ),
            _ => msg("上传失败", "Upload failed"),
        };
        return Err(format!("{hint} (HTTP {code})"));
    }
    let etag = res
        .headers()
        .get("etag")
        .and_then(|v| v.to_str().ok())
        .map(|s| s.to_string());
    Ok(json!({ "status": status.as_u16(), "precondition": false, "etag": etag }))
}

#[tauri::command]
pub async fn webdav_mkcol(
    url: String,
    username: String,
    password: String,
) -> Result<Value, String> {
    let res = client()?
        .request(
            reqwest::Method::from_bytes(b"MKCOL").map_err(|e| e.to_string())?,
            &url,
        )
        .basic_auth(&username, Some(&password))
        .send()
        .await
        .map_err(|e| format!("{}: {e}", msg("创建目录失败", "Failed to create folder")))?;
    check_rate_limit(&res)?;
    Ok(json!({ "status": res.status().as_u16() }))
}

#[tauri::command]
pub async fn webdav_upload_binary(
    url: String,
    username: String,
    password: String,
    base64: String,
) -> Result<Value, String> {
    use base64::{engine::general_purpose::STANDARD, Engine as _};
    let bytes = STANDARD
        .decode(base64)
        .map_err(|e| format!("{}: {e}", msg("附件编码错误", "Attachment encoding error")))?;
    let res = client()?
        .put(&url)
        .basic_auth(&username, Some(&password))
        .header("Content-Type", "application/octet-stream")
        .body(bytes)
        .send()
        .await
        .map_err(|e| {
            logging::warn(
                None,
                "rust.sync",
                &format!("webdav_upload_binary failed for {url}: {e}"),
            );
            format!(
                "{}: {e}",
                msg("上传附件失败", "Failed to upload attachment")
            )
        })?;
    let status = res.status();
    if !status.is_success() {
        logging::warn(
            None,
            "rust.sync",
            &format!("webdav_upload_binary HTTP {} for {url}", status.as_u16()),
        );
        return Err(format!(
            "{}: HTTP {}",
            msg("上传附件失败", "Failed to upload attachment"),
            status.as_u16()
        ));
    }
    Ok(json!({ "status": status.as_u16() }))
}

#[tauri::command]
pub async fn webdav_download_binary(
    url: String,
    username: String,
    password: String,
) -> Result<Option<String>, String> {
    use base64::{engine::general_purpose::STANDARD, Engine as _};
    let res = client()?
        .get(&url)
        .basic_auth(&username, Some(&password))
        .send()
        .await
        .map_err(|e| {
            logging::warn(
                None,
                "rust.sync",
                &format!("webdav_download_binary failed for {url}: {e}"),
            );
            format!(
                "{}: {e}",
                msg("下载附件失败", "Failed to download attachment")
            )
        })?;
    if res.status().as_u16() == 404 {
        logging::warn(
            None,
            "rust.sync",
            &format!("webdav_download_binary HTTP 404 for {url}"),
        );
        return Ok(None);
    }
    if !res.status().is_success() {
        logging::warn(
            None,
            "rust.sync",
            &format!(
                "webdav_download_binary HTTP {} for {url}",
                res.status().as_u16()
            ),
        );
        return Err(format!(
            "{}: HTTP {}",
            msg("下载附件失败", "Failed to download attachment"),
            res.status().as_u16()
        ));
    }
    let bytes = res
        .bytes()
        .await
        .map_err(|e| format!("{}: {e}", msg("读取附件失败", "Failed to read attachment")))?;
    Ok(Some(STANDARD.encode(bytes)))
}
