//! Entity LWW sync. Local preferences and device identity never participate.
use crate::model::{
    ensure_default_list, Attachment, SharedProfile, SharedValue, Step, Task, TaskGroup, TaskList,
    DB, DEFAULT_LIST_ID,
};
use serde_json::{json, Value};
use std::{cmp::Ordering, collections::HashMap};

const TTL: i64 = 60 * 86_400_000;
const THEME: &[&str] = &["preset", "image", "emoji", "color", "accent"];
const IMAGE: &[&str] = &["relPath", "mime", "name", "size"];
const RECURRENCE: &[&str] = &[
    "freq",
    "interval",
    "byWeekday",
    "anchorDay",
    "anchorMonth",
    "endDate",
    "totalOccurrences",
    "occurrenceIndex",
    "basis",
];

fn text(value: &Value) -> &str {
    value.as_str().unwrap_or_default()
}

fn by_id(a: &Value, b: &Value) -> Ordering {
    text(&a["id"])
        .encode_utf16()
        .cmp(text(&b["id"]).encode_utf16())
}

fn numeric_cmp(a: &Value, b: &Value) -> Ordering {
    match (
        a.as_number().and_then(|n| n.as_i128()),
        b.as_number().and_then(|n| n.as_i128()),
    ) {
        (Some(a), Some(b)) => a.cmp(&b),
        _ => a
            .as_f64()
            .unwrap_or_default()
            .partial_cmp(&b.as_f64().unwrap_or_default())
            .unwrap_or(Ordering::Equal),
    }
}

fn by_order(a: &Value, b: &Value) -> Ordering {
    numeric_cmp(&a["order"], &b["order"])
}

fn newer(a: &Value, b: &Value) -> bool {
    numeric_cmp(&a["updatedAt"], &b["updatedAt"])
        .then_with(|| {
            text(&a["updatedBy"])
                .encode_utf16()
                .cmp(text(&b["updatedBy"]).encode_utf16())
        })
        .is_gt()
}

// Fill only missing extension keys. Never overlay an explicit null or recreate
// an omitted known object (e.g. avatar, recurrence or a cleared list theme).
fn extensions(winner: &mut Value, other: &Value, known: &[&str]) {
    if let (Some(items), Some(old)) = (winner.as_array_mut(), other.as_array()) {
        // Membership and order belong to the winner. Match extensions by id
        // across reorders, or position for same-shaped anonymous arrays.
        let by_id: HashMap<_, _> = old
            .iter()
            .filter_map(|v| Some((v["id"].as_str()?, v)))
            .collect();
        let aligned = items.len() == old.len();
        for (i, item) in items.iter_mut().enumerate() {
            let source = match item["id"].as_str() {
                Some(id) => by_id.get(id).copied(),
                None if aligned && old[i].get("id").is_none() => Some(&old[i]),
                _ => None,
            };
            if let Some(source) = source {
                extensions(item, source, &[]);
            }
        }
        return;
    }
    let (Some(out), Some(src)) = (winner.as_object_mut(), other.as_object()) else {
        return;
    };
    for (key, value) in src {
        if known.contains(&key.as_str()) {
            continue;
        }
        if let Some(current) = out.get_mut(key) {
            extensions(current, value, &[]);
        } else {
            out.insert(key.clone(), value.clone());
        }
    }
}

// QML sends only the supported fields. Match unmodified reminders first so
// deleting one of two offsets doesn't transfer its metadata onto the survivor.
pub(crate) fn reminder_extensions(winner: &mut Value, other: &Value) {
    const FIELDS: &[&str] = &["kind", "at", "minutes", "days", "time"];
    let Some(items) = winner.as_array_mut() else {
        return;
    };
    let old = rows(other);
    let key = |v: &Value| match text(&v["kind"]) {
        "absolute" => Some(json!(["absolute", v["at"]]).to_string()),
        "offset" => Some(json!(["offset", v["minutes"]]).to_string()),
        "dayOffset" => Some(json!(["dayOffset", v["days"], v["time"]]).to_string()),
        _ => None,
    };
    let mut indices: HashMap<String, Vec<usize>> = HashMap::new();
    for (i, v) in old.iter().enumerate().rev() {
        if let Some(k) = key(v) {
            indices.entry(k).or_default().push(i);
        }
    }
    let mut used = vec![false; old.len()];
    let mut matches = Vec::with_capacity(items.len());
    for item in items.iter() {
        let found = key(item).and_then(|k| indices.get_mut(&k)?.pop());
        if let Some(i) = found {
            used[i] = true;
        }
        matches.push(found);
    }
    let aligned = items.len() == old.len();
    for (i, (item, found)) in items.iter_mut().zip(matches).enumerate() {
        if let Some(j) = found {
            extensions(item, &old[j], FIELDS);
        } else if aligned && !used[i] && item["kind"] == old[i]["kind"] {
            extensions(item, &old[i], FIELDS);
        }
    }
}

fn nested(winner: &mut Value, other: &Value, key: &str, known: &[&str]) {
    if let Some(value) = winner.get_mut(key) {
        extensions(value, &other[key], known);
    }
}

fn pick<'a>(a: &'a Value, b: &'a Value, known: &[&str]) -> (Value, &'a Value) {
    let (winner, other) = if newer(b, a) { (b, a) } else { (a, b) };
    let mut result = winner.clone();
    extensions(&mut result, other, known);
    (result, other)
}

fn rows(value: &Value) -> &[Value] {
    value.as_array().map(Vec::as_slice).unwrap_or_default()
}

// Keep first-seen positions for stable ties and occurrence deduplication.
fn entities(local: &Value, remote: &Value, key: &str) -> Vec<Value> {
    let known = match key {
        "lists" => TaskList::KEYS,
        "groups" => TaskGroup::KEYS,
        "tasks" => Task::KEYS,
        "steps" => Step::KEYS,
        "attachments" => Attachment::KEYS,
        _ => unreachable!(),
    };
    let mut indices = HashMap::new();
    let mut out: Vec<Value> = Vec::new();
    for row in rows(&local[key]).iter().chain(rows(&remote[key])) {
        let index = *indices.entry(text(&row["id"])).or_insert(out.len());
        if index == out.len() {
            out.push(row.clone());
            continue;
        }
        let existing = &out[index];
        let (mut merged, other) = pick(existing, row, known);
        if key == "tasks" {
            nested(&mut merged, other, "recurrence", RECURRENCE);
            if let Some(reminders) = merged.get_mut("reminders") {
                reminder_extensions(reminders, &other["reminders"]);
            }
            nested(
                &mut merged,
                other,
                "timeblock",
                &["date", "startTime", "endTime"],
            );
            for child in ["steps", "attachments"] {
                let children = entities(existing, row, child);
                if !children.is_empty() {
                    merged[child] = Value::Array(children);
                }
            }
        } else if key == "lists" {
            nested(&mut merged, other, "theme", THEME);
            if let Some(theme) = merged.get_mut("theme") {
                nested(theme, &other["theme"], "image", IMAGE);
            }
        }
        out[index] = merged;
    }
    match key {
        "steps" => out.sort_by(by_order),
        "attachments" => out.sort_by(by_id),
        _ => (),
    }
    out
}

fn dedupe(tasks: Vec<Value>) -> Vec<Value> {
    let mut indices = HashMap::new();
    let mut out = Vec::new();
    for task in tasks {
        let key = text(&task["occurrenceKey"]);
        if !key.is_empty() {
            let index = *indices.entry(key.to_owned()).or_insert(out.len());
            if index < out.len() {
                out[index] = pick(&out[index], &task, Task::KEYS).0;
                continue;
            }
        }
        out.push(task);
    }
    out
}

fn merge_shared(local: &Value, remote: &Value) -> Value {
    let mut out = local.as_object().cloned().unwrap_or_default();
    for (key, rv) in remote.as_object().into_iter().flatten() {
        let Some(lv) = out.get_mut(key) else {
            out.insert(key.clone(), rv.clone());
            continue;
        };
        let (mut merged, other) = pick(lv, rv, SharedValue::KEYS);
        if key == "profile" {
            let other = &other["value"];
            if let Some(value) = merged.get_mut("value") {
                extensions(value, other, SharedProfile::KEYS);
                nested(value, other, "avatar", IMAGE);
            }
        }
        *lv = merged;
    }
    Value::Object(out)
}

pub fn merge_db(local: &Value, remote: &Value, now: i64) -> Value {
    let mut out = local.clone();
    // Root extensions have no LWW clock and are never edited here. A value
    // downloaded now (including null) supersedes our cached older copy.
    for (key, value) in remote.as_object().into_iter().flatten() {
        if !DB::KEYS.contains(&key.as_str()) {
            out[key] = value.clone();
            extensions(&mut out[key], &local[key], &[]);
        }
    }
    for key in ["lists", "groups", "tasks"] {
        let mut items = entities(local, remote, key);
        if key == "tasks" {
            items = dedupe(items);
        }
        items.retain(|item| {
            let deleted = item["deletedAt"].as_i64().unwrap_or_default();
            deleted <= 0
                || now.saturating_sub(deleted) < TTL
                || (key == "lists" && item["id"] == DEFAULT_LIST_ID)
        });
        out[key] = Value::Array(items);
        if key == "lists" {
            ensure_default_list(&mut out, now);
        }
        out[key]
            .as_array_mut()
            .unwrap()
            .sort_by(|a, b| by_order(a, b).then_with(|| by_id(a, b)));
    }
    out["shared"] = merge_shared(&local["shared"], &remote["shared"]);
    out
}

// serde_json maps use sorted keys. Only canonicalize entity collections;
// order in user arrays such as tags and reminder rules is significant.
pub fn fingerprint(db: &Value) -> String {
    let mut snapshot = json!({"shared":db.get("shared").cloned().unwrap_or_else(|| json!({}))});
    for key in ["lists", "groups", "tasks"] {
        let mut items = rows(&db[key]).to_vec();
        items.sort_by(by_id);
        if key == "tasks" {
            for task in &mut items {
                for child in ["steps", "attachments"] {
                    if !task[child].is_array() {
                        task[child] = json!([]);
                    }
                    task[child].as_array_mut().unwrap().sort_by(by_id);
                }
            }
        }
        snapshot[key] = Value::Array(items);
    }
    snapshot.to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::new_db;

    #[test]
    fn independent_children_keep_extensions_and_tombstones() {
        let mut a = new_db();
        let mut b = new_db();
        a["tasks"] = json!([{"id":"t","updatedAt":10,"title":"local","future":{"x":null},
            "steps":[{"id":"s","updatedAt":1,"title":"stale","order":1,"future":true},{"id":"a","order":0}],
            "attachments":[{"id":"z","updatedAt":9,"deletedAt":2},{"id":"y"}]}]);
        b["tasks"] = json!([{"id":"t","updatedAt":9,"title":"remote","notes":"cleared","completedAt":2,
            "reminderAt":3,"recurrence":{},"dueDate":"2026-01-01","deletedAt":2,"future":{"y":3},
            "steps":[{"id":"s","updatedAt":2,"title":"new","order":1},{"id":"b","order":-1}],
            "attachments":[{"id":"z","updatedAt":8,"extension":true},{"id":"a"}]}]);
        let merged = merge_db(&a, &b, TTL + 2);
        let task = &merged["tasks"][0];
        assert_eq!(task["title"], "local");
        assert_eq!(task["future"], json!({"x":null,"y":3}));
        for key in [
            "notes",
            "completedAt",
            "reminderAt",
            "recurrence",
            "dueDate",
            "deletedAt",
        ] {
            assert!(task.get(key).is_none());
        }
        assert_eq!(task["steps"][0]["id"], "b");
        assert_eq!(task["steps"][2]["title"], "new");
        assert_eq!(task["steps"][2]["future"], true);
        assert_eq!(task["attachments"][0]["id"], "a");
        assert_eq!(task["attachments"][2]["deletedAt"], 2);
        assert_eq!(task["attachments"][2]["extension"], true);
        assert_eq!(merged["tasks"], merge_db(&b, &a, TTL + 2)["tasks"]);
    }

    #[test]
    fn nested_arrays_preserve_extensions_without_restoring_removed_items() {
        let mut local = new_db();
        let mut remote = local.clone();
        remote["tasks"] = json!([{"id":"t","updatedAt":1,"future":[[{"id":"a","x":1},{"id":"b","extra":null,"clear":true}]],
            "reminders":[{"kind":"offset","minutes":1,"x":1},{"kind":"offset","minutes":2,"x":[null,3]}]}]);
        local["tasks"] = json!([{"id":"t","updatedAt":2,"future":[[{"id":"b","clear":null}]],
            "reminders":[{"kind":"offset","minutes":2}]}]);
        let merged = merge_db(&local, &remote, 3);
        assert_eq!(
            merged["tasks"][0]["future"],
            json!([[{"id":"b","extra":null,"clear":null}]])
        );
        assert_eq!(
            merged["tasks"][0]["reminders"],
            json!([{"kind":"offset","minutes":2,"x":[null,3]}])
        );
        local["tasks"][0]["reminders"] = Value::Null;
        local["tasks"][0]["future"] = json!([]);
        assert_eq!(merge_db(&local, &remote, 3)["tasks"], local["tasks"]);
    }

    #[test]
    fn protected_local_state_shared_lww_and_default_list_revival() {
        let mut a = new_db();
        let mut b = new_db();
        a["settings"]["desktopWidgets"] = json!([{"id":"w"}]);
        b["settings"]["language"] = "en".into();
        b["additional"] = json!({"v":null});
        a["lists"][0] = json!({"id":DEFAULT_LIST_ID,"updatedAt":1,"groupId":"gone","theme":{"emoji":"x","future":true},"foreign":2});
        b["lists"][0] = json!({"id":DEFAULT_LIST_ID,"updatedAt":2,"deletedAt":2,"name":"Custom","theme":{"accent":"red"}});
        a["shared"] = json!({"profile":{"updatedAt":10,"updatedBy":"a","future":42,"value":{"avatar":{"relPath":"old"},"subtitle":"old","custom":true}},"local":{"value":3}});
        b["shared"] = json!({"profile":{"updatedAt":10,"updatedBy":"b","value":{"name":"B"}},"remote":{"value":null}});
        let merged = merge_db(&a, &b, TTL + 2);
        assert_eq!(merged["deviceId"], a["deviceId"]);
        assert_eq!(merged["settings"], a["settings"]);
        assert_eq!(merged["additional"], b["additional"]);
        let list = &merged["lists"][0];
        assert_eq!(list["name"], "Custom");
        assert_eq!(list["foreign"], 2);
        assert_eq!(list["theme"], json!({"accent":"red","future":true}));
        assert!(list.get("deletedAt").is_none() && list.get("groupId").is_none());
        assert_eq!(merged["shared"]["profile"]["future"], 42);
        assert_eq!(
            merged["shared"]["profile"]["value"],
            json!({"name":"B","custom":true})
        );
        assert_eq!(merged["shared"]["local"]["value"], 3);
        assert_eq!(merged["shared"]["remote"], json!({"value":null}));
    }

    #[test]
    fn occurrence_dedup_precedes_expiry_and_order_has_id_tiebreak() {
        let mut a = new_db();
        let mut b = a.clone();
        a["tasks"] = json!([{"id":"z","updatedAt":1,"occurrenceKey":"1"},{"id":"discard","updatedAt":1,"occurrenceKey":"2"},
            {"id":"t","updatedAt":2,"updatedBy":"a","title":"old"},{"id":"live","deletedAt":0,"order":4}]);
        b["tasks"] = json!([{"id":"expired","updatedAt":2,"deletedAt":2,"occurrenceKey":"1"},
            {"id":"a","updatedAt":2,"occurrenceKey":"2"},{"id":"t","updatedAt":2,"updatedBy":"z","title":"winner"},
            {"id":"z2","deletedAt":3,"order":-1}]);
        b["groups"] = json!([{"id":"old","deletedAt":2},{"id":"recent","deletedAt":3}]);
        let merged = merge_db(&a, &b, TTL + 2);
        assert_eq!(
            rows(&merged["tasks"])
                .iter()
                .map(|v| text(&v["id"]))
                .collect::<Vec<_>>(),
            ["z2", "a", "t", "live"]
        );
        assert_eq!(merged["tasks"][2]["title"], "winner");
        assert_eq!(merged["groups"], json!([{"id":"recent","deletedAt":3}]));
        assert_eq!(merge_db(&merged, &merged, TTL + 2), merged);
    }

    #[test]
    fn exact_tie_is_local_and_large_integer_versions_remain_distinct() {
        let mut local = new_db();
        let mut remote = local.clone();
        local["groups"] = json!([{"id":"z","updatedAt":u64::MAX-1,"name":"old"},
            {"id":"b","updatedAt":1,"name":"local","future":null}]);
        remote["groups"] = json!([{"id":"z","updatedAt":u64::MAX,"name":"new"},
            {"id":"b","updatedAt":1,"name":"remote","future":1,"x":42}]);
        let merged = merge_db(&local, &remote, 10);
        assert_eq!(
            merged["groups"][0],
            json!({"id":"b","updatedAt":1,"name":"local","future":null,"x":42})
        );
        assert_eq!(merged["groups"][1]["name"], "new");
    }

    #[test]
    fn fingerprint_canonicalizes_only_sync_collections() {
        let mut a = new_db();
        a["tasks"] = json!([{"id":"b","steps":[{"id":"y"},{"id":"x"}],"attachments":[{"id":"z"},{"id":"a"}]},{"id":"a"}]);
        a["groups"] = json!([{"id":"y"},{"id":"x"}]);
        let mut b = a.clone();
        b["deviceId"] = "another".into();
        b["settings"]["lastSyncAt"] = 1.into();
        b["tasks"][1]["attachments"] = json!([]);
        for key in ["steps", "attachments"] {
            b["tasks"][0][key].as_array_mut().unwrap().reverse();
        }
        for key in ["tasks", "groups"] {
            b[key].as_array_mut().unwrap().reverse();
        }
        assert_eq!(fingerprint(&a), fingerprint(&b));
        b["tasks"][1]["steps"][0]["future"] = Value::Null;
        assert_ne!(fingerprint(&a), fingerprint(&b));
        let mut c = a.clone();
        c["shared"]["profile"] = json!({"value":{}});
        assert_ne!(fingerprint(&a), fingerprint(&c));
    }
}
