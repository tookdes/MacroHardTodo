//! Stateless projections and task factories. Date arguments are local YYYY-MM-DD;
//! timestamps are Unix milliseconds. Never store projection fields in the DB.
use crate::{cn_holidays::is_workday, model::DEFAULT_LIST_ID};
use chrono::{
    Datelike, Days, Local, Months, NaiveDate, NaiveDateTime, NaiveTime, TimeDelta, TimeZone,
    Timelike,
};
use pinyin::ToPinyin;
use serde_json::{json, Value};
use std::{
    cmp::Ordering,
    collections::{HashMap, HashSet},
};
use uuid::Uuid;

fn text(v: &Value) -> &str {
    v.as_str().unwrap_or_default()
}
fn array(v: &Value) -> &[Value] {
    v.as_array().map(Vec::as_slice).unwrap_or_default()
}
fn active(v: &Value) -> impl Iterator<Item = &Value> {
    array(v)
        .iter()
        .filter(|x| x.is_object() && x["deletedAt"].as_f64().unwrap_or_default() == 0.0)
}
fn number(v: &Value) -> f64 {
    v.as_f64().unwrap_or_default()
}
fn by_order(a: &Value, b: &Value) -> Ordering {
    number(&a["order"]).total_cmp(&number(&b["order"]))
}
fn date(s: &str) -> Option<NaiveDate> {
    (s.len() == 10).then(|| s.parse().ok()).flatten()
}
fn tomorrow(today: &str) -> Option<String> {
    Some(date(today)?.succ_opt()?.to_string())
}
fn event(t: &Value) -> bool {
    t["kind"] == "event"
}
fn scheduled(t: &Value) -> bool {
    !text(&t["dueDate"]).is_empty()
        || number(&t["reminderAt"]) != 0.0
        || !array(&t["reminders"]).is_empty()
}
fn active_on(t: &Value, day: &str) -> bool {
    let start = text(&t["startDate"]);
    let end = text(&t["dueDate"]);
    if date(start).is_none() {
        return end == day;
    }
    if date(end).is_none() {
        return start == day;
    }
    start <= day && day <= end
}
fn in_day(t: &Value, settings: &Value, day: &str, my_day: bool) -> bool {
    if event(t) {
        return settings["eventsEnabled"] != false && active_on(t, day);
    }
    t["myDay"] == day
        || (settings["showDueTodayInMyDay"] != false && active_on(t, day))
        || (my_day
            && settings["showOverdueInMyDay"] == true
            && t["completed"] != true
            && t["dueDate"]
                .as_str()
                .is_some_and(|d| !d.is_empty() && d < day))
}

/// Custom sidebar rows as {kind,id} or {kind,id,listIds}; list_default is pinned separately.
pub fn sidebar(db: &Value) -> Vec<Value> {
    let mut groups: Vec<_> = active(&db["groups"]).collect();
    groups.sort_by(|a, b| by_order(a, b).then_with(|| text(&a["id"]).cmp(text(&b["id"]))));
    let mut children: HashMap<_, Vec<&Value>> =
        groups.iter().map(|g| (text(&g["id"]), vec![])).collect();
    let mut lists: Vec<_> = active(&db["lists"])
        .filter(|l| l["id"] != DEFAULT_LIST_ID)
        .collect();
    lists.sort_by(|a, b| by_order(a, b));
    let mut top = Vec::new();
    for list in lists {
        if let Some(bucket) = children.get_mut(text(&list["groupId"])) {
            bucket.push(&list["id"]);
        } else {
            top.push((false, list));
        }
    }
    top.extend(groups.into_iter().map(|g| (true, g)));
    if top.iter().any(|(_, x)| x["sidebarOrder"].is_number()) {
        let pos = |v: &Value| v["sidebarOrder"].as_f64().unwrap_or(f64::INFINITY);
        top.sort_by(|(ga, a), (gb, b)| {
            pos(a)
                .total_cmp(&pos(b))
                .then(ga.cmp(gb))
                .then_with(|| by_order(a, b))
                .then_with(|| text(&a["id"]).cmp(text(&b["id"])))
        });
    }
    top.into_iter()
        .map(|(group, item)| {
            if group {
                json!({"kind":"group","id":item["id"],"listIds":children[text(&item["id"])]})
            } else {
                json!({"kind":"list","id":item["id"]})
            }
        })
        .collect()
}

/// Core date buckets: next5 spans days +2 through +6 inclusive.
pub fn planned_bucket(task: &Value, today: &str) -> &'static str {
    let Some(day) = date(today) else {
        return "later";
    };
    let due = date(text(&task["dueDate"]));
    if !event(task) && due.is_some_and(|d| d < day) {
        return "overdue";
    }
    if active_on(task, today) {
        return "today";
    }
    let effective = date(text(&task["startDate"])).or(due).or_else(|| {
        Some(
            Local
                .timestamp_millis_opt(task["reminderAt"].as_i64()?)
                .single()?
                .date_naive(),
        )
    });
    match effective.map(|d| (d - day).num_days()) {
        Some(..=-1) if !event(task) => "overdue",
        Some(..=0) => "today",
        Some(1) => "tomorrow",
        Some(2..=6) => "next5",
        _ => "later",
    }
}

/// Compact date grouping for the four-section phone UI.
pub fn planned_section(task: &Value, today: &str) -> &'static str {
    match planned_bucket(task, today) {
        "next5" => "later",
        key => key,
    }
}

// Only start at a syllable boundary. Punctuation and Latin text break a run.
fn pinyin_match(field: &str, token: &str) -> bool {
    if field.is_ascii() || !token.bytes().all(|c| c.is_ascii_lowercase()) {
        return false;
    }
    let mut full = String::new();
    let mut initials = String::new();
    let mut starts = Vec::new();
    for c in field.chars() {
        if let Some(p) = c.to_pinyin() {
            starts.push(full.len());
            full.push_str(p.plain());
            initials.push_str(p.first_letter());
        } else {
            full.push(' ');
            initials.push(' ');
        }
    }
    initials.contains(token) || starts.into_iter().any(|i| full[i..].starts_with(token))
}

fn matches_tokens(task: &Value, tokens: &[&str], list: &str) -> bool {
    if tokens.is_empty() {
        return true;
    }
    let fields: Vec<_> = [text(&task["title"]), text(&task["notes"]), list]
        .into_iter()
        .chain(array(&task["tags"]).iter().map(text))
        .chain(active(&task["steps"]).map(|s| text(&s["title"])))
        .chain(active(&task["attachments"]).map(|a| text(&a["name"])))
        .map(str::to_lowercase)
        .collect();
    tokens.iter().all(|token| {
        fields
            .iter()
            .any(|s| s.contains(token) || pinyin_match(s, token))
    })
}

pub fn matches_query(task: &Value, query: &str, list_name: &str) -> bool {
    matches_tokens(
        task,
        &query.to_lowercase().split_whitespace().collect::<Vec<_>>(),
        list_name,
    )
}

fn natural_cmp(a: &str, b: &str, chinese: bool) -> Ordering {
    let (mut a, mut b) = (a, b);
    while !a.is_empty() && !b.is_empty() {
        if a.as_bytes()[0].is_ascii_digit() && b.as_bytes()[0].is_ascii_digit() {
            let digits = |s: &str| s.bytes().take_while(u8::is_ascii_digit).count();
            let (x, left) = a.split_at(digits(a));
            let (y, right) = b.split_at(digits(b));
            let (x, y) = (x.trim_start_matches('0'), y.trim_start_matches('0'));
            let cmp = x.len().cmp(&y.len()).then(x.cmp(y));
            if !cmp.is_eq() {
                return cmp;
            }
            (a, b) = (left, right);
        } else {
            let x = a.chars().next().unwrap();
            let y = b.chars().next().unwrap();
            if x != y {
                return match (x.to_pinyin(), y.to_pinyin()) {
                    (Some(px), Some(py)) => px.plain().cmp(py.plain()).then(x.cmp(&y)),
                    (Some(_), None) => {
                        if chinese {
                            Ordering::Less
                        } else {
                            Ordering::Greater
                        }
                    }
                    (None, Some(_)) => {
                        if chinese {
                            Ordering::Greater
                        } else {
                            Ordering::Less
                        }
                    }
                    (None, None) => x.cmp(&y),
                };
            }
            a = &a[x.len_utf8()..];
            b = &b[y.len_utf8()..];
        }
    }
    a.len().cmp(&b.len())
}
fn sort_date(t: &Value) -> &str {
    t["startDate"]
        .as_str()
        .or(t["dueDate"].as_str())
        .unwrap_or("9999-99-99")
}
fn sort_time(t: &Value) -> &str {
    if t["isAllDay"] == true {
        return "99:99";
    }
    t["startTime"]
        .as_str()
        .or(t["dueTime"].as_str())
        .unwrap_or("99:99")
}

/// Accept smart:<name>, bare smart names, or list:<id>. Returns unmodified task
/// copies in display order, with search ANDed across fields and stable tie breaks.
pub fn tasks_for_view(db: &Value, view: &str, query: &str, today: &str) -> Vec<Value> {
    let view = view.strip_prefix("smart:").unwrap_or(view);
    let settings = &db["settings"];
    let next = tomorrow(today).unwrap_or_default();
    let query = query.to_lowercase();
    let tokens: Vec<_> = query.split_whitespace().collect();
    let mut names = HashMap::new();
    if !tokens.is_empty() {
        for l in active(&db["lists"]) {
            names.insert(text(&l["id"]), text(&l["name"]));
        }
    }
    let mut tasks: Vec<_> = active(&db["tasks"])
        .filter(|t| {
            let done = t["completed"] == true;
            if done != (view == "completed") {
                return false;
            }
            match view {
                "myday" => in_day(t, settings, today, true),
                "tomorrow" => in_day(t, settings, &next, false),
                _ if event(t) => false,
                "important" => t["importance"] == "high",
                "planned" => scheduled(t),
                "all" | "completed" => true,
                _ => t["listId"] == view.strip_prefix("list:").unwrap_or(view),
            }
        })
        .filter(|t| {
            matches_tokens(
                t,
                &tokens,
                names.get(text(&t["listId"])).copied().unwrap_or_default(),
            )
        })
        .collect();
    let key = if view.starts_with("list:") {
        view.to_string()
    } else {
        format!("smart:{view}")
    };
    let sort = text(&settings["sortBy"][key]);
    let bucket = |t: &Value| match planned_bucket(t, today) {
        "overdue" => 0,
        "today" => 1,
        "tomorrow" => 2,
        "next5" => 3,
        _ => 4,
    };
    if view == "completed" {
        tasks.sort_by(|a, b| number(&b["completedAt"]).total_cmp(&number(&a["completedAt"])));
    } else {
        tasks.sort_by(|a, b| {
            let date_order = if view == "planned" {
                sort_date(a).cmp(sort_date(b))
            } else {
                Ordering::Equal
            };
            date_order.then_with(|| by_order(a, b))
        });
        match sort {
            "due" => tasks.sort_by_key(|t| (sort_date(t), sort_time(t))),
            "added" => {
                tasks.sort_by(|a, b| number(&a["createdAt"]).total_cmp(&number(&b["createdAt"])))
            }
            "alpha" => tasks.sort_by(|a, b| {
                natural_cmp(
                    &text(&a["title"]).to_lowercase(),
                    &text(&b["title"]).to_lowercase(),
                    settings["language"] == "zh-CN",
                )
            }),
            "importance" => tasks.sort_by_key(|t| t["importance"] != "high"),
            _ => {}
        }
        if view == "planned" {
            tasks.sort_by_cached_key(|t| bucket(t));
        }
    }
    tasks.into_iter().cloned().collect()
}

/// Completed todos for the collapsible footer section of flat views (lists,
/// My Day, Tomorrow, Important), ordered by completedAt descending.
pub fn completed_tasks_for_view(db: &Value, view: &str, query: &str, today: &str) -> Vec<Value> {
    let view = view.strip_prefix("smart:").unwrap_or(view);
    if matches!(view, "planned" | "calendar" | "all" | "completed") {
        return vec![];
    }
    let settings = &db["settings"];
    let next = tomorrow(today).unwrap_or_default();
    let query = query.to_lowercase();
    let tokens: Vec<_> = query.split_whitespace().collect();
    let mut names = HashMap::new();
    if !tokens.is_empty() {
        for l in active(&db["lists"]) {
            names.insert(text(&l["id"]), text(&l["name"]));
        }
    }
    let mut tasks: Vec<_> = active(&db["tasks"])
        .filter(|t| {
            if event(t) || t["completed"] != true {
                return false;
            }
            match view {
                "myday" => in_day(t, settings, today, true),
                "tomorrow" => in_day(t, settings, &next, false),
                "important" => t["importance"] == "high",
                _ => t["listId"] == view.strip_prefix("list:").unwrap_or(view),
            }
        })
        .filter(|t| {
            matches_tokens(
                t,
                &tokens,
                names.get(text(&t["listId"])).copied().unwrap_or_default(),
            )
        })
        .collect();
    tasks.sort_by(|a, b| number(&b["completedAt"]).total_cmp(&number(&a["completedAt"])));
    tasks.into_iter().cloned().collect()
}

/// Sidebar badge counts for all six smart views and each nonempty list.
/// As in core smartCounts/listCounts, upcoming events count even for views
/// where tasks_for_view returns the todo tab only. Past events count as completed.
pub fn counts(db: &Value, today: &str) -> Value {
    let settings = &db["settings"];
    let next = tomorrow(today).unwrap_or_default();
    let mut smart = HashMap::from([
        ("myday", 0usize),
        ("tomorrow", 0),
        ("important", 0),
        ("planned", 0),
        ("all", 0),
        ("completed", 0),
    ]);
    let mut lists = HashMap::new();
    for t in active(&db["tasks"]) {
        if event(t) && settings["eventsEnabled"] == false {
            continue;
        }
        if t["completed"] != true {
            if in_day(t, settings, today, true) {
                *smart.entry("myday").or_default() += 1;
            }
            if in_day(t, settings, &next, false) {
                *smart.entry("tomorrow").or_default() += 1;
            }
        }
        let done = if event(t) {
            let Some(end) = t["dueDate"].as_str().or(t["startDate"].as_str()) else {
                continue;
            };
            end < today
        } else {
            t["completed"] == true
        };
        if done {
            *smart.entry("completed").or_default() += 1;
            continue;
        }
        *smart.entry("all").or_default() += 1;
        if event(t) || scheduled(t) {
            *smart.entry("planned").or_default() += 1;
        }
        if t["importance"] == "high" {
            *smart.entry("important").or_default() += 1;
        }
        *lists.entry(text(&t["listId"])).or_insert(0usize) += 1;
    }
    json!({"smart":smart,"lists":lists})
}

/// Eligible IDs for both prompt and auto mode, in manual order.
pub fn pending_rollover(db: &Value, today: &str) -> Vec<String> {
    let settings = &db["settings"];
    let watermark = text(&settings["myDayRolloverWatermark"]);
    if !matches!(text(&settings["myDayRollover"]), "prompt" | "auto") || watermark >= today {
        return vec![];
    }
    let mut candidates: Vec<_> = active(&db["tasks"])
        .filter(|t| {
            let day = text(&t["myDay"]);
            !event(t)
                && t["completed"] != true
                && !day.is_empty()
                && day >= watermark
                && day < today
                && !in_day(t, settings, today, true)
        })
        .collect();
    candidates.sort_by(|a, b| by_order(a, b));
    candidates
        .into_iter()
        .map(|t| text(&t["id"]).to_string())
        .collect()
}

/// Both dismiss and accept advance the local watermark. Persist even when zero
/// tasks moved (including an automatic check with no eligible tasks).
pub fn apply_rollover(db: &mut Value, today: &str, accept: bool, now: i64) -> usize {
    if !matches!(text(&db["settings"]["myDayRollover"]), "prompt" | "auto")
        || text(&db["settings"]["myDayRolloverWatermark"]) >= today
        || date(today).is_none()
    {
        return 0;
    }
    let ids: HashSet<_> = if accept {
        pending_rollover(db, today).into_iter().collect()
    } else {
        HashSet::new()
    };
    let device = db["deviceId"].clone();
    if let Some(tasks) = db["tasks"].as_array_mut() {
        for t in tasks.iter_mut().filter(|t| ids.contains(text(&t["id"]))) {
            t["myDay"] = json!(today);
            t["updatedAt"] = json!(now.max(
                t["updatedAt"]
                    .as_i64()
                    .unwrap_or_default()
                    .saturating_add(1)
            ));
            t["updatedBy"] = device.clone();
        }
    }
    db["settings"]["myDayRolloverWatermark"] = json!(today);
    ids.len()
}

/// Whitespace-delimited tokens only; do not damage user text, URLs or C#.
pub fn parse_quick(input: &str, today: &str) -> Value {
    let mut title = Vec::new();
    let mut tags = Vec::new();
    let mut result = json!({"importance":"normal"});
    for word in input.split_whitespace() {
        match word.to_ascii_lowercase().as_str() {
            "!重要" | "!important" => result["importance"] = json!("high"),
            "今天" | "today" => result["dueDate"] = json!(today),
            "明天" | "tomorrow" => result["dueDate"] = json!(tomorrow(today)),
            _ if word.starts_with('#') && word.len() > 1 => {
                let tag = &word[1..];
                if !tags.contains(&tag) {
                    tags.push(tag);
                }
            }
            _ => title.push(word),
        }
    }
    result["title"] = json!(title.join(" "));
    result["tags"] = json!(tags);
    result
}

/// Build but do not append. None means an empty title or a missing/deleted list.
pub fn create_task(db: &Value, view: &str, input: &str, today: &str, now: i64) -> Option<Value> {
    let mut task = parse_quick(input, today);
    let view = view.strip_prefix("smart:").unwrap_or(view);
    let list = view.strip_prefix("list:").unwrap_or(DEFAULT_LIST_ID);
    if task["title"] == "" || !active(&db["lists"]).any(|l| l["id"] == list) {
        return None;
    }
    let top = db["settings"]["addTasksOnTop"] != false;
    let order = active(&db["tasks"])
        .filter(|t| t["listId"] == list)
        .map(|t| number(&t["order"]))
        .reduce(if top { f64::min } else { f64::max })
        .map_or(0.0, |n| if top { n - 1.0 } else { n + 1.0 });
    let mut base = json!({"id":format!("task_{}",Uuid::new_v4()),"listId":list,"kind":"todo","completed":false,
        "createdAt":now,"updatedAt":now,"updatedBy":db["deviceId"],"isAllDay":true,"myDay":null,"steps":[],
        "order":if order.fract()==0.0 {json!(order as i64)} else {json!(order)}});
    match view {
        "myday" => base["myDay"] = json!(today),
        "tomorrow" => base["myDay"] = json!(tomorrow(today)?),
        "important" => task["importance"] = json!("high"),
        "planned" if task["dueDate"].is_null() => task["dueDate"] = json!(today),
        _ => {}
    }
    base.as_object_mut()?.append(task.as_object_mut()?);
    Some(base)
}

fn occurrence_index(rule: &Value) -> u64 {
    rule["occurrenceIndex"].as_u64().unwrap_or(1)
}

/// Weekly intervals count from Sunday, independently of UI weekStartsOn.
/// anchorMonth is zero-based, like JS Date.getMonth(). End date is inclusive.
pub fn next_occurrence(current: &str, rule: &Value) -> Option<String> {
    let start = date(current)?;
    let interval = number(&rule["interval"]).floor().max(1.0) as u64;
    let total = rule["totalOccurrences"].as_u64().unwrap_or_default();
    if total > 0 && occurrence_index(rule) >= total {
        return None;
    }
    let next = match text(&rule["freq"]) {
        "daily" => start.checked_add_days(Days::new(interval))?,
        "weekly" => {
            let days = array(&rule["byWeekday"]);
            let weekday = start.weekday().num_days_from_sunday() as u64;
            let limit = interval.saturating_mul(7 * 53).min(3660);
            let delta = (1..=limit).find(|i| {
                let offset = weekday + i;
                let dow = offset % 7;
                (offset / 7).is_multiple_of(interval)
                    && if days.is_empty() {
                        dow == weekday
                    } else {
                        days.iter().any(|d| d.as_u64() == Some(dow))
                    }
            })?;
            start.checked_add_days(Days::new(delta))?
        }
        "monthly" | "yearly" => {
            let day = rule["anchorDay"]
                .as_u64()
                .unwrap_or(start.day() as u64)
                .clamp(1, 31) as u32;
            let first = start.with_day(1)?;
            let target = if rule["freq"] == "monthly" {
                first.checked_add_months(Months::new(interval.try_into().ok()?))?
            } else {
                let month = rule["anchorMonth"]
                    .as_u64()
                    .unwrap_or(start.month0() as u64);
                let year = start.year().checked_add(interval.try_into().ok()?)?;
                first.with_year(year)?.with_month0(month.try_into().ok()?)?
            };
            let last = target.checked_add_months(Months::new(1))?.pred_opt()?.day();
            target.with_day(day.min(last))?
        }
        "cn_workday" => {
            let limit = interval.saturating_mul(14).saturating_add(366).min(3660);
            if interval > limit {
                return None;
            }
            start
                .iter_days()
                .skip(1)
                .take(limit as usize)
                .filter(|d| is_workday(*d))
                .nth(interval as usize - 1)?
        }
        _ => return None,
    }
    .to_string();
    let end = text(&rule["endDate"]);
    (next.len() == 10 && (end.is_empty() || next.as_str() <= end)).then_some(next)
}

pub fn next_date_for_task(task: &Value, today: &str) -> Option<String> {
    let rule = &task["recurrence"];
    let anchor = if rule["basis"] == "completion" {
        today
    } else {
        task["startDate"]
            .as_str()
            .or(task["dueDate"].as_str())
            .unwrap_or(today)
    };
    next_occurrence(anchor, rule)
}

// Date.setDate retains local wall time across DST. For a gap, interpret the
// nonexistent time with the pre-transition offset; for a fold take the first.
fn local_ms(dt: NaiveDateTime) -> Option<i64> {
    if let Some(local) = Local.from_local_datetime(&dt).earliest() {
        return Some(local.timestamp_millis());
    }
    let before = dt.checked_sub_signed(TimeDelta::days(1))?;
    Some(
        dt.and_local_timezone(*Local.from_local_datetime(&before).earliest()?.offset())
            .single()?
            .timestamp_millis(),
    )
}
fn shift_reminder(ms: i64, delta: TimeDelta, legacy: bool) -> Option<i64> {
    let mut dt = Local
        .timestamp_millis_opt(ms)
        .single()?
        .naive_local()
        .checked_add_signed(delta)?;
    if legacy {
        dt = dt.with_second(0)?.with_nanosecond(0)?;
    }
    local_ms(dt)
}
fn resolve_reminder(task: &Value, r: &Value) -> Option<i64> {
    if r["kind"] == "absolute" {
        return r["at"].as_i64();
    }
    let (anchor, key) = if let Some(start) = date(text(&task["startDate"])) {
        (start, "startTime")
    } else {
        (date(text(&task["dueDate"]))?, "dueTime")
    };
    let parse_time = |v: &Value| NaiveTime::parse_from_str(text(v), "%H:%M").ok();
    match text(&r["kind"]) {
        "dayOffset" => {
            let day = anchor.checked_add_signed(TimeDelta::try_days(r["days"].as_i64()?)?)?;
            local_ms(day.and_time(parse_time(&r["time"])?))
        }
        "offset" => {
            let time = if task["isAllDay"] == true {
                None
            } else {
                parse_time(&task[key])
            };
            let ms = local_ms(anchor.and_time(time.or_else(|| NaiveTime::from_hms_opt(9, 0, 0))?))?;
            ms.checked_add(r["minutes"].as_i64()?.checked_mul(60_000)?)
        }
        _ => None,
    }
}
/// Earliest future reminder, falling back to earliest overall, then legacy
/// reminderAt only when there is no multi-reminder array.
pub fn primary_reminder_at(task: &Value, now: i64) -> Option<i64> {
    let reminders = array(&task["reminders"]);
    if reminders.is_empty() {
        return task["reminderAt"].as_i64();
    }
    reminders
        .iter()
        .filter_map(|r| resolve_reminder(task, r))
        .min_by_key(|&ts| (ts <= now, ts))
}

/// Called on the incomplete -> complete edge. No mutation. Skip events,
/// exhausted rules and an already-active series occurrence in this snapshot.
pub fn build_next_task(db: &Value, task: &Value, today: &str, now: i64) -> Option<Value> {
    if event(task) || number(&task["deletedAt"]) != 0.0 {
        return None;
    }
    let iso = next_date_for_task(task, today)?;
    let anchor = date(&iso)?;
    let series = task["seriesId"].as_str().or(task["id"].as_str())?;
    let key = format!("{series}:{iso}");
    if active(&db["tasks"]).any(|t| t["occurrenceKey"] == key) {
        return None;
    }
    let start = date(text(&task["startDate"]));
    let due = date(text(&task["dueDate"]));
    let delta = anchor - start.or(due).unwrap_or(anchor);
    let span = start
        .zip(due)
        .map(|(s, d)| (d - s).num_days().max(0))
        .unwrap_or(0);
    let mut next = task.clone();
    for field in [
        "completedAt",
        "timeblock",
        "sourceId",
        "reminderAt",
        "startDate",
    ] {
        next.as_object_mut()?.remove(field);
    }
    next["id"] = json!(format!("task_{}", Uuid::new_v4()));
    next["completed"] = json!(false);
    next["myDay"] = Value::Null;
    next["createdAt"] = json!(now);
    next["updatedAt"] = json!(now);
    next["updatedBy"] = db["deviceId"].clone();
    if start.is_some() {
        next["startDate"] = json!(iso);
    }
    next["dueDate"] = json!(anchor.checked_add_days(Days::new(span as u64))?.to_string());
    next["seriesId"] = json!(series);
    next["occurrenceKey"] = json!(key);
    next["recurrence"]["occurrenceIndex"] =
        json!(occurrence_index(&task["recurrence"]).checked_add(1)?);
    let mut steps = Vec::new();
    for (index, old) in array(&task["steps"]).iter().enumerate() {
        let mut s = old.clone();
        s.as_object_mut()?.remove("deletedAt");
        s["id"] = json!(format!("step_{}", Uuid::new_v4()));
        s["completed"] = json!(false);
        s["updatedAt"] = json!(now);
        s["updatedBy"] = db["deviceId"].clone();
        if s["order"].is_null() {
            s["order"] = json!(index);
        }
        steps.push(s);
    }
    next["steps"] = Value::Array(steps);
    let primary = if !array(&next["reminders"]).is_empty() {
        for r in next["reminders"].as_array_mut()? {
            if r["kind"] == "absolute" {
                if let Some(shifted) = r["at"]
                    .as_i64()
                    .and_then(|ms| shift_reminder(ms, delta, false))
                {
                    r["at"] = json!(shifted);
                }
            }
        }
        primary_reminder_at(&next, now)
    } else {
        next.as_object_mut()?.remove("reminders");
        task["reminderAt"]
            .as_i64()
            .filter(|&ms| ms != 0)
            .and_then(|ms| shift_reminder(ms, delta, true))
    };
    if let Some(at) = primary {
        next["reminderAt"] = json!(at);
    }
    Some(next)
}

#[cfg(test)]
mod tests {
    use super::*;
    const TODAY: &str = "2026-02-13";
    fn ids(db: &Value, view: &str) -> Vec<String> {
        tasks_for_view(db, view, "", TODAY)
            .iter()
            .map(|t| text(&t["id"]).to_owned())
            .collect()
    }
    fn at(iso: &str, time: &str) -> i64 {
        local_ms(date(iso).unwrap().and_time(time.parse().unwrap())).unwrap()
    }
    #[test]
    fn smart_views_include_only_live_tasks_and_active_events() {
        let mut db = json!({"tasks":[
            {"id":"past","dueDate":"2026-02-11","listId":"a","order":2},
            {"id":"star","importance":"high","myDay":TODAY,"order":1,"listId":"a"},
            {"id":"due","dueDate":TODAY,"order":3},
            {"id":"event","kind":"event","importance":"high","startDate":"2026-02-12","dueDate":"2026-02-14"},
            {"id":"next","myDay":"2026-02-14","order":4},
            {"id":"reminder","reminders":[{"kind":"offset","minutes":30}],"order":5},
            {"id":"done","completed":true,"completedAt":2,"myDay":TODAY},
            {"id":"recent","completed":true,"completedAt":3},
            {"id":"gone","deletedAt":1,"importance":"high"}
        ]});
        assert_eq!(ids(&db, "smart:myday"), ["event", "star", "due"]);
        assert_eq!(ids(&db, "tomorrow"), ["event", "next"]);
        assert_eq!(ids(&db, "important"), ["star"]);
        assert_eq!(ids(&db, "planned"), ["past", "due", "reminder"]);
        assert_eq!(ids(&db, "all"), ["star", "past", "due", "next", "reminder"]);
        assert_eq!(ids(&db, "completed"), ["recent", "done"]);
        assert_eq!(ids(&db, "list:a"), ["star", "past"]);
        let badges = counts(&db, TODAY);
        assert_eq!(
            badges["smart"],
            json!({"myday":3,"tomorrow":2,"important":2,"planned":4,"all":6,"completed":2})
        );
        assert_eq!(badges["lists"]["a"], 2);
        db["settings"] =
            json!({"eventsEnabled":false,"showDueTodayInMyDay":false,"showOverdueInMyDay":true});
        assert_eq!(ids(&db, "myday"), ["star", "past"]);
        assert_eq!(ids(&db, "tomorrow"), ["next"]);
    }
    #[test]
    fn completed_footer_matches_core_rules_and_order() {
        let done_ids = |db: &Value, view: &str, query: &str| -> Vec<String> {
            completed_tasks_for_view(db, view, query, TODAY)
                .iter()
                .map(|t| text(&t["id"]).to_owned())
                .collect()
        };
        let mut db = json!({
            "lists":[{"id":"a","name":"Work"}],
            "tasks":[
                {"id":"early","listId":"a","title":"Alpha","completed":true,"completedAt":10},
                {"id":"late","listId":"a","title":"Beta","completed":true,"completedAt":20,"importance":"high"},
                {"id":"live","listId":"a","title":"Open"},
                {"id":"myday","listId":"b","title":"Today done","completed":true,"completedAt":15,"myDay":TODAY},
                {"id":"due_today","listId":"b","title":"Due today","completed":true,"completedAt":12,"dueDate":TODAY},
                {"id":"overdue","listId":"b","title":"Late done","completed":true,"completedAt":25,"dueDate":"2026-02-10"},
                {"id":"tom","listId":"b","title":"Tomorrow done","completed":true,"completedAt":18,"myDay":"2026-02-14"},
                {"id":"ev","listId":"a","kind":"event","completed":true,"completedAt":99,"startDate":TODAY,"dueDate":TODAY}
            ],
            "settings":{"showDueTodayInMyDay":true,"showOverdueInMyDay":true}
        });
        assert_eq!(done_ids(&db, "list:a", ""), ["late", "early"]);
        assert_eq!(done_ids(&db, "list:a", "alpha"), ["early"]);
        assert_eq!(done_ids(&db, "smart:myday", ""), ["myday", "due_today"]);
        assert_eq!(done_ids(&db, "tomorrow", ""), ["tom"]);
        assert_eq!(done_ids(&db, "important", ""), ["late"]);
        for view in ["planned", "calendar", "all", "completed"] {
            assert!(done_ids(&db, view, "").is_empty(), "{view}");
        }
        db["settings"]["showDueTodayInMyDay"] = json!(false);
        assert_eq!(done_ids(&db, "myday", ""), ["myday"]);
    }
    #[test]
    fn planned_local_dates_and_boundaries() {
        for (day, key) in [
            (12, "overdue"),
            (13, "today"),
            (14, "tomorrow"),
            (15, "next5"),
            (19, "next5"),
            (20, "later"),
        ] {
            let task = json!({"reminderAt":at(&format!("2026-02-{day}"),"00:01:00")});
            assert_eq!(planned_bucket(&task, TODAY), key);
            assert_eq!(
                planned_section(&task, TODAY),
                if key == "next5" { "later" } else { key }
            );
        }
        assert_eq!(
            planned_bucket(
                &json!({"startDate":"2026-02-12","dueDate":"2026-02-22"}),
                TODAY
            ),
            "today"
        );
    }
    #[test]
    fn sidebar_mixed_and_legacy_order_and_orphans() {
        let mut db = json!({"groups":[{"id":"g"},{"id":"d","deletedAt":1}],"lists":[
            {"id":DEFAULT_LIST_ID},{"id":"x","groupId":"d"},{"id":"b","groupId":"g","order":3},
            {"id":"a","groupId":"g","order":2},{"id":"y","deletedAt":1}]});
        let list = json!({"kind":"list","id":"x"});
        let group = json!({"kind":"group","id":"g","listIds":["a","b"]});
        assert_eq!(sidebar(&db), [list.clone(), group.clone()]);
        db["groups"][0]["sidebarOrder"] = json!(1);
        assert_eq!(sidebar(&db), [group, list]);
    }
    #[test]
    fn stable_per_view_sorts() {
        let mut db = json!({"tasks":[
            {"id":"a","title":"苹果10","createdAt":1,"order":2,"dueDate":TODAY},
            {"id":"b","title":"橙子","createdAt":2,"order":1,"dueDate":TODAY,"dueTime":"09:00"},
            {"id":"c","title":"苹果2","importance":"high","createdAt":3,"order":3}
        ]});
        for (sort, want) in [
            ("manual", ["b", "a", "c"]),
            ("due", ["b", "a", "c"]),
            ("alpha", ["b", "c", "a"]),
            ("added", ["a", "b", "c"]),
            ("importance", ["c", "b", "a"]),
        ] {
            db["settings"]["sortBy"]["smart:all"] = json!(sort);
            assert_eq!(ids(&db, "all"), want);
        }
    }
    #[test]
    fn tokens_match_across_active_fields_and_pinyin() {
        let task = json!({"title":"杭州架构师峰会","notes":"准备产品需求评审资料","tags":["Work"],
            "attachments":[{"name":"plan.pdf"},{"name":"old.pdf","deletedAt":2}],
            "steps":[{"title":"Draft"},{"title":"removed","deletedAt":1}]});
        assert!(matches_query(
            &task,
            "hangzhou hzjgs xqps DRAFT pdf cpyf work",
            "产品研发"
        ));
        assert!(!matches_query(&task, "old", ""));
        assert!(!matches_query(&task, "removed", ""));
        assert!(!matches_query(&task, "bj", ""));
    }
    #[test]
    fn quick_creation_context_tags_order_and_empty_titles() {
        let mut db = crate::model::new_db();
        let task = create_task(&db, "myday", " C#  !重要 明天 #同步 #同步 #A", TODAY, 42).unwrap();
        assert_eq!(task["title"], "C#");
        assert_eq!(task["importance"], "high");
        assert_eq!(task["myDay"], TODAY);
        assert_eq!(task["dueDate"], "2026-02-14");
        assert_eq!(task["tags"], json!(["同步", "A"]));
        db["tasks"] = json!([task]);
        assert_eq!(
            create_task(&db, "tomorrow", "Test 今天", TODAY, 43).unwrap()["order"],
            -1
        );
        db["settings"]["addTasksOnTop"] = json!(false);
        let planned = create_task(&db, "smart:planned", "Review", TODAY, 44).unwrap();
        assert_eq!(planned["dueDate"], TODAY);
        assert_eq!(planned["order"], 1);
        assert!(create_task(&db, "all", "!important today #only", TODAY, 0).is_none());
        assert!(create_task(&db, "list:absent", "Task", TODAY, 0).is_none());
    }
    #[test]
    fn rollover_respects_watermark_and_is_idempotent() {
        let mut db = json!({"deviceId":"phone","settings":{"myDayRolloverWatermark":"2026-02-09"},"tasks":[
            {"id":"old","myDay":"2026-02-08"},{"id":"carry","myDay":"2026-02-09","ext":1},
            {"id":"done","completed":true,"myDay":"2026-02-10"},{"id":"due","myDay":"2026-02-11","dueDate":TODAY},
            {"id":"event","myDay":"2026-02-10","kind":"event"}]});
        assert!(pending_rollover(&db, TODAY).is_empty());
        db["settings"]["myDayRollover"] = json!("prompt");
        assert_eq!(pending_rollover(&db, TODAY), ["carry"]);
        let mut dismissed = db.clone();
        assert_eq!(apply_rollover(&mut dismissed, TODAY, false, 9), 0);
        assert_eq!(db["tasks"], dismissed["tasks"]);
        assert!(pending_rollover(&dismissed, TODAY).is_empty());
        db["settings"]["myDayRollover"] = json!("auto");
        assert_eq!(apply_rollover(&mut db, TODAY, true, 9), 1);
        assert_eq!(
            db["tasks"][1],
            json!({"id":"carry","myDay":TODAY,"updatedAt":9,"updatedBy":"phone","ext":1})
        );
        assert_eq!(apply_rollover(&mut db, TODAY, true, 10), 0);
    }
    #[test]
    fn all_frequencies_anchors_and_limits() {
        for (day, rule, expected) in [
            (
                TODAY,
                json!({"freq":"daily","interval":2.9,"endDate":"2026-02-15"}),
                "2026-02-15",
            ),
            (TODAY, json!({"freq":"weekly","interval":2}), "2026-02-27"),
            (
                TODAY,
                json!({"freq":"weekly","interval":2,"byWeekday":[1,3]}),
                "2026-02-23",
            ),
            (
                "2026-02-09",
                json!({"freq":"weekly","interval":2,"byWeekday":[1,3]}),
                "2026-02-11",
            ),
            ("2024-01-31", json!({"freq":"monthly"}), "2024-02-29"),
            (
                "2024-02-29",
                json!({"freq":"monthly","anchorDay":31}),
                "2024-03-31",
            ),
            ("2024-02-29", json!({"freq":"yearly"}), "2025-02-28"),
            (
                "2027-04-01",
                json!({"freq":"yearly","anchorMonth":1,"anchorDay":29}),
                "2028-02-29",
            ),
            (TODAY, json!({"freq":"cn_workday"}), "2026-02-14"),
            (
                TODAY,
                json!({"freq":"cn_workday","interval":2}),
                "2026-02-24",
            ),
        ] {
            assert_eq!(next_occurrence(day, &rule).as_deref(), Some(expected));
        }
        for rule in [
            json!({"freq":"daily","totalOccurrences":1}),
            json!({"freq":"daily","endDate":TODAY}),
            json!({"freq":"weekly","byWeekday":[9]}),
            json!({"freq":"other"}),
        ] {
            assert!(next_occurrence(TODAY, &rule).is_none());
        }
    }
    #[test]
    fn next_instance_resets_progress_preserves_nested_extensions_and_dedupes() {
        let mut db = json!({"deviceId":"dev","tasks":[]});
        let task = json!({"id":"t","seriesId":"series","startDate":"2026-02-10","startTime":"10:00","dueDate":"2026-02-12",
            "myDay":TODAY,"timeblock":{},"sourceId":"s","completed":true,"completedAt":1,"order":5,"extra":{"x":1},
            "steps":[{"id":"old","completed":true,"title":"step","order":8,"extra":7}],"attachments":[{"id":"att"}],
            "recurrence":{"freq":"daily","basis":"completion","occurrenceIndex":2,"extra":true},
            "reminders":[{"kind":"absolute","at":at("2026-02-10","11:00:33"),"extra":true},
                {"kind":"dayOffset","days":-1,"time":"08:00"},{"kind":"offset","minutes":-15}]});
        let now = at(TODAY, "12:00:00");
        let next = build_next_task(&db, &task, TODAY, now).unwrap();
        assert_eq!(next["startDate"], "2026-02-14");
        assert_eq!(next["dueDate"], "2026-02-16");
        assert_eq!(next["occurrenceKey"], "series:2026-02-14");
        assert_eq!(next["recurrence"]["occurrenceIndex"], 3);
        assert_eq!(next["recurrence"]["extra"], true);
        assert_ne!(next["id"], task["id"]);
        for field in ["completedAt", "sourceId", "timeblock"] {
            assert!(next.get(field).is_none());
        }
        for field in ["attachments", "extra", "order"] {
            assert_eq!(next[field], task[field]);
        }
        assert_eq!(next["steps"][0]["extra"], 7);
        assert_ne!(next["steps"][0]["id"], "old");
        assert_eq!(next["steps"][0]["completed"], false);
        assert_eq!(next["reminders"][0]["extra"], true);
        assert_eq!(next["reminders"][0]["at"], at("2026-02-14", "11:00:33"));
        assert_eq!(next["reminderAt"], at("2026-02-14", "09:45:00"));
        assert_eq!(
            primary_reminder_at(&next, i64::MAX),
            Some(at(TODAY, "08:00:00"))
        );
        db["tasks"] = json!([next]);
        assert!(build_next_task(&db, &task, TODAY, now).is_none());
        db["tasks"][0]["deletedAt"] = json!(1);
        assert!(build_next_task(&db, &task, TODAY, now).is_some());
    }
    #[test]
    fn legacy_reminder_retains_day_offset_and_minutes() {
        let mut task = json!({"id":"t","dueDate":"2026-02-10","recurrence":{"freq":"weekly"},"reminderAt":at("2026-02-09","20:01:42")});
        let db = json!({"deviceId":"dev"});
        let next = build_next_task(&db, &task, TODAY, 0).unwrap();
        assert_eq!(next["dueDate"], "2026-02-17");
        assert_eq!(next["reminderAt"], at("2026-02-16", "20:01:00"));
        task["kind"] = json!("event");
        assert!(build_next_task(&db, &task, TODAY, 0).is_none());
    }
}
