use super::*;

const FLAGS: &[&str] = &[
    "reminderEnabled",
    "addTasksOnTop",
    "moveStarredToTop",
    "playCompletionSound",
    "confirmBeforeDelete",
    "showListAccentDots",
    "showDueTodayInMyDay",
    "showOverdueInMyDay",
    "eventsEnabled",
    "autoHideEmptySmartLists",
    "hapticsEnabled",
];
const PRIVATE: [&str; 2] = ["webdavPassword", "webdavPassphrase"];
const URL: &str = "webdavUrl";
const USER: &str = "webdavUser";
const INSECURE: &str = "webdavAllowInsecure";
const ENCRYPT: &str = "webdavEncrypt";
const AUTO: &str = "webdavAutoSyncOnChange";

pub(super) fn settings(db: &Value) -> Value {
    let src = &db["settings"];
    let mut out = json!({"theme":"system","language":"system","myDayRollover":"off","collapsedGroups":[],"collapsedSections":{},"smartListVisibility":{},"sortBy":{}});
    for key in FLAGS.iter().copied().chain([
        "theme",
        "language",
        "myDayRollover",
        "weekStartsOn",
        "collapsedGroups",
        "collapsedSections",
        "smartListVisibility",
        "sortBy",
        "lastSyncAt",
        URL,
        USER,
        ENCRYPT,
        AUTO,
    ]) {
        if !src[key].is_null() {
            out[key] = src[key].clone();
        }
    }
    out
}
pub(super) fn patch(db: &mut Value, body: &Value) -> Reply {
    let dst = &mut db["settings"];
    for (key, value) in body.as_object().ok_or("INVALID_SETTINGS")? {
        let valid = match key.as_str() {
            "language" => matches!(text(value), "system" | "zh-CN" | "en"),
            "theme" => matches!(text(value), "system" | "light" | "dark"),
            "myDayRollover" => matches!(text(value), "off" | "prompt" | "auto"),
            "weekStartsOn" => value == "system" || matches!(value.as_u64(), Some(0..=6)),
            "collapsedGroups" => value
                .as_array()
                .is_some_and(|a| a.iter().all(Value::is_string)),
            "smartListVisibility" | "sortBy" | "collapsedSections" => {
                let fields = value.as_object().ok_or("INVALID_SETTINGS")?;
                if !dst[key].is_object() {
                    dst[key] = json!({});
                }
                for (name, v) in fields {
                    let valid = match key.as_str() {
                        "smartListVisibility" => {
                            (SMART.contains(&name.as_str()) || name == "calendar") && v.is_boolean()
                        }
                        "sortBy" => {
                            (name.starts_with("list:") || name.starts_with("smart:"))
                                && matches!(
                                    text(v),
                                    "manual" | "due" | "added" | "alpha" | "importance"
                                )
                        }
                        _ => {
                            (name.starts_with("list:") || name.starts_with("smart:"))
                                && v.as_array()
                                    .is_some_and(|a| a.iter().all(Value::is_string))
                        }
                    };
                    if !valid {
                        return Err("INVALID_SETTINGS".into());
                    }
                    dst[key][name] = v.clone();
                }
                continue;
            }
            flag => FLAGS.contains(&flag) && value.is_boolean(),
        };
        if !valid {
            return Err("INVALID_SETTINGS".into());
        }
        dst[key] = value.clone();
    }
    Ok(settings(db))
}
pub(super) fn projection(db: &Value, secrets: &Value) -> Value {
    let s = &db["settings"];
    json!({"webdavUrl":text(&s[URL]),"webdavUser":text(&s[USER]),"webdavEncrypt":s[ENCRYPT]==true,"webdavAutoSyncOnChange":s[AUTO]==true,"webdavAllowInsecure":secrets[INSECURE]==true})
}
fn account(db: &Value) -> Value {
    json!([text(&db["settings"][URL]), text(&db["settings"][USER])])
}
pub(super) fn auto(db: &Value) -> bool {
    let s = &db["settings"];
    s[AUTO] == true && !text(&s[URL]).is_empty() && !text(&s[USER]).is_empty()
}
fn empty() -> Value {
    json!({"webdavAllowInsecure":false,"uploadedAttachments":[]})
}
pub(super) fn load(storage: &Storage, db: &Value) -> Reply {
    let secrets = storage.load_secrets()?;
    // A crash between the two atomic saves must never send credentials to the wrong host.
    if secrets.get("account").is_some_and(|a| *a != account(db)) {
        return Ok(empty());
    }
    if PRIVATE
        .iter()
        .any(|k| secrets.get(*k).is_some_and(|v| !v.is_string()))
        || secrets.get(INSECURE).is_some_and(|v| !v.is_boolean())
    {
        return Err("INVALID_SECRETS".into());
    }
    Ok(secrets)
}
fn validate(db: &Value, secrets: &Value) -> Result<(), String> {
    let settings = &db["settings"];
    let raw = text(&settings[URL]);
    let user = text(&settings[USER]);
    if !raw.is_empty() {
        let url = Url::parse(raw).map_err(|_| "WEBDAV_URL")?;
        if !url.has_host()
            || !url.username().is_empty()
            || url.password().is_some()
            || url.query().is_some()
            || url.fragment().is_some()
            || raw.contains('\\')
            || raw.chars().any(char::is_control)
            || !raw.contains("://")
        {
            return Err("WEBDAV_URL".into());
        }
        if !(url.scheme() == "https" || url.scheme() == "http" && secrets[INSECURE] == true) {
            return Err("WEBDAV_HTTPS_REQUIRED".into());
        }
    }
    if user.contains(':') || user.chars().any(char::is_control) {
        return Err("WEBDAV_USER".into());
    }
    if (raw.is_empty() || user.is_empty())
        && (settings[AUTO] == true || PRIVATE.iter().any(|k| !text(&secrets[*k]).is_empty()))
    {
        return Err("CONFIG_MISSING".into());
    }
    if settings[ENCRYPT] == true && text(&secrets[PRIVATE[1]]).is_empty() {
        return Err("MHT1_PASSPHRASE_REQUIRED".into());
    }
    Ok(())
}
impl Api {
    pub(super) fn configure(&self, s: &mut State, body: &Value) -> Reply {
        let mut db = s.db.clone();
        for (key, v) in body.as_object().ok_or("INVALID_CONFIG")? {
            match key.as_str() {
                URL | USER if v.is_string() => db["settings"][key] = text(v).trim().into(),
                ENCRYPT | AUTO if v.is_boolean() => db["settings"][key] = v.clone(),
                INSECURE if v.is_boolean() => {}
                k if PRIVATE.contains(&k) && (v.is_string() || v.is_null()) => {}
                _ => return Err("INVALID_CONFIG".into()),
            }
        }
        let changed = account(&db) != account(&s.db);
        let mut secrets = if changed {
            db["settings"].as_object_mut().unwrap().remove("lastSyncAt");
            for flag in [ENCRYPT, AUTO] {
                if body.get(flag).is_none() {
                    db["settings"][flag] = false.into();
                }
            }
            empty()
        } else {
            s.secrets.clone()
        };
        secrets["account"] = account(&db);
        for key in [PRIVATE[0], PRIVATE[1], INSECURE] {
            if let Some(v) = body.get(key) {
                if v.is_null() {
                    secrets.as_object_mut().unwrap().remove(key);
                } else {
                    secrets[key] = v.clone();
                }
            }
        }
        validate(&db, &secrets)?;
        self.0.storage.save_secrets(&secrets)?;
        if let Err(e) = self.commit(s, db, false) {
            self.0.storage.save_secrets(&s.secrets)?;
            return Err(e);
        }
        s.secrets = secrets;
        s.generation += 1;
        s.avatar_attempt = None;
        s.error.clear();
        s.message.clear();
        Ok(projection(&s.db, &s.secrets))
    }
}
