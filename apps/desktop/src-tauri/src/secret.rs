use crate::msg;
use keyring::Entry;

const SERVICE: &str = "MacroHardTodo";

#[tauri::command]
pub fn secret_set(key: String, value: String) -> Result<(), String> {
    let entry = Entry::new(SERVICE, &key).map_err(|e| {
        format!(
            "{}: {e}",
            msg("凭据存储不可用", "Credential store unavailable")
        )
    })?;
    entry
        .set_password(&value)
        .map_err(|e| format!("{}: {e}", msg("保存凭据失败", "Failed to save credential")))
}

#[tauri::command]
pub fn secret_get(key: String) -> Result<Option<String>, String> {
    let entry = Entry::new(SERVICE, &key).map_err(|e| {
        format!(
            "{}: {e}",
            msg("凭据存储不可用", "Credential store unavailable")
        )
    })?;
    match entry.get_password() {
        Ok(v) => Ok(Some(v)),
        Err(keyring::Error::NoEntry) => Ok(None),
        Err(e) => Err(format!(
            "{}: {e}",
            msg("读取凭据失败", "Failed to read credential")
        )),
    }
}

#[tauri::command]
pub fn secret_delete(key: String) -> Result<(), String> {
    let entry = Entry::new(SERVICE, &key).map_err(|e| {
        format!(
            "{}: {e}",
            msg("凭据存储不可用", "Credential store unavailable")
        )
    })?;
    match entry.delete_password() {
        Ok(()) => Ok(()),
        Err(keyring::Error::NoEntry) => Ok(()),
        Err(e) => Err(format!(
            "{}: {e}",
            msg("删除凭据失败", "Failed to delete credential")
        )),
    }
}
