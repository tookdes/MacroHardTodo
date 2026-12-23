mod crypto;
mod graph;
mod logging;
mod secret;
mod shortcuts;
mod storage;
mod sync;
mod updater;

use serde::{Deserialize, Serialize};
use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use tauri::menu::{CheckMenuItem, Menu, MenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{Emitter, LogicalSize, Manager, WebviewUrl, WebviewWindowBuilder};

static IS_ZH: AtomicBool = AtomicBool::new(false);
static LAST_BADGE_COUNT: AtomicU32 = AtomicU32::new(0);
/// 当前平台是否成功为小组件窗口启用了原生毛玻璃（失败时前端回退到半透明底色）。
static WIDGET_GLASS_ACTIVE: AtomicBool = AtomicBool::new(false);

pub(crate) fn is_zh() -> bool {
    IS_ZH.load(Ordering::Relaxed)
}

pub(crate) fn msg(zh: &'static str, en: &'static str) -> &'static str {
    if is_zh() {
        zh
    } else {
        en
    }
}

#[cfg(target_os = "windows")]
fn detect_windows_locale() -> Option<String> {
    const MUI_LANGUAGE_NAME: u32 = 0x8;

    #[link(name = "kernel32")]
    extern "system" {
        fn GetUserPreferredUILanguages(
            dw_flags: u32,
            pul_num_languages: *mut u32,
            pwsz_languages_buffer: *mut u16,
            pcch_languages_buffer: *mut u32,
        ) -> i32;
        fn GetUserDefaultLocaleName(lp_locale_name: *mut u16, cch_locale_name: i32) -> i32;
    }

    unsafe {
        let mut num_langs: u32 = 0;
        let mut buf_len: u32 = 0;
        if GetUserPreferredUILanguages(
            MUI_LANGUAGE_NAME,
            &mut num_langs,
            std::ptr::null_mut(),
            &mut buf_len,
        ) != 0
            && buf_len > 1
        {
            let mut buf = vec![0u16; buf_len as usize];
            if GetUserPreferredUILanguages(
                MUI_LANGUAGE_NAME,
                &mut num_langs,
                buf.as_mut_ptr(),
                &mut buf_len,
            ) != 0
            {
                let first_len = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
                let tag = String::from_utf16_lossy(&buf[..first_len])
                    .trim()
                    .to_string();
                if !tag.is_empty() {
                    return Some(tag);
                }
            }
        }

        let mut buf = [0u16; 85];
        let written = GetUserDefaultLocaleName(buf.as_mut_ptr(), buf.len() as i32);
        if written > 1 {
            let len = (written as usize - 1).min(buf.len());
            let tag = String::from_utf16_lossy(&buf[..len]).trim().to_string();
            if !tag.is_empty() {
                return Some(tag);
            }
        }
    }
    None
}

fn detect_os_locale() -> Option<String> {
    for key in ["LC_ALL", "LC_MESSAGES", "LANG", "LANGUAGE"] {
        if let Ok(raw) = std::env::var(key) {
            let trimmed = raw.trim();
            if trimmed.is_empty() {
                continue;
            }
            let first = trimmed.split(':').next().unwrap_or(trimmed).trim();
            if first.is_empty() {
                continue;
            }
            let base = first.split(['.', '@']).next().unwrap_or(first).trim();
            if base.eq_ignore_ascii_case("c") || base.eq_ignore_ascii_case("posix") {
                return Some("en".to_string());
            }
            return Some(base.replace('_', "-"));
        }
    }
    #[cfg(target_os = "windows")]
    if let Some(win_loc) = detect_windows_locale() {
        return Some(win_loc);
    }
    None
}

struct TrayMenuItems {
    open: MenuItem<tauri::Wry>,
    quick: MenuItem<tauri::Wry>,
    widget: MenuItem<tauri::Wry>,
    click_through: CheckMenuItem<tauri::Wry>,
    quit: MenuItem<tauri::Wry>,
}

fn tray_labels(
    zh: bool,
) -> (
    &'static str,
    &'static str,
    &'static str,
    &'static str,
    &'static str,
) {
    if zh {
        (
            "打开主界面",
            "快速添加",
            "桌面小组件",
            "小组件鼠标穿透",
            "退出",
        )
    } else {
        (
            "Open MacroHard Todo",
            "Quick Add",
            "Desktop Widget",
            "Widget click-through",
            "Quit",
        )
    }
}

#[derive(Debug, Clone, Deserialize, Default)]
#[serde(rename_all = "camelCase")]
struct WidgetWindowOptions {
    x: Option<f64>,
    y: Option<f64>,
    width: Option<f64>,
    height: Option<f64>,
    pin_mode: Option<String>,
    locked: Option<bool>,
    #[cfg(not(windows))]
    opacity: Option<f64>,
    click_through: Option<bool>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct WidgetBoundsPayload {
    instance_id: String,
    x: f64,
    y: f64,
    width: f64,
    height: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct WidgetClosedPayload {
    instance_id: String,
}

/// 清理实例 ID 使其可作为 Tauri 窗口标签（仅保留字母数字与 `_:-`）
fn sanitize_widget_instance_id(instance_id: &str) -> String {
    let cleaned: String = instance_id
        .chars()
        .map(|ch| {
            if ch.is_ascii_alphanumeric() || ch == '_' || ch == ':' || ch == '-' {
                ch
            } else {
                '_'
            }
        })
        .collect();
    if cleaned.is_empty() {
        "widget-1".to_string()
    } else {
        cleaned
    }
}

fn widget_window_label(instance_id: &str) -> String {
    format!("widget-{}", sanitize_widget_instance_id(instance_id))
}

/// 从窗口标签反推实例 ID（旧单窗口标签 `widget` 映射为 `widget-legacy`）
fn widget_instance_from_label(label: &str) -> Option<String> {
    if label == "widget" {
        return Some("widget-legacy".to_string());
    }
    label.strip_prefix("widget-").map(|rest| rest.to_string())
}

fn widget_window_url(instance_id: &str) -> String {
    let mut encoded = String::new();
    for byte in instance_id.as_bytes() {
        let ch = *byte as char;
        if ch.is_ascii_alphanumeric() || matches!(ch, '-' | '_' | '.' | '~') {
            encoded.push(ch);
        } else {
            encoded.push_str(&format!("%{:02X}", byte));
        }
    }
    format!("index.html?window=widget&instance={}", encoded)
}

fn sanitize_widget_size(width: Option<f64>, height: Option<f64>) -> (f64, f64) {
    let w = width
        .filter(|v| v.is_finite())
        .unwrap_or(320.0)
        .clamp(240.0, 800.0);
    let h = height
        .filter(|v| v.is_finite())
        .unwrap_or(440.0)
        .clamp(120.0, 1000.0);
    (w, h)
}

/// 显示器工作区（逻辑像素）
#[derive(Debug, Clone, Copy, PartialEq)]
struct WorkArea {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
}

impl WorkArea {
    fn contains(&self, x: f64, y: f64, width: f64, height: f64) -> bool {
        x >= self.x
            && y >= self.y
            && x + width <= self.x + self.width
            && y + height <= self.y + self.height
    }

    fn overlap(&self, x: f64, y: f64, width: f64, height: f64) -> f64 {
        let ox = (x + width).min(self.x + self.width) - x.max(self.x);
        let oy = (y + height).min(self.y + self.height) - y.max(self.y);
        ox.max(0.0) * oy.max(0.0)
    }
}

/// 将窗口位置夹取到某个显示器工作区内：
/// 1. 已完整落在某个工作区 → 原样返回；
/// 2. 否则选重叠面积最大的工作区，夹取到其边界内；
/// 3. 无可用工作区（如显示器信息读取失败）→ 原样返回。
fn clamp_widget_position(
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    work_areas: &[WorkArea],
) -> (f64, f64) {
    if !x.is_finite() || !y.is_finite() || work_areas.is_empty() {
        return (x, y);
    }
    for area in work_areas {
        if area.contains(x, y, width, height) {
            return (x, y);
        }
    }
    let mut best = &work_areas[0];
    let mut best_overlap = -1.0;
    for area in work_areas {
        let overlap = area.overlap(x, y, width, height);
        if overlap > best_overlap {
            best_overlap = overlap;
            best = area;
        }
    }
    let clamped_x = x.min(best.x + best.width - width).max(best.x);
    let clamped_y = y.min(best.y + best.height - height).max(best.y);
    (clamped_x, clamped_y)
}

/// 距离工作区边缘 threshold 像素内时吸附到边缘。
fn snap_widget_position(
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    area: &WorkArea,
    threshold: f64,
) -> (f64, f64) {
    let mut next_x = x;
    let mut next_y = y;
    if (x - area.x).abs() <= threshold {
        next_x = area.x;
    } else if ((area.x + area.width) - (x + width)).abs() <= threshold {
        next_x = area.x + area.width - width;
    }
    if (y - area.y).abs() <= threshold {
        next_y = area.y;
    } else if ((area.y + area.height) - (y + height)).abs() <= threshold {
        next_y = area.y + area.height - height;
    }
    (next_x, next_y)
}

fn monitor_work_areas(monitors: &[tauri::Monitor]) -> Vec<WorkArea> {
    monitors
        .iter()
        .map(|monitor| {
            let scale = monitor.scale_factor();
            let area = monitor.work_area();
            let safe_scale = if scale.is_finite() && scale > 0.0 {
                scale
            } else {
                1.0
            };
            WorkArea {
                x: area.position.x as f64 / safe_scale,
                y: area.position.y as f64 / safe_scale,
                width: area.size.width as f64 / safe_scale,
                height: area.size.height as f64 / safe_scale,
            }
        })
        .collect()
}

#[cfg(windows)]
fn apply_windows_desktop_pin(window: &tauri::WebviewWindow, pin_to_desktop: bool) {
    use std::ffi::OsStr;
    use std::os::windows::ffi::OsStrExt;

    const GWL_EXSTYLE: i32 = -20;
    const GWLP_HWNDPARENT: i32 = -8;
    const WS_EX_TOOLWINDOW: isize = 0x0000_0080;
    const WS_EX_APPWINDOW: isize = 0x0004_0000;
    const HWND_BOTTOM: isize = 1;
    const HWND_TOPMOST: isize = -1;
    const SWP_NOSIZE: u32 = 0x0001;
    const SWP_NOMOVE: u32 = 0x0002;
    const SWP_NOACTIVATE: u32 = 0x0010;
    const SWP_FRAMECHANGED: u32 = 0x0020;

    #[link(name = "user32")]
    extern "system" {
        fn FindWindowW(lp_class_name: *const u16, lp_window_name: *const u16) -> isize;
        fn FindWindowExW(
            hwnd_parent: isize,
            hwnd_child_after: isize,
            lpsz_class: *const u16,
            lpsz_window: *const u16,
        ) -> isize;
        fn GetWindowLongPtrW(hwnd: isize, n_index: i32) -> isize;
        fn SetWindowLongPtrW(hwnd: isize, n_index: i32, dw_new_long: isize) -> isize;
        fn SetWindowPos(
            hwnd: isize,
            hwnd_insert_after: isize,
            x: i32,
            y: i32,
            cx: i32,
            cy: i32,
            u_flags: u32,
        ) -> i32;
    }

    fn wide(s: &str) -> Vec<u16> {
        OsStr::new(s).encode_wide().chain(Some(0)).collect()
    }

    let Ok(raw_hwnd) = window.hwnd() else {
        return;
    };
    let hwnd = raw_hwnd.0 as isize;

    unsafe {
        // 标记为工具窗：始终不出现在 Alt+Tab 与任务栏中
        let ex_style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
        let next_ex = (ex_style | WS_EX_TOOLWINDOW) & !WS_EX_APPWINDOW;
        if next_ex != ex_style {
            SetWindowLongPtrW(hwnd, GWL_EXSTYLE, next_ex);
        }

        if pin_to_desktop {
            // 寻找承载 SHELLDLL_DefView 的桌面宿主（兼容 Win10 WorkerW 与 Win11 24H2 Progman）
            let progman_cls = wide("Progman");
            let defview_cls = wide("SHELLDLL_DefView");
            let worker_cls = wide("WorkerW");
            let progman = FindWindowW(progman_cls.as_ptr(), std::ptr::null());
            let mut desktop_owner = progman;

            if progman != 0
                && FindWindowExW(progman, 0, defview_cls.as_ptr(), std::ptr::null()) == 0
            {
                let mut worker = FindWindowExW(0, 0, worker_cls.as_ptr(), std::ptr::null());
                while worker != 0 {
                    if FindWindowExW(worker, 0, defview_cls.as_ptr(), std::ptr::null()) != 0 {
                        desktop_owner = worker;
                        break;
                    }
                    worker = FindWindowExW(0, worker, worker_cls.as_ptr(), std::ptr::null());
                }
            }

            if desktop_owner != 0 {
                SetWindowLongPtrW(hwnd, GWLP_HWNDPARENT, desktop_owner);
            }
            SetWindowPos(
                hwnd,
                HWND_BOTTOM,
                0,
                0,
                0,
                0,
                SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED,
            );
        } else {
            SetWindowLongPtrW(hwnd, GWLP_HWNDPARENT, 0);
            SetWindowPos(
                hwnd,
                HWND_TOPMOST,
                0,
                0,
                0,
                0,
                SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_FRAMECHANGED,
            );
        }
    }
}

fn apply_widget_options(window: &tauri::WebviewWindow, opts: &WidgetWindowOptions) {
    if let (Some(width), Some(height)) = (opts.width, opts.height) {
        let (w, h) = sanitize_widget_size(Some(width), Some(height));
        let current = window.inner_size().ok().and_then(|size| {
            window
                .scale_factor()
                .ok()
                .map(|scale| size.to_logical::<f64>(scale))
        });
        let changed = current
            .map(|size| (size.width - w).abs() > 1.0 || (size.height - h).abs() > 1.0)
            .unwrap_or(true);
        if changed {
            let _ = window.set_size(LogicalSize::new(w, h));
        }
    }
    if let Some(pin) = opts.pin_mode.as_deref() {
        let on_top = widget_on_top(Some(pin));
        #[cfg(windows)]
        apply_windows_desktop_pin(window, !on_top);
        // Tao 在取消置底时会发送 HWND_NOTOPMOST，必须先清除旧层级。
        if on_top {
            let _ = window.set_always_on_bottom(false);
            let _ = window.set_always_on_top(true);
        } else {
            let _ = window.set_always_on_top(false);
            let _ = window.set_always_on_bottom(true);
        }
    }
    if let Some(locked) = opts.locked {
        let _ = window.set_resizable(!locked);
    }
    #[cfg(not(windows))]
    if let Some(opacity) = opts.opacity.filter(|v| v.is_finite()) {
        let _ = window.set_shadow(opacity >= 0.25);
    }
    if let Some(click_through) = opts.click_through {
        let _ = window.set_ignore_cursor_events(click_through);
    }
}

#[cfg(windows)]
mod widget_frame;

fn apply_widget_material(window: &tauri::WebviewWindow) -> bool {
    #[cfg(windows)]
    {
        let applied = widget_frame::apply_glass(window);
        WIDGET_GLASS_ACTIVE.store(applied, Ordering::Relaxed);
        applied
    }
    #[cfg(not(windows))]
    {
        let _ = window;
        WIDGET_GLASS_ACTIVE.store(false, Ordering::Relaxed);
        false
    }
}

/// 将原生窗口裁剪为与前端卡片一致的圆角，避免原生毛玻璃从四角露出。
/// 仅在原生毛玻璃启用时执行；Win10 回退前端 CSS 圆角半透明，避免每帧同步 GDI 重绘。
#[cfg(windows)]
fn apply_widget_window_region(window: &tauri::WebviewWindow) {
    if !WIDGET_GLASS_ACTIVE.load(Ordering::Relaxed) {
        return;
    }
    #[link(name = "gdi32")]
    extern "system" {
        fn CreateRoundRectRgn(
            x1: i32,
            y1: i32,
            x2: i32,
            y2: i32,
            ellipse_width: i32,
            ellipse_height: i32,
        ) -> *mut std::ffi::c_void;
        fn DeleteObject(object: *mut std::ffi::c_void) -> i32;
    }
    #[link(name = "user32")]
    extern "system" {
        fn SetWindowRgn(hwnd: isize, region: *mut std::ffi::c_void, redraw: i32) -> i32;
    }
    let (Ok(hwnd), Ok(size), Ok(scale)) =
        (window.hwnd(), window.inner_size(), window.scale_factor())
    else {
        return;
    };
    let width = size.width.max(1) as i32;
    let height = size.height.max(1) as i32;
    let radius = ((8.0 * scale).round() as i32).clamp(0, width.min(height) / 2);
    let region = unsafe { CreateRoundRectRgn(0, 0, width + 1, height + 1, radius * 2, radius * 2) };
    if region.is_null() {
        return;
    }
    let ok = unsafe { SetWindowRgn(hwnd.0 as isize, region, 1) };
    if ok == 0 {
        unsafe {
            DeleteObject(region);
        }
    }
}

#[tauri::command]
fn widget_glass_active() -> bool {
    WIDGET_GLASS_ACTIVE.load(Ordering::Relaxed)
}

fn sync_widget_click_through_menu(app: &tauri::AppHandle, click_through: bool) {
    if let Some(items) = app.try_state::<TrayMenuItems>() {
        let _ = items.click_through.set_checked(click_through);
    }
}

fn widget_on_top(pin: Option<&str>) -> bool {
    pin == Some("top")
}

#[tauri::command]
async fn open_widget_window(
    app: tauri::AppHandle,
    instance_id: String,
    options: Option<WidgetWindowOptions>,
) -> Result<(), String> {
    let opts = options.unwrap_or_default();
    let label = widget_window_label(&instance_id);
    if let Some(existing) = app.get_webview_window(&label) {
        apply_widget_material(&existing);
        apply_widget_options(&existing, &opts);
        #[cfg(windows)]
        apply_widget_window_region(&existing);
        if let Some(click_through) = opts.click_through {
            sync_widget_click_through_menu(&app, click_through);
        }
        let _ = existing.show();
        let _ = existing.unminimize();
        return Ok(());
    }

    let (w, h) = sanitize_widget_size(opts.width, opts.height);
    let on_top = widget_on_top(opts.pin_mode.as_deref());
    let locked = opts.locked.unwrap_or(false);
    #[cfg(not(windows))]
    let show_shadow = opts.opacity.filter(|v| v.is_finite()).unwrap_or(0.9) >= 0.25;

    // Tao 为无装饰阴影预留非客户区，导致原生玻璃、裁剪区域与 WebView 错位。
    #[cfg(windows)]
    let show_shadow = false;
    let mut builder = WebviewWindowBuilder::new(
        &app,
        &label,
        WebviewUrl::App(widget_window_url(&instance_id).into()),
    )
    .title("MacroHard Todo Widget")
    .visible(false)
    .inner_size(w, h)
    .min_inner_size(240.0, 120.0)
    .decorations(false)
    .transparent(true)
    .skip_taskbar(true)
    .resizable(!locked)
    .always_on_top(on_top)
    .always_on_bottom(!on_top)
    .shadow(show_shadow);

    if let (Some(x), Some(y)) = (
        opts.x.filter(|v| v.is_finite()),
        opts.y.filter(|v| v.is_finite()),
    ) {
        let work_areas = app
            .available_monitors()
            .map(|monitors| monitor_work_areas(&monitors))
            .unwrap_or_default();
        let (cx, cy) = clamp_widget_position(x, y, w, h, &work_areas);
        builder = builder.position(cx, cy);
    }

    let win = builder.build().map_err(|err| err.to_string())?;
    #[cfg(windows)]
    {
        widget_frame::install(&win)?;
        if opts.pin_mode.is_none() {
            apply_windows_desktop_pin(&win, true);
        }
    }
    apply_widget_material(&win);
    apply_widget_options(&win, &opts);
    #[cfg(windows)]
    apply_widget_window_region(&win);
    if let Some(click_through) = opts.click_through {
        sync_widget_click_through_menu(&app, click_through);
    }
    let _ = win.show();
    Ok(())
}

#[tauri::command]
async fn close_widget_window(app: tauri::AppHandle, instance_id: String) -> Result<(), String> {
    let label = widget_window_label(&instance_id);
    if let Some(existing) = app.get_webview_window(&label) {
        existing.close().map_err(|err| err.to_string())?;
    }
    Ok(())
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct WidgetCurrentBounds {
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    scale_factor: f64,
}

#[tauri::command]
fn get_widget_window_bounds(window: tauri::WebviewWindow) -> Result<WidgetCurrentBounds, String> {
    let scale = window.scale_factor().map_err(|e| e.to_string())?;
    let safe_scale = if scale.is_finite() && scale > 0.0 {
        scale
    } else {
        1.0
    };
    let pos = window.outer_position().map_err(|e| e.to_string())?;
    let size = window.inner_size().map_err(|e| e.to_string())?;
    let lp = pos.to_logical::<f64>(safe_scale);
    let ls = size.to_logical::<f64>(safe_scale);
    Ok(WidgetCurrentBounds {
        x: lp.x,
        y: lp.y,
        width: ls.width,
        height: ls.height,
        scale_factor: safe_scale,
    })
}

#[tauri::command]
fn set_widget_window_bounds(
    window: tauri::WebviewWindow,
    x: f64,
    y: f64,
    width: f64,
    height: f64,
    snap: Option<bool>,
) -> Result<(), String> {
    if !x.is_finite() || !y.is_finite() {
        return Err("invalid widget position".to_string());
    }
    let (w, h) = sanitize_widget_size(Some(width), Some(height));
    let (fx, fy) = if snap.unwrap_or(false) {
        if let Ok(Some(monitor)) = window.current_monitor() {
            let areas = monitor_work_areas(&[monitor]);
            if let Some(area) = areas.first() {
                snap_widget_position(x, y, w, h, area, 12.0)
            } else {
                (x, y)
            }
        } else {
            (x, y)
        }
    } else {
        (x, y)
    };
    #[cfg(windows)]
    {
        let scale = window.scale_factor().map_err(|e| e.to_string())?;
        let safe_scale = if scale.is_finite() && scale > 0.0 {
            scale
        } else {
            1.0
        };
        widget_frame::set_window_bounds_atomic(
            &window,
            (fx * safe_scale).round() as i32,
            (fy * safe_scale).round() as i32,
            (w * safe_scale).round() as i32,
            (h * safe_scale).round() as i32,
        )
    }
    #[cfg(not(windows))]
    {
        window
            .set_position(tauri::LogicalPosition::new(fx, fy))
            .and_then(|_| window.set_size(LogicalSize::new(w, h)))
            .map_err(|e| e.to_string())
    }
}

#[tauri::command]
async fn set_widget_window_options(
    app: tauri::AppHandle,
    instance_id: String,
    options: WidgetWindowOptions,
) -> Result<(), String> {
    let label = widget_window_label(&instance_id);
    if let Some(existing) = app.get_webview_window(&label) {
        apply_widget_options(&existing, &options);
    }
    if let Some(click_through) = options.click_through {
        sync_widget_click_through_menu(&app, click_through);
    }
    Ok(())
}

#[tauri::command]
fn show_main_window(app: tauri::AppHandle) {
    show_main(&app);
}

#[tauri::command]
fn get_system_locale() -> Option<String> {
    detect_os_locale()
}

#[tauri::command]
fn set_tray_language(app: tauri::AppHandle, locale: String) -> Result<(), String> {
    let zh = locale.to_ascii_lowercase().starts_with("zh");
    IS_ZH.store(zh, Ordering::Relaxed);
    if let Some(items) = app.try_state::<TrayMenuItems>() {
        let (open_lbl, quick_lbl, widget_lbl, click_through_lbl, quit_lbl) = tray_labels(zh);
        let _ = items.open.set_text(open_lbl);
        let _ = items.quick.set_text(quick_lbl);
        let _ = items.widget.set_text(widget_lbl);
        let _ = items.click_through.set_text(click_through_lbl);
        let _ = items.quit.set_text(quit_lbl);
    }
    Ok(())
}

#[cfg(windows)]
fn glyph_5x7(ch: char) -> [u8; 7] {
    match ch {
        '0' => [
            0b01110, 0b10001, 0b10011, 0b10101, 0b11001, 0b10001, 0b01110,
        ],
        '1' => [
            0b00100, 0b01100, 0b00100, 0b00100, 0b00100, 0b00100, 0b01110,
        ],
        '2' => [
            0b01110, 0b10001, 0b00001, 0b00110, 0b01000, 0b10000, 0b11111,
        ],
        '3' => [
            0b01110, 0b10001, 0b00001, 0b00110, 0b00001, 0b10001, 0b01110,
        ],
        '4' => [
            0b00010, 0b00110, 0b01010, 0b10010, 0b11111, 0b00010, 0b00010,
        ],
        '5' => [
            0b11111, 0b10000, 0b11110, 0b00001, 0b00001, 0b10001, 0b01110,
        ],
        '6' => [
            0b00110, 0b01000, 0b10000, 0b11110, 0b10001, 0b10001, 0b01110,
        ],
        '7' => [
            0b11111, 0b00001, 0b00010, 0b00100, 0b01000, 0b01000, 0b01000,
        ],
        '8' => [
            0b01110, 0b10001, 0b10001, 0b01110, 0b10001, 0b10001, 0b01110,
        ],
        '9' => [
            0b01110, 0b10001, 0b10001, 0b01111, 0b00001, 0b00010, 0b01100,
        ],
        '+' => [
            0b00000, 0b00100, 0b00100, 0b11111, 0b00100, 0b00100, 0b00000,
        ],
        _ => [0; 7],
    }
}

/// 任务栏叠加图标在 Windows 上以 16 逻辑像素绘制；按 DPI 缩放渲染成物理像素，
/// 避免系统把 32x32 强行缩放导致边缘发虚或不同分辨率下位置偏移。
#[cfg(windows)]
fn badge_overlay_size(scale_factor: f64) -> u32 {
    (16.0 * scale_factor).round().clamp(16.0, 64.0) as u32
}

#[cfg(windows)]
fn system_small_icon_size_for_dpi(dpi: u32) -> Option<u32> {
    const SM_CXSMICON: i32 = 49;

    #[link(name = "user32")]
    extern "system" {
        fn GetSystemMetricsForDpi(n_index: i32, dpi: u32) -> i32;
    }

    let px = unsafe { GetSystemMetricsForDpi(SM_CXSMICON, dpi.clamp(96, 384)) };
    if px > 0 {
        Some((px as u32).clamp(16, 64))
    } else {
        None
    }
}

#[cfg(windows)]
fn taskbar_dpi() -> Option<u32> {
    #[link(name = "user32")]
    extern "system" {
        fn FindWindowW(lp_class_name: *const u16, lp_window_name: *const u16) -> isize;
        fn GetDpiForWindow(hwnd: isize) -> u32;
    }

    let class_name: Vec<u16> = "Shell_TrayWnd\0".encode_utf16().collect();
    let hwnd = unsafe { FindWindowW(class_name.as_ptr(), std::ptr::null()) };
    if hwnd == 0 {
        return None;
    }
    let dpi = unsafe { GetDpiForWindow(hwnd) };
    if dpi >= 96 {
        Some(dpi)
    } else {
        None
    }
}

/// 根据当前窗口或任务栏所在屏幕的真实 DPI 计算 Windows 期望的 Overlay 图标像素尺寸。
#[cfg(windows)]
fn resolve_badge_overlay_size(window: &tauri::WebviewWindow, scale_override: Option<f64>) -> u32 {
    if let Some(scale) = scale_override {
        let dpi = (scale * 96.0).round().clamp(96.0, 384.0) as u32;
        return system_small_icon_size_for_dpi(dpi).unwrap_or_else(|| badge_overlay_size(scale));
    }
    let visible = window.is_visible().unwrap_or(true);
    let minimized = window.is_minimized().unwrap_or(false);
    if !visible || minimized {
        if let Some(dpi) = taskbar_dpi() {
            if let Some(px) = system_small_icon_size_for_dpi(dpi) {
                return px;
            }
        }
    }
    let scale = window.scale_factor().unwrap_or(1.0);
    let dpi = (scale * 96.0).round().clamp(96.0, 384.0) as u32;
    system_small_icon_size_for_dpi(dpi).unwrap_or_else(|| badge_overlay_size(scale))
}

/// 读取系统自带的 Segoe UI 字体用于角标数字，避免点阵字形在高 DPI 下发糊。
#[cfg(windows)]
fn badge_font() -> Option<&'static fontdue::Font> {
    use std::sync::OnceLock;
    static FONT: OnceLock<Option<fontdue::Font>> = OnceLock::new();
    FONT.get_or_init(|| {
        let windir = std::env::var("WINDIR").unwrap_or_else(|_| "C:\\Windows".to_string());
        for file in ["seguisb.ttf", "segoeuib.ttf", "segoeui.ttf"] {
            let path = format!("{windir}\\Fonts\\{file}");
            if let Ok(bytes) = std::fs::read(&path) {
                if let Ok(font) = fontdue::Font::from_bytes(bytes, fontdue::FontSettings::default())
                {
                    return Some(font);
                }
            }
        }
        None
    })
    .as_ref()
}

/// 使用系统字体将角标数字抗锯齿地合成到红色圆上（基于字形墨水包围盒精确居中）。
#[cfg(windows)]
fn draw_badge_text(rgba: &mut [u8], size: u32, label: &str, font: &fontdue::Font) {
    let chars: Vec<char> = label.chars().collect();
    if chars.is_empty() {
        return;
    }
    let max_w = size as f32 * 0.72;
    let max_h = size as f32 * 0.52;

    let measure = |px: f32| -> Option<(f32, f32, i32, i32)> {
        let mut cursor_x = 0f32;
        let mut min_x = f32::INFINITY;
        let mut max_x = f32::NEG_INFINITY;
        let mut top = i32::MIN;
        let mut bottom = i32::MAX;
        for ch in &chars {
            let metrics = font.metrics(*ch, px);
            if metrics.width > 0 && metrics.height > 0 {
                let left = cursor_x + metrics.xmin as f32;
                let right = left + metrics.width as f32;
                min_x = min_x.min(left);
                max_x = max_x.max(right);
                top = top.max(metrics.ymin + metrics.height as i32);
                bottom = bottom.min(metrics.ymin);
            }
            cursor_x += metrics.advance_width;
        }
        if !min_x.is_finite() || !max_x.is_finite() || top <= bottom {
            return None;
        }
        Some((min_x, max_x, top, bottom))
    };

    let mut px = (size as f32 * 0.62).max(7.0);
    let Some((mut min_x, mut max_x, mut top, mut bottom)) = measure(px) else {
        return;
    };
    let width = max_x - min_x;
    if width > max_w && width > 0.0 {
        px *= max_w / width;
        if let Some(m) = measure(px) {
            (min_x, max_x, top, bottom) = m;
        }
    }
    let height = (top - bottom) as f32;
    if height > max_h && height > 0.0 {
        px *= max_h / height;
        if let Some(m) = measure(px) {
            (min_x, max_x, top, bottom) = m;
        }
    }
    if max_x <= min_x || top <= bottom {
        return;
    }

    let baseline = size as f32 / 2.0 + (top + bottom) as f32 / 2.0;
    let mut pen_x = size as f32 / 2.0 - (min_x + max_x) / 2.0;

    for ch in &chars {
        let (metrics, bitmap) = font.rasterize(*ch, px);
        let gx = pen_x + metrics.xmin as f32;
        let gy = baseline - metrics.ymin as f32 - metrics.height as f32;
        for row in 0..metrics.height {
            for col in 0..metrics.width {
                let coverage = bitmap[row * metrics.width + col];
                if coverage == 0 {
                    continue;
                }
                let x = gx.round() as i32 + col as i32;
                let y = gy.round() as i32 + row as i32;
                if x < 0 || y < 0 || x >= size as i32 || y >= size as i32 {
                    continue;
                }
                let idx = ((y as u32 * size + x as u32) * 4) as usize;
                if rgba[idx + 3] == 0 {
                    continue;
                }
                let alpha = coverage as f32 / 255.0;
                for channel in 0..3 {
                    rgba[idx + channel] =
                        (rgba[idx + channel] as f32 * (1.0 - alpha) + 255.0 * alpha).round() as u8;
                }
            }
        }
        pen_x += metrics.advance_width;
    }
}

/// 绘制 Windows 任务栏红色圆形数字叠加角标（1-99 / 99+）。
///
/// 圆形以 4x 超采样降采样得到平滑边缘；数字优先用系统 Segoe UI 抗锯齿渲染，
/// 系统字体不可用时退回 5x7 点阵（同样超采样）。
#[cfg(windows)]
fn render_badge_overlay(count: u32, size: u32) -> tauri::image::Image<'static> {
    const SS: u32 = 4;
    let hi = size * SS;
    let hi_usize = hi as usize;

    let center = hi as f32 / 2.0;
    let radius = hi as f32 * 0.47;
    let radius_sq = radius * radius;

    // 圆形的超采样覆盖掩码
    let mut circle = vec![0f32; hi_usize * hi_usize];
    for y in 0..hi {
        for x in 0..hi {
            let dx = x as f32 + 0.5 - center;
            let dy = y as f32 + 0.5 - center;
            if dx * dx + dy * dy <= radius_sq {
                circle[(y * hi + x) as usize] = 1.0;
            }
        }
    }

    let label = if count > 99 {
        "99+".to_string()
    } else {
        count.to_string()
    };

    // 字体不可用时才需要准备点阵文字掩码
    let font = badge_font();
    let mut text = if font.is_some() {
        Vec::new()
    } else {
        vec![0f32; hi_usize * hi_usize]
    };
    if font.is_none() {
        let chars: Vec<char> = label.chars().collect();
        let n = chars.len() as f32;
        const GLYPH_UNITS_W: f32 = 5.0;
        const GAP_UNITS: f32 = 1.2;
        let total_units = n * GLYPH_UNITS_W + (n - 1.0).max(0.0) * GAP_UNITS;
        let max_w = hi as f32 * 0.72;
        let max_h = hi as f32 * 0.48;
        let glyph_scale = (max_w / total_units).min(max_h / 7.0);

        let glyph_w = GLYPH_UNITS_W * glyph_scale;
        let glyph_h = 7.0 * glyph_scale;
        let gap = GAP_UNITS * glyph_scale;
        let total_w = n * glyph_w + (n - 1.0).max(0.0) * gap;
        let start_x = (hi as f32 - total_w) / 2.0;
        let start_y = (hi as f32 - glyph_h) / 2.0;

        for (ci, ch) in chars.iter().enumerate() {
            let rows = glyph_5x7(*ch);
            let ox = start_x + ci as f32 * (glyph_w + gap);
            for (ry, bits) in rows.iter().enumerate() {
                for rx in 0..5usize {
                    if (bits >> (4 - rx)) & 1 == 0 {
                        continue;
                    }
                    let rx0 = ox + rx as f32 * glyph_scale;
                    let ry0 = start_y + ry as f32 * glyph_scale;
                    let rx1 = rx0 + glyph_scale;
                    let ry1 = ry0 + glyph_scale;
                    let px_start = rx0.floor().max(0.0) as u32;
                    let px_end = rx1.ceil().min(hi as f32) as u32;
                    let py_start = ry0.floor().max(0.0) as u32;
                    let py_end = ry1.ceil().min(hi as f32) as u32;
                    for py in py_start..py_end {
                        for px in px_start..px_end {
                            let cx = px as f32 + 0.5;
                            let cy = py as f32 + 0.5;
                            if cx >= rx0 && cx <= rx1 && cy >= ry0 && cy <= ry1 {
                                text[(py * hi + px) as usize] = 1.0;
                            }
                        }
                    }
                }
            }
        }
    }

    let mut rgba = vec![0u8; size as usize * size as usize * 4];
    let samples = (SS * SS) as f32;
    for oy in 0..size {
        for ox in 0..size {
            let mut circle_cov = 0f32;
            let mut text_cov = 0f32;
            for sy in 0..SS {
                for sx in 0..SS {
                    let idx = ((oy * SS + sy) * hi + (ox * SS + sx)) as usize;
                    circle_cov += circle[idx];
                    if !text.is_empty() {
                        text_cov += text[idx];
                    }
                }
            }
            circle_cov /= samples;
            text_cov /= samples;
            if circle_cov <= 0.0 {
                continue;
            }
            // 文字只在圆内合成
            let white = (text_cov * circle_cov).clamp(0.0, 1.0);
            let idx = ((oy * size + ox) * 4) as usize;
            // Fluent red #D13438 与白色按文字覆盖混合
            rgba[idx] = (0xD1 as f32 * (1.0 - white) + 255.0 * white).round() as u8;
            rgba[idx + 1] = (0x34 as f32 * (1.0 - white) + 255.0 * white).round() as u8;
            rgba[idx + 2] = (0x38 as f32 * (1.0 - white) + 255.0 * white).round() as u8;
            rgba[idx + 3] = (circle_cov * 255.0).round() as u8;
        }
    }

    if let Some(font) = font {
        draw_badge_text(&mut rgba, size, &label, font);
    }

    tauri::image::Image::new_owned(rgba, size, size)
}

fn apply_window_badge(
    window: &tauri::WebviewWindow,
    count: u32,
    #[allow(unused_variables)] scale_override: Option<f64>,
) {
    #[cfg(windows)]
    {
        let size = resolve_badge_overlay_size(window, scale_override);
        let icon = if count > 0 {
            Some(render_badge_overlay(count, size))
        } else {
            None
        };
        let _ = window.set_overlay_icon(icon);
    }
    #[cfg(not(windows))]
    {
        let _ = window.set_badge_count(if count > 0 { Some(count as i64) } else { None });
    }
}

#[tauri::command]
fn set_app_badge(app: tauri::AppHandle, count: u32) {
    LAST_BADGE_COUNT.store(count, Ordering::Relaxed);
    if let Some(window) = app.get_webview_window("main") {
        apply_window_badge(&window, count, None);
    }
    if let Some(tray) = app.tray_by_id("main-tray") {
        let tip = if count > 0 {
            format!("MacroHard Todo ({count})")
        } else {
            "MacroHard Todo".to_string()
        };
        let _ = tray.set_tooltip(Some(tip));
    }
}

#[cfg(windows)]
#[link(name = "dwmapi")]
extern "system" {
    fn DwmSetWindowAttribute(hwnd: isize, attr: u32, pv: *const std::ffi::c_void, cb: u32) -> i32;
}

/// 让 Windows 11 原生标题栏使用与侧栏一致的颜色。
/// COLORREF 的字节序是 0x00BBGGRR。
#[cfg(windows)]
fn apply_caption_theme(window: &tauri::WebviewWindow, dark: bool) {
    const DWMWA_CAPTION_COLOR: u32 = 35;
    const DWMWA_TEXT_COLOR: u32 = 36;
    let (caption, text): (u32, u32) = if dark {
        (0x0023_2425, 0x00F3_F2F1) // #252423 / #F3F2F1
    } else {
        (0x00F3_F3F3, 0x0020_2020) // #F3F3F3 / #202020
    };
    if let Ok(hwnd) = window.hwnd() {
        unsafe {
            let _ = DwmSetWindowAttribute(
                hwnd.0 as isize,
                DWMWA_CAPTION_COLOR,
                &caption as *const u32 as *const std::ffi::c_void,
                4,
            );
            let _ = DwmSetWindowAttribute(
                hwnd.0 as isize,
                DWMWA_TEXT_COLOR,
                &text as *const u32 as *const std::ffi::c_void,
                4,
            );
        }
    }
}

#[tauri::command]
fn set_titlebar_theme(window: tauri::WebviewWindow, dark: bool) {
    #[cfg(windows)]
    apply_caption_theme(&window, dark);
    #[cfg(not(windows))]
    {
        let _ = (window, dark);
    }
}

/// 将启动期非致命告警或崩溃信息写入统一轮转日志 `logs/app.log`。
/// Release 版在 Windows 上关闭了控制台子系统，保留落盘日志便于排查现场问题。
fn log_startup_issue(app: Option<&tauri::AppHandle>, message: &str) {
    logging::warn(app, "rust.startup", message);
}

fn setup_tray(app: &tauri::App, init_zh: bool) -> Result<(), Box<dyn std::error::Error>> {
    let (open_lbl, quick_lbl, widget_lbl, click_through_lbl, quit_lbl) = tray_labels(init_zh);
    let open = MenuItem::with_id(app, "open", open_lbl, true, None::<&str>)?;
    let quick = MenuItem::with_id(app, "quick", quick_lbl, true, None::<&str>)?;
    let widget = MenuItem::with_id(app, "widget", widget_lbl, true, None::<&str>)?;
    let click_through = CheckMenuItem::with_id(
        app,
        "widget-clickthrough",
        click_through_lbl,
        true,
        false,
        None::<&str>,
    )?;
    let quit = MenuItem::with_id(app, "quit", quit_lbl, true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&open, &quick, &widget, &click_through, &quit])?;
    let icon = app.default_window_icon().cloned().ok_or_else(|| {
        std::io::Error::new(
            std::io::ErrorKind::NotFound,
            msg("缺少窗口图标", "Missing window icon"),
        )
    })?;
    let tray = TrayIconBuilder::with_id("main-tray")
        .icon(icon)
        .tooltip("MacroHard Todo")
        .menu(&menu)
        .show_menu_on_left_click(false)
        .on_menu_event(|app, event| match event.id.as_ref() {
            "open" => show_main(app),
            "quick" => {
                show_main(app);
                let _ = app.emit("global-quick-add", ());
            }
            "widget" => {
                let _ = app.emit_to("main", "toggle-desktop-widget", ());
            }
            "widget-clickthrough" => {
                let _ = app.emit_to("main", "toggle-widget-clickthrough", ());
            }
            "quit" => app.exit(0),
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            if let TrayIconEvent::Click {
                button: MouseButton::Left,
                button_state: MouseButtonState::Up,
                ..
            } = event
            {
                show_main(tray.app_handle());
            }
        })
        .build(app)?;
    app.manage(TrayMenuItems {
        open,
        quick,
        widget,
        click_through,
        quit,
    });
    app.manage(tray);
    Ok(())
}

fn show_main(app: &tauri::AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
        // 从托盘恢复显示时 Windows 会重建任务栏按钮，需按当前屏幕 DPI 重新应用角标
        let count = LAST_BADGE_COUNT.load(Ordering::Relaxed);
        if count > 0 {
            apply_window_badge(&w, count, None);
        }
    }
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    logging::install_panic_hook();

    if let Err(err) = tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _args, _cwd| {
            show_main(app);
        }))
        .plugin(tauri_plugin_notification::init())
        .plugin(tauri_plugin_autostart::init(
            tauri_plugin_autostart::MacosLauncher::LaunchAgent,
            None,
        ))
        .plugin(tauri_plugin_global_shortcut::Builder::new().build())
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .setup(|app| {
            if let Ok(dir) = app.path().app_data_dir() {
                logging::set_app_dir(dir);
            }

            let init_zh = detect_os_locale()
                .map(|l| l.to_ascii_lowercase().starts_with("zh"))
                .unwrap_or(false);
            IS_ZH.store(init_zh, Ordering::Relaxed);

            // 托盘与全局快捷键均属于增强能力，注册失败（如快捷键被 QQ 等软件占用）
            // 仅记录日志并降级，不能阻断主窗口启动。
            if let Err(err) = setup_tray(app, init_zh) {
                log_startup_issue(
                    Some(app.handle()),
                    &format!("Failed to initialize system tray: {err}"),
                );
            }

            shortcuts::init(app.handle());

            #[cfg(windows)]
            if let Some(window) = app.get_webview_window("main") {
                apply_caption_theme(&window, false);
            }

            Ok(())
        })
        .on_window_event(|window, event| {
            let label = window.label();
            if label == "main" {
                match event {
                    tauri::WindowEvent::CloseRequested { api, .. } => {
                        // 仅在托盘可用时拦截关闭并隐藏到托盘，避免无托盘时窗口关闭后无法唤回。
                        if window.app_handle().tray_by_id("main-tray").is_some() {
                            api.prevent_close();
                            let _ = window.hide();
                        }
                    }
                    tauri::WindowEvent::ScaleFactorChanged { scale_factor, .. } => {
                        // 跨不同分辨率/缩放比显示器移动或修改显示缩放时，按新 DPI 重绘任务栏角标
                        let count = LAST_BADGE_COUNT.load(Ordering::Relaxed);
                        if count > 0 {
                            if let Some(main_win) = window.app_handle().get_webview_window("main") {
                                apply_window_badge(&main_win, count, Some(*scale_factor));
                            }
                        }
                    }
                    _ => {}
                }
            } else if let Some(instance_id) = widget_instance_from_label(label) {
                match event {
                    tauri::WindowEvent::Moved(position) => {
                        if let (Ok(scale), Ok(size)) = (window.scale_factor(), window.inner_size())
                        {
                            let lp = position.to_logical::<f64>(scale);
                            let ls = size.to_logical::<f64>(scale);
                            let _ = window.app_handle().emit_to(
                                "main",
                                "widget:bounds",
                                WidgetBoundsPayload {
                                    instance_id: instance_id.clone(),
                                    x: lp.x,
                                    y: lp.y,
                                    width: ls.width,
                                    height: ls.height,
                                },
                            );
                        }
                    }
                    tauri::WindowEvent::Resized(_) => {
                        #[cfg(windows)]
                        if let Some(win) = window.app_handle().get_webview_window(label) {
                            apply_widget_window_region(&win);
                        }
                        if let (Ok(scale), Ok(pos), Ok(size)) = (
                            window.scale_factor(),
                            window.outer_position(),
                            window.inner_size(),
                        ) {
                            let lp = pos.to_logical::<f64>(scale);
                            let ls = size.to_logical::<f64>(scale);
                            let _ = window.app_handle().emit_to(
                                "main",
                                "widget:bounds",
                                WidgetBoundsPayload {
                                    instance_id: instance_id.clone(),
                                    x: lp.x,
                                    y: lp.y,
                                    width: ls.width,
                                    height: ls.height,
                                },
                            );
                        }
                    }
                    tauri::WindowEvent::Destroyed => {
                        let _ = window.app_handle().emit_to(
                            "main",
                            "widget:closed",
                            WidgetClosedPayload { instance_id },
                        );
                    }
                    _ => {}
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            set_titlebar_theme,
            get_system_locale,
            set_tray_language,
            set_app_badge,
            open_widget_window,
            close_widget_window,
            set_widget_window_options,
            get_widget_window_bounds,
            set_widget_window_bounds,
            widget_glass_active,
            show_main_window,
            shortcuts::get_shortcuts,
            shortcuts::set_shortcut,
            logging::log_write,
            logging::log_file_path,
            storage::load_db,
            storage::save_db,
            storage::data_dir_path,
            storage::export_data,
            storage::import_data,
            storage::attachment_add,
            storage::attachment_save,
            storage::attachment_read,
            storage::attachment_exists,
            storage::attachment_delete,
            storage::attachment_reveal,
            secret::secret_set,
            secret::secret_get,
            secret::secret_delete,
            crypto::crypto_encrypt,
            crypto::crypto_decrypt,
            sync::webdav_test,
            sync::webdav_download,
            sync::webdav_upload,
            sync::webdav_mkcol,
            sync::webdav_upload_binary,
            sync::webdav_download_binary,
            graph::graph_device_start,
            graph::graph_poll_token,
            graph::graph_refresh,
            graph::graph_list_lists,
            graph::graph_list_tasks,
            updater::get_runtime_platform,
            updater::check_latest_release,
            updater::download_update_asset,
        ])
        .run(tauri::generate_context!())
    {
        logging::error(None, "rust.runtime", &format!("Fatal runtime error: {err}"));
        panic!("error while running MacroHard Todo: {err}");
    }
}

#[cfg(all(test, windows))]
mod badge_tests {
    use super::*;

    #[test]
    fn badge_overlay_size_scales_with_dpi_and_clamps() {
        assert_eq!(badge_overlay_size(0.75), 16);
        assert_eq!(badge_overlay_size(1.0), 16);
        assert_eq!(badge_overlay_size(1.25), 20);
        assert_eq!(badge_overlay_size(1.5), 24);
        assert_eq!(badge_overlay_size(1.75), 28);
        assert_eq!(badge_overlay_size(2.0), 32);
        assert_eq!(badge_overlay_size(5.0), 64);
    }

    #[test]
    fn rendered_badge_is_centered_across_resolutions_and_counts() {
        for size in [16u32, 20, 24, 28, 32] {
            for count in [1u32, 2, 9, 42, 100] {
                let img = render_badge_overlay(count, size);
                assert_eq!(img.width(), size);
                assert_eq!(img.height(), size);
                let rgba = img.rgba();
                let mut sum_x = 0f64;
                let mut sum_y = 0f64;
                let mut weight = 0f64;
                let mut white_min_x = size as f64;
                let mut white_max_x = 0f64;
                let mut white_min_y = size as f64;
                let mut white_max_y = 0f64;
                let mut white_pixels = 0u32;

                for y in 0..size {
                    for x in 0..size {
                        let idx = ((y * size + x) * 4) as usize;
                        let a = rgba[idx + 3] as f64;
                        if a > 0.0 {
                            sum_x += (x as f64 + 0.5) * a;
                            sum_y += (y as f64 + 0.5) * a;
                            weight += a;
                        }
                        // 白色数字像素（G/B 通道显著高于红底 #D13438 的 0x34/0x38）
                        if rgba[idx + 3] > 200 && rgba[idx + 1] > 120 && rgba[idx + 2] > 120 {
                            white_pixels += 1;
                            white_min_x = white_min_x.min(x as f64);
                            white_max_x = white_max_x.max(x as f64 + 1.0);
                            white_min_y = white_min_y.min(y as f64);
                            white_max_y = white_max_y.max(y as f64 + 1.0);
                        }
                    }
                }

                assert!(
                    weight > 0.0,
                    "badge circle missing for size={size} count={count}"
                );
                assert!(
                    white_pixels > 0,
                    "badge digits missing for size={size} count={count}"
                );

                let center = size as f64 / 2.0;
                let cx = sum_x / weight;
                let cy = sum_y / weight;
                assert!(
                    (cx - center).abs() < 0.25 && (cy - center).abs() < 0.25,
                    "circle center drifted for size={size} count={count}: ({cx}, {cy}) vs {center}"
                );

                let text_cx = (white_min_x + white_max_x) / 2.0;
                let text_cy = (white_min_y + white_max_y) / 2.0;
                assert!(
                    (text_cx - center).abs() <= 1.25 && (text_cy - center).abs() <= 1.25,
                    "digit ink box drifted for size={size} count={count}: ({text_cx}, {text_cy}) vs {center}"
                );
            }
        }
    }
}

#[cfg(test)]
mod widget_tests {
    use super::*;

    #[test]
    fn only_explicit_top_widgets_cover_other_windows() {
        assert!(widget_on_top(Some("top")));
        for mode in [None, Some("normal"), Some("bottom"), Some("unknown")] {
            assert!(!widget_on_top(mode));
        }
    }

    #[test]
    fn widget_labels_and_urls_route_per_instance() {
        assert_eq!(widget_window_label("w-1"), "widget-w-1");
        assert_eq!(widget_window_label("a b/c"), "widget-a_b_c");
        assert_eq!(widget_window_label(""), "widget-widget-1");
        assert_eq!(
            widget_instance_from_label("widget-w-1").as_deref(),
            Some("w-1")
        );
        assert_eq!(
            widget_instance_from_label("widget").as_deref(),
            Some("widget-legacy")
        );
        assert_eq!(widget_instance_from_label("main"), None);
        assert_eq!(
            widget_window_url("w-1"),
            "index.html?window=widget&instance=w-1"
        );
        assert_eq!(
            widget_window_url("a b/c"),
            "index.html?window=widget&instance=a%20b%2Fc"
        );
    }

    #[test]
    fn sanitize_widget_size_clamps_and_defaults() {
        assert_eq!(sanitize_widget_size(None, None), (320.0, 440.0));
        assert_eq!(
            sanitize_widget_size(Some(100.0), Some(80.0)),
            (240.0, 120.0)
        );
        assert_eq!(
            sanitize_widget_size(Some(2000.0), Some(3000.0)),
            (800.0, 1000.0)
        );
        assert_eq!(
            sanitize_widget_size(Some(f64::NAN), Some(480.0)),
            (320.0, 480.0)
        );
    }

    #[test]
    fn tray_labels_include_localized_widget_entry() {
        assert_eq!(tray_labels(true).2, "桌面小组件");
        assert_eq!(tray_labels(false).2, "Desktop Widget");
        assert_eq!(tray_labels(true).3, "小组件鼠标穿透");
        assert_eq!(tray_labels(false).3, "Widget click-through");
    }

    fn work_area(x: f64, y: f64, width: f64, height: f64) -> WorkArea {
        WorkArea {
            x,
            y,
            width,
            height,
        }
    }

    #[test]
    fn clamp_widget_position_keeps_visible_positions() {
        let areas = vec![work_area(0.0, 0.0, 1920.0, 1040.0)];
        assert_eq!(
            clamp_widget_position(100.0, 120.0, 320.0, 440.0, &areas),
            (100.0, 120.0)
        );
    }

    #[test]
    fn clamp_widget_position_pulls_offscreen_windows_back() {
        let areas = vec![work_area(0.0, 0.0, 1920.0, 1040.0)];
        assert_eq!(
            clamp_widget_position(5000.0, 3000.0, 320.0, 440.0, &areas),
            (1600.0, 600.0)
        );
        assert_eq!(
            clamp_widget_position(-400.0, -200.0, 320.0, 440.0, &areas),
            (0.0, 0.0)
        );
    }

    #[test]
    fn clamp_widget_position_prefers_overlapping_monitor() {
        let areas = vec![
            work_area(0.0, 0.0, 1920.0, 1040.0),
            work_area(1920.0, 0.0, 1920.0, 1040.0),
        ];
        assert_eq!(
            clamp_widget_position(2500.0, 200.0, 320.0, 440.0, &areas),
            (2500.0, 200.0)
        );
        assert_eq!(
            clamp_widget_position(3800.0, 200.0, 320.0, 440.0, &areas),
            (3520.0, 200.0)
        );
    }

    #[test]
    fn snap_widget_position_attaches_to_nearby_edges() {
        let area = work_area(0.0, 0.0, 1920.0, 1040.0);
        assert_eq!(
            snap_widget_position(8.0, 100.0, 320.0, 440.0, &area, 12.0),
            (0.0, 100.0)
        );
        assert_eq!(
            snap_widget_position(1593.0, 594.0, 320.0, 440.0, &area, 12.0),
            (1600.0, 600.0)
        );
        assert_eq!(
            snap_widget_position(200.0, 200.0, 320.0, 440.0, &area, 12.0),
            (200.0, 200.0)
        );
    }
}
