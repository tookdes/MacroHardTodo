"""打开小组件后运行 python apps/desktop/tests/check_widget_frame.py。

加 --activate 时先露出完整组件，运行期间不要移动窗口或改变背景。
加 --move 会短暂移动每个组件 16 像素并还原位置。
"""

import ctypes
import sys
import time
from ctypes import wintypes

user32 = ctypes.WinDLL("user32", use_last_error=True)
user32.WindowFromPoint.argtypes = [wintypes.POINT]
user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
enum_proc = ctypes.WINFUNCTYPE(wintypes.BOOL, wintypes.HWND, wintypes.LPARAM)
widgets = []


def sample_header(hwnd, origin, width):
    """仅采样标题上沿，避免将正文或待办内容写入文件。"""
    dc = user32.GetDC(None)
    try:
        y = origin.y + round(7 * user32.GetDpiForWindow(hwnd) / 96)
        samples = []
        for x in range(origin.x + 25, origin.x + width - 25, 8):
            hit = user32.WindowFromPoint(wintypes.POINT(x, y))
            if user32.GetAncestor(hit, 2) != hwnd:
                raise SystemExit("Uncover the widget before testing activation")
            samples.append(ctypes.windll.gdi32.GetPixel(dc, x, y))
        return samples
    finally:
        user32.ReleaseDC(None, dc)


def header_changed(hwnd, origin, width):
    before = sample_header(hwnd, origin, width)
    # WM_NCACTIVATE 触发这一问题，即使 GWL_STYLE 里没有 WS_CAPTION。
    active = user32.GetForegroundWindow() == hwnd
    for state in (not active, active):
        user32.SendMessageW(hwnd, 0x0086, state, 0)
    time.sleep(0.25)
    after = sample_header(hwnd, origin, width)
    changed = sum(
        any(abs((a >> shift & 255) - (b >> shift & 255)) > 24 for shift in (0, 8, 16))
        for a, b in zip(before, after)
    )
    print(f"HWND={hwnd} changed header samples={changed}/{len(before)}")
    return changed > len(before) // 2


def check_frame_style(hwnd):
    # 仅检查像素变化会漏掉已绘制在菜单背后的系统关闭按钮。
    system_frame = user32.GetWindowLongW(hwnd, -16) & 0x00CF0000
    print(f"HWND={hwnd} system frame flags={system_frame:#x}")
    return system_frame == 0


def move_and_restore(hwnd, rect):
    flags = 0x0015  # NOSIZE | NOZORDER | NOACTIVATE
    try:
        if not user32.SetWindowPos(hwnd, 0, rect.left + 16, rect.top, 0, 0, flags):
            raise ctypes.WinError(ctypes.get_last_error())
        time.sleep(0.25)
    finally:
        if not user32.SetWindowPos(hwnd, 0, rect.left, rect.top, 0, 0, flags):
            raise ctypes.WinError(ctypes.get_last_error())
        time.sleep(0.25)


@enum_proc
def collect(hwnd, _):
    title = ctypes.create_unicode_buffer(128)
    user32.GetWindowTextW(hwnd, title, len(title))
    if title.value == "To Do Widget" and user32.IsWindowVisible(hwnd):
        widgets.append(hwnd)
    return True


user32.EnumWindows(collect, 0)
if not widgets:
    raise SystemExit("Open a desktop widget first")

failed = False
for hwnd in widgets:
    outer, client = wintypes.RECT(), wintypes.RECT()
    origin = wintypes.POINT()
    if "--move" in sys.argv:
        if not user32.GetWindowRect(hwnd, ctypes.byref(outer)):
            raise ctypes.WinError(ctypes.get_last_error())
        move_and_restore(hwnd, outer)
    failed |= not check_frame_style(hwnd)
    if not (user32.GetWindowRect(hwnd, ctypes.byref(outer))
            and user32.GetClientRect(hwnd, ctypes.byref(client))
            and user32.ClientToScreen(hwnd, ctypes.byref(origin))):
        raise ctypes.WinError(ctypes.get_last_error())
    # SetWindowRgn 的原点是外窗左上角，WebView 的原点是客户区左上角。
    margins = (origin.x - outer.left, origin.y - outer.top,
               outer.right - origin.x - client.right, outer.bottom - origin.y - client.bottom)
    print(f"HWND={hwnd} dpi={user32.GetDpiForWindow(hwnd)} margins={margins}")
    failed |= any(margins)
    if "--activate" in sys.argv:
        failed |= header_changed(hwnd, origin, client.right)
        failed |= not check_frame_style(hwnd)

if failed:
    raise SystemExit("Widget frame mismatch or unexpected caption repaint")
