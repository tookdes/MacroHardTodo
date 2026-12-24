//! Local JSON bridge. Requests mutate a private candidate and publish it only after save.
use crate::{
    domain, logging,
    merge::merge_db,
    model::{self, DEFAULT_LIST_ID},
    storage::Storage,
    webdav,
};
use chrono::Local;
use serde_json::{json, Value};
use std::{
    sync::{mpsc, Arc, Mutex, MutexGuard},
    thread,
    time::{Duration, Instant},
};
use url::Url;
use uuid::Uuid;

mod config;
mod files;
mod mutations;
#[cfg(test)]
mod tests;

type Reply = Result<Value, String>;
#[derive(Clone)]
pub struct Api(Arc<Inner>);
struct Inner {
    storage: Storage,
    state: Mutex<State>,
    sync_gate: Mutex<()>,
    changes: mpsc::Sender<u64>,
}
struct State {
    db: Value,
    secrets: Value,
    seq: u64,
    generation: u64,
    day: String,
    running: bool,
    message: String,
    error: String,
    avatar_attempt: Option<(String, Instant)>,
}
fn now() -> i64 {
    Local::now().timestamp_millis()
}
fn today() -> String {
    Local::now().date_naive().to_string()
}
fn text(v: &Value) -> &str {
    v.as_str().unwrap_or_default()
}
fn rows(v: &Value) -> &[Value] {
    v.as_array().map(Vec::as_slice).unwrap_or_default()
}
fn live(v: &Value) -> bool {
    v["deletedAt"].as_f64().unwrap_or_default() == 0.0
}
fn active(v: &Value) -> impl Iterator<Item = &Value> {
    rows(v).iter().filter(|v| live(v))
}
fn find<'a>(v: &'a Value, id: &str) -> Result<&'a Value, String> {
    active(v)
        .find(|x| x["id"] == id)
        .ok_or_else(|| "NOT_FOUND".into())
}
fn ok() -> Value {
    json!({"ok":true})
}
fn task_projection(mut task: Value) -> Value {
    for key in ["steps", "attachments"] {
        if let Some(a) = task.get_mut(key).and_then(Value::as_array_mut) {
            a.retain(live)
        } else {
            task[key] = json!([])
        }
    }
    task
}
fn lists(db: &Value, counts: &Value) -> Vec<Value> {
    active(&db["lists"])
        .cloned()
        .map(|mut l| {
            l["count"] = json!(counts["lists"][text(&l["id"])].as_u64().unwrap_or_default());
            l
        })
        .collect()
}
const SMART: [&str; 6] = [
    "myday",
    "tomorrow",
    "important",
    "planned",
    "all",
    "completed",
];
impl Api {
    pub fn new(storage: Storage) -> Result<Self, String> {
        let db = storage.load()?;
        let secrets = config::load(&storage, &db)?;
        let (changes, rx) = mpsc::channel();
        let inner = Arc::new(Inner {
            storage,
            changes,
            sync_gate: Mutex::new(()),
            state: Mutex::new(State {
                db,
                secrets,
                seq: 1,
                generation: 0,
                day: today(),
                running: false,
                message: String::new(),
                error: String::new(),
                avatar_attempt: None,
            }),
        });
        // A single sleeper per bridge. Dropping the last API handle disconnects it.
        let weak = Arc::downgrade(&inner);
        thread::Builder::new()
            .name("auto-sync".into())
            .spawn(move || {
                while let Ok(mut generation) = rx.recv() {
                    while let Ok(next) = rx.recv_timeout(Duration::from_millis(800)) {
                        generation = next;
                    }
                    let Some(inner) = weak.upgrade() else { break };
                    if let Err(e) = Api(inner.clone()).sync(false, Some(generation)) {
                        logging::warn(inner.storage.root(), "rust.sync", &e);
                    }
                }
            })
            .map_err(|_| "WORKER_FAILED")?;
        Ok(Self(inner))
    }
    fn lock(&self) -> Result<MutexGuard<'_, State>, String> {
        self.0.state.lock().map_err(|_| "STATE_LOCK".into())
    }
    fn commit(&self, s: &mut State, db: Value, schedule: bool) -> Result<(), String> {
        self.0.storage.save(&db)?;
        s.db = db;
        s.seq += 1;
        if schedule && config::auto(&s.db) && self.0.changes.send(s.generation).is_err() {
            logging::warn(self.0.storage.root(), "rust.sync", "Auto-sync unavailable");
        }
        Ok(())
    }
    pub fn seed_demo(&self) -> Result<(), String> {
        let mut s = self.lock()?;
        if !rows(&s.db["tasks"]).is_empty() {
            return Ok(());
        }
        let mut db = s.db.clone();
        for (view, title) in [
            ("myday", "Explore MacroHard Todo !important #demo"),
            ("tomorrow", "Plan tomorrow"),
            ("planned", "Review notes today"),
        ] {
            let t = domain::create_task(&db, view, title, &today(), now()).ok_or("INVALID_TASK")?;
            db["tasks"].as_array_mut().unwrap().push(t);
        }
        self.commit(&mut s, db, false)
    }
    pub fn dispatch(&self, method: &str, target: &str, body: Value) -> Result<Value, String> {
        let (path, query) = target.split_once('?').unwrap_or((target, ""));
        let parts = path
            .strip_prefix('/')
            .ok_or("NOT_FOUND")?
            .split('/')
            .map(|p| percent_encoding::percent_decode_str(p).decode_utf8())
            .collect::<Result<Vec<_>, _>>()
            .map_err(|_| "INVALID_PATH")?;
        let parts: Vec<&str> = parts.iter().map(|s| s.as_ref()).collect();
        let route = parts.as_slice();
        match (method, route) {
            ("POST", ["sync", "run"]) => return self.sync(false, None),
            ("POST", ["sync", "test"]) => return self.sync(true, None),
            ("POST", ["tasks", task, "attachments", id, "open"]) => return self.open(task, id),
            _ => {}
        }
        let day = today();
        let mut s = self.lock()?;
        if s.day != day {
            s.day = day.clone();
            s.seq += 1;
        }
        if s.db["settings"]["myDayRollover"] == "auto"
            && text(&s.db["settings"]["myDayRolloverWatermark"]) < day.as_str()
        {
            let mut db = s.db.clone();
            let moved = domain::apply_rollover(&mut db, &day, true, now());
            self.commit(&mut s, db, moved > 0)?;
        }
        let db = &s.db;
        match (method, route) {
            ("GET", ["state"]) => self.state(&mut s),
            ("GET", ["settings"]) => Ok(config::settings(db)),
            ("GET", ["sync", "config"]) => Ok(config::projection(db, &s.secrets)),
            ("PUT", ["sync", "config"]) => self.configure(&mut s, &body),
            ("GET", ["lists"]) => Ok(Value::Array(lists(db, &domain::counts(db, &day)))),
            ("GET", ["groups"]) => Ok(json!(active(&db["groups"]).collect::<Vec<_>>())),
            // The All smart list excludes events, but alarms must cover future events too.
            ("GET", ["reminders"]) => Ok(Value::Array(
                active(&db["tasks"])
                    .filter(|t| t["completed"] != true)
                    .filter(|t| t["kind"] != "event" || db["settings"]["eventsEnabled"] != false)
                    .filter(|t| !rows(&t["reminders"]).is_empty() || t["reminderAt"].is_number())
                    .map(|t| {
                        json!({"title":t["title"],"reminderAt":t["reminderAt"],"reminders":t["reminders"],
                            "startDate":t["startDate"],"startTime":t["startTime"],"dueDate":t["dueDate"],
                            "dueTime":t["dueTime"],"isAllDay":t["isAllDay"]})
                    })
                    .collect(),
            )),
            ("GET", ["tasks", id]) => Ok(task_projection(find(&db["tasks"], id)?.clone())),
            ("GET", ["tasks"]) => {
                let args = url::form_urlencoded::parse(query.as_bytes())
                    .collect::<std::collections::HashMap<_, _>>();
                let arg = |k: &str| args.get(k).map(|v| v.as_ref()).unwrap_or("");
                let view = if !arg("list").is_empty() {
                    format!("list:{}", arg("list"))
                } else if arg("view").is_empty() {
                    "all".into()
                } else {
                    arg("view").to_owned()
                };
                let mut tasks = domain::tasks_for_view(db, &view, arg("q"), &day);
                if matches!(arg("includeCompleted"), "1" | "true") {
                    tasks.extend(domain::completed_tasks_for_view(db, &view, arg("q"), &day));
                }
                Ok(Value::Array(
                    tasks
                        .into_iter()
                        .map(|mut t| {
                            if view == "planned" {
                                t["plannedGroup"] = domain::planned_section(&t, &day).into();
                            }
                            task_projection(t)
                        })
                        .collect(),
                ))
            }
            _ => {
                let mut next = db.clone();
                let result =
                    mutations::apply(&self.0.storage, &mut next, method, route, &body, &day)?;
                self.commit(&mut s, next, route != ["settings"])?;
                Ok(result)
            }
        }
    }
    fn state(&self, s: &mut State) -> Reply {
        let profile = self.profile(s);
        let db = &s.db;
        let counts = domain::counts(db, &s.day);
        Ok(json!({
            "seq":s.seq, "profile":profile, "smartCounts":counts["smart"],
            "groups":active(&db["groups"]).collect::<Vec<_>>(), "lists":lists(db,&counts),
            "sidebar":domain::sidebar(db), "settings":config::settings(db),
            "sync":{"running":s.running,"message":s.message,"error":s.error},
            "pendingRolloverCount":domain::pending_rollover(db,&s.day).len(),
            "warning":self.0.storage.recovery_warning()
        }))
    }
    fn sync(&self, test: bool, auto: Option<u64>) -> Reply {
        // A queued manual request must not run against a different account.
        let requested = match auto {
            Some(g) => g,
            None => self.lock()?.generation,
        };
        let _guard = self.0.sync_gate.lock().map_err(|_| "SYNC_LOCK")?;
        let (snapshot, mut secrets, generation) = {
            let mut s = self.lock()?;
            if requested != s.generation {
                return Err("CONFIG_CHANGED".into());
            }
            if auto.is_some() && !config::auto(&s.db) {
                return Ok(ok());
            }
            s.running = true;
            s.message.clear();
            s.error.clear();
            s.seq += 1;
            (s.db.clone(), s.secrets.clone(), s.generation)
        };
        let result = if test {
            webdav::test_connection(&snapshot, &secrets).map(|_| None)
        } else {
            webdav::sync_with_peer(&snapshot, &mut secrets, &self.0.storage).map(Some)
        };
        let mut s = self.lock()?;
        s.running = false;
        s.seq += 1;
        if generation != s.generation {
            return Err("CONFIG_CHANGED".into());
        }
        let result = result.and_then(|outcome| {
            if let Some((merged, peer)) = outcome {
                let mut db = if s.db == snapshot {
                    merged
                } else if let Some(remote) = peer {
                    // The outgoing merge may already have purged a winning deletion.
                    merge_db(&s.db, &remote, now())
                } else {
                    s.db.clone()
                };
                db["settings"]["lastSyncAt"] = now().into();
                self.commit(&mut s, db, false)?;
                self.0.storage.save_secrets(&secrets)?;
                s.secrets = secrets;
                s.avatar_attempt = None;
            }
            Ok(ok())
        });
        match &result {
            Ok(_) => s.message = if test { "CONNECTED" } else { "SYNCED" }.into(),
            Err(e) => s.error = e.clone(),
        }
        result
    }
}
