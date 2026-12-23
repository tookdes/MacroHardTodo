use serde_json::{json, Value};
use std::{
    fs,
    path::{Path, PathBuf},
    process::{Child, Command, Stdio},
    thread,
    time::{Duration, Instant},
};

const BIN: &str = env!("CARGO_BIN_EXE_macrohard-todo-ut");

struct Daemon {
    child: Child,
    file: PathBuf,
    base: String,
    token: String,
}

impl Drop for Daemon {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

impl Daemon {
    fn start(dir: &Path, flags: &[&str]) -> Self {
        Self::start_with_dump(dir, flags, false)
    }

    fn start_with_dump(dir: &Path, flags: &[&str], dump: bool) -> Self {
        let file = dir.join("bridge file.json");
        let child = Command::new(BIN)
            .env("MHT_DUMP_TREE", if dump { "1" } else { "0" })
            .arg("--no-ui")
            .arg("--data-dir")
            .arg(dir)
            .arg("--bridge-file")
            .arg(&file)
            .args(flags)
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .unwrap();
        let mut daemon = Self {
            child,
            file,
            base: String::new(),
            token: String::new(),
        };
        let deadline = Instant::now() + Duration::from_secs(10);
        loop {
            if let Some(v) = fs::read(&daemon.file)
                .ok()
                .and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok())
            {
                daemon.base = v["baseUrl"].as_str().unwrap().to_owned();
                daemon.token = v["token"].as_str().unwrap().to_owned();
                assert_eq!(v.as_object().unwrap().len(), 2);
                assert!(
                    daemon.base.starts_with("http://127.0.0.1:") && !daemon.base.ends_with('/')
                );
                assert!(daemon.token.len() >= 32);
                #[cfg(unix)]
                {
                    use std::os::unix::fs::PermissionsExt;
                    assert_eq!(
                        fs::metadata(&daemon.file).unwrap().permissions().mode() & 0o777,
                        0o600
                    );
                }
                return daemon;
            }
            assert!(
                daemon.child.try_wait().unwrap().is_none(),
                "launcher failed"
            );
            assert!(Instant::now() < deadline, "bridge startup timeout");
            thread::sleep(Duration::from_millis(25));
        }
    }

    fn call(&self, method: &str, target: &str, body: Option<Value>) -> Value {
        let req = self
            .request(method, target)
            .set("Authorization", &format!("Bearer {}", self.token));
        let response = match body {
            Some(body) => req
                .set("Content-Type", "application/json")
                .send_string(&body.to_string()),
            None => req.call(),
        }
        .unwrap();
        assert_eq!(response.status(), 200);
        assert_eq!(response.header("Cache-Control"), Some("no-store"));
        assert_eq!(
            response.header("Content-Type"),
            Some("application/json; charset=utf-8")
        );
        serde_json::from_reader(response.into_reader()).unwrap()
    }

    fn request(&self, method: &str, target: &str) -> ureq::Request {
        ureq::request(method, &format!("{}{target}", self.base)).timeout(Duration::from_secs(10))
    }

    fn stop(mut self) -> String {
        use std::io::Read;
        fs::remove_file(&self.file).unwrap();
        let deadline = Instant::now() + Duration::from_secs(5);
        while self.child.try_wait().unwrap().is_none() {
            assert!(Instant::now() < deadline, "shutdown timeout");
            thread::sleep(Duration::from_millis(25));
        }
        assert!(self.child.wait().unwrap().success());
        let mut output = String::new();
        self.child
            .stdout
            .take()
            .unwrap()
            .read_to_string(&mut output)
            .unwrap();
        self.child
            .stderr
            .take()
            .unwrap()
            .read_to_string(&mut output)
            .unwrap();
        assert!(!output.contains(&self.token));
        output
    }
}

fn error(result: Result<ureq::Response, ureq::Error>, status: u16) -> Value {
    let response = result.unwrap_err().into_response().unwrap();
    assert_eq!(response.status(), status);
    let v: Value = serde_json::from_reader(response.into_reader()).unwrap();
    assert!(v["error"].is_string());
    v
}

#[test]
fn authenticated_crud_query_and_restart() {
    let dir = tempfile::tempdir().unwrap();
    let daemon = Daemon::start(dir.path(), &[]);
    error(daemon.request("GET", "/state").call(), 401);
    error(
        daemon
            .request("POST", "/tasks")
            .set("Authorization", "Bearer wrong")
            .send_string(r#"{"title":"intruder"}"#),
        401,
    );
    let auth = format!("Bearer {}", daemon.token);
    error(
        daemon
            .request("POST", "/tasks")
            .set("Authorization", &auth)
            .send_string("{"),
        400,
    );
    error(
        daemon
            .request("POST", "/debug/ui-tree")
            .set("Authorization", &auth)
            .call(),
        404,
    );
    assert_eq!(daemon.call("GET", "/tasks", None), json!([]));
    let state = daemon.call("GET", "/state", None);
    assert_eq!(state["lists"][0]["id"], "list_default");
    let task = daemon.call("POST", "/tasks", Some(json!({"title":"bridge sample"})));
    let path = format!("/tasks/{}", task["id"].as_str().unwrap());
    daemon.call("PATCH", &path, Some(json!({"notes":"saved"})));
    assert_eq!(
        daemon.call("GET", "/tasks?view=all&q=bridge%20sample", None)[0]["id"],
        task["id"]
    );
    assert_eq!(daemon.call("GET", "/tasks?q=other", None), json!([]));
    assert!(!daemon.stop().contains("[ui-tree]"));
    let daemon = Daemon::start(dir.path(), &[]);
    error(
        daemon
            .request("GET", "/state")
            .set("Authorization", &auth)
            .call(),
        401,
    );
    assert_eq!(daemon.call("GET", &path, None)["notes"], "saved");
    daemon.call("DELETE", &path, None);
    assert_eq!(daemon.call("GET", "/tasks", None), json!([]));
    daemon.stop();
}

#[test]
fn qt_override_only_accepts_authenticated_post_to_patch() {
    let dir = tempfile::tempdir().unwrap();
    let daemon = Daemon::start(dir.path(), &[]);
    let auth = format!("Bearer {}", daemon.token);
    let task = daemon.call("POST", "/tasks", Some(json!({"title":"original"})));
    let path = format!("/tasks/{}", task["id"].as_str().unwrap());
    let override_req = |method: &str, verb: &str| {
        daemon
            .request(method, &path)
            .set("X-HTTP-Method-Override", verb)
    };
    error(override_req("POST", "PATCH").call(), 401);
    for (method, verb) in [("POST", "DELETE"), ("GET", "PATCH"), ("PATCH", "PATCH")] {
        error(
            override_req(method, verb)
                .set("Authorization", &auth)
                .call(),
            400,
        );
    }
    assert_eq!(
        override_req("POST", "PATCH")
            .set("Authorization", &auth)
            .set("Content-Type", "application/json")
            .send_string(r#"{"title":"updated"}"#)
            .unwrap()
            .status(),
        200
    );
    assert_eq!(daemon.call("GET", &path, None)["title"], "updated");
    daemon.stop();
}

#[test]
fn isolated_mock_sync_and_safe_smoke_output() {
    let dir = tempfile::tempdir().unwrap();
    let secrets = dir.path().join("secrets.json");
    fs::write(&secrets, br#"{"webdavPassword":"keep-private"}"#).unwrap();
    let daemon = Daemon::start(
        dir.path(),
        &["--mock-webdav", "--seed-demo", "--smoke-test"],
    );
    let config = daemon.call("GET", "/sync/config", None);
    assert!(config["webdavUrl"]
        .as_str()
        .unwrap()
        .starts_with("http://127.0.0.1:"));
    assert!(config.get("webdavPassword").is_none());
    assert!(!daemon
        .call("GET", "/tasks", None)
        .as_array()
        .unwrap()
        .is_empty());
    daemon.call("POST", "/sync/test", None);
    daemon.call("POST", "/sync/run", None);
    let tree = json!({
        "tasks": 3,
        "webdavPassword": "keep-private",
        "lists": "keep-private",
        "token": daemon.token
    });
    daemon.call("POST", "/debug/ui-tree", Some(tree));
    let output = daemon.stop();
    assert!(output.contains("[ui-tree]") && output.contains("\"tasks\":3"));
    assert!(!output.contains("keep-private"));
    assert_eq!(
        fs::read_to_string(secrets).unwrap(),
        r#"{"webdavPassword":"keep-private"}"#
    );
    assert!(!dir.path().join("todo-data.json").exists());
}

#[test]
fn dump_tree_without_smoke_is_opt_in_and_filtered() {
    let dir = tempfile::tempdir().unwrap();
    let daemon = Daemon::start_with_dump(dir.path(), &[], true);
    daemon.call(
        "POST",
        "/debug/ui-tree",
        Some(json!({"seq":42,"title":"private"})),
    );
    let output = daemon.stop();
    assert!(output.contains("[ui-tree] {\"seq\":42}"));
    assert!(!output.contains("private"));
}

#[cfg(target_os = "linux")]
#[test]
fn mir_launch_pid_survives_exec_and_daemon_exits_with_ui() {
    use std::os::unix::fs::PermissionsExt;
    let dir = tempfile::tempdir().unwrap();
    let qml = dir.path().join("qmlscene");
    let file = dir.path().join("bridge file.json");
    fs::write(
        &qml,
        r#"#!/bin/sh
set -eu
test -s "$EXPECTED_FILE"
test "$2" = "--bridge=$EXPECTED_URL"
test "$3" = --dump-tree
echo $$ > "$PID_FILE"
exit 17
"#,
    )
    .unwrap();
    fs::set_permissions(&qml, fs::Permissions::from_mode(0o700)).unwrap();
    let pid = dir.path().join("pid");
    let mut child = Command::new(BIN)
        .env("PATH", dir.path())
        .env("MHT_DUMP_TREE", "1")
        .env("EXPECTED_FILE", &file)
        .env(
            "EXPECTED_URL",
            url::Url::from_file_path(&file).unwrap().as_str(),
        )
        .env("PID_FILE", &pid)
        .arg("--data-dir")
        .arg(dir.path())
        .arg("--bridge-file")
        .arg(&file)
        .spawn()
        .unwrap();
    assert_eq!(child.wait().unwrap().code(), Some(17));
    assert_eq!(
        fs::read_to_string(pid).unwrap().trim(),
        child.id().to_string()
    );
    let deadline = Instant::now() + Duration::from_secs(5);
    while file.exists() {
        assert!(Instant::now() < deadline, "orphaned daemon");
        thread::sleep(Duration::from_millis(25));
    }
}

#[test]
fn ui_launch_failure_removes_private_descriptor() {
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("bridge.json");
    let output = Command::new(BIN)
        .env("PATH", dir.path())
        .arg("--data-dir")
        .arg(dir.path())
        .arg("--bridge-file")
        .arg(&file)
        .output()
        .unwrap();
    assert!(!output.status.success());
    assert_eq!(
        String::from_utf8(output.stderr).unwrap().trim(),
        "QML_LAUNCH"
    );
    assert!(!file.exists());
}

#[test]
fn descriptor_never_overwrites_existing_files() {
    let dir = tempfile::tempdir().unwrap();
    let file = dir.path().join("existing");
    fs::write(&file, b"untouched").unwrap();
    let output = Command::new(BIN)
        .arg("--data-dir")
        .arg(dir.path())
        .arg("--bridge-file")
        .arg(&file)
        .output()
        .unwrap();
    assert!(!output.status.success());
    assert_eq!(fs::read(file).unwrap(), b"untouched");
}
