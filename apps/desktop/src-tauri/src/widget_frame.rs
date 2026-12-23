//! 无边框小组件的非客户区和毛玻璃，只在 Windows 使用。
use std::ffi::c_void;
use tauri::Manager;

type Subclass = unsafe extern "system" fn(isize, u32, usize, isize, usize, usize) -> isize;

#[link(name = "comctl32")]
extern "system" {
    fn SetWindowSubclass(hwnd: isize, proc: Subclass, id: usize, data: usize) -> i32;
    fn RemoveWindowSubclass(hwnd: isize, proc: Subclass, id: usize) -> i32;
    fn DefSubclassProc(hwnd: isize, msg: u32, wp: usize, lp: isize) -> isize;
}

const WM_NCDESTROY: u32 = 0x0082;
const WM_NCPAINT: u32 = 0x0085;
const WM_NCACTIVATE: u32 = 0x0086;
const WM_STYLECHANGING: u32 = 0x007c;
const GWL_STYLE: i32 = -16;
// WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_MAXIMIZEBOX
// 保留 Tao 按锁定状态设置的 WS_THICKFRAME，供原生拖拽缩放使用。
// 无边框外观由 WM_NCPAINT 和 Tao 的无装饰客户区处理维持。
const SYSTEM_FRAME: u32 = 0x00cb_0000;

const WIN11_MIN_BUILD: u32 = 22000;

pub fn should_apply_acrylic(build: Option<u32>) -> bool {
    matches!(build, Some(b) if b >= WIN11_MIN_BUILD)
}

#[test]
fn acrylic_glass_is_restricted_to_windows_11_and_newer() {
    assert!(!should_apply_acrylic(None));
    assert!(!should_apply_acrylic(Some(17763)));
    assert!(!should_apply_acrylic(Some(19045)));
    assert!(should_apply_acrylic(Some(22000)));
    assert!(should_apply_acrylic(Some(26100)));
}

#[test]
fn frameless_widgets_keep_the_native_resize_flag_only_when_unlocked() {
    const WS_THICKFRAME: u32 = 0x0004_0000;
    const WS_OVERLAPPEDWINDOW: u32 = 0x00cf_0000;
    let unlocked = WS_OVERLAPPEDWINDOW;
    let locked = unlocked & !WS_THICKFRAME;
    assert_eq!(unlocked & !SYSTEM_FRAME, WS_THICKFRAME);
    assert_eq!(locked & !SYSTEM_FRAME, 0);
}

#[repr(C)]
struct StyleChange {
    old: u32,
    new: u32,
}

#[link(name = "user32")]
extern "system" {
    fn GetWindowLongW(hwnd: isize, index: i32) -> i32;
    fn SetWindowLongW(hwnd: isize, index: i32, value: i32) -> i32;
    fn SetWindowPos(
        hwnd: isize,
        after: isize,
        x: i32,
        y: i32,
        width: i32,
        height: i32,
        flags: u32,
    ) -> i32;
}

unsafe extern "system" fn frame_proc(
    hwnd: isize,
    msg: u32,
    wp: usize,
    lp: isize,
    id: usize,
    _: usize,
) -> isize {
    match msg {
        WM_NCPAINT => 0,
        // 继续让 Tao 处理焦点变化。-1 让 DefWindowProc 跳过非客户区重绘，
        // 否则在透明 WebView 下会出现经典标题栏，即使没有 WS_CAPTION。
        WM_NCACTIVATE => DefSubclassProc(hwnd, msg, wp, -1),
        // 锁定、置顶等操作会让 Tao 重新写入完整样式。保留可见性等其他位。
        WM_STYLECHANGING if wp as i32 == GWL_STYLE && lp != 0 => {
            let result = DefSubclassProc(hwnd, msg, wp, lp);
            // WM_STYLECHANGING 中 lParam 是仅在消息处理期间有效的 STYLESTRUCT。
            (*(lp as *mut StyleChange)).new &= !SYSTEM_FRAME;
            result
        }
        WM_NCDESTROY => {
            RemoveWindowSubclass(hwnd, frame_proc, id);
            DefSubclassProc(hwnd, msg, wp, lp)
        }
        _ => DefSubclassProc(hwnd, msg, wp, lp),
    }
}

pub fn install(window: &tauri::WebviewWindow) -> Result<(), String> {
    // 子类化必须在创建 HWND 的线程上执行。
    let win = window.clone();
    window
        .run_on_main_thread(move || {
            if let Ok(hwnd) = win.hwnd() {
                let raw = hwnd.0 as isize;
                if unsafe { SetWindowSubclass(raw, frame_proc, 1, 0) } == 0 {
                    crate::logging::warn(
                        Some(win.app_handle()),
                        "widget.frame",
                        "SetWindowSubclass failed",
                    );
                }
                // 首次显示前同步移除系统按钮，避免拖动时重绘关闭按钮和标题下划线。
                unsafe {
                    let style = GetWindowLongW(raw, GWL_STYLE) as u32;
                    SetWindowLongW(raw, GWL_STYLE, (style & !SYSTEM_FRAME) as i32);
                    // FRAMECHANGED | NOACTIVATE | NOZORDER | NOMOVE | NOSIZE
                    SetWindowPos(raw, 0, 0, 0, 0, 0, 0x0037);
                }
            }
        })
        .map_err(|e| e.to_string())
}

/// 通过 `ntdll!RtlGetVersion` 读取真实 Windows Build 号，不受兼容层/清单伪装影响。
pub fn windows_build_number() -> Option<u32> {
    #[repr(C)]
    struct RtlOsVersionInfoW {
        os_version_info_size: u32,
        major_version: u32,
        minor_version: u32,
        build_number: u32,
        platform_id: u32,
        csd_version: [u16; 128],
    }
    #[link(name = "kernel32")]
    extern "system" {
        fn GetModuleHandleA(name: *const u8) -> isize;
        fn GetProcAddress(module: isize, name: *const u8) -> *const c_void;
    }
    type RtlGetVersion = unsafe extern "system" fn(*mut RtlOsVersionInfoW) -> i32;
    unsafe {
        let module = GetModuleHandleA(b"ntdll.dll\0".as_ptr());
        if module == 0 {
            return None;
        }
        let proc = GetProcAddress(module, b"RtlGetVersion\0".as_ptr());
        if proc.is_null() {
            return None;
        }
        let get_version = std::mem::transmute::<*const c_void, RtlGetVersion>(proc);
        let mut info: RtlOsVersionInfoW = std::mem::zeroed();
        info.os_version_info_size = std::mem::size_of::<RtlOsVersionInfoW>() as u32;
        if get_version(&mut info) == 0 {
            Some(info.build_number)
        } else {
            None
        }
    }
}

/// 原子更新无边框窗口的物理像素坐标与尺寸，避免北/西侧缩放时的对边抖动，
/// 并绕过 Win10 下原生 `startResizeDragging` 在无边框/置底工具窗上拉不动的问题。
pub fn set_window_bounds_atomic(
    window: &tauri::WebviewWindow,
    x: i32,
    y: i32,
    width: i32,
    height: i32,
) -> Result<(), String> {
    const SWP_NOZORDER: u32 = 0x0004;
    const SWP_NOACTIVATE: u32 = 0x0010;
    const SWP_NOOWNERZORDER: u32 = 0x0200;
    let win = window.clone();
    window
        .run_on_main_thread(move || {
            if let Ok(hwnd) = win.hwnd() {
                unsafe {
                    SetWindowPos(
                        hwnd.0 as isize,
                        0,
                        x,
                        y,
                        width.max(1),
                        height.max(1),
                        SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOOWNERZORDER,
                    );
                }
            }
        })
        .map_err(|e| e.to_string())
}

/// Win10 上 `ACCENT_ENABLE_ACRYLICBLURBEHIND` 存在已知 DWM 拖动/缩放阻塞缺陷，
/// 因此仅在 Win11（Build >= 22000）启用亚克力，Win10 自动回退前端半透明圆角卡片。
pub fn apply_glass(window: &tauri::WebviewWindow) -> bool {
    if !should_apply_acrylic(windows_build_number()) {
        return false;
    }
    window
        .hwnd()
        .is_ok_and(|hwnd| accent_acrylic(hwnd.0 as isize))
        || window_vibrancy::apply_acrylic(window, Some((0, 0, 0, 1))).is_ok()
}

fn accent_acrylic(hwnd: isize) -> bool {
    #[repr(C)]
    struct Attribute {
        kind: u32,
        data: *mut c_void,
        size: usize,
    }
    #[link(name = "kernel32")]
    extern "system" {
        fn GetModuleHandleA(name: *const u8) -> isize;
        fn GetProcAddress(module: isize, name: *const u8) -> *const c_void;
    }
    type SetAttribute = unsafe extern "system" fn(isize, *mut Attribute) -> i32;
    const WCA_ACCENT_POLICY: u32 = 19;
    const ACCENT_ENABLE_ACRYLICBLURBEHIND: u32 = 4;
    // ACCENT_POLICY: state, flags, ABGR, animationId。亚克力要求 alpha 非零。
    let mut policy = [ACCENT_ENABLE_ACRYLICBLURBEHIND, 0, 0x01000000, 0];
    let mut attr = Attribute {
        kind: WCA_ACCENT_POLICY,
        data: policy.as_mut_ptr().cast(),
        size: std::mem::size_of_val(&policy),
    };
    // user32 已随 GUI 进程加载，接口同步使用栈上的策略数据。
    unsafe {
        let module = GetModuleHandleA(b"user32.dll\0".as_ptr());
        if module == 0 {
            return false;
        }
        let proc = GetProcAddress(module, b"SetWindowCompositionAttribute\0".as_ptr());
        if proc.is_null() {
            return false;
        }
        let set = std::mem::transmute::<*const c_void, SetAttribute>(proc);
        set(hwnd, &mut attr) != 0
    }
}
