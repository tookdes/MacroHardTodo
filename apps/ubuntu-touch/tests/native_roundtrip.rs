//! Exercise the same desktop-shaped document as the Foundation host suite.
use macrohard_todo_ut::{api::Api, crypto, mock_webdav::MockWebDav, storage::Storage};
use serde_json::{json, Value};
use std::fs;

const FIXTURE: &str = include_str!("../../../tests/fixtures/legacy-native-roundtrip.json");

#[test]
fn download_edit_restart_and_upload_preserves_extensions_across_wire_formats() {
    for encrypted in [false, true] {
        let root = tempfile::tempdir().unwrap();
        let dav = MockWebDav::start().unwrap();
        let url = format!("{}MacroHardTodo/data.json", dav.url);
        let pass = "test-only encryption phrase";
        let password = "test-only DAV credential";
        let seed = if encrypted {
            crypto::encrypt(pass, FIXTURE.as_bytes()).unwrap()
        } else {
            FIXTURE.to_owned()
        };
        ureq::put(&url).send_string(&seed).unwrap();
        let store = Storage::new(root.path().to_owned()).unwrap();
        let api = Api::new(store.clone()).unwrap();
        api.dispatch(
            "PUT",
            "/sync/config",
            json!({
                "webdavUrl":dav.url, "webdavUser":"fixture", "webdavPassword":password,
                "webdavAllowInsecure":true, "webdavEncrypt":encrypted, "webdavPassphrase":pass,
                "webdavAutoSyncOnChange":false
            }),
        )
        .unwrap();
        api.dispatch("POST", "/sync/run", json!({})).unwrap();
        api.dispatch("PATCH", "/tasks/edit-me", json!({"title":"After"}))
            .unwrap();
        drop(api);
        // A desktop version can update opaque root data between GETs, without
        // touching the entity clocks or the phone's cached document.
        let mut expected: Value = serde_json::from_str(FIXTURE).unwrap();
        expected["futureRoot"] = json!({"opaque":[null,[{"changed":true}]],"removed":null});
        expected["settings"]["token"] = json!({"label":"design-only"});
        expected["tasks"][1]["notes"] = json!("See https://example.invalid/docs?token=placeholder");
        expected["tasks"][1]["updatedAt"] = json!(30);
        expected["tasks"][0]["futureOnEdited"]["secret"] = json!("game mechanic");
        let refreshed = expected.to_string();
        let refreshed = if encrypted {
            crypto::encrypt(pass, refreshed.as_bytes()).unwrap()
        } else {
            refreshed
        };
        ureq::put(&url).send_string(&refreshed).unwrap();
        let api = Api::new(store.clone()).unwrap();
        api.dispatch("POST", "/sync/run", json!({})).unwrap();
        let payload = ureq::get(&url).call().unwrap().into_string().unwrap();
        let bytes = if encrypted {
            crypto::decrypt(pass, &payload).unwrap()
        } else {
            payload.into_bytes()
        };
        let actual: Value = serde_json::from_slice(&bytes).unwrap();
        let local = store.load().unwrap();
        assert_eq!(local["futureRoot"], expected["futureRoot"]);
        assert_ne!(local["deviceId"], expected["deviceId"]);
        assert_eq!(local["settings"]["webdavUser"], "fixture");
        assert!(local["settings"].get("desktopWidgets").is_none());
        expected["deviceId"] = local["deviceId"].clone();
        expected["tasks"][0]["title"] = json!("After");
        expected["tasks"][0]["updatedBy"] = local["deviceId"].clone();
        assert!(actual["tasks"][0]["updatedAt"].as_i64().unwrap() > 20);
        expected["tasks"][0]["updatedAt"] = actual["tasks"][0]["updatedAt"].clone();
        assert_eq!(actual, expected);
        for path in ["todo-data.json", "logs/app.log", "logs/app.log.1"] {
            let path = root.path().join(path);
            if path.exists() {
                let data = fs::read_to_string(path).unwrap();
                assert!(!data.contains(password) && !data.contains(pass));
            }
        }
    }
}
