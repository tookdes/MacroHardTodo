use super::*;
use std::fs;
use tiny_http::{Response, Server};

fn setup() -> (tempfile::TempDir, Api) {
    let dir = tempfile::tempdir().unwrap();
    let storage = Storage::new(dir.path().join("private")).unwrap();
    let api = Api::new(storage).unwrap();
    (dir, api)
}
fn config(api: &Api, url: &str) {
    api.dispatch("PUT","/sync/config",json!({"webdavUrl":url,"webdavAllowInsecure":true,"webdavUser":"me","webdavPassword":"private-password","webdavPassphrase":"private-passphrase"})).unwrap();
}
#[test]
fn edits_and_tombstones_preserve_nested_extensions() {
    let (_dir, api) = setup();
    let call = |m, p: &str, b| api.dispatch(m, p, b).unwrap();
    let g = call("POST", "/groups", json!({"name":"Work"}));
    let l = call(
        "POST",
        "/lists",
        json!({"name":"Inbox","groupId":g["id"],"theme":{"emoji":"X"}}),
    );
    let path = format!("/lists/{}", text(&l["id"]));
    let list = call("PATCH", &path, json!({"theme":{"accent":"#ffffff"}}));
    assert_eq!(list["theme"]["emoji"], "X");
    call(
        "DELETE",
        &format!("/groups/{}", text(&g["id"])),
        Value::Null,
    );
    assert!(call("GET", "/lists", Value::Null)[1]["groupId"].is_null());
    let task = call(
        "POST",
        "/tasks",
        json!({"title":"Check reports #finance !important","listId":l["id"]}),
    );
    let task_path = format!("/tasks/{}", text(&task["id"]));
    let step = call(
        "POST",
        &format!("{task_path}/steps"),
        json!({"title":"Verify"}),
    );
    let step_path = format!("{task_path}/steps/{}", text(&step["id"]));
    {
        let mut s = api.lock().unwrap();
        s.db["tasks"][0]["steps"][0]["extra"] = json!([2]);
        s.db["tasks"][0]["recurrence"] = json!({"freq":"daily","interval":1,"extension":7});
    }
    call("PATCH", &step_path, json!({"completed":true}));
    call("DELETE", &step_path, Value::Null);
    call(
        "PATCH",
        &task_path,
        json!({"dueDate":"2026-01-01","recurrence":{"interval":2},"completed":true}),
    );
    call("PATCH", &task_path, json!({"completed":false}));
    call("PATCH", &task_path, json!({"completed":true}));
    let tasks = call("GET", "/tasks?view=important&q=check+finance", Value::Null);
    assert_eq!(rows(&tasks).len(), 1);
    assert_eq!(tasks[0]["dueDate"], "2026-01-03");
    assert_eq!(tasks[0]["steps"], json!([]));
    call("DELETE", &path, Value::Null);
    let db = api.0.storage.load().unwrap();
    assert_eq!(db["tasks"][0]["listId"], DEFAULT_LIST_ID);
    assert_eq!(db["tasks"][0]["steps"][0]["extra"], json!([2]));
    assert_eq!(db["tasks"][0]["recurrence"]["extension"], 7);
    call("DELETE", &task_path, Value::Null);
    assert!(api.dispatch("GET", &task_path, Value::Null).is_err());
}
#[test]
fn alarm_projection_includes_future_events_without_completed_or_deleted_tasks() {
    let (_dir, api) = setup();
    api.lock().unwrap().db["tasks"] = json!([
        {"title":"meeting","kind":"event","startDate":"2099-01-01","notes":"private",
            "reminders":[{"kind":"offset","minutes":-10}]},
        {"title":"todo","reminderAt":123},
        {"title":"done","completed":true,"reminderAt":456},
        {"title":"gone","deletedAt":1,"reminderAt":789},
        {"title":"no alarm"}
    ]);
    let alarms = || api.dispatch("GET", "/reminders", Value::Null).unwrap();
    let result = alarms();
    assert_eq!(rows(&result).len(), 2);
    assert_eq!(result[0]["startDate"], "2099-01-01");
    assert!(result[0].get("notes").is_none());
    api.lock().unwrap().db["settings"]["eventsEnabled"] = false.into();
    assert_eq!(rows(&alarms()).len(), 1);
    assert_eq!(alarms()[0]["title"], "todo");
}

#[test]
fn reminder_edits_keep_surviving_metadata_and_clears_beat_future_dated_snapshot() {
    let (_dir, api) = setup();
    let mut snapshot = api.0.storage.load().unwrap();
    snapshot["tasks"] = json!([{"id":"t","updatedAt":4102444800000i64,"updatedBy":"z",
        "reminders":[{"kind":"offset","minutes":1,"x":"removed"},{"kind":"offset","minutes":2,"x":[null]},
        {"kind":"absolute","at":123,"future":true}],"reminderAt":123,"dueDate":"2026-01-01",
        "recurrence":{"freq":"daily","future":true}}]);
    api.lock().unwrap().db = snapshot.clone();
    let patch = |body| api.dispatch("PATCH", "/tasks/t", body).unwrap();
    let task =
        patch(json!({"reminders":[{"kind":"offset","minutes":2},{"kind":"absolute","at":123}]}));
    assert_eq!(task["reminders"][0]["x"], json!([null]));
    let task = patch(json!({"reminderAt":124}));
    assert_eq!(
        task["reminders"],
        json!([{"kind":"offset","minutes":2,"x":[null]},{"kind":"absolute","at":124,"future":true}])
    );
    patch(json!({"reminderAt":null,"recurrence":null,"dueDate":null}));
    let merged = merge_db(&api.0.storage.load().unwrap(), &snapshot, 1);
    assert_eq!(merged["tasks"][0]["updatedAt"], 4102444800003i64);
    for field in ["reminders", "reminderAt", "recurrence", "dueDate"] {
        assert!(merged["tasks"][0].get(field).is_none());
    }
}

#[test]
fn credentials_are_write_only_and_private_files_are_not_importable() {
    let (dir, api) = setup();
    config(&api, "https://example.org/dav/");
    assert!(api
        .dispatch("PATCH", "/settings", json!({"webdavPassword":"x"}))
        .is_err());
    for input in [
        json!({"webdavUrl":"https://me:secret@example.org/"}),
        json!({"webdavUrl":"https://example.org/?token=abc"}),
        json!({"webdavPassword":[]}),
    ] {
        assert!(api.dispatch("PUT", "/sync/config", input).is_err());
    }
    for route in ["/state", "/sync/config", "/settings"] {
        assert!(!api
            .dispatch("GET", route, Value::Null)
            .unwrap()
            .to_string()
            .contains("private-"));
    }
    assert!(!api
        .0
        .storage
        .load()
        .unwrap()
        .to_string()
        .contains("private-"));
    let task = api
        .dispatch("POST", "/tasks", json!({"title":"doc"}))
        .unwrap();
    let path = format!("/tasks/{}/attachments", text(&task["id"]));
    assert!(api
        .dispatch(
            "POST",
            &path,
            json!({"path":api.0.storage.root().join("secrets.json")})
        )
        .is_err());
    let descriptor = dir.path().join("custom-descriptor");
    fs::write(
        &descriptor,
        br#"{"baseUrl":"http://127.0.0.1:5555","token":"private-token"}"#,
    )
    .unwrap();
    assert!(api
        .dispatch("POST", &path, json!({"path":descriptor}))
        .is_err());
    let file = dir.path().join("doc file.txt");
    fs::write(&file, b"test").unwrap();
    let a = api
        .dispatch(
            "POST",
            &path,
            json!({"path":Url::from_file_path(&file).unwrap().as_str()}),
        )
        .unwrap();
    let opened = api
        .dispatch(
            "POST",
            &format!("{path}/{}/open", text(&a["id"])),
            Value::Null,
        )
        .unwrap();
    assert!(text(&opened["url"]).starts_with("file:"));
    api.dispatch("PUT", "/sync/config", json!({"webdavUser":"another"}))
        .unwrap();
    assert!(!api
        .0
        .storage
        .load_secrets()
        .unwrap()
        .to_string()
        .contains("private-"));
}
#[test]
fn debounced_sync_and_lazy_avatar_refresh() {
    let (_dir, api) = setup();
    let mock = crate::mock_webdav::MockWebDav::start().unwrap();
    config(&api, &mock.url);
    api.dispatch(
        "PUT",
        "/sync/config",
        json!({"webdavAutoSyncOnChange":true}),
    )
    .unwrap();
    let mut remote = model::new_db();
    remote["shared"]["profile"] =
        json!({"value":{"avatar":{"relPath":"attachments/avatar.png"}},"updatedAt":1});
    mock.seed(
        "/dav/MacroHardTodo/data.json",
        remote.to_string().into_bytes(),
    );
    mock.seed(
        "/dav/MacroHardTodo/attachments/avatar.png",
        b"image".to_vec(),
    );
    for title in ["One", "Two"] {
        api.dispatch("POST", "/tasks", json!({"title":title}))
            .unwrap();
    }
    let start = Instant::now();
    let state = || api.dispatch("GET", "/state", Value::Null).unwrap();
    let seq = loop {
        let s = state();
        if s["sync"]["message"] == "SYNCED" {
            break s["seq"].as_u64().unwrap();
        }
        assert!(start.elapsed() < Duration::from_secs(8), "{:?}", s["sync"]);
        thread::sleep(Duration::from_millis(20));
    };
    loop {
        let s = state();
        if s["seq"].as_u64().unwrap() > seq && s["profile"]["avatarUrl"].is_string() {
            break;
        }
        assert!(start.elapsed() < Duration::from_secs(8));
        thread::sleep(Duration::from_millis(20));
    }
    assert_eq!(mock.requests().iter().filter(|r| r.0 == "PUT").count(), 1);
    let wire = String::from_utf8(mock.body("/dav/MacroHardTodo/data.json")).unwrap();
    assert!(wire.contains("One") && wire.contains("Two") && !wire.contains("private-"));
}
#[test]
fn starring_moves_task_to_top_unless_disabled() {
    let (_dir, api) = setup();
    let call = |m, p: &str, b| api.dispatch(m, p, b).unwrap();
    let ids: Vec<String> = ["a", "b", "c"]
        .iter()
        .map(|t| text(&call("POST", "/tasks", json!({ "title": t }))["id"]).to_owned())
        .collect();
    let first = || text(&call("GET", "/tasks?list=list_default", Value::Null)[0]["id"]).to_owned();
    assert_eq!(first(), ids[2]);
    let starred = call(
        "PATCH",
        &format!("/tasks/{}", ids[0]),
        json!({"importance":"high"}),
    );
    assert_eq!(starred["order"], -3);
    assert_eq!(first(), ids[0]);
    // Re-starring or unstarring keeps the manual position.
    call(
        "PATCH",
        &format!("/tasks/{}", ids[0]),
        json!({"importance":"high"}),
    );
    call(
        "PATCH",
        &format!("/tasks/{}", ids[0]),
        json!({"importance":"normal"}),
    );
    assert_eq!(first(), ids[0]);
    call("PATCH", "/settings", json!({"moveStarredToTop":false}));
    let kept = call(
        "PATCH",
        &format!("/tasks/{}", ids[1]),
        json!({"importance":"high"}),
    );
    assert_eq!(kept["order"], -1);
}
#[test]
fn include_completed_and_collapsed_sections_settings() {
    let (_dir, api) = setup();
    let call = |m, p: &str, b| api.dispatch(m, p, b).unwrap();
    let list = call("POST", "/lists", json!({"name":"Shopping"}));
    let list_id = text(&list["id"]).to_owned();
    let active = call("POST", "/tasks", json!({"title":"Milk","listId":list_id}));
    let done = call("POST", "/tasks", json!({"title":"Bread","listId":list_id}));
    call(
        "PATCH",
        &format!("/tasks/{}", text(&done["id"])),
        json!({"completed":true}),
    );
    let base_path = format!("/tasks?list={list_id}");
    let only_active = call("GET", &base_path, Value::Null);
    assert_eq!(rows(&only_active).len(), 1);
    assert_eq!(only_active[0]["id"], active["id"]);
    let with_done = call(
        "GET",
        &format!("{base_path}&includeCompleted=1"),
        Value::Null,
    );
    assert_eq!(rows(&with_done).len(), 2);
    assert_eq!(with_done[0]["id"], active["id"]);
    assert_eq!(with_done[1]["id"], done["id"]);
    assert_eq!(with_done[1]["completed"], true);
    let completed_view = call(
        "GET",
        "/tasks?view=completed&includeCompleted=1",
        Value::Null,
    );
    assert_eq!(rows(&completed_view).len(), 1);
    let key = format!("list:{list_id}");
    let settings = call(
        "PATCH",
        "/settings",
        json!({"collapsedSections":{key.clone():[]}}),
    );
    assert_eq!(settings["collapsedSections"][&key], json!([]));
    call(
        "PATCH",
        "/settings",
        json!({"collapsedSections":{"smart:planned":["overdue"]}}),
    );
    let state = call("GET", "/state", Value::Null);
    assert_eq!(state["settings"]["collapsedSections"][&key], json!([]));
    assert_eq!(
        state["settings"]["collapsedSections"]["smart:planned"],
        json!(["overdue"])
    );
    for bad in [
        json!({"collapsedSections":{"bad":[]}}),
        json!({"collapsedSections":{"list:x":[1]}}),
        json!({"collapsedSections":[]}),
    ] {
        assert!(api.dispatch("PATCH", "/settings", bad).is_err());
    }
}
#[test]
fn rollover_prompt_and_auto_are_persisted() {
    for mode in ["prompt", "auto"] {
        let (_dir, api) = setup();
        let task = api
            .dispatch("POST", "/tasks", json!({"title":"Carry"}))
            .unwrap();
        let path = format!("/tasks/{}", text(&task["id"]));
        api.dispatch("PATCH", &path, json!({"myDay":"2000-01-01"}))
            .unwrap();
        api.dispatch("PATCH", "/settings", json!({"myDayRollover":mode}))
            .unwrap();
        let state = api.dispatch("GET", "/state", Value::Null).unwrap();
        if mode == "prompt" {
            assert_eq!(state["pendingRolloverCount"], 1);
            api.dispatch("POST", "/myday/rollover", json!({"accept":true}))
                .unwrap();
        }
        assert_eq!(api.0.storage.load().unwrap()["tasks"][0]["myDay"], today());
    }
}
#[test]
fn sync_never_resurrects_purged_rows_or_discards_nested_extensions() {
    let (_dir, api) = setup();
    let mock = crate::mock_webdav::MockWebDav::start().unwrap();
    config(&api, &mock.url);
    let path = "/dav/MacroHardTodo/data.json";
    let mut peer: Value = serde_json::from_str(include_str!(
        "../../../../tests/fixtures/legacy-native-roundtrip.json"
    ))
    .unwrap();
    peer["futureRoot"] = json!({"sub":{"cached":1,"changed":1,"cleared":{"x":1}}});
    mock.seed(path, peer.to_string().into_bytes());
    let sync = || api.dispatch("POST", "/sync/run", Value::Null).unwrap();
    sync();
    peer["tasks"][1]["updatedAt"] = json!(100);
    peer["tasks"][1]["deletedAt"] = json!(1);
    peer["futureRoot"] = json!({"sub":{"peer":2,"changed":2,"cleared":null}});
    peer["settings"]["token"] = json!({"label":"design-only"});
    mock.seed(path, peer.to_string().into_bytes());
    for _ in 0..2 {
        sync();
        let wire: Value = serde_json::from_slice(&mock.body(path)).unwrap();
        for db in [api.0.storage.load().unwrap(), wire.clone()] {
            assert!(!rows(&db["tasks"]).iter().any(|t| t["id"] == "event-1"));
            assert_eq!(
                db["futureRoot"]["sub"],
                json!({"cached":1,"peer":2,"changed":2,"cleared":null})
            );
        }
        assert_eq!(wire["settings"], peer["settings"]);
    }
}

#[test]
fn unconfirmed_put_does_not_advance_sync_state_or_cache() {
    for status in [202, 207] {
        let (_dir, api) = setup();
        let mock = crate::mock_webdav::MockWebDav::start().unwrap();
        config(&api, &mock.url);
        let sync = || api.dispatch("POST", "/sync/run", Value::Null);
        sync().unwrap();
        api.dispatch("POST", "/tasks", json!({"title":"pending"}))
            .unwrap();
        let db = api.0.storage.load().unwrap();
        let cache = api.0.storage.load_secrets().unwrap();
        mock.force("PUT", status, None);
        assert_eq!(sync().unwrap_err(), format!("WebDAV HTTP {status}"));
        assert_eq!(api.0.storage.load().unwrap(), db);
        assert_eq!(api.0.storage.load_secrets().unwrap(), cache);
        assert_ne!(
            api.dispatch("GET", "/state", Value::Null).unwrap()["sync"]["message"],
            "SYNCED"
        );
        sync().unwrap();
        assert_eq!(mock.requests().last().unwrap().0, "PUT");
    }
}

#[test]
fn task_scoped_children_and_read_only_event_schedule() {
    let (_dir, api) = setup();
    api.lock().unwrap().db["tasks"] = json!([
        {"id":"prev","attachments":[{"id":"a","relPath":"attachments/prev.txt"}],"steps":[{"id":"s"}]},
        {"id":"next","attachments":[{"id":"a","relPath":"attachments/next.txt"}],"steps":[{"id":"s"}]},
        {"id":"event","kind":"event","startDate":"2027-02-08","dueDate":"2027-02-08"},
        {"id":"span","kind":"todo","startDate":"2027-02-08","dueDate":"2027-02-09"}
    ]);
    api.0
        .storage
        .write_attachment("attachments/next.txt", b"ok")
        .unwrap();
    for (method, path) in [
        ("DELETE", "/attachments/a"),
        ("POST", "/attachments/a/open"),
        ("DELETE", "/steps/s"),
    ] {
        assert!(api.dispatch(method, path, Value::Null).is_err());
    }
    let call = |m, p: &str, b| api.dispatch(m, p, b).unwrap();
    let file = call("POST", "/tasks/next/attachments/a/open", Value::Null);
    assert!(text(&file["url"]).ends_with("/next.txt"));
    call("DELETE", "/tasks/next/attachments/a", Value::Null);
    call("PATCH", "/tasks/next/steps/s", json!({"completed":true}));
    let prev = call("GET", "/tasks/prev", Value::Null);
    let next = call("GET", "/tasks/next", Value::Null);
    assert_eq!(prev["attachments"][0]["id"], "a");
    assert!(prev["steps"][0].get("completed").is_none());
    assert_eq!(next["attachments"], json!([]));
    assert_eq!(next["steps"][0]["completed"], true);
    for path in ["/tasks/event", "/tasks/span"] {
        for patch in [json!({"dueDate":"2027-02-07"}), json!({"dueTime":null})] {
            assert!(api.dispatch("PATCH", path, patch).is_err());
        }
    }
    assert!(api
        .dispatch("PATCH", "/tasks/event", json!({"completed":true}))
        .is_err());
    call("PATCH", "/tasks/span", json!({"completed":true}));
}

#[test]
fn concurrent_edit_keeps_the_peer_deletion_even_after_wire_purge() {
    let (_dir, api) = setup();
    let dav = Server::http("127.0.0.1:0").unwrap();
    config(&api, &format!("http://{}/", dav.server_addr()));
    api.lock().unwrap().db["tasks"] = json!([{"id":"expired","updatedAt":1}]);
    let mut peer = model::new_db();
    peer["tasks"] = json!([{"id":"expired","updatedAt":2,"deletedAt":1}]);
    let worker = api.clone();
    let job = thread::spawn(move || worker.dispatch("POST", "/sync/run", Value::Null));
    let receive = || dav.recv_timeout(Duration::from_secs(5)).unwrap().unwrap();
    let get = receive();
    api.dispatch("POST", "/tasks", json!({"title":"during GET"}))
        .unwrap();
    get.respond(Response::from_string(peer.to_string()))
        .unwrap();
    let mut put = receive();
    let wire: Value = serde_json::from_reader(put.as_reader()).unwrap();
    assert_eq!(wire["tasks"], json!([]));
    put.respond(Response::empty(204)).unwrap();
    job.join().unwrap().unwrap();
    let db = api.0.storage.load().unwrap();
    assert_eq!(rows(&db["tasks"]).len(), 1);
    assert_eq!(db["tasks"][0]["title"], "during GET");
}

#[test]
fn concurrent_edit_survives_and_previous_account_response_is_discarded() {
    for switch in [false, true] {
        let (_dir, api) = setup();
        let dav = Server::http("127.0.0.1:0").unwrap();
        config(&api, &format!("http://{}/", dav.server_addr()));
        let mut remote = api.0.storage.load().unwrap();
        remote["tasks"] = json!([{"id":"remote","title":"Remote","updatedAt":1}]);
        let worker = api.clone();
        let job = thread::spawn(move || worker.dispatch("POST", "/sync/run", Value::Null));
        let request = dav.recv_timeout(Duration::from_secs(5)).unwrap().unwrap();
        api.dispatch("POST", "/tasks", json!({"title":"Local"}))
            .unwrap();
        if switch {
            api.dispatch(
                "PUT",
                "/sync/config",
                json!({"webdavUser":"another","webdavAllowInsecure":true}),
            )
            .unwrap();
        }
        request
            .respond(Response::from_string(remote.to_string()))
            .unwrap();
        let result = job.join().unwrap();
        let db = api.0.storage.load().unwrap();
        assert!(active(&db["tasks"]).any(|t| t["title"] == "Local"));
        if switch {
            assert_eq!(result.unwrap_err(), "CONFIG_CHANGED");
            assert_eq!(rows(&db["tasks"]).len(), 1);
            assert!(!api
                .0
                .storage
                .load_secrets()
                .unwrap()
                .to_string()
                .contains("private-"));
        } else {
            result.unwrap();
            assert_eq!(rows(&db["tasks"]).len(), 2);
        }
    }
}
