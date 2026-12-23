use macrohard_todo_ut::api::Api;
use serde_json::{json, Value};
use std::{io::Read, sync::Arc, thread};
use tiny_http::{Header, Request, Response, Server};

const MAX_BODY: usize = 1024 * 1024;

pub fn start(api: Api, token: &str, smoke: bool) -> Result<String, String> {
    let server = Arc::new(Server::http("127.0.0.1:0").map_err(|_| "BRIDGE_BIND")?);
    let base = format!("http://{}", server.server_addr());
    // A synchronous WebDAV request must not block local edits or state polling.
    for _ in 0..4 {
        let server = server.clone();
        let api = api.clone();
        let auth = format!("Bearer {token}");
        thread::Builder::new()
            .name("bridge".into())
            .spawn(move || {
                while let Ok(mut req) = server.recv() {
                    let (status, body) = match dispatch(&mut req, &api, &auth, smoke) {
                        Ok(value) => (200, value),
                        Err((status, error)) => (status, json!({"error":error})),
                    };
                    let response = Response::from_string(body.to_string())
                        .with_status_code(status)
                        .with_header(
                            Header::from_bytes("Content-Type", "application/json; charset=utf-8")
                                .unwrap(),
                        )
                        .with_header(Header::from_bytes("Cache-Control", "no-store").unwrap());
                    let _ = req.respond(response);
                }
            })
            .map_err(|_| "BRIDGE_WORKER")?;
    }
    Ok(base)
}

fn dispatch(req: &mut Request, api: &Api, auth: &str, smoke: bool) -> Result<Value, (u16, String)> {
    let mut headers = req
        .headers()
        .iter()
        .filter(|h| h.field.equiv("Authorization"));
    if headers.next().map(|h| h.value.as_str()) != Some(auth) || headers.next().is_some() {
        return Err((401, "UNAUTHORIZED".into()));
    }
    if req.body_length().is_some_and(|len| len > MAX_BODY) {
        return Err((413, "BODY_TOO_LARGE".into()));
    }
    let mut bytes = Vec::new();
    req.as_reader()
        .take((MAX_BODY + 1) as u64)
        .read_to_end(&mut bytes)
        .map_err(|_| (400, "INVALID_BODY".into()))?;
    if bytes.len() > MAX_BODY {
        return Err((413, "BODY_TOO_LARGE".into()));
    }
    let body = if bytes.is_empty() {
        json!({})
    } else {
        serde_json::from_slice(&bytes).map_err(|_| (400, "INVALID_JSON".into()))?
    };
    // Qt 5.6 XMLHttpRequest cannot issue PATCH. Never tunnel other verbs.
    let mut overrides = req
        .headers()
        .iter()
        .filter(|h| h.field.equiv("X-HTTP-Method-Override"));
    let method = match (
        req.method().as_str(),
        overrides.next().map(|h| h.value.as_str()),
    ) {
        (method, None) => method,
        ("POST", Some("PATCH")) if overrides.next().is_none() => "PATCH",
        _ => return Err((400, "INVALID_METHOD_OVERRIDE".into())),
    };
    let target = req.url();
    if target == "/debug/ui-tree" {
        if !smoke || method != "POST" {
            return Err((404, "NOT_FOUND".into()));
        }
        // Never print free text, task data, configuration or arbitrary JSON keys.
        let mut tree = json!({});
        for key in [
            "width", "height", "lists", "groups", "tasks", "count", "seq", "ok", "synced",
            "columns",
        ] {
            if body[key].is_boolean() || body[key].is_u64() {
                tree[key] = body[key].clone();
            }
        }
        println!("[ui-tree] {tree}");
        return Ok(json!({"ok":true}));
    }
    api.dispatch(method, target, body).map_err(|error| {
        // Expose machine-readable API codes only, not filesystem or network errors.
        let status = match error.as_str() {
            "NOT_FOUND" => 404,
            "SYNC_BUSY" => 409,
            _ => 400,
        };
        if !error.is_empty()
            && error.len() <= 80
            && error
                .bytes()
                .all(|c| c.is_ascii_uppercase() || c.is_ascii_digit() || c == b'_')
        {
            (status, error)
        } else {
            (500, "REQUEST_FAILED".into())
        }
    })
}
