//! Wire models. Absent, explicit null and populated optional fields are distinct.
use serde::{Deserialize, Deserializer, Serialize};
use serde_json::{json, Map, Number, Value};
use std::collections::{BTreeMap, HashSet};
use uuid::Uuid;

pub const DEFAULT_LIST_ID: &str = "list_default";
const TASKS_ZH: &str = "\u{4efb}\u{52a1}";

fn present<'de, D: Deserializer<'de>, T: Deserialize<'de>>(
    d: D,
) -> Result<Option<Option<T>>, D::Error> {
    Option::<T>::deserialize(d).map(Some)
}

// Keep the wire keys used by merge together with their types. A missing known
// key on the winning entity is a removal, not a forward-compatible extension.
macro_rules! model {
    ($name:ident { $($required:ident: $ty:ty),* } { $($field:ident: $optional:ty => $key:literal),* $(,)? }) => {
        #[derive(Serialize, Deserialize)]
        pub struct $name {
            $(pub $required: $ty,)*
            $(#[serde(rename = $key, default, deserialize_with = "present", skip_serializing_if = "Option::is_none")]
            pub $field: Option<Option<$optional>>,)*
            #[serde(flatten)]
            pub extra: Map<String, Value>,
        }
        impl $name {
            pub const KEYS: &'static [&'static str] = &[$(stringify!($required),)* $($key,)*];
        }
    };
}

model!(DB { lists: Vec<TaskList>, tasks: Vec<Task> } {
    schema_version: u32 => "schemaVersion", device_id: String => "deviceId",
    groups: Vec<TaskGroup> => "groups", shared: BTreeMap<String, SharedValue> => "shared",
    settings: Settings => "settings",
});
model!(Settings {} {
    language: String => "language", theme: String => "theme",
    webdav_url: String => "webdavUrl", webdav_user: String => "webdavUser",
    webdav_encrypt: bool => "webdavEncrypt", last_sync_at: Number => "lastSyncAt",
    collapsed_groups: Vec<String> => "collapsedGroups", my_day_rollover: String => "myDayRollover",
    play_completion_sound: bool => "playCompletionSound", confirm_before_delete: bool => "confirmBeforeDelete",
});
model!(Task { id: String } {
    updated_at: Number => "updatedAt", updated_by: String => "updatedBy", deleted_at: Number => "deletedAt",
    created_at: Number => "createdAt", order: Number => "order", list_id: String => "listId",
    title: String => "title", notes: String => "notes", completed: bool => "completed",
    completed_at: Number => "completedAt", importance: String => "importance", my_day: String => "myDay",
    steps: Vec<Step> => "steps", attachments: Vec<Attachment> => "attachments", tags: Vec<String> => "tags",
    kind: String => "kind", start_date: String => "startDate", start_time: String => "startTime",
    due_date: String => "dueDate", due_time: String => "dueTime", is_all_day: bool => "isAllDay",
    timeblock: Value => "timeblock", reminders: Vec<Value> => "reminders", reminder_at: Number => "reminderAt",
    recurrence: Value => "recurrence", series_id: String => "seriesId", occurrence_key: String => "occurrenceKey",
    source_id: String => "sourceId",
});
model!(Step { id: String } {
    updated_at: Number => "updatedAt", updated_by: String => "updatedBy", deleted_at: Number => "deletedAt",
    title: String => "title", completed: bool => "completed", order: Number => "order",
});
model!(Attachment { id: String } {
    updated_at: Number => "updatedAt", updated_by: String => "updatedBy", deleted_at: Number => "deletedAt",
    name: String => "name", size: Number => "size", mime: String => "mime", rel_path: String => "relPath",
});
model!(TaskList { id: String } {
    updated_at: Number => "updatedAt", updated_by: String => "updatedBy", deleted_at: Number => "deletedAt",
    created_at: Number => "createdAt", name: String => "name", order: Number => "order",
    sidebar_order: Number => "sidebarOrder", group_id: String => "groupId", theme: Value => "theme",
    source_id: String => "sourceId",
});
model!(TaskGroup { id: String } {
    updated_at: Number => "updatedAt", updated_by: String => "updatedBy", deleted_at: Number => "deletedAt",
    created_at: Number => "createdAt", name: String => "name", order: Number => "order",
    sidebar_order: Number => "sidebarOrder", source_id: String => "sourceId",
});
model!(SharedValue { value: Value } {
    updated_at: Number => "updatedAt", updated_by: String => "updatedBy",
});
model!(SharedProfile {} {
    name: String => "name", subtitle: String => "subtitle", avatar: Value => "avatar",
});

fn device_id() -> String {
    format!("dev_{}", Uuid::new_v4())
}

pub fn new_db() -> Value {
    let mut db = json!({
        "schemaVersion":1, "deviceId":device_id(), "lists":[], "groups":[], "tasks":[], "shared":{},
        "settings": {
            "language":"system", "theme":"system", "collapsedGroups":[], "sortBy":{},
            "webdavEncrypt":false, "webdavAutoSyncOnChange":false, "reminderEnabled":true,
            "addTasksOnTop":true, "moveStarredToTop":true, "playCompletionSound":true,
            "confirmBeforeDelete":true, "showListAccentDots":true, "showDueTodayInMyDay":true,
            "showOverdueInMyDay":false, "myDayRollover":"off", "weekStartsOn":1
        }
    });
    ensure_default_list(&mut db, chrono::Utc::now().timestamp_millis());
    db
}

pub(crate) fn ensure_default_list(db: &mut Value, now: i64) {
    let device = db["deviceId"].clone();
    let lists = db["lists"].as_array_mut().expect("validated lists");
    if let Some(list) = lists.iter_mut().find(|l| l["id"] == DEFAULT_LIST_ID) {
        if list["deletedAt"].as_i64().unwrap_or(0) > 0 {
            list.as_object_mut().unwrap().remove("deletedAt");
            list["updatedAt"] = now
                .max(list["updatedAt"].as_i64().unwrap_or(0).saturating_add(1))
                .into();
            list["updatedBy"] = device;
        }
    } else {
        // A pristine install must not beat a renamed or themed remote default.
        lists.push(json!({"id":DEFAULT_LIST_ID,"name":"Tasks","order":0,
            "createdAt":now,"updatedAt":0,"updatedBy":device}));
    }
}

// serde's flatten buffer cannot accept i128/u128 from a Value deserializer.
// Parsing JSON bytes uses serde_json's lossless arbitrary-precision number path.
fn parse<T: serde::de::DeserializeOwned>(value: &Value) -> serde_json::Result<T> {
    serde_json::from_slice(&serde_json::to_vec(value)?)
}

pub fn normalize_db(db: &mut Value) -> Result<(), String> {
    if db["schemaVersion"] != 1 {
        return Err("unsupported database schema".into());
    }
    // Validate before changing anything. Never include raw serde errors (which
    // can quote private document contents) in storage or transport diagnostics.
    let typed = parse::<DB>(db).map_err(|_| "invalid database structure")?;
    if matches!(typed.groups, Some(None))
        || matches!(typed.shared, Some(None))
        || matches!(typed.settings, Some(None))
    {
        return Err("invalid database collections".into());
    }
    // A duplicate would silently collapse two distinct records at the next
    // merge. Child ids are scoped to a task (recurrences can share files).
    fn invalid_ids<'a>(mut ids: impl Iterator<Item = &'a str>) -> bool {
        let mut seen = HashSet::new();
        ids.any(|id| id.trim().is_empty() || !seen.insert(id))
    }
    if invalid_ids(typed.lists.iter().map(|l| l.id.as_str()))
        || invalid_ids(
            typed
                .groups
                .iter()
                .flatten()
                .flatten()
                .map(|g| g.id.as_str()),
        )
        || invalid_ids(typed.tasks.iter().map(|t| t.id.as_str()))
        || typed.tasks.iter().any(|t| {
            invalid_ids(t.steps.iter().flatten().flatten().map(|s| s.id.as_str()))
                || invalid_ids(
                    t.attachments
                        .iter()
                        .flatten()
                        .flatten()
                        .map(|a| a.id.as_str()),
                )
        })
    {
        return Err("invalid or duplicate entity id".into());
    }
    let profile = &db["shared"]["profile"]["value"];
    if profile.is_object() {
        parse::<SharedProfile>(profile).map_err(|_| "invalid profile")?;
    }
    drop(typed);
    if db["deviceId"]
        .as_str()
        .unwrap_or_default()
        .trim()
        .is_empty()
    {
        db["deviceId"] = device_id().into();
    }
    let root = db.as_object_mut().unwrap();
    root.entry("groups").or_insert_with(|| json!([]));
    root.entry("shared").or_insert_with(|| json!({}));
    root.entry("settings").or_insert_with(|| json!({}));
    ensure_default_list(db, chrono::Utc::now().timestamp_millis());
    Ok(())
}

pub fn resolve_profile(db: &Value) -> Value {
    let profile = &db["shared"]["profile"]["value"];
    let settings = &db["settings"];
    let mut out = if profile.is_object() {
        profile.clone()
    } else {
        json!({"name":settings["profileName"], "subtitle":settings["profileSubtitle"], "avatar":settings["avatar"]})
    };
    out.as_object_mut()
        .unwrap()
        .retain(|key, value| match key.as_str() {
            "name" | "subtitle" => value.is_string(),
            "avatar" => value["relPath"].as_str().is_some_and(|s| !s.is_empty()),
            _ => true,
        });
    out
}

pub fn profile_display(db: &Value) -> Value {
    fn trimmed(value: &Value) -> Option<&str> {
        value.as_str().map(str::trim).filter(|s| !s.is_empty())
    }
    let profile = resolve_profile(db);
    let mut out = json!({"name":trimmed(&profile["name"]).unwrap_or("MacroHard Todo")});
    if let Some(subtitle) =
        trimmed(&profile["subtitle"]).or_else(|| trimmed(&db["settings"]["webdavUser"]))
    {
        out["subtitle"] = subtitle.into();
    }
    out
}

pub fn display_list_name(list: &Value, language: &str) -> String {
    let name = list["name"].as_str().unwrap_or_default();
    if list["id"] != DEFAULT_LIST_ID
        || !(name.trim().is_empty() || matches!(name, TASKS_ZH | "Tasks"))
    {
        return name.into();
    }
    let locale = if language == "system" {
        ["LC_ALL", "LC_MESSAGES", "LANG", "LANGUAGE"]
            .iter()
            .find_map(|k| std::env::var(k).ok().filter(|s| !s.is_empty()))
            .unwrap_or_default()
    } else {
        language.into()
    };
    if locale
        .split(['-', '_', '.'])
        .next()
        .unwrap_or_default()
        .eq_ignore_ascii_case("zh")
    {
        TASKS_ZH.into()
    } else {
        "Tasks".into()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn typed_and_raw_roundtrips_do_not_invent_or_drop_keys() {
        let mut raw: Value = serde_json::from_str(r#"{
            "schemaVersion":1,"deviceId":"d","huge":123456789012345678901234567890,
            "settings":{"language":null,"desktopWidgets":[{"opacity":0.12345678901234567890123}]},
            "lists":[{"id":"list_default","name":"Tasks","theme":{"accent":"blue","x":null}}],
            "groups":[{"id":"g","sidebarOrder":1.5,"extra":null}],
            "shared":{"profile":{"value":{"name":null,"future":true},"foreign":null},"x":{"value":null}},
            "tasks":[{"id":"a","kind":"event","startDate":"2026-01-01","title":"first","myDay":null,
                "notes":null,"steps":[{"id":"s","completed":false,"x":null}],"updatedAt":9007199254740993,
                "attachments":[{"id":"a","size":18446744073709551616,"source":null}],
                "timeblock":{"x":null},"reminders":[{"at":18446744073709551617}],"tags":null},
                {"id":"b","steps":null,"attachments":null,"future":-12345678901234567890123456789}]
        }"#).unwrap();
        let mut typed = parse::<DB>(&raw).unwrap();
        assert_eq!(serde_json::to_value(&typed).unwrap(), raw);
        let profile = parse::<SharedProfile>(&raw["shared"]["profile"]["value"]).unwrap();
        assert_eq!(
            serde_json::to_value(profile).unwrap(),
            raw["shared"]["profile"]["value"]
        );
        typed.tasks[0].title = Some(Some("edited".into()));
        let mut edited = serde_json::to_value(typed).unwrap();
        normalize_db(&mut edited).unwrap();
        let merged = crate::merge::merge_db(&edited, &raw, 123);
        raw["tasks"][0]["title"] = "edited".into();
        assert_eq!(merged, raw);
        assert_eq!(merged["huge"].to_string(), "123456789012345678901234567890");
    }

    #[test]
    fn rejects_malformed_documents_without_partial_repair() {
        for mut db in [
            json!({}),
            json!({"schemaVersion":2,"lists":[],"tasks":[]}),
            json!({"schemaVersion":1,"lists":[],"tasks":[{"id":""}]}),
            json!({"schemaVersion":1,"lists":[],"tasks":[{"id":"t","steps":[{}]}]}),
            json!({"schemaVersion":1,"lists":[],"tasks":[{"id":"t","steps":[{"id":"s"},{"id":"s"}]}]}),
            json!({"schemaVersion":1,"lists":[],"tasks":[{"id":"t","attachments":{}}]}),
            json!({"schemaVersion":1,"lists":[],"tasks":[],"shared":[]}),
        ] {
            let before = db.clone();
            assert!(normalize_db(&mut db).is_err());
            assert_eq!(db, before);
        }
    }

    #[test]
    fn default_list_repair_preserves_customization_and_localizes_only_stock_names() {
        let mut db = json!({"schemaVersion":1,"lists":[],"tasks":[]});
        normalize_db(&mut db).unwrap();
        assert_ne!(db["deviceId"], new_db()["deviceId"]);
        let list = &mut db["lists"][0];
        assert_eq!(display_list_name(list, "zh_CN.UTF-8"), TASKS_ZH);
        list["name"] = TASKS_ZH.into();
        assert_eq!(display_list_name(list, "en"), "Tasks");
        list["name"] = "Mine".into();
        list["custom"] = json!({"x":2});
        list["deletedAt"] = 1.into();
        normalize_db(&mut db).unwrap();
        let list = &db["lists"][0];
        assert_eq!(display_list_name(list, "zh-CN"), "Mine");
        assert_eq!(list["custom"]["x"], 2);
        assert!(list.get("deletedAt").is_none());
        assert_eq!(
            display_list_name(&json!({"id":"other","name":"Tasks"}), "zh-CN"),
            "Tasks"
        );
    }

    #[test]
    fn shared_profile_overrides_legacy_even_when_cleared() {
        let mut db = new_db();
        db["settings"] =
            json!({"webdavUser":"  user ","profileName":" Old ","avatar":{"relPath":"old"}});
        assert_eq!(profile_display(&db)["name"], "Old");
        assert_eq!(resolve_profile(&db)["avatar"]["relPath"], "old");
        db["shared"]["profile"] = json!({"value":{"name":"  ","avatar":{},"subtitle":null}});
        assert!(resolve_profile(&db).get("avatar").is_none());
        assert_eq!(
            profile_display(&db),
            json!({"name":"MacroHard Todo","subtitle":"user"})
        );
        db["shared"]["profile"]["value"] =
            json!({"name":" Alice ","subtitle":" A ","avatar":{"relPath":"new"}});
        assert_eq!(profile_display(&db), json!({"name":"Alice","subtitle":"A"}));
        assert_eq!(resolve_profile(&db)["avatar"]["relPath"], "new");
    }
}
