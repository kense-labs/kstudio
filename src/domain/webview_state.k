// KStudio Domain Layer: Native WKWebView Panel/View State & Security Invariants.
// Pure domain module with zero OS/UI dependencies — formally verified via `k verify --solver builtin`.

namespace webview_state;

import std;

const WV_KIND_PANEL: i32 = 0; // Editor tab Webview (`createWebviewPanel`)
const WV_KIND_VIEW:  i32 = 1; // Sidebar Webview (`registerWebviewViewProvider`)

struct WebviewRect {
    x: i64 = 0,
    y: i64 = 0,
    w: i64 = 0,
    h: i64 = 0,
}

// Native WKWebView MUST be hidden whenever any KUI floating overlay (palette, context menu,
// confirm dialog, manage menu, modal settings) is open, or when rect is degenerate.
fn should_show_native_webview(
    active_webview: bool,
    rect_w: i64,
    rect_h: i64,
    overlay_open: bool,
    in_ide_mode: bool,
) -> bool
    ensures hidden_on_overlay: !overlay_open || !result
    ensures hidden_off_ide: in_ide_mode || !result
    ensures hidden_on_empty_rect: !(rect_w < 32 || rect_h < 32) || !result
    ensures exact: result == (active_webview && in_ide_mode && !overlay_open && rect_w >= 32 && rect_h >= 32)
{
    return active_webview && in_ide_mode && !overlay_open && rect_w >= 32 && rect_h >= 32;
}

// Clamp Webview subview frame strictly inside the host window bounds.
fn clamp_webview_coord(pos: i64, size: i64, viewport: i64) -> i64
    requires valid_vp: viewport >= 0 && viewport <= 16384
    requires valid_sz: size >= 0 && size <= 16384
    ensures non_neg: result >= 0
    ensures bounded: result <= viewport
{
    if pos < 0 { return 0; }
    if pos > viewport { return viewport; }
    return pos;
}

fn clamp_webview_extent(pos: i64, size: i64, viewport: i64) -> i64
    requires valid_pos: pos >= 0 && pos <= viewport
    requires valid_vp: viewport >= 0 && viewport <= 16384
    requires valid_sz: size >= 0 && size <= 16384
    ensures non_neg: result >= 0
    ensures fits: pos + result <= viewport
{
    let rem = viewport - pos;
    if size > rem { return rem; }
    return size;
}

// Validate a relative resource path requested by a Webview (strictly blocks `..`, leading `/`, `\`, NUL).
fn is_safe_webview_relpath(path: const u8[:]) -> bool
    ensures bounded: !result || (path.len >= 1 && path.len <= 512)
{
    if path.len == 0 || path.len > 512 { return false; }
    if path[0] == '/' || path[0] == '\\' { return false; }
    var seg_start: i64 = 0;
    var i: i64 = 0;
    while i < path.len {
        let c = path[i];
        if c == 0 || c == '\\' || c == '?' || c == '#' { return false; }
        if c == '/' {
            let slen = i - seg_start;
            if slen == 0 { return false; }
            if slen == 2 && path[seg_start] == '.' && path[seg_start + 1] == '.' { return false; }
            seg_start = i + 1;
        }
        i += 1;
    }
    let tail_len = path.len - seg_start;
    if tail_len == 0 { return false; }
    if tail_len == 2 && path[seg_start] == '.' && path[seg_start + 1] == '.' { return false; }
    return true;
}

// Verify an absolute file path resides strictly inside an allowed `localResourceRoots` prefix.
fn is_path_within_root(abs_path: const u8[:], root: const u8[:]) -> bool
    ensures len_ok: !result || (root.len >= 1 && abs_path.len >= root.len)
{
    if root.len == 0 || abs_path.len < root.len { return false; }
    for i in root.len {
        if abs_path[i] != root[i] { return false; }
    }
    if abs_path.len == root.len { return true; }
    if root[root.len - 1] == '/' { return true; }
    return abs_path[root.len] == '/';
}

// Constant-time-style fixed-length token match for loopback Webview auth header/URL token.
fn token_matches(a: const u8[:], b: const u8[:]) -> bool
    ensures len_eq: !result || (a.len >= 8 && a.len == b.len)
{
    if a.len < 8 || a.len != b.len { return false; }
    var diff: u8 = 0;
    for i in a.len {
        diff = diff | (a[i] ^ b[i]);
    }
    return diff == 0;
}
