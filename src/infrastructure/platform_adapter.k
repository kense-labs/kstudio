// KStudio Infrastructure Layer: Pure-K macOS Frameless Window Chrome, Traffic-Light
// Vertical Centering, Light/Dark AppKit Appearance, Native Resize Cursors & Hit-Test Dragging.
// Uses official `kgpui.macos` + SDL3 C-ABI. Zero C/ObjC source files.

namespace platform_adapter;

import std;
import sync;
import src.domain.resource_opener;
import src.domain.text_buffer;
import src.domain.window_lifecycle;
import os;
import ffi;
import kgpui;
import kgpui.macos;
import gfx;
import src.domain.workspace;

// Shared platform seam. Rendering, editor state and KUI layout remain shared
// across targets. Native behavior is selected here and unsupported operations
// fail closed until the target adapter is implemented.
const PLATFORM_UNKNOWN: i32 = 0;
const PLATFORM_MACOS:  i32 = 1;
const PLATFORM_WINDOWS:i32 = 2;
const PLATFORM_LINUX:  i32 = 3;

const ACCESS_BACKEND_NONE:  i32 = 0;
const ACCESS_BACKEND_AX:    i32 = 1;
const ACCESS_BACKEND_UIA:   i32 = 2;
const ACCESS_BACKEND_ATSPI: i32 = 3;

const ACCESS_UNAVAILABLE: i32 = 0;
const ACCESS_DECLARED:    i32 = 1;
const ACCESS_PROBED:      i32 = 2;
const ACCESS_READY:       i32 = 3;

// A platform may declare an accessibility backend before the native semantic
// tree bridge is implemented.  Keep these two states separate so probing a
// DLL or shared object can never advertise a usable adapter by itself.
struct AccessibilityCapabilityContract {
    platform:               i32,
    backend:                i32,
    state:                  i32,
    library_loaded:         bool,
    interface_declared:     bool,
    interface_ready:        bool,
    publish_supported:      bool,
    actions_supported:      bool,
}

// Shared capabilities stay explicit even when a native platform adapter is
// unavailable.  The application can keep one layout/input path while gating
// OS-specific chrome, dialogs, URL handling and trash operations here.
struct PlatformCapabilityContract {
    platform:                i32,
    native_chrome:           bool,
    native_menu:             bool,
    native_dialogs:          bool,
    native_trash:            bool,
    open_url:                bool,
    clipboard:               bool,
    ime:                     bool,
    drag_drop:               bool,
    accessibility:           AccessibilityCapabilityContract,
}

fn platform_kind() -> i32
    ensures known: result >= PLATFORM_UNKNOWN && result <= PLATFORM_LINUX
{
    var name: u8[>..] = [];
    if !host_os(name) { return PLATFORM_UNKNOWN; }
    if name[..] == "macos" || name[..] == "darwin" { return PLATFORM_MACOS; }
    if name[..] == "windows" || name[..] == "win32" { return PLATFORM_WINDOWS; }
    if name[..] == "linux" { return PLATFORM_LINUX; }
    return PLATFORM_UNKNOWN;
}

fn is_macos() -> bool {
    return platform_kind() == PLATFORM_MACOS;
}

fn supports_native_chrome() -> bool { return is_macos(); }
fn supports_accessibility_bridge() -> bool { return is_macos(); }

// Return the platform's intended accessibility backend without claiming that
// its adapter is implemented. The probe below only checks whether the native
// library can be loaded.
fn accessibility_backend_for(platform: i32) -> i32
    requires range: platform >= PLATFORM_UNKNOWN && platform <= PLATFORM_LINUX
    ensures known: result >= ACCESS_BACKEND_NONE && result <= ACCESS_BACKEND_ATSPI
{
    if platform == PLATFORM_MACOS { return ACCESS_BACKEND_AX; }
    if platform == PLATFORM_WINDOWS { return ACCESS_BACKEND_UIA; }
    if platform == PLATFORM_LINUX { return ACCESS_BACKEND_ATSPI; }
    return ACCESS_BACKEND_NONE;
}

fn accessibility_backend() -> i32
    ensures known: result >= ACCESS_BACKEND_NONE && result <= ACCESS_BACKEND_ATSPI
{
    let p = platform_kind();
    return accessibility_backend_for(p);
}

fn accessibility_backend_name() -> const u8[:] {
    let b = accessibility_backend();
    if b == ACCESS_BACKEND_AX { return "ax"; }
    if b == ACCESS_BACKEND_UIA { return "uia"; }
    if b == ACCESS_BACKEND_ATSPI { return "atspi"; }
    return "none";
}

// Probe only the native library for a specific target.  This is deliberately
// independent from the host so platform contracts can be tested on any CI
// runner without pretending that a foreign backend is installed.
fn probe_accessibility_library_for(platform: i32) -> bool
    requires range: platform >= PLATFORM_UNKNOWN && platform <= PLATFORM_LINUX
{
    let b = accessibility_backend_for(platform);
    if b == ACCESS_BACKEND_AX { return macos::load_appkit(); }
    if b == ACCESS_BACKEND_UIA {
        let h = ffi::dlopen("uiautomationcore.dll");
        if h == 0 { return false; }
        ffi::dlclose(h);
        return true;
    }
    if b == ACCESS_BACKEND_ATSPI {
        let h0 = ffi::dlopen("libatspi.so.0");
        if h0 != 0 { ffi::dlclose(h0); return true; }
        let h1 = ffi::dlopen("libatspi.so");
        if h1 != 0 { ffi::dlclose(h1); return true; }
    }
    return false;
}

fn probe_accessibility_library() -> bool {
    return probe_accessibility_library_for(platform_kind());
}

// Windows UIA and Linux AT-SPI are probe-only until their event and semantic
// tree adapters land. This pure reducer carries the verifiable state contract.
fn accessibility_state_for(backend: i32, library_loaded: bool) -> i32
    requires backend_range: backend >= ACCESS_BACKEND_NONE && backend <= ACCESS_BACKEND_ATSPI
    ensures known: result >= ACCESS_UNAVAILABLE && result <= ACCESS_READY
    ensures none_unavailable: backend == ACCESS_BACKEND_NONE || result != ACCESS_UNAVAILABLE
    ensures ax_ready: !(backend == ACCESS_BACKEND_AX && library_loaded) || result == ACCESS_READY
    ensures loaded_probed: !(backend != ACCESS_BACKEND_NONE && library_loaded && backend != ACCESS_BACKEND_AX) || result == ACCESS_PROBED
{
    if backend == ACCESS_BACKEND_NONE { return ACCESS_UNAVAILABLE; }
    if backend == ACCESS_BACKEND_AX && library_loaded { return ACCESS_READY; }
    if library_loaded { return ACCESS_PROBED; }
    return ACCESS_DECLARED;
}

// The native semantic tree/action bridge exists only for AppKit today.  UIA
// and AT-SPI are exposed as declared/probed interfaces and intentionally stay
// fail-closed until their event and snapshot adapters are implemented.
fn accessibility_interface_declared_for(platform: i32) -> bool
    requires range: platform >= PLATFORM_UNKNOWN && platform <= PLATFORM_LINUX
    ensures known: result == (platform != PLATFORM_UNKNOWN)
{
    return platform == PLATFORM_MACOS || platform == PLATFORM_WINDOWS || platform == PLATFORM_LINUX;
}

fn accessibility_interface_ready_for(platform: i32, library_loaded: bool) -> bool
    requires range: platform >= PLATFORM_UNKNOWN && platform <= PLATFORM_LINUX
    ensures known: result == (platform == PLATFORM_MACOS && library_loaded)
{
    return platform == PLATFORM_MACOS && library_loaded;
}

fn accessibility_publish_supported_for(platform: i32, library_loaded: bool) -> bool
    requires range: platform >= PLATFORM_UNKNOWN && platform <= PLATFORM_LINUX
{
    return accessibility_interface_ready_for(platform, library_loaded);
}

fn accessibility_actions_supported_for(platform: i32, library_loaded: bool) -> bool
    requires range: platform >= PLATFORM_UNKNOWN && platform <= PLATFORM_LINUX
{
    return accessibility_interface_ready_for(platform, library_loaded);
}

// This is the executable capability contract consumed by platform tests and
// future native adapters.  Loading UIA/AT-SPI moves the state to PROBED, while
// only the existing AppKit bridge can become READY or accept semantic traffic.
fn accessibility_capability_contract_for(platform: i32, library_loaded: bool) -> AccessibilityCapabilityContract
    requires range: platform >= PLATFORM_UNKNOWN && platform <= PLATFORM_LINUX
{
    let b = accessibility_backend_for(platform);
    let state = accessibility_state_for(b, library_loaded);
    let ready = accessibility_interface_ready_for(platform, library_loaded);
    return AccessibilityCapabilityContract {
        platform: platform,
        backend: b,
        state: state,
        library_loaded: library_loaded,
        interface_declared: b != ACCESS_BACKEND_NONE,
        interface_ready: ready,
        publish_supported: ready,
        actions_supported: ready,
    };
}

fn accessibility_capability_contract() -> AccessibilityCapabilityContract {
    let p = platform_kind();
    return accessibility_capability_contract_for(p, probe_accessibility_library_for(p));
}

// Named entry points make the pending native seams discoverable to future
// UIA/AT-SPI implementations without coupling shared KUI/KGPUI code to either
// operating system's ABI.
fn windows_uia_capability(library_loaded: bool) -> AccessibilityCapabilityContract {
    return accessibility_capability_contract_for(PLATFORM_WINDOWS, library_loaded);
}

fn linux_atspi_capability(library_loaded: bool) -> AccessibilityCapabilityContract {
    return accessibility_capability_contract_for(PLATFORM_LINUX, library_loaded);
}

fn platform_capability_contract_for(platform: i32, accessibility_library_loaded: bool) -> PlatformCapabilityContract
    requires range: platform >= PLATFORM_UNKNOWN && platform <= PLATFORM_LINUX
{
    let native = platform == PLATFORM_MACOS;
    let accessibility = accessibility_capability_contract_for(platform, accessibility_library_loaded);
    return PlatformCapabilityContract {
        platform: platform,
        native_chrome: native,
        native_menu: native,
        native_dialogs: native,
        native_trash: native,
        open_url: platform != PLATFORM_UNKNOWN,
        clipboard: platform != PLATFORM_UNKNOWN,
        ime: platform != PLATFORM_UNKNOWN,
        drag_drop: platform != PLATFORM_UNKNOWN,
        accessibility: accessibility,
    };
}

fn platform_capability_contract() -> PlatformCapabilityContract {
    let p = platform_kind();
    return platform_capability_contract_for(p, probe_accessibility_library_for(p));
}

fn accessibility_adapter_state() -> i32 {
    let contract = accessibility_capability_contract();
    return contract.state;
}

fn capability(name: const u8[:]) -> bool {
    if name == "window_chrome" || name == "appkit_menu" || name == "ax" { return is_macos(); }
    if name == "open_url" { return platform_kind() != PLATFORM_UNKNOWN; }
    if name == "clipboard" || name == "ime" || name == "drag_drop" { return true; }
    return false;
}

extern fn sdl_get_system_theme() -> i32 = "SDL_GetSystemTheme";

// SDL owns the system preference, independently of our window's appearance.
// Query only while the video subsystem is active. Unknown retains the last value.
fn system_dark(previous: bool) -> bool
{
    let theme = sdl_get_system_theme();
    if theme == 1 { return false; }
    if theme == 2 { return true; }
    return previous;
}

extern fn sdl_get_windows(count: u64) -> u64 = "SDL_GetWindows";
extern fn sdl_free(ptr: u64) = "SDL_free";
extern fn sdl_set_hit_test(window: u64, callback: u64, data: u64) -> bool = "SDL_SetWindowHitTest";
extern fn sdl_create_sys_cursor(id: i32) -> u64 = "SDL_CreateSystemCursor";
extern fn sdl_set_cursor(cursor: u64) -> bool = "SDL_SetCursor";
extern fn sdl_hide_cursor() -> bool = "SDL_HideCursor";
// Linked from the pinned static SDL backend. Its Wayland cursor restoration
// loads a guest theme when both SDL and the seat still focus the same window.
extern fn sdl_set_mouse_focus(window: u64) = "SDL_SetMouseFocus";
extern ptr fn call_i32_1u(fp: u64, a: u64) -> i32;

fn release_desktop_pointer() {
    sdl_set_mouse_focus(0);
}

// Kense OS graphics v1 presents its own desktop pointer. Its Wayland bridge
// ignores client cursor surfaces. Do not load a guest Xcursor theme on enter.
fn use_desktop_pointer() -> bool {
    return sdl_hide_cursor();
}

fn kense_os_surface() -> bool {
    var surface: u8[>..] = [];
    return env("KENSE_OS_SURFACE_DIR", surface) && surface.len > 0;
}
extern fn sdl_set_text_input_area(window: u64, rect: u64, cursor: i32) -> bool = "SDL_SetTextInputArea";
extern fn sdl_add_event_watch(filter: u64, userdata: u64) -> bool = "SDL_AddEventWatch";
extern fn sdl_get_window_position(window: u64, x_ptr: u64, y_ptr: u64) -> bool = "SDL_GetWindowPosition";
extern fn sdl_raise_window(window: u64) -> bool = "SDL_RaiseWindow";

fn raise_primary_window() {
    let window = primary_sdl_window();
    if window != 0 { let _ = sdl_raise_window(window); }
}

extern fn sdl_set_window_position(window: u64, x: i32, y: i32) -> bool = "SDL_SetWindowPosition";

extern ptr fn objc_msg3(fp: u64, obj: u64, sel: u64, a: u64, b: u64, c: u64) -> u64;

const SDL_EVENT_TEXT_EDITING: u32 = 0x302;
const SDL_EVENT_TEXT_INPUT:   u32 = 0x303;
const SDL_EVENT_DROP_FILE:    u32 = 0x1000;

extern ptr fn call_cb_get(fp: u64) -> u64;
extern ptr fn call_cb_set(fp: u64, ptr: u64) -> bool;
extern ptr fn call_cb_free(fp: u64, ptr: u64);

const FULL_CONTENT_MASK: u64 = 32768; // NSWindowStyleMaskFullSizeContentView
const FULL_SCREEN_MASK:  u64 = 16384; // NSWindowStyleMaskFullScreen

const CURSOR_DEFAULT: i32 = 0;
const CURSOR_EW:      i32 = 1; // SDL_SYSTEM_CURSOR_EW_RESIZE (7)
const CURSOR_NS:      i32 = 2; // SDL_SYSTEM_CURSOR_NS_RESIZE (8)

// Live drag zones in window points (updated each frame for the active screen/mode).
var drag_bar_h: i32 = 40;
var drag_l0:    i32 = 78;
var drag_r0:    i32 = 1140;
var drag_l1:    i32 = 0;
var drag_r1:    i32 = 0;

// Cached native handles
var g_toolbar:         u64 = 0;
var g_cur_default:     u64 = 0;
var g_cur_ew:          u64 = 0;
var g_cur_ns:          u64 = 0;
var g_cur_active:      i32 = -1;
var g_last_appearance: i32 = -1;
var g_cb_loaded:       bool = false;
var g_fn_cb_get:       u64  = 0;
var g_fn_cb_set:       u64  = 0;
var g_fn_cb_free:      u64  = 0;
var g_mem_clipboard:   u8[>..] = [];
var g_ime_preedit:     u8[..128] = "";
var g_ime_start:       i32       = 0;
var g_ime_length:      i32       = 0;
var g_ime_watch_added: bool      = false;
var g_ime_frame_busy:  bool      = false;
var g_ime_changed:     bool      = false;
var g_dropped_path:    u8[..512] = "";
var g_has_drop:        bool      = false;
var g_menubar_added:   bool      = false;

export raw "kense_ime_watch" fn kense_ime_watch(userdata: u64, ev_ptr: u64) -> bool {
    if ev_ptr == 0 { return true; }
    let ev_type = ffi::load_u32(ev_ptr);
    if ev_type == SDL_EVENT_TEXT_EDITING {
        let text_ptr = ffi::load_u64(ev_ptr + 24);
        var tmp: u8[>..] = [];
        if text_ptr != 0 { let _ = ffi::cstr(text_ptr, tmp); }
        set_ime_preedit_state(tmp[..], ffi::load_i32(ev_ptr + 32), ffi::load_i32(ev_ptr + 36));
    } else if ev_type == SDL_EVENT_TEXT_INPUT {
        set_ime_preedit_state("", 0, 0);
    } else if ev_type == SDL_EVENT_DROP_FILE {
        // SDL3 SDL_DropEvent: data (const char*) is at offset 40
        let data_ptr = ffi::load_u64(ev_ptr + 40);
        if data_ptr != 0 {
            var tmp: u8[>..] = [];
            if ffi::cstr(data_ptr, tmp) && tmp.len > 0 {
                g_dropped_path.clear();
                let n = if tmp.len > 512 { 512 } else { tmp.len };
                g_dropped_path.append(tmp[0..n]);
                g_has_drop = true;
            }
        }
    }
    return true;
}

fn take_dropped_path(out: u8[>..]&) -> bool {
    out.clear();
    if !g_has_drop || g_dropped_path.len == 0 { return false; }
    out.append(g_dropped_path[..]);
    g_dropped_path.clear();
    g_has_drop = false;
    return true;
}

fn set_ime_preedit_state(text: const u8[:], start: i32, length: i32) {
    let n = text_buffer::snap_utf8_boundary(text, 128);
    if n > 0 || g_ime_preedit.len > 0 {
        g_ime_changed = true;
        g_ime_frame_busy = true;
    }
    g_ime_preedit.clear();
    if n > 0 { g_ime_preedit.append(text[0..n]); }
    g_ime_start = start;
    g_ime_length = length;
}

fn take_preedit_change() -> bool {
    let changed = g_ime_changed;
    g_ime_changed = false;
    return changed;
}

fn ime_preedit_text() -> const u8[:] { return g_ime_preedit[..]; }
fn ime_preedit_cursor() -> i32 { return g_ime_start; }
fn ime_should_suppress_key() -> bool { return g_ime_preedit.len > 0 || g_ime_frame_busy; }
fn ime_clear_frame_flag() { g_ime_frame_busy = false; }

fn ensure_clipboard_syms() {
    if g_cb_loaded { return; }
    g_cb_loaded = true;
    let self_h = ffi::dlopen("");
    if self_h != 0 {
        g_fn_cb_get  = ffi::dlsym(self_h, "SDL_GetClipboardText");
        g_fn_cb_set  = ffi::dlsym(self_h, "SDL_SetClipboardText");
        g_fn_cb_free = ffi::dlsym(self_h, "SDL_free");
    }
}

fn clipboard_get(out: u8[>..]&) -> bool {
    out.clear();
    ensure_clipboard_syms();
    if g_fn_cb_get != 0 && g_fn_cb_free != 0 {
        let p = call_cb_get(g_fn_cb_get);
        if p == 0 { return false; }
        defer call_cb_free(g_fn_cb_free, p);
        let _ = ffi::cstr(p, out);
        return out.len > 0;
    }
    if g_mem_clipboard.len > 0 {
        out.append(g_mem_clipboard[..]);
        return true;
    }
    return false;
}

fn clipboard_set(text: const u8[:]) -> bool {
    g_mem_clipboard.clear();
    if text.len > 0 { g_mem_clipboard.append(text); }
    ensure_clipboard_syms();
    if g_fn_cb_set != 0 {
        var cbuf: u8[>..] = [];
        if text.len > 0 { cbuf.append(text); }
        cbuf.push(0);
        return call_cb_set(g_fn_cb_set, ffi::slice_ptr(cbuf[..]));
    }
    return true;
}

// Anchor macOS CJK/IME candidate window precisely to the active editor/terminal caret rect (in window points)
fn set_ime_caret_rect(x: i32, y: i32, w: i32, h: i32) {
    var count_buf: u8[4] = [0; 4];
    let wins = sdl_get_windows(ffi::slice_ptr(count_buf[..]));
    if wins == 0 { return; }
    let sdl_win = ffi::load_u64(wins);
    sdl_free(wins);
    if sdl_win == 0 { return; }
    var rect_b: u8[16] = [0; 16];
    let rp = ffi::slice_ptr(rect_b[..]);
    ffi::store_i32(rp, x);
    ffi::store_i32(rp + 4, y);
    ffi::store_i32(rp + 8, if w < 2 { 2 } else { w });
    ffi::store_i32(rp + 12, if h < 14 { 14 } else { h });
    let _ = sdl_set_text_input_area(sdl_win, rp, 0);
}

fn set_drag_zones(bar_h: i32, l0: i32, r0: i32, l1: i32 = 0, r1: i32 = 0) {
    drag_bar_h = if bar_h < 24 { 24 } else if bar_h > 80 { 80 } else { bar_h };
    drag_l0 = l0;
    drag_r0 = r0;
    drag_l1 = l1;
    drag_r1 = r1;
}

// Switch native OS resize cursor (default / horizontal EW / vertical NS) with zero redundant calls.
fn set_resize_cursor(kind: i32) {
    if kind == g_cur_active { return; }
    if g_cur_default == 0 {
        g_cur_default = sdl_create_sys_cursor(0);
        g_cur_ew = sdl_create_sys_cursor(7);
        g_cur_ns = sdl_create_sys_cursor(8);
    }
    let h = if kind == CURSOR_EW { g_cur_ew } else if kind == CURSOR_NS { g_cur_ns } else { g_cur_default };
    if h != 0 {
        let _ = sdl_set_cursor(h);
        g_cur_active = kind;
    }
}

export raw "kense_titlebar_hit" fn kense_titlebar_hit(window: u64, point: u64, data: u64) -> i32 {
    if point == 0 { return 0; }
    let x = ffi::load_i32(point);
    let y = ffi::load_i32(point + 4);
    if kense_workspace::point_in_drag_zones(x, y, drag_bar_h, drag_l0, drag_r0, drag_l1, drag_r1) {
        return 1; // SDL_HITTEST_DRAGGABLE
    }
    return 0; // SDL_HITTEST_NORMAL
}

fn primary_sdl_window() -> u64 {
    let list = sdl_get_windows(0);
    if list == 0 { return 0; }
    defer sdl_free(list);
    return ffi::load_u64(list);
}

fn msg_stret_fn() -> u64 {
    let lib = ffi::dlopen("/usr/lib/libobjc.A.dylib");
    if lib != 0 {
        let s = ffi::dlsym(lib, "objc_msgSend_stret");
        if s != 0 { return s; }
    }
    return macos::system.msg;
}

// Switch macOS AppKit appearance on our window handle (far lighter than global NSApp broadcast)
// so native window shadows and traffic lights match KStudio's active theme without UI hitching.
fn set_window_appearance(ns_win: u64, dark: bool) {
    if !is_macos() { return; }
    let want: i32 = if dark { 1 } else { 0 };
    if want == g_last_appearance { return; }
    if !macos::load_appkit() { return; }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);
    let target = if ns_win != 0 { ns_win } else { macos::get(macos::cls("NSApplication"), "sharedApplication") };
    if target == 0 { return; }
    let name = if dark { "NSAppearanceNameDarkAqua" } else { "NSAppearanceNameAqua" };
    let appearance = macos::call(macos::cls("NSAppearance"), "appearanceNamed:", macos::string(name));
    if appearance != 0 {
        macos::notify1(macos::system.msg, target, macos::selector("setAppearance:"), appearance);
        g_last_appearance = want;
    }
}

// Convert the AppKit button frame to unflipped window coordinates before
// applying the measured KUI titlebar center. Never accumulate an offset.
var g_rect_msg: u64 = 0;
extern ptr fn window_rect(fp: u64, obj: u64, sel: u64, rect: macos::AXRect, view: u64) -> macos::AXRect;

extern fn wait_for_input(event: u64, timeout_ms: i32) -> bool = "SDL_WaitEventTimeout";

fn position_traffic_lights(ns_window: u64, bar_h: f64 = 40.0, trace: bool = false) {
    if !is_macos() || ns_window == 0 || !macos::load_appkit() { return; }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);
    let is_fs = (macos::get(ns_window, "styleMask") & FULL_SCREEN_MASK) != 0;
    let msg = macos::system.msg;
    if g_toolbar != 0 && (macos::flag0(msg, g_toolbar, macos::selector("isVisible")) != 0) == is_fs {
        macos::notify1(msg, g_toolbar, macos::selector("setVisible:"), if is_fs { 0 } else { 1 });
    }
    if is_fs { return; }
    if g_rect_msg == 0 { g_rect_msg = msg_stret_fn(); }
    let rect_msg = g_rect_msg;
    let window = macos::ax_rect(rect_msg, ns_window, macos::selector("frame"));
    var aligned: i64 = 0;
    for i in 3 {
        let button = macos::call(ns_window, "standardWindowButton:", i as! u64);
        let parent = macos::get(button, "superview");
        if parent == 0 { continue; }
        var frame = macos::ax_rect(rect_msg, button, macos::selector("frame"));
        let actual = window_rect(rect_msg, parent, macos::selector("convertRect:toView:"), frame, 0);
        let delta = window.h - bar_h * 0.5 - actual.y - actual.h * 0.5;
        if abs(delta) > 0.01 && abs(delta) < 10.0 {
            frame.y += if macos::flag0(msg, parent, macos::selector("isFlipped")) != 0 { -delta } else { delta };
            macos::ax_set_rect(msg, button, macos::selector("setFrame:"), frame);
        }
        if trace {
            let current = macos::ax_rect(rect_msg, button, macos::selector("frame"));
            let placed = window_rect(rect_msg, parent, macos::selector("convertRect:toView:"), current, 0);
            if abs(window.h - bar_h * 0.5 - placed.y - placed.h * 0.5) <= 0.5 { aligned += 1; }
        }
    }
    if trace { write_stderr(str("KStudio aligned traffic lights=", aligned, "\n")); }
}

// Configure CAMetalLayer for tear-free triple-buffered 120Hz ProMotion presentation.
fn tune_metal_layer_120hz(layer: u64) {
    if layer == 0 { return; }
    let sel_max = macos::selector("setMaximumDrawableCount:");
    if macos::flag1(macos::system.msg, layer, macos::selector("respondsToSelector:"), sel_max) != 0 {
        macos::notify1(macos::system.msg, layer, sel_max, 3);
        let sel_sync = macos::selector("setDisplaySyncEnabled:");
        if macos::flag1(macos::system.msg, layer, macos::selector("respondsToSelector:"), sel_sync) != 0 {
            macos::notify1(macos::system.msg, layer, sel_sync, 1);
        }
        let sel_tx = macos::selector("setPresentsWithTransaction:");
        if macos::flag1(macos::system.msg, layer, macos::selector("respondsToSelector:"), sel_tx) != 0 {
            macos::notify1(macos::system.msg, layer, sel_tx, 0);
        }
    }
}

fn configure_metal_120hz(ns_win: u64) {
    if ns_win == 0 || !macos::load_appkit() { return; }
    let cv = macos::get(ns_win, "contentView");
    if cv == 0 { return; }
    tune_metal_layer_120hz(macos::get(cv, "layer"));
    let subs = macos::get(cv, "subviews");
    if subs == 0 { return; }
    let n = macos::get(subs, "count");
    var i: u64 = 0;
    while i < n && i < 16 {
        let v = macos::call(subs, "objectAtIndex:", i);
        if v != 0 {
            tune_metal_layer_120hz(macos::get(v, "layer"));
        }
        i += 1;
    }
}

// Install borderless full-size-content-view macOS window chrome + compact unified NSToolbar
// (for native 40pt titlebar container height) + 120Hz triple-buffered Metal + SDL hit-test dragging.
fn install_window_chrome(dark: bool = false) -> u64 {
    if !supports_native_chrome() { return 0; }
    if !macos::load_appkit() { return 0; }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);

    let ns_win = sdl::cocoa_window();
    if ns_win == 0 { return 0; }
    set_window_appearance(ns_win, dark);

    let flags = macos::get(ns_win, "styleMask");
    macos::notify1(macos::system.msg, ns_win, macos::selector("setStyleMask:"), flags | FULL_CONTENT_MASK);
    macos::notify1(macos::system.msg, ns_win, macos::selector("setTitleVisibility:"), 1);
    macos::notify1(macos::system.msg, ns_win, macos::selector("setTitlebarAppearsTransparent:"), 1);
    macos::notify1(macos::system.msg, ns_win, macos::selector("setMovableByWindowBackground:"), 0);
    macos::notify1(macos::system.msg, ns_win, macos::selector("setTitlebarSeparatorStyle:"), 1);

    // Attach empty compact unified NSToolbar so NSTitlebarView expands to ~40pt cleanly,
    // keeping vertically centered traffic lights 100% unclipped inside our 40pt top bar.
    let tb_alloc = macos::get(macos::cls("NSToolbar"), "alloc");
    if tb_alloc != 0 {
        let tb = macos::call(tb_alloc, "initWithIdentifier:", macos::string("KStudioTitlebar"));
        if tb != 0 {
            macos::notify1(macos::system.msg, tb, macos::selector("setShowsBaselineSeparator:"), 0);
            macos::notify1(macos::system.msg, ns_win, macos::selector("setToolbar:"), tb);
            // NSWindowToolbarStyleUnifiedCompact = 4 (exact 40pt titlebar -> traffic light center at y=20pt)
            macos::notify1(macos::system.msg, ns_win, macos::selector("setToolbarStyle:"), 4);
            g_toolbar = tb;
        }
    }

    let sdl_win = primary_sdl_window();
    if sdl_win != 0 {
        let _ = sdl_set_hit_test(sdl_win, c_fn_ptr(kense_titlebar_hit), 0);
    }
    install_native_menubar();
    configure_metal_120hz(ns_win);
    position_traffic_lights(ns_win, 40.0);
    return ns_win;
}

fn add_ns_menu_item(menu: u64, title: const u8[:], sel_name: const u8[:], key_eq: const u8[:]) {
    if menu == 0 { return; }
    let sel_add = macos::selector("addItemWithTitle:action:keyEquivalent:");
    let act_sel: u64 = if sel_name.len > 0 { macos::selector(sel_name) } else { 0 };
    let _ = objc_msg3(macos::system.msg, menu, sel_add, macos::string(title), act_sel, macos::string(key_eq));
}

fn add_ns_submenu(menubar: u64, title: const u8[:]) -> u64 {
    let item_alloc = macos::get(macos::cls("NSMenuItem"), "alloc");
    if item_alloc == 0 { return 0; }
    let item = macos::get(item_alloc, "init");
    if item == 0 { return 0; }
    let sub_alloc = macos::get(macos::cls("NSMenu"), "alloc");
    if sub_alloc == 0 { return 0; }
    let sub = macos::call(sub_alloc, "initWithTitle:", macos::string(title));
    if sub == 0 { return 0; }
    macos::notify1(macos::system.msg, item, macos::selector("setSubmenu:"), sub);
    macos::notify1(macos::system.msg, menubar, macos::selector("addItem:"), item);
    return sub;
}

// Install clean native macOS AppKit top menu bar (KStudio / File / Edit / View / Window)
fn install_native_menubar() {
    if !is_macos() { return; }
    if g_menubar_added || !macos::load_appkit() { return; }
    let app = macos::get(macos::cls("NSApplication"), "sharedApplication");
    if app == 0 { return; }
    let bar_alloc = macos::get(macos::cls("NSMenu"), "alloc");
    if bar_alloc == 0 { return; }
    let menubar = macos::get(bar_alloc, "init");
    if menubar == 0 { return; }

    let m_app = add_ns_submenu(menubar, "KStudio");
    add_ns_menu_item(m_app, "About KStudio", "orderFrontStandardAboutPanel:", "");
    add_ns_menu_item(m_app, "Hide KStudio", "hide:", "h");
    add_ns_menu_item(m_app, "Hide Others", "hideOtherApplications:", "");
    add_ns_menu_item(m_app, "Show All", "unhideAllApplications:", "");
    add_ns_menu_item(m_app, "Quit KStudio", "terminate:", "q");

    let m_file = add_ns_submenu(menubar, "File");
    add_ns_menu_item(m_file, "Close Window", "performClose:", "");

    let m_view = add_ns_submenu(menubar, "View");
    add_ns_menu_item(m_view, "Toggle Full Screen", "toggleFullScreen:", "");

    let m_win = add_ns_submenu(menubar, "Window");
    add_ns_menu_item(m_win, "Minimize", "performMiniaturize:", "m");
    add_ns_menu_item(m_win, "Zoom", "performZoom:", "");

    macos::notify1(macos::system.msg, app, macos::selector("setMainMenu:"), menubar);
    g_menubar_added = true;
}

fn get_window_pos() -> i64, i64, bool {
    let sdl_win = primary_sdl_window();
    if sdl_win == 0 { return 0, 0, false; }
    var xb: u8[4] = [0; 4];
    var yb: u8[4] = [0; 4];
    if !sdl_get_window_position(sdl_win, ffi::slice_ptr(xb[..]), ffi::slice_ptr(yb[..])) {
        return 0, 0, false;
    }
    let rx = ffi::load_i32(ffi::slice_ptr(xb[..])) as! i64;
    let ry = ffi::load_i32(ffi::slice_ptr(yb[..])) as! i64;
    return rx, ry, true;
}

fn set_window_pos(x: i64, y: i64) {
    let sdl_win = primary_sdl_window();
    if sdl_win == 0 { return; }
    let _ = sdl_set_window_position(sdl_win, x as! i32, y as! i32);
}

fn system_is_zh() -> bool {
    if !is_macos() { return true; }
    if !macos::load_appkit() { return true; }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);
    let langs = macos::get(macos::cls("NSLocale"), "preferredLanguages");
    if langs == 0 || macos::get(langs, "count") == 0 { return true; }
    let first = macos::call(langs, "objectAtIndex:", 0);
    if first == 0 { return true; }
    var out: u8[>..] = [];
    if ffi::cstr(macos::get(first, "UTF8String"), out) && out.len >= 2 {
        return starts_with(out[..], "zh");
    }
    return true;
}

fn is_http_url(url_str: const u8[:]) -> bool {
    return resource_opener::web_uri(url_str);
}

fn portable_open_url(url_str: const u8[:]) -> bool {
    if url_str.len == 0 { return false; }
    // The fallback is intentionally restricted to a URL without shell syntax.
    // This keeps the tiny cross-platform launcher safe while preserving all
    // ordinary HTTP(S) links emitted by the editor and extension host.
    for c in url_str {
        if c == 0 || c == 10 || c == 13 || c == 39 || c == 34 || c == 59 ||
           c == 38 || c == 124 || c == 96 || c == 60 || c == 62 || c == 92 { return false; }
    }
    let p = platform_kind();
    var command: u8[>..] = [];
    if p == PLATFORM_LINUX {
        command.append("xdg-open '");
        command.append(url_str);
        command.append("' >/dev/null 2>&1 &");
    } else if p == PLATFORM_WINDOWS {
        command.append("start \"\" \"");
        command.append(url_str);
        command.append("\"");
    } else {
        return false;
    }
    command.push(0);
    var lib_name: u8[>..] = [];
    if p == PLATFORM_LINUX { lib_name.append("libc.so.6"); }
    else { lib_name.append("msvcrt.dll"); }
    let lib = ffi::dlopen(lib_name[..]);
    if lib == 0 { return false; }
    let fp = ffi::dlsym(lib, "system");
    if fp == 0 { return false; }
    return call_i32_1u(fp, ffi::slice_ptr(command[..])) == 0;
}

fn open_url(url_str: const u8[:]) -> bool {
    if url_str.len == 0 { return false; }
    if !is_http_url(url_str) { return false; }
    if !is_macos() { return portable_open_url(url_str); }
    if !macos::load_appkit() { return false; }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);
    let ns_str = macos::string(url_str);
    if ns_str == 0 { return false; }
    let ns_url = macos::call(macos::cls("NSURL"), "URLWithString:", ns_str);
    if ns_url == 0 { return false; }
    let ws = macos::get(macos::cls("NSWorkspace"), "sharedWorkspace");
    if ws == 0 { return false; }
    return macos::call(ws, "openURL:", ns_url) != 0;
}

fn pick_folder(out_path: u8[>..]&) -> bool {
    out_path.clear();
    if !is_macos() { return false; }
    if !macos::load_appkit() { return false; }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);
    let panel = macos::get(macos::cls("NSOpenPanel"), "openPanel");
    if panel == 0 { return false; }
    macos::notify1(macos::system.msg, panel, macos::selector("setCanChooseFiles:"), 0);
    macos::notify1(macos::system.msg, panel, macos::selector("setCanChooseDirectories:"), 1);
    macos::notify1(macos::system.msg, panel, macos::selector("setAllowsMultipleSelection:"), 0);
    macos::notify1(macos::system.msg, panel, macos::selector("setCanCreateDirectories:"), 1);
    if macos::get(panel, "runModal") != 1 { return false; }
    let url = macos::get(panel, "URL");
    if url == 0 { return false; }
    let p = macos::get(url, "path");
    if p == 0 { return false; }
    return ffi::cstr(macos::get(p, "UTF8String"), out_path) && out_path.len > 0;
}

fn pick_file(out_path: u8[>..]&) -> bool {
    out_path.clear();
    if !is_macos() { return false; }
    if !macos::load_appkit() { return false; }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);
    let panel = macos::get(macos::cls("NSOpenPanel"), "openPanel");
    if panel == 0 { return false; }
    macos::notify1(macos::system.msg, panel, macos::selector("setCanChooseFiles:"), 1);
    macos::notify1(macos::system.msg, panel, macos::selector("setCanChooseDirectories:"), 0);
    macos::notify1(macos::system.msg, panel, macos::selector("setAllowsMultipleSelection:"), 0);
    if macos::get(panel, "runModal") != 1 { return false; }
    let url = macos::get(panel, "URL");
    if url == 0 { return false; }
    let p = macos::get(url, "path");
    if p == 0 { return false; }
    return ffi::cstr(macos::get(p, "UTF8String"), out_path) && out_path.len > 0;
}

fn save_file_dialog(default_name: const u8[:], out_path: u8[>..]&) -> bool {
    out_path.clear();
    if !is_macos() { return false; }
    if !macos::load_appkit() { return false; }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);
    let panel = macos::get(macos::cls("NSSavePanel"), "savePanel");
    if panel == 0 { return false; }
    if default_name.len > 0 {
        let ns_name = macos::string(default_name);
        if ns_name != 0 {
            macos::notify1(macos::system.msg, panel, macos::selector("setNameFieldStringValue:"), ns_name);
        }
    }
    if macos::get(panel, "runModal") != 1 { return false; }
    let url = macos::get(panel, "URL");
    if url == 0 { return false; }
    let p = macos::get(url, "path");
    if p == 0 { return false; }
    return ffi::cstr(macos::get(p, "UTF8String"), out_path) && out_path.len > 0;
}

// NSFileManager may choose a different name if the Trash already contains
// the basename. Only the returned URL identifies this particular operation.
fn move_to_trash(path: const u8[:], resulting_path: u8[>..]&) -> bool {
    resulting_path.clear();
    if !is_macos() { return false; }
    if path.len < 2 || path[0] != '/' || path[path.len - 1] == '/' { return false; }
    for c in path { if c == 0 { return false; } }
    if !macos::load_appkit() { return false; }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);
    let fm = macos::get(macos::cls("NSFileManager"), "defaultManager");
    let sel = macos::selector("trashItemAtURL:resultingItemURL:error:");
    if fm == 0 || sel == 0 || macos::flag1(macos::system.msg, fm, macos::selector("respondsToSelector:"), sel) == 0 { return false; }
    let name = macos::string(path);
    if name == 0 { return false; }
    let url = macos::call(macos::cls("NSURL"), "fileURLWithPath:", name);
    if url == 0 { return false; }
    var result: u8[8] = [0; 8];
    let pointer = ffi::slice_ptr(result[..]);
    if macos::flag3(macos::system.msg, fm, sel, url, pointer, 0) == 0 { return false; }
    let moved = ffi::load_u64(pointer);
    if moved != 0 {
        let _ = ffi::cstr(macos::get(moved, "fileSystemRepresentation"), resulting_path);
    }
    // The move has already succeeded even if the system supplied no URL.
    return true;
}
extern fn sdl_set_event_filter(callback: u64, context: u64) = "SDL_SetEventFilter";
extern fn sdl_get_event_filter(callback: u64, context: u64) -> bool = "SDL_GetEventFilter";
extern fn sdl_remove_event_watch(callback: u64, context: u64) = "SDL_RemoveEventWatch";
extern fn sdl_destroy_cursor(cursor: u64) = "SDL_DestroyCursor";
extern fn sdl_get_displays(count: u64) -> u64 = "SDL_GetDisplays";
extern fn sdl_usable_bounds(display: u32, rect: u64) -> bool = "SDL_GetDisplayUsableBounds";
extern fn sdl_window_flags(window: u64) -> u64 = "SDL_GetWindowFlags";
extern fn sdl_window_size(window: u64, width: u64, height: u64) -> bool = "SDL_GetWindowSize";

// The callback can run off the UI thread. Coalesce a close/quit pair without
// touching editor state or letting gfx terminate before the save decision.
export raw "kstudio_close_filter" fn close_filter(context: u64, event: u64) -> bool {
    if event == 0 || context == 0 { return true; }
    if !window_lifecycle::close_event(ffi::load_u32(event)) { return true; }
    sync::raw_atomic_store(context, 1);
    return false;
}

fn begin_window_events() -> u64 {
    if sdl_get_event_filter(0, 0) { return 0; }
    let slot = sync::raw_atomic_new(0);
    if slot == 0 { return 0; }
    sdl_set_event_filter(c_fn_ptr(close_filter), slot);
    // Text editing is separate from the committed text forwarded by gfx.
    // Register on every interactive window, independent of native chrome.
    g_ime_watch_added = sdl_add_event_watch(c_fn_ptr(kense_ime_watch), 0);
    if !g_ime_watch_added {
        end_window_events(slot);
        return 0;
    }
    return slot;
}

fn take_window_close(slot: u64) -> bool {
    return slot != 0 && sync::raw_atomic_cas(slot, 1, 0);
}

fn end_window_events(slot: u64) {
    if slot != 0 {
        sdl_set_event_filter(0, 0);
        sync::raw_atomic_free(slot);
    }
    if g_ime_watch_added {
        sdl_remove_event_watch(c_fn_ptr(kense_ime_watch), 0);
        g_ime_watch_added = false;
    }
    g_ime_preedit.clear();
    g_ime_frame_busy = false;
    g_ime_changed = false;
    g_ime_start = 0;
    g_ime_length = 0;
    g_has_drop = false;
    g_dropped_path.clear();
    g_last_appearance = -1;
    if g_toolbar != 0 {
        macos::notify0(macos::system.msg, g_toolbar, macos::selector("release"));
        g_toolbar = 0;
    }
    if g_cur_default != 0 { sdl_destroy_cursor(g_cur_default); }
    if g_cur_ew != 0 { sdl_destroy_cursor(g_cur_ew); }
    if g_cur_ns != 0 { sdl_destroy_cursor(g_cur_ns); }
    g_cur_default = 0;
    g_cur_ew = 0;
    g_cur_ns = 0;
    g_cur_active = -1;
}

// Invalid, disconnected or unreachable displays leave placement to the OS.
fn restore_window_pos(x: i64, y: i64, width: i64) -> bool {
    if x < -3840 || x > 7680 || y < -2160 || y > 4320 || width < 800 || width > 4096 { return false; }
    let window = primary_sdl_window();
    if window == 0 { return false; }
    var count: u8[4] = [0; 4];
    let ids = sdl_get_displays(ffi::slice_ptr(count[..]));
    if ids == 0 { return false; }
    defer sdl_free(ids);
    let n = ffi::load_i32(ffi::slice_ptr(count[..])) as! i64;
    if n < 1 || n > 256 { return false; }
    var rect: u8[16] = [0; 16];
    let ptr = ffi::slice_ptr(rect[..]);
    for i in n {
        let display = ffi::load_u32(ids + (i as! u64) * 4);
        if !sdl_usable_bounds(display, ptr) { continue; }
        if window_lifecycle::reachable(x, y, width, ffi::load_i32(ptr), ffi::load_i32(ptr + 4),
                                       ffi::load_i32(ptr + 8), ffi::load_i32(ptr + 12)) {
            return sdl_set_window_position(window, x as! i32, y as! i32);
        }
    }
    return false;
}

fn normal_window_size() -> i64, i64, bool {
    let window = primary_sdl_window();
    if window == 0 { return 0, 0, false; }
    // SDL_WINDOW_FULLSCREEN | SDL_WINDOW_MINIMIZED | SDL_WINDOW_MAXIMIZED
    let special = (sdl_window_flags(window) & 193) != 0;
    var size: u8[8] = [0; 8];
    let ptr = ffi::slice_ptr(size[..]);
    if !sdl_window_size(window, ptr, ptr + 4) { return 0, 0, false; }
    let width = ffi::load_i32(ptr) as! i64;
    let height = ffi::load_i32(ptr + 4) as! i64;
    return width, height, window_lifecycle::normal_bounds(width, height, special);
}


// AppKit takes a CGFloat for the status item length, even on arm64.
extern ptr fn status_item_with_length(fp: u64, bar: u64, sel: u64, length: f64) -> u64;

fn remove_status_icon(item: u64) {
    if item == 0 { return; }
    let bar = macos::get(macos::cls("NSStatusBar"), "systemStatusBar");
    macos::notify1(macos::system.msg, bar, macos::selector("removeStatusItem:"), item);
    macos::notify0(macos::system.msg, item, macos::selector("release"));
}

fn install_status_icon(window: u64) -> u64 {
    if window == 0 || !is_macos() || !macos::load_appkit() { return 0; }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);
    let image = macos::call(macos::cls("NSImage"), "imageNamed:", macos::string("KStudioTemplate"));
    if image == 0 { return 0; }
    let msg = macos::system.msg;
    macos::notify1(msg, image, macos::selector("setTemplate:"), 1);
    let bar = macos::get(macos::cls("NSStatusBar"), "systemStatusBar");
    if bar == 0 { return 0; }
    let item = status_item_with_length(msg, bar, macos::selector("statusItemWithLength:"), -1.0);
    if item == 0 { return 0; }
    let _ = macos::get(item, "retain");
    let button = macos::get(item, "button");
    if button == 0 { remove_status_icon(item); return 0; }
    macos::notify1(msg, button, macos::selector("setImage:"), image);
    macos::notify1(msg, button, macos::selector("setToolTip:"), macos::string("KStudio"));
    macos::notify1(msg, button, macos::selector("setTarget:"), window);
    macos::notify1(msg, button, macos::selector("setAction:"), macos::selector("makeKeyAndOrderFront:"));
    if macos::get(button, "image") == 0 || macos::get(button, "target") != window ||
       macos::flag0(msg, image, macos::selector("isTemplate")) == 0 {
        remove_status_icon(item);
        return 0;
    }
    return item;
}
