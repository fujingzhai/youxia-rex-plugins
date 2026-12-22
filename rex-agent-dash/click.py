"""在指针原地补一下左键点击（仅 macOS）。

Rex 会吞掉用来切换焦点的那一下点击。窄栏拿到焦点后运行本程序，把这一下补上，位置由 Rex 自己算。
只在确实刚刚点在窄栏的文字区里时才补，不碰窗格顶栏的按钮，也不打断拖动。

用法：click.py 列数 行数 单元格像素宽 单元格像素高
"""
import ctypes
import sys
import time
from ctypes import POINTER, Structure, byref, c_bool, c_char_p, c_double, c_int, c_int32, c_long, c_uint32, c_void_p

RECENT = 0.6        # 秒。焦点是不是刚才那一下点击带来的
HOLD = 0.5          # 按住超过这么久，当作拖动
SLIP = 6            # 点。按下到松开挪动超过这么多，当作拖动
TOP = 78            # 点。窗口顶上的标签栏和窗格顶栏，不碰
EDGE = 24           # 点。窄栏文字区与窗口右边、下边的最大距离

DOWN, UP, LEFT = 1, 2, 0


class Point(Structure):
    _fields_ = [("x", c_double), ("y", c_double)]


class Rect(Structure):
    _fields_ = [("x", c_double), ("y", c_double), ("w", c_double), ("h", c_double)]


def load():
    lib = ctypes.CDLL("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
    for name, result, *args in (
        ("CGPreflightPostEventAccess", c_bool),
        ("CGEventSourceSecondsSinceLastEventType", c_double, c_int32, c_uint32),
        ("CGEventSourceButtonState", c_bool, c_int32, c_uint32),
        ("CGEventCreate", c_void_p, c_void_p),
        ("CGEventGetLocation", Point, c_void_p),
        ("CGEventCreateMouseEvent", c_void_p, c_void_p, c_uint32, Point, c_uint32),
        ("CGEventPost", None, c_uint32, c_void_p),
        ("CGWindowListCopyWindowInfo", c_void_p, c_uint32, c_uint32),
        ("CGRectMakeWithDictionaryRepresentation", c_bool, c_void_p, POINTER(Rect)),
        ("CGGetDisplaysWithPoint", c_int32, Point, c_uint32, POINTER(c_uint32), POINTER(c_uint32)),
        ("CGDisplayCopyDisplayMode", c_void_p, c_uint32),
        ("CGDisplayModeGetPixelWidth", c_long, c_void_p),
        ("CGDisplayModeGetWidth", c_long, c_void_p),
        ("CFArrayGetCount", c_long, c_void_p),
        ("CFArrayGetValueAtIndex", c_void_p, c_void_p, c_long),
        ("CFDictionaryGetValue", c_void_p, c_void_p, c_void_p),
        ("CFNumberGetValue", c_bool, c_void_p, c_int, c_void_p),
        ("CFStringCreateWithCString", c_void_p, c_void_p, c_char_p, c_uint32),
        ("CFStringGetCString", c_bool, c_void_p, c_char_p, c_long, c_uint32),
    ):
        f = getattr(lib, name)
        f.restype, f.argtypes = result, args
    return lib


def within(at, window, size, scale):
    """指针是不是在窗口右侧的窄栏文字区里。size 是列数、行数和单元格像素宽高。"""
    cols, rows, cw, ch = size
    right, bottom = window.x + window.w, window.y + window.h
    left = right - cols * cw / scale - EDGE
    top = max(window.y + TOP, bottom - (rows + 1) * ch / scale - EDGE)
    return left <= at.x < right - 2 and top <= at.y < bottom - 2


def front_window(lib, at):
    """指针所在处最前面的普通窗口：(所属程序名, 位置)。"""
    utf8 = 0x08000100
    keys = {k: lib.CFStringCreateWithCString(None, k.encode(), utf8)
            for k in ("kCGWindowLayer", "kCGWindowBounds", "kCGWindowOwnerName")}
    windows = lib.CGWindowListCopyWindowInfo(1 | 16, 0)      # 屏幕上的，不含桌面，从前到后
    for i in range(lib.CFArrayGetCount(windows) if windows else 0):
        info = lib.CFArrayGetValueAtIndex(windows, i)
        layer, rect = c_int32(-1), Rect()
        lib.CFNumberGetValue(lib.CFDictionaryGetValue(info, keys["kCGWindowLayer"]), 3, byref(layer))
        lib.CGRectMakeWithDictionaryRepresentation(
            lib.CFDictionaryGetValue(info, keys["kCGWindowBounds"]), byref(rect))
        if layer.value or not (rect.x <= at.x < rect.x + rect.w and rect.y <= at.y < rect.y + rect.h):
            continue
        name = ctypes.create_string_buffer(256)
        owner = lib.CFDictionaryGetValue(info, keys["kCGWindowOwnerName"])
        if owner:
            lib.CFStringGetCString(owner, name, 256, utf8)
        return name.value.decode("utf-8", "replace"), rect
    return "", None


def scale_at(lib, at):
    display, count = c_uint32(), c_uint32()
    lib.CGGetDisplaysWithPoint(at, 1, byref(display), byref(count))
    mode = lib.CGDisplayCopyDisplayMode(display) if count.value else None
    width = lib.CGDisplayModeGetWidth(mode) if mode else 0
    return lib.CGDisplayModeGetPixelWidth(mode) / width if width else 1.0


def run(size):
    if sys.platform != "darwin":
        return "unsupported"
    lib = load()
    if not lib.CGPreflightPostEventAccess():
        return "denied"
    if lib.CGEventSourceSecondsSinceLastEventType(0, DOWN) > RECENT:
        return "stale"

    def pointer():
        return lib.CGEventGetLocation(lib.CGEventCreate(None))

    at = pointer()
    owner, window = front_window(lib, at)
    if not owner.startswith("Rex") or not within(at, window, size, scale_at(lib, at)):
        return "elsewhere"
    limit = time.monotonic() + HOLD
    while lib.CGEventSourceButtonState(0, LEFT):
        if time.monotonic() > limit:
            return "held"
        time.sleep(0.004)
    now = pointer()
    if abs(now.x - at.x) > SLIP or abs(now.y - at.y) > SLIP:
        return "moved"
    for kind in (DOWN, UP):
        lib.CGEventPost(0, lib.CGEventCreateMouseEvent(None, kind, now, LEFT))
    return "clicked"


if __name__ == "__main__":
    print(run([float(v) for v in sys.argv[1:5]]))
