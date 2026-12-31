// KStudio Infrastructure Layer: Pure-K Localhost Automation & Semantic DOM-Mirror Bridge.
// Activated ONLY when `--automation-port <port>` is passed on the CLI (zero overhead otherwise).
// Exposes:
//   GET  /state                  -> JSON snapshot of live KStudio workbench & Open VSX state
//   GET  /action?cmd=...&arg=... -> Enqueue semantic workbench action onto UI thread
//   POST /action                 -> Same via JSON/query
//   GET  /                       -> Live semantic HTML mirror for Antithesis Bombadil CDP testing

namespace automation_bridge;

import std;
import net;
import channel;
import json;

const AUTO_NONE:             i32 = 0;
const AUTO_SWITCH_MODE:      i32 = 1;
const AUTO_NAV_EXPLORER:     i32 = 2;
const AUTO_NAV_SEARCH:       i32 = 3;
const AUTO_NAV_SCM:          i32 = 4;
const AUTO_NAV_DEBUG:        i32 = 5;
const AUTO_NAV_EXTENSIONS:   i32 = 6;
const AUTO_TOGGLE_SIDEBAR:   i32 = 7;
const AUTO_TOGGLE_BOTTOM:    i32 = 8;
const AUTO_TOGGLE_THEME:     i32 = 9;
const AUTO_OPEN_PALETTE:     i32 = 10;
const AUTO_DISMISS_OVERLAYS: i32 = 11;
const AUTO_OPEN_SETTINGS:    i32 = 12;
const AUTO_EXT_SEARCH:       i32 = 13;
const AUTO_EXT_RESET_THEME:  i32 = 14;
const AUTO_TOGGLE_SPLIT:     i32 = 15;
const AUTO_SHUTDOWN_BRIDGE:  i32 = 99;

struct AutoAction {
    kind: i32      = AUTO_NONE,
    arg:  u8[..128] = "",
}

struct AutoStateSnapshot {
    frame_count:       i64      = 0,
    screen:            i32      = 0,
    mode:              i32      = 0,
    ide_nav:           i32      = 0,
    dark:              bool     = false,
    sidebar_open:      bool     = true,
    bottom_open:       bool     = false,
    split_editor:      bool     = false,
    quick_open:        bool     = false,
    settings_mode:     i32      = 0,
    open_files_count:  i64      = 0,
    active_file_idx:   i32      = -1,
    ext_installed_cnt: i64      = 0,
    ext_gallery_cnt:   i64      = 0,
    ext_gallery_load:  bool     = false,
    custom_theme:      bool     = false,
    icons_pending:     bool     = false,
    icons_cached:      i64      = 0,
    sidebar_w:         i64      = 260,
    bottom_h:          i64      = 220,
    active_file_name:  u8[..64] = "",
    editor_line: i64 = 0,
    editor_byte_column: i64 = 0,
    language_id:       u8[..256] = "",
    language_name:     u8[..256] = "",
    theme_label:       u8[..64] = "",
}

struct AutomationBridge {
    active:   bool                                = false,
    port:     i32                                 = 0,
    act_ch:   channel::Channel<AutoAction>        = channel::Channel<AutoAction> { .. },
    snap_ch:  channel::Channel<AutoStateSnapshot> = channel::Channel<AutoStateSnapshot> { .. },
    stop_ch:  channel::Channel<i32>               = channel::Channel<i32> { .. },
    tid:      i64                                 = 0,
}

fn publish_snapshot(b: AutomationBridge&, snap: const AutoStateSnapshot&) {
    if !b.active { return; }
    // Keep only the freshest snapshot in the bounded channel (non-blocking)
    var s_old = AutoStateSnapshot { .. };
    while true {
        let _, ok = channel::try_recv<AutoStateSnapshot>(b.snap_ch);
        if ok <= 0 { break; }
    }
    let _ = s_old;
    let _ = channel::try_send<AutoStateSnapshot>(b.snap_ch, snap);
}

fn write_all_fd(fd: i64, data: const u8[:]) {
    var off: i64 = 0;
    while off < data.len {
        let n = net::write(fd, data[off..data.len]);
        if n <= 0 { break; }
        off += n;
    }
}

fn send_http(conn: i64, status: const u8[:], ctype: const u8[:], body: const u8[:]) {
    var hdr: u8[>..] = [];
    hdr.append("HTTP/1.1 "); hdr.append(status); hdr.append("\r\n");
    hdr.append("Content-Type: "); hdr.append(ctype); hdr.append("\r\n");
    hdr.append("Content-Length: "); format(hdr, body.len); hdr.append("\r\n");
    hdr.append("Cache-Control: no-store\r\n");
    hdr.append("Connection: close\r\n\r\n");
    write_all_fd(conn, hdr[..]);
    if body.len > 0 { write_all_fd(conn, body); }
}

fn format_state_json(s: const AutoStateSnapshot&, out: u8[>..]&) {
    out.clear();
    out.append("{\"frame\":"); format(out, s.frame_count);
    out.append(",\"screen\":"); format(out, s.screen);
    // The public automation surface is the Rust-compatible code editor only.
    // Keep the numeric field for old clients, but never expose the removed
    // alternate workspace through JSON or the semantic mirror.
    out.append(",\"mode\":\"ide\"");
    out.append(",\"ideNav\":"); format(out, s.ide_nav);
    out.append(",\"dark\":"); out.append(if s.dark { "true" } else { "false" });
    out.append(",\"sidebarOpen\":"); out.append(if s.sidebar_open { "true" } else { "false" });
    out.append(",\"bottomOpen\":"); out.append(if s.bottom_open { "true" } else { "false" });
    out.append(",\"splitEditor\":"); out.append(if s.split_editor { "true" } else { "false" });
    out.append(",\"quickOpen\":"); out.append(if s.quick_open { "true" } else { "false" });
    out.append(",\"settingsMode\":"); format(out, s.settings_mode);
    out.append(",\"openFilesCount\":"); format(out, s.open_files_count);
    out.append(",\"activeFileIdx\":"); format(out, s.active_file_idx);
    out.append(",\"extInstalledCount\":"); format(out, s.ext_installed_cnt);
    out.append(",\"extGalleryCount\":"); format(out, s.ext_gallery_cnt);
    out.append(",\"extGalleryLoading\":"); out.append(if s.ext_gallery_load { "true" } else { "false" });
    out.append(",\"iconsPending\":"); out.append(if s.icons_pending { "true" } else { "false" });
    out.append(",\"iconsCached\":"); format(out, s.icons_cached);
    out.append(",\"customTheme\":"); out.append(if s.custom_theme { "true" } else { "false" });
    out.append(",\"sidebarW\":"); format(out, s.sidebar_w);
    out.append(",\"bottomH\":"); format(out, s.bottom_h);
    out.append(",\"activeFile\":"); json::format_string(out, s.active_file_name[..]);
    out.append(",\"editorLine\":"); format(out, s.editor_line);
    out.append(",\"editorByteColumn\":"); format(out, s.editor_byte_column);
    out.append(",\"languageId\":"); json::format_string(out, s.language_id[..]);
    out.append(",\"languageName\":"); json::format_string(out, s.language_name[..]);
    out.append(",\"themeLabel\":"); json::format_string(out, s.theme_label[..]);
    out.append("}");
}

fn format_mirror_html(s: const AutoStateSnapshot&, out: u8[>..]&) {
    out.clear();
    out.append("<!doctype html><html><head><meta charset='utf-8'><title>KStudio Bombadil Mirror</title></head><body>");
    out.append("<main id='kstudio-root' data-mode='ide");
    out.append("' data-nav='"); format(out, s.ide_nav);
    out.append("' data-dark='"); out.append(if s.dark { "1" } else { "0" });
    out.append("' data-sidebar='"); out.append(if s.sidebar_open { "1" } else { "0" });
    out.append("' data-bottom='"); out.append(if s.bottom_open { "1" } else { "0" });
    out.append("' data-quickopen='"); out.append(if s.quick_open { "1" } else { "0" });
    out.append("' data-ext-installed='"); format(out, s.ext_installed_cnt);
    out.append("' data-ext-gallery='"); format(out, s.ext_gallery_cnt);
    out.append("' data-sidebar-w='"); format(out, s.sidebar_w);
    out.append("' data-bottom-h='"); format(out, s.bottom_h);
    out.append("' data-frame='"); format(out, s.frame_count);
    out.append("'><h1>KStudio Live Semantic Mirror</h1>");
    out.append("<div id='actions'>");
    out.append("<a id='btn-explorer' href='/action?cmd=nav_explorer'>Explorer</a> ");
    out.append("<a id='btn-search' href='/action?cmd=nav_search'>Search</a> ");
    out.append("<a id='btn-scm' href='/action?cmd=nav_scm'>SCM</a> ");
    out.append("<a id='btn-debug' href='/action?cmd=nav_debug'>Debug</a> ");
    out.append("<a id='btn-ext' href='/action?cmd=nav_extensions'>Extensions</a> ");
    out.append("<a id='btn-sb' href='/action?cmd=toggle_sidebar'>Toggle Sidebar</a> ");
    out.append("<a id='btn-bot' href='/action?cmd=toggle_bottom'>Toggle Bottom</a> ");
    out.append("<a id='btn-theme' href='/action?cmd=toggle_theme'>Toggle Theme</a> ");
    out.append("<a id='btn-pal' href='/action?cmd=open_palette'>Open Palette</a> ");
    out.append("<a id='btn-esc' href='/action?cmd=dismiss_overlays'>Dismiss Overlays</a> ");
    out.append("<a id='btn-split' href='/action?cmd=toggle_split'>Toggle Split</a> ");
    out.append("<a id='btn-set' href='/action?cmd=open_settings'>Toggle Settings</a>");
    out.append("</div><pre id='state-json'>");
    var js: u8[>..] = [];
    format_state_json(s, js);
    out.append(js[..]);
    out.append("</pre></main></body></html>");
}

fn parse_action_kind(head: const u8[:], act: AutoAction&) -> bool {
    act = AutoAction { .. };
    if find(head, "cmd=switch_mode") >= 0 { act.kind = AUTO_SWITCH_MODE; return true; }
    if find(head, "cmd=nav_explorer") >= 0 { act.kind = AUTO_NAV_EXPLORER; return true; }
    if find(head, "cmd=nav_search") >= 0 { act.kind = AUTO_NAV_SEARCH; return true; }
    if find(head, "cmd=nav_scm") >= 0 { act.kind = AUTO_NAV_SCM; return true; }
    if find(head, "cmd=nav_debug") >= 0 { act.kind = AUTO_NAV_DEBUG; return true; }
    if find(head, "cmd=nav_extensions") >= 0 { act.kind = AUTO_NAV_EXTENSIONS; return true; }
    if find(head, "cmd=toggle_sidebar") >= 0 { act.kind = AUTO_TOGGLE_SIDEBAR; return true; }
    if find(head, "cmd=toggle_bottom") >= 0 { act.kind = AUTO_TOGGLE_BOTTOM; return true; }
    if find(head, "cmd=toggle_theme") >= 0 { act.kind = AUTO_TOGGLE_THEME; return true; }
    if find(head, "cmd=open_palette") >= 0 { act.kind = AUTO_OPEN_PALETTE; return true; }
    if find(head, "cmd=dismiss_overlays") >= 0 { act.kind = AUTO_DISMISS_OVERLAYS; return true; }
    if find(head, "cmd=open_settings") >= 0 { act.kind = AUTO_OPEN_SETTINGS; return true; }
    if find(head, "cmd=toggle_split") >= 0 { act.kind = AUTO_TOGGLE_SPLIT; return true; }
    if find(head, "cmd=ext_reset_theme") >= 0 { act.kind = AUTO_EXT_RESET_THEME; return true; }
    return false;
}

thread_fn bridge_server(listener: i64, act_ch: channel::Channel<AutoAction>, snap_ch: channel::Channel<AutoStateSnapshot>, stop_ch: channel::Channel<i32>) {
    var snap = AutoStateSnapshot { .. };
    loop {
        let _, stopped = channel::try_recv<i32>(stop_ch);
        if stopped > 0 { break; }
        // Drain latest state snapshot via channel memory barrier
        while true {
            let ns, ok_s = channel::try_recv<AutoStateSnapshot>(snap_ch);
            if ok_s <= 0 { break; }
            snap = ns;
        }
        let conn = net::accept(listener, 150);
        if conn <= 0 { continue; }
        // Drain again right before replying
        while true {
            let ns, ok_s = channel::try_recv<AutoStateSnapshot>(snap_ch);
            if ok_s <= 0 { break; }
            snap = ns;
        }
        var req: u8[>..] = [];
        let n = net::read(conn, req, 4096);
        if n > 0 {
            let head = req[0..req.len];
            if find(head, "GET /state") >= 0 {
                var js: u8[>..] = [];
                format_state_json(snap, js);
                send_http(conn, "200 OK", "application/json", js[..]);
            } else if find(head, "/action") >= 0 {
                var act = AutoAction { .. };
                if parse_action_kind(head, act) {
                    let _ = channel::try_send<AutoAction>(act_ch, act);
                }
                if find(head, "application/json") >= 0 {
                    send_http(conn, "200 OK", "application/json", "{\"ok\":true}");
                } else {
                    var html: u8[>..] = [];
                    format_mirror_html(snap, html);
                    send_http(conn, "200 OK", "text/html; charset=utf-8", html[..]);
                }
            } else {
                var html: u8[>..] = [];
                format_mirror_html(snap, html);
                send_http(conn, "200 OK", "text/html; charset=utf-8", html[..]);
            }
        }
        net::close(conn);
    }
    net::close(listener);
}

fn start(b: AutomationBridge&, port: i32) -> bool {
    if b.active || port <= 0 { return false; }
    let listener = net::listen_tcp("127.0.0.1", port);
    if listener <= 0 { return false; }
    b.port = port;
    b.act_ch = channel::open<AutoAction>(64);
    b.snap_ch = channel::open<AutoStateSnapshot>(8);
    b.stop_ch = channel::open<i32>(4);
    b.active = true;
    b.tid = thread_spawn(bridge_server, listener, b.act_ch, b.snap_ch, b.stop_ch);
    return true;
}

fn stop(b: AutomationBridge&) {
    if !b.active { return; }
    let _ = channel::try_send<i32>(b.stop_ch, 1);
    b.active = false;
}

fn poll_action(b: AutomationBridge&, out: AutoAction&) -> bool {
    if !b.active { return false; }
    let a, ok = channel::try_recv<AutoAction>(b.act_ch);
    if ok <= 0 { return false; }
    out = a;
    return true;
}
