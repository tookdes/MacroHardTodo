use super::*;
use chrono::{NaiveDate, NaiveTime};

fn touch(v: &mut Value, device: &Value) {
    v["updatedAt"] = now()
        .max(
            v["updatedAt"]
                .as_i64()
                .unwrap_or_default()
                .saturating_add(1),
        )
        .into();
    v["updatedBy"] = device.clone();
}
fn remove(v: &mut Value, key: &str) {
    if let Some(map) = v.as_object_mut() {
        map.remove(key);
    }
}
fn set(v: &mut Value, key: &str, value: &Value) {
    if value.is_null() {
        remove(v, key)
    } else {
        v[key] = value.clone();
    }
}
fn label(v: &Value) -> Result<&str, String> {
    v.as_str()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "EMPTY_NAME".into())
}
fn order(v: &Value) -> f64 {
    v["order"].as_f64().unwrap_or_default()
}
fn next_order<'a>(items: impl Iterator<Item = &'a Value>) -> f64 {
    items.map(order).fold(-1., f64::max) + 1.
}
fn append(v: &mut Value, item: Value) {
    if v.is_null() {
        *v = json!([])
    }
    v.as_array_mut().unwrap().push(item);
}
fn lookup<'a>(v: &'a mut Value, id: &str) -> Result<&'a mut Value, String> {
    v.as_array_mut()
        .into_iter()
        .flatten()
        .find(|x| live(x) && x["id"] == id)
        .ok_or_else(|| "NOT_FOUND".into())
}
fn check(body: &Value, allowed: &[&str]) -> Result<(), String> {
    if !body
        .as_object()
        .is_some_and(|o| o.keys().all(|k| allowed.contains(&k.as_str())))
    {
        return Err("INVALID_INPUT".into());
    }
    Ok(())
}
fn date(v: &Value) -> bool {
    let s = text(v);
    s.len() == 10 && s.parse::<NaiveDate>().is_ok_and(|d| d.to_string() == s)
}
fn time(v: &Value) -> bool {
    let s = text(v);
    s.len() == 5 && NaiveTime::parse_from_str(s, "%H:%M").is_ok()
}
fn recurrence(task: &mut Value, patch: &Value, day: &str) -> Result<(), String> {
    if patch.is_null() {
        remove(task, "recurrence");
        return Ok(());
    }
    if task["kind"] == "event" {
        return Err("EVENT_RECURRENCE".into());
    }
    let rule = &mut task["recurrence"];
    if !rule.is_object() {
        *rule = json!({"interval":1})
    }
    for (k, v) in patch.as_object().ok_or("INVALID_RECURRENCE")? {
        let valid = match k.as_str() {
            "freq" => matches!(
                text(v),
                "daily" | "weekly" | "monthly" | "yearly" | "cn_workday"
            ),
            "interval" => v.as_u64().is_some_and(|n| n > 0),
            "basis" => v.is_null() || matches!(text(v), "schedule" | "completion"),
            "byWeekday" => {
                v.is_null()
                    || v.as_array()
                        .is_some_and(|a| a.iter().all(|n| matches!(n.as_u64(), Some(0..=6))))
            }
            "anchorDay" => v.is_null() || matches!(v.as_u64(), Some(1..=31)),
            "anchorMonth" => v.is_null() || matches!(v.as_u64(), Some(0..=11)),
            "totalOccurrences" | "occurrenceIndex" => {
                v.is_null() || v.as_u64().is_some_and(|n| n > 0)
            }
            "endDate" => v.is_null() || date(v),
            _ => false,
        };
        if !valid {
            return Err("INVALID_RECURRENCE".into());
        }
        set(rule, k, v);
    }
    if !rule["freq"].is_string() {
        return Err("INVALID_RECURRENCE".into());
    }
    if task["dueDate"].is_null() && task["startDate"].is_null() {
        task["dueDate"] = day.into();
    }
    Ok(())
}
fn reminders(task: &mut Value, body: &Value) -> Result<(), String> {
    if let Some(value) = body.get("reminders") {
        let mut result = Vec::new();
        if !value.is_null() {
            for r in value.as_array().ok_or("INVALID_REMINDER")? {
                let valid = match text(&r["kind"]) {
                    "absolute" => r["at"].is_i64(),
                    "offset" => r["minutes"].is_i64(),
                    "dayOffset" => r["days"].is_i64() && time(&r["time"]),
                    _ => false,
                };
                if !valid {
                    return Err("INVALID_REMINDER".into());
                }
                check(r, &["kind", "at", "minutes", "days", "time"])?;
                result.push(r.clone());
            }
        }
        if result.is_empty() {
            remove(task, "reminders")
        } else {
            let mut result = Value::Array(result);
            crate::merge::reminder_extensions(&mut result, &task["reminders"]);
            task["reminders"] = result;
        }
    } else if let Some(value) = body.get("reminderAt") {
        if value.is_null() {
            remove(task, "reminders")
        } else if value.is_i64() {
            if let Some(items) = task["reminders"].as_array_mut() {
                if let Some(item) = items.iter_mut().find(|r| r["kind"] == "absolute") {
                    item["at"] = value.clone();
                } else {
                    items.push(json!({"kind":"absolute","at":value}));
                }
            } else {
                task["reminders"] = json!([{"kind":"absolute","at":value}]);
            }
        } else {
            return Err("INVALID_REMINDER".into());
        }
    } else if rows(&task["reminders"]).is_empty() {
        return Ok(());
    }
    remove(task, "reminderAt");
    if let Some(at) = domain::primary_reminder_at(task, now()) {
        task["reminderAt"] = at.into();
    }
    Ok(())
}
fn edit_task(db: &mut Value, id: &str, body: &Value, day: &str) -> Reply {
    let mut task = find(&db["tasks"], id)?.clone();
    let completed = task["completed"] == true;
    let starred = task["importance"] == "high";
    for (key, v) in body.as_object().ok_or("INVALID_TASK")? {
        match key.as_str() {
            "title" => task[key] = label(v)?.into(),
            "notes" if v.is_string() || v.is_null() => set(&mut task, key, v),
            "importance" if matches!(text(v), "high" | "normal") => task[key] = v.clone(),
            "completed" if v.is_boolean() && task["kind"] != "event" => {
                task[key] = v.clone();
                if v == true && !completed {
                    task["completedAt"] = now().into();
                } else if v == false {
                    remove(&mut task, "completedAt");
                }
            }
            "listId" => {
                task[key] = find(&db["lists"], text(v))?["id"].clone();
            }
            "myDay" if v.is_null() || date(v) => task[key] = v.clone(),
            "dueDate" | "dueTime"
                if task["kind"] == "event" || !text(&task["startDate"]).is_empty() =>
            {
                return Err("READ_ONLY_SCHEDULE".into());
            }
            "dueDate" if v.is_null() || date(v) => set(&mut task, key, v),
            "dueTime" if v.is_null() || time(v) => set(&mut task, key, v),
            "tags"
                if v.is_null() || v.as_array().is_some_and(|a| a.iter().all(Value::is_string)) =>
            {
                set(&mut task, key, v)
            }
            "recurrence" | "reminders" | "reminderAt" => {}
            _ => return Err("INVALID_TASK".into()),
        }
    }
    // As in core toggleImportance: a newly starred task jumps ahead of its live siblings.
    if !starred && task["importance"] == "high" && db["settings"]["moveStarredToTop"] != false {
        let first = active(&db["tasks"])
            .filter(|t| t["id"] != task["id"] && t["listId"] == task["listId"])
            .map(order)
            .reduce(f64::min);
        if let Some(first) = first.filter(|first| order(&task) >= *first) {
            let top = first - 1.0;
            task["order"] = if top.fract() == 0.0 {
                json!(top as i64)
            } else {
                json!(top)
            };
        }
    }
    if let Some(rule) = body.get("recurrence") {
        recurrence(&mut task, rule, day)?;
    }
    if body.get("dueTime").is_some() || body.get("dueDate").is_some() {
        if task["dueDate"].is_null() {
            remove(&mut task, "dueTime");
        }
        if task["startDate"].is_null() {
            task["isAllDay"] = task["dueTime"].is_null().into();
        }
    }
    if ["dueDate", "dueTime", "reminders", "reminderAt"]
        .iter()
        .any(|k| body.get(*k).is_some())
    {
        reminders(&mut task, body)?;
    }
    touch(&mut task, &db["deviceId"]);
    if !completed && task["completed"] == true {
        if let Some(next) = domain::build_next_task(db, &task_projection(task.clone()), day, now())
        {
            // As in core, occurrences reuse the file and task-scoped attachment ID.
            append(&mut db["tasks"], next);
        }
    }
    *lookup(&mut db["tasks"], id)? = task.clone();
    Ok(task_projection(task))
}
fn structure(db: &mut Value, key: &str, id: Option<&str>, body: &Value) -> Reply {
    let list = key == "lists";
    check(
        body,
        if list {
            &["name", "theme", "groupId", "order", "sidebarOrder"]
        } else {
            &["name", "order", "sidebarOrder"]
        },
    )?;
    let mut item = if let Some(id) = id {
        find(&db[key], id)?.clone()
    } else {
        let pos = next_order(active(&db[key]));
        let sidebar = active(&db["groups"])
            .chain(active(&db["lists"]))
            .filter_map(|x| x["sidebarOrder"].as_f64())
            .fold(-1., f64::max)
            + 1.;
        json!({"id":format!("{}_{}",if list{"list"}else{"group"},Uuid::new_v4()),"createdAt":now(),"order":pos,"sidebarOrder":sidebar})
    };
    if id.is_none() || body.get("name").is_some() {
        item["name"] = label(&body["name"])?.into();
    }
    if let Some(group) = body.get("groupId") {
        if !group.is_null() {
            if id == Some(DEFAULT_LIST_ID) {
                return Err("DEFAULT_LIST".into());
            }
            find(&db["groups"], text(group))?;
        }
        set(&mut item, "groupId", group);
    }
    for k in ["order", "sidebarOrder"] {
        if let Some(v) = body.get(k) {
            if !v.is_number() {
                return Err("INVALID_ORDER".into());
            }
            item[k] = v.clone();
        }
    }
    if let Some(theme) = body.get("theme") {
        if theme.is_null() {
            remove(&mut item, "theme");
        } else {
            check(theme, &["preset", "color", "emoji", "accent"])?;
            if !item["theme"].is_object() {
                item["theme"] = json!({});
            }
            for (k, v) in theme.as_object().unwrap() {
                if !v.is_null() && !v.is_string() {
                    return Err("INVALID_THEME".into());
                }
                set(&mut item["theme"], k, v);
            }
        }
    }
    touch(&mut item, &db["deviceId"]);
    if let Some(id) = id {
        *lookup(&mut db[key], id)? = item.clone();
    } else {
        append(&mut db[key], item.clone());
    }
    Ok(item)
}
fn delete(db: &mut Value, key: &str, id: &str) -> Reply {
    if key == "lists" && id == DEFAULT_LIST_ID {
        return Err("DEFAULT_LIST".into());
    }
    let device = db["deviceId"].clone();
    let item = lookup(&mut db[key], id)?;
    item["deletedAt"] = now().into();
    touch(item, &device);
    if key == "groups" {
        for l in db["lists"]
            .as_array_mut()
            .unwrap()
            .iter_mut()
            .filter(|l| live(l) && l["groupId"] == id)
        {
            remove(l, "groupId");
            touch(l, &device);
        }
        if let Some(a) = db["settings"]
            .get_mut("collapsedGroups")
            .and_then(Value::as_array_mut)
        {
            a.retain(|v| v != id);
        }
    } else if key == "lists" {
        let mut pos = next_order(active(&db["tasks"]).filter(|t| t["listId"] == DEFAULT_LIST_ID));
        let mut moving = db["tasks"]
            .as_array_mut()
            .unwrap()
            .iter_mut()
            .filter(|t| live(t) && t["listId"] == id)
            .collect::<Vec<_>>();
        moving.sort_by(|a, b| order(a).total_cmp(&order(b)));
        for t in moving {
            t["listId"] = DEFAULT_LIST_ID.into();
            t["order"] = pos.into();
            pos += 1.;
            touch(t, &device);
        }
    }
    Ok(ok())
}
pub(super) fn apply(
    storage: &Storage,
    db: &mut Value,
    method: &str,
    route: &[&str],
    body: &Value,
    day: &str,
) -> Reply {
    let device = db["deviceId"].clone();
    match (method, route) {
        ("PATCH", ["settings"]) => config::patch(db, body),
        ("POST", ["myday", "rollover"]) => {
            domain::apply_rollover(
                db,
                day,
                body["accept"].as_bool().ok_or("INVALID_ROLLOVER")?,
                now(),
            );
            Ok(ok())
        }
        ("PATCH", ["profile"]) | ("POST" | "DELETE", ["profile", "avatar"]) => {
            let mut p = db["shared"]["profile"]["value"]
                .as_object()
                .map(|p| Value::Object(p.clone()))
                .unwrap_or_else(|| model::resolve_profile(db));
            match method {
                "PATCH" => {
                    check(body, &["name", "subtitle"])?;
                    for (k, v) in body.as_object().unwrap() {
                        if !v.is_null() && !v.is_string() {
                            return Err("INVALID_PROFILE".into());
                        }
                        set(&mut p, k, v);
                    }
                }
                "POST" => p["avatar"] = files::import(storage, body, true)?,
                _ => remove(&mut p, "avatar"),
            }
            let entry = &mut db["shared"]["profile"];
            entry["value"] = p;
            touch(entry, &device);
            Ok(ok())
        }
        ("POST", [key @ ("groups" | "lists")]) => structure(db, key, None, body),
        ("PATCH", [key @ ("groups" | "lists"), id]) => structure(db, key, Some(id), body),
        ("DELETE", [key @ ("groups" | "lists" | "tasks"), id]) => delete(db, key, id),
        ("POST", ["tasks"]) => {
            check(body, &["title", "listId", "view"])?;
            let view = body["listId"]
                .as_str()
                .filter(|id| !id.is_empty())
                .map(|id| format!("list:{id}"))
                .unwrap_or_else(|| text(&body["view"]).into());
            let task = domain::create_task(db, &view, label(&body["title"])?, day, now())
                .ok_or("INVALID_TASK")?;
            append(&mut db["tasks"], task.clone());
            Ok(task_projection(task))
        }
        ("PATCH", ["tasks", id]) => edit_task(db, id, body, day),
        ("POST", ["tasks", id, key @ ("steps" | "attachments")]) => {
            let task = lookup(&mut db["tasks"], id)?;
            let mut child = if *key == "steps" {
                if task["kind"] == "event" {
                    return Err("EVENT_STEP".into());
                }
                json!({"title":label(&body["title"])? ,"completed":false,"order":next_order(active(&task[*key]))})
            } else {
                files::import(storage, body, false)?
            };
            child["id"] = Uuid::new_v4().to_string().into();
            touch(&mut child, &device);
            append(&mut task[*key], child.clone());
            touch(task, &device);
            Ok(child)
        }
        ("PATCH", ["tasks", task_id, "steps", id])
        | ("DELETE", ["tasks", task_id, "steps" | "attachments", id]) => {
            let task = lookup(&mut db["tasks"], task_id)?;
            let child = lookup(&mut task[route[2]], id)?;
            let deleting = method == "DELETE";
            if deleting {
                child["deletedAt"] = now().into();
            } else {
                check(body, &["title", "completed", "order"])?;
                for (k, v) in body.as_object().unwrap() {
                    match k.as_str() {
                        "title" => child[k] = label(v)?.into(),
                        "completed" if v.is_boolean() => child[k] = v.clone(),
                        "order" if v.is_number() => child[k] = v.clone(),
                        _ => return Err("INVALID_STEP".into()),
                    }
                }
            }
            touch(child, &device);
            let result = if deleting { ok() } else { child.clone() };
            touch(task, &device);
            Ok(result)
        }
        _ => Err("NOT_FOUND".into()),
    }
}
