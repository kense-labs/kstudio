// KStudio Infrastructure Layer: Native macOS WKWebView Bridge + Authenticated Loopback Server.
// 100% Pure-K via `ffi::dlopen("/System/Library/Frameworks/WebKit.framework/WebKit")` + `kgpui.macos`
// + `net::listen_tcp("127.0.0.1", ...)` + `channel::Channel`. Zero C/ObjC source files.
// Security invariants (traversal block, localResourceRoots prefix guard, token check, overlay hide)
// are enforced by SMT-verified `src.domain.webview_state`.

namespace webview_macos;

import std;
import os;
import net;
import time;
import ffi;
import channel;
import kgpui;
import kgpui.macos;
import src.domain.webview_state;

extern ptr fn objc_init_rect_arg(fp: u64, obj: u64, sel: u64, x: f64, y: f64, w: f64, h: f64, arg: u64) -> u64;
extern ptr fn objc_set_rect(fp: u64, obj: u64, sel: u64, x: f64, y: f64, w: f64, h: f64);
extern ptr fn objc_msg2(fp: u64, obj: u64, sel: u64, a: u64, b: u64) -> u64;
extern ptr fn objc_bool0(fp: u64, obj: u64, sel: u64) -> u8;

const WV_CMD_SHUTDOWN: i32 = 0;
const WV_CMD_SET_ROOT: i32 = 1;

struct WvSrvCmd {
    kind:     i32       = 0,
    root_dir: u8[..256] = "",
}

struct WvClientMsg {
    wv_id:   u8[..32]  = "",
    payload: u8[..512] = "",
}

struct WebviewHost {
    webkit_loaded: bool                       = false,
    webkit_handle: u64                        = 0,
    ns_win:        u64                        = 0,
    wk_view:       u64                        = 0,
    visible:       bool                       = false,
    last_x:        i32                        = -1,
    last_y:        i32                        = -1,
    last_w:        i32                        = -1,
    last_h:        i32                        = -1,
    active_id:     u8[..32]                   = "",
    srv_started:   bool                       = false,
    srv_port:      i32                        = 0,
    srv_token:     u8[..32]                   = "",
    cmd_ch:        channel::Channel<WvSrvCmd> = channel::Channel<WvSrvCmd> { .. },
    msg_ch:        channel::Channel<WvClientMsg> = channel::Channel<WvClientMsg> { .. },
    srv_tid:       i64                        = 0,
}

fn cpy32(dst: u8[..32]&, s: const u8[:]) { dst.clear(); let n = if s.len > 32 { 32 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy256(dst: u8[..256]&, s: const u8[:]) { dst.clear(); let n = if s.len > 256 { 256 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy512(dst: u8[..512]&, s: const u8[:]) { dst.clear(); let n = if s.len > 512 { 512 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }

fn gen_session_token(out: u8[..32]&) {
    out.clear();
    let hex = "0123456789abcdef";
    var seed: u64 = (time::monotonic_ns() as! u64) ^ 0x9E3779B97F4A7C15;
    for i in 16 {
        seed ^= seed << 13;
        seed ^= seed >> 7;
        seed ^= seed << 17;
        let idx = (seed & 15) as! i64;
        out.push(hex[idx]);
    }
}

fn write_http_resp(fd: i64, status: const u8[:], content_type: const u8[:], body: const u8[:]) {
    var hdr: u8[>..] = [];
    hdr.append("HTTP/1.1 "); hdr.append(status); hdr.append("\r\n");
    hdr.append("Content-Type: "); hdr.append(content_type); hdr.append("\r\n");
    hdr.append("Access-Control-Allow-Origin: *\r\n");
    hdr.append("Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n");
    hdr.append("Access-Control-Allow-Headers: Content-Type\r\n");
    hdr.append("Content-Length: "); format(hdr, body.len); hdr.append("\r\nConnection: close\r\n\r\n");
    let _ = net::write(fd, hdr[..]);
    if body.len > 0 {
        var off: i64 = 0;
        while off < body.len {
            let n = net::write(fd, body[off..body.len]);
            if n <= 0 { break; }
            off += n;
        }
    }
}

fn guess_mime(path: const u8[:]) -> const u8[:] {
    if ends_with(path, ".js") || ends_with(path, ".mjs") { return "application/javascript; charset=utf-8"; }
    if ends_with(path, ".css") { return "text/css; charset=utf-8"; }
    if ends_with(path, ".html") || ends_with(path, ".htm") { return "text/html; charset=utf-8"; }
    if ends_with(path, ".svg") { return "image/svg+xml"; }
    if ends_with(path, ".png") { return "image/png"; }
    if ends_with(path, ".jpg") || ends_with(path, ".jpeg") { return "image/jpeg"; }
    if ends_with(path, ".json") { return "application/json; charset=utf-8"; }
    if ends_with(path, ".woff2") { return "font/woff2"; }
    return "application/octet-stream";
}

thread_fn webview_http_worker(listener: i64, token_packed_hi: u64, token_packed_lo: u64,
                              cmd_ch: channel::Channel<WvSrvCmd>, msg_ch: channel::Channel<WvClientMsg>) {
    // Reconstruct 16-byte ASCII token passed via two u64 registers (zero shared globals!)
    var token: u8[..32] = "";
    for i in 8 { token.push(((token_packed_hi >> ((i * 8) as! u64)) & 0xFF) as! u8); }
    for i in 8 { token.push(((token_packed_lo >> ((i * 8) as! u64)) & 0xFF) as! u8); }

    var allowed_root: u8[..256] = "";
    loop {
        var c = WvSrvCmd { .. };
        let rc, has_c = channel::try_recv<WvSrvCmd>(cmd_ch);
        if has_c < 0 { break; }
        if has_c > 0 {
            c = rc;
            if c.kind == WV_CMD_SHUTDOWN { break; }
            if c.kind == WV_CMD_SET_ROOT { cpy256(allowed_root, c.root_dir[..]); }
        }
        let conn = net::accept(listener, 100);
        if conn < 0 { continue; }
        var req: u8[>..] = [];
        let n = net::read(conn, req, 8192);
        if n > 0 {
            // Parse first line: METHOD /path HTTP/1.1
            var sp1: i64 = -1;
            var sp2: i64 = -1;
            for i in req.len {
                if req[i] == ' ' {
                    if sp1 < 0 { sp1 = i; } else { sp2 = i; break; }
                }
                if req[i] == '\r' || req[i] == '\n' { break; }
            }
            if sp1 > 0 && sp2 > sp1 + 1 {
                let method = req[0..sp1];
                let url_p = req[(sp1 + 1)..sp2];
                if method == "OPTIONS" {
                    write_http_resp(conn, "204 No Content", "text/plain", "");
                } else if method == "POST" && starts_with(url_p, "/msg/") {
                    // /msg/<token>/<wv_id>
                    let rest = url_p[5..url_p.len];
                    var sl: i64 = -1;
                    for i in rest.len { if rest[i] == '/' { sl = i; break; } }
                    if sl > 0 && webview_state::token_matches(token[..], rest[0..sl]) {
                        let wv_id = rest[(sl + 1)..rest.len];
                        // Extract body after \r\n\r\n
                        var body_off: i64 = -1;
                        if req.len >= 4 {
                            for i in (req.len - 3) {
                                if req[i] == '\r' && req[i + 1] == '\n' && req[i + 2] == '\r' && req[i + 3] == '\n' {
                                    body_off = i + 4;
                                    break;
                                }
                            }
                        }
                        var m = WvClientMsg { .. };
                        cpy32(m.wv_id, wv_id);
                        if body_off >= 0 && body_off < req.len {
                            cpy512(m.payload, req[body_off..req.len]);
                        }
                        let _ = channel::try_send<WvClientMsg>(msg_ch, m);
                        write_http_resp(conn, "200 OK", "application/json", "{\"ok\":true}");
                    } else {
                        write_http_resp(conn, "403 Forbidden", "text/plain", "forbidden");
                    }
                } else if method == "GET" && starts_with(url_p, "/res/") {
                    // /res/<token>/<rel_path>
                    let rest = url_p[5..url_p.len];
                    var sl: i64 = -1;
                    for i in rest.len { if rest[i] == '/' { sl = i; break; } }
                    if sl > 0 && webview_state::token_matches(token[..], rest[0..sl]) && allowed_root.len > 0 {
                        let rel = rest[(sl + 1)..rest.len];
                        if webview_state::is_safe_webview_relpath(rel) {
                            var full: u8[>..] = [];
                            full.append(allowed_root[..]);
                            if allowed_root[allowed_root.len - 1] != '/' { full.push('/'); }
                            full.append(rel);
                            if webview_state::is_path_within_root(full[..], allowed_root[..]) && os::file_exists(full[..]) {
                                var fdata: u8[>..] = [];
                                if os::read_file(full[..], fdata) {
                                    write_http_resp(conn, "200 OK", guess_mime(rel), fdata[..]);
                                } else {
                                    write_http_resp(conn, "404 Not Found", "text/plain", "not found");
                                }
                            } else {
                                write_http_resp(conn, "403 Forbidden", "text/plain", "outside root");
                            }
                        } else {
                            write_http_resp(conn, "400 Bad Request", "text/plain", "invalid path");
                        }
                    } else {
                        write_http_resp(conn, "403 Forbidden", "text/plain", "forbidden");
                    }
                } else {
                    write_http_resp(conn, "404 Not Found", "text/plain", "not found");
                }
            }
        }
        net::close(conn);
    }
    net::close(listener);
}

fn ensure_server(h: WebviewHost&) -> bool {
    if h.srv_started { return true; }
    gen_session_token(h.srv_token);
    var listener: i64 = -1;
    var port: i32 = 47831;
    while port <= 47860 {
        let fd = net::listen_tcp("127.0.0.1", port);
        if fd >= 0 { listener = fd; break; }
        port += 1;
    }
    if listener < 0 { return false; }
    h.srv_port = port;
    h.cmd_ch = channel::open<WvSrvCmd>(16);
    h.msg_ch = channel::open<WvClientMsg>(64);
    var hi: u64 = 0;
    var lo: u64 = 0;
    for i in 8 { hi |= (h.srv_token[i] as! u64) << ((i * 8) as! u64); }
    for i in 8 { lo |= (h.srv_token[8 + i] as! u64) << ((i * 8) as! u64); }
    h.srv_tid = thread_spawn(webview_http_worker, listener, hi, lo, h.cmd_ch, h.msg_ch);
    h.srv_started = true;
    return true;
}

fn set_allowed_root(h: WebviewHost&, root_dir: const u8[:]) {
    if !h.srv_started || root_dir.len == 0 { return; }
    var cmd = WvSrvCmd { kind: WV_CMD_SET_ROOT, .. };
    cpy256(cmd.root_dir, root_dir);
    let _ = channel::try_send<WvSrvCmd>(h.cmd_ch, cmd);
}

fn poll_client_msg(h: WebviewHost&, out: WvClientMsg&) -> bool {
    if !h.srv_started { return false; }
    let r, ok = channel::try_recv<WvClientMsg>(h.msg_ch);
    if ok <= 0 { return false; }
    out = r;
    return true;
}

fn ensure_wkwebview(h: WebviewHost&, ns_win: u64) -> bool {
    if ns_win == 0 { return false; }
    h.ns_win = ns_win;
    if h.wk_view != 0 { return true; }
    if !macos::load_appkit() { return false; }
    if !h.webkit_loaded {
        h.webkit_handle = ffi::dlopen("/System/Library/Frameworks/WebKit.framework/WebKit");
        h.webkit_loaded = h.webkit_handle != 0;
    }
    if !h.webkit_loaded { return false; }

    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);

    let cls_wv = macos::cls("WKWebView");
    let cls_cfg = macos::cls("WKWebViewConfiguration");
    if cls_wv == 0 || cls_cfg == 0 { return false; }

    let cfg = macos::get(macos::get(cls_cfg, "alloc"), "init");
    if cfg == 0 { return false; }
    let wv_alloc = macos::get(cls_wv, "alloc");
    if wv_alloc == 0 { return false; }
    let wv = objc_init_rect_arg(
        macos::system.msg, wv_alloc, macos::selector("initWithFrame:configuration:"),
        0.0, 0.0, 400.0, 300.0, cfg,
    );
    if wv == 0 { return false; }
    macos::notify1(macos::system.msg, wv, macos::selector("setHidden:"), 1);

    let cv = macos::get(ns_win, "contentView");
    if cv == 0 { return false; }
    macos::notify1(macos::system.msg, cv, macos::selector("addSubview:"), wv);
    h.wk_view = wv;
    h.visible = false;
    return true;
}

// Wrap extension/markdown HTML with acquireVsCodeApi() bridge pointing at authenticated loopback server
fn build_wrapped_html(h: const WebviewHost&, wv_id: const u8[:], raw_html: const u8[:], out: u8[>..]&) {
    out.clear();
    out.append("<script>(function(){var _s=null;window.acquireVsCodeApi=function(){return{");
    out.append("postMessage:function(m){try{fetch('http://127.0.0.1:");
    format(out, h.srv_port);
    out.append("/msg/"); out.append(h.srv_token[..]); out.append("/"); out.append(wv_id);
    out.append("',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(m)}).catch(function(){});}catch(e){}},");
    out.append("getState:function(){return _s;},setState:function(v){_s=v;}};};})();</script>\n");
    out.append(raw_html);
}

fn load_html(h: WebviewHost&, ns_win: u64, wv_id: const u8[:], raw_html: const u8[:], root_dir: const u8[:] = "") -> bool {
    let _ = ensure_server(h);
    if root_dir.len > 0 { set_allowed_root(h, root_dir); }
    cpy32(h.active_id, wv_id);
    if ns_win == 0 { return true; } // headless mode: server ready, skip native view
    if !ensure_wkwebview(h, ns_win) { return false; }

    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);

    var wrapped: u8[>..] = [];
    build_wrapped_html(h, wv_id, raw_html, wrapped);
    var base_s: u8[>..] = [];
    base_s.append("http://127.0.0.1:"); format(base_s, h.srv_port); base_s.append("/");
    let ns_url = macos::call(macos::cls("NSURL"), "URLWithString:", macos::string(base_s[..]));
    let _ = objc_msg2(
        macos::system.msg, h.wk_view, macos::selector("loadHTMLString:baseURL:"),
        macos::string(wrapped[..]), ns_url,
    );
    return true;
}

fn post_message_to_js(h: WebviewHost&, json_msg: const u8[:]) {
    if h.wk_view == 0 { return; }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);
    var js: u8[>..] = [];
    js.append("window.dispatchEvent(new MessageEvent('message',{data:");
    if json_msg.len > 0 && (json_msg[0] == '{' || json_msg[0] == '[' || json_msg[0] == '"') {
        js.append(json_msg);
    } else {
        js.append("\""); js.append(json_msg); js.append("\"");
    }
    js.append("}));");
    let _ = objc_msg2(
        macos::system.msg, h.wk_view, macos::selector("evaluateJavaScript:completionHandler:"),
        macos::string(js[..]), 0,
    );
}

// Synchronize native WKWebView visibility & geometry each frame, strictly governed by
// SMT-verified `webview_state::should_show_native_webview` (auto-hides on any KUI overlay!).
fn sync_frame(h: WebviewHost&, ns_win: u64, win_h: i32,
              panel_active: bool, is_ide_mode: bool, has_overlay: bool,
              x: i32, y: i32, w: i32, h_px: i32) {
    let show = webview_state::should_show_native_webview(panel_active, w, h_px, has_overlay, is_ide_mode);
    if h.wk_view == 0 {
        if !show || ns_win == 0 { return; }
        if !ensure_wkwebview(h, ns_win) { return; }
    }
    let pool = macos::pool_push(macos::system.push);
    defer macos::pool_pop(macos::system.pop, pool);

    if !show {
        if h.visible {
            macos::notify1(macos::system.msg, h.wk_view, macos::selector("setHidden:"), 1);
            h.visible = false;
        }
        return;
    }
    let vp_h: i64 = if win_h > 0 && win_h <= 16384 { win_h } else { 4096 };
    let sw: i64 = if w < 0 { 0 } else if w > 16384 { 16384 } else { w };
    let sh: i64 = if h_px < 0 { 0 } else if h_px > 16384 { 16384 } else { h_px };
    let cx = webview_state::clamp_webview_coord(x, sw, 16384) as! i32;
    let cy = webview_state::clamp_webview_coord(y, sh, vp_h) as! i32;
    let cw = webview_state::clamp_webview_extent(cx, sw, 16384) as! i32;
    let ch = webview_state::clamp_webview_extent(cy, sh, vp_h) as! i32;
    if cx != h.last_x || cy != h.last_y || cw != h.last_w || ch != h.last_h {
        let cv = macos::get(ns_win, "contentView");
        let flipped = cv != 0 && objc_bool0(macos::system.msg, cv, macos::selector("isFlipped")) != 0;
        let fy: f64 = if flipped { cy } else { win_h - cy - ch };
        objc_set_rect(macos::system.msg, h.wk_view, macos::selector("setFrame:"), cx, fy, cw, ch);
        h.last_x = cx; h.last_y = cy; h.last_w = cw; h.last_h = ch;
    }
    if !h.visible {
        macos::notify1(macos::system.msg, h.wk_view, macos::selector("setHidden:"), 0);
        h.visible = true;
    }
}

fn shutdown(h: WebviewHost&) {
    if h.wk_view != 0 {
        let pool = macos::pool_push(macos::system.push);
        macos::notify1(macos::system.msg, h.wk_view, macos::selector("setHidden:"), 1);
        let _ = macos::get(h.wk_view, "removeFromSuperview");
        macos::pool_pop(macos::system.pop, pool);
        h.wk_view = 0;
        h.visible = false;
    }
    if h.srv_started {
        let _ = channel::try_send<WvSrvCmd>(h.cmd_ch, WvSrvCmd { kind: WV_CMD_SHUTDOWN, .. });
        channel::close<WvSrvCmd>(h.cmd_ch);
        channel::close<WvClientMsg>(h.msg_ch);
        if h.srv_tid > 0 { thread_wait(h.srv_tid); }
        channel::release<WvSrvCmd>(h.cmd_ch);
        channel::release<WvClientMsg>(h.msg_ch);
        h.srv_started = false;
    }
}

fn append_html_escaped(out: u8[>..]&, s: const u8[:]) {
    for i in s.len {
        let c = s[i];
        if c == '<' { out.append("&lt;"); }
        else if c == '>' { out.append("&gt;"); }
        else if c == '&' { out.append("&amp;"); }
        else { out.push(c); }
    }
}

fn append_inline_math(out: u8[>..]&, s: const u8[:]) {
    var p: i64 = 0;
    while p < s.len {
        var q = p;
        while q < s.len && s[q] != '$' { q += 1; }
        if q > p { append_html_escaped(out, s[p..q]); }
        if q >= s.len { break; }
        let display = q + 1 < s.len && s[q + 1] == '$';
        var start = q + 1;
        if display { start = q + 2; }
        var r = start;
        var close: i64 = -1;
        while r < s.len {
            if s[r] == '$' && (!display || (r + 1 < s.len && s[r + 1] == '$')) {
                close = r;
                break;
            }
            r += 1;
        }
        if close < 0 {
            append_html_escaped(out, s[q..s.len]);
            break;
        }
        if display { out.append("<div class='math-block'>"); }
        else { out.append("<span class='math'>"); }
        append_html_escaped(out, s[start..close]);
        if display { out.append("</div>"); p = close + 2; }
        else { out.append("</span>"); p = close + 1; }
    }
}

// Built-in Pure-K Markdown -> Styled HTML renderer for Live Markdown Preview inside WKWebView
fn markdown_to_html(md: const u8[:], dark: bool, out: u8[>..]&) {
    out.clear();
    let bg  = if dark { "#18181B" } else { "#FFFFFF" };
    let fg  = if dark { "#E4E4E7" } else { "#18181B" };
    let sub = if dark { "#A1A1AA" } else { "#52525B" };
    let cb  = if dark { "#27272A" } else { "#F4F4F5" };
    let bd  = if dark { "#3F3F46" } else { "#E4E4E7" };
    out.append("<!doctype html><html><head><meta charset='utf-8'><style>");
    out.append("body{font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',sans-serif;margin:0;padding:24px 32px;line-height:1.65;background:");
    out.append(bg); out.append(";color:"); out.append(fg);
    out.append(";}h1,h2,h3{border-bottom:1px solid "); out.append(bd);
    out.append(";padding-bottom:6px;margin-top:22px;}pre{background:"); out.append(cb);
    out.append(";padding:12px 14px;border-radius:8px;overflow:auto;font-family:'Fira Code',Menlo,monospace;font-size:13px;}code{background:");
    out.append(cb); out.append(";padding:2px 5px;border-radius:4px;font-family:Menlo,monospace;font-size:13px;}blockquote{border-left:3px solid #3B82F6;margin:10px 0;padding:4px 14px;color:");
    out.append(sub); out.append(";}li{margin:4px 0;}.math{font-family:serif;font-style:italic;padding:0 2px;}.math-block{font-family:serif;font-style:italic;text-align:center;margin:12px 0;}.mermaid{background:"); out.append(cb); out.append(";padding:12px;border-radius:8px;white-space:pre;font-family:monospace;}</style></head><body>");

    var in_code = false;
    var in_mermaid = false;
    var i: i64 = 0;
    while i < md.len {
        var e = i;
        while e < md.len && md[e] != '\n' { e += 1; }
        let ln = md[i..e];
        i = if e < md.len { e + 1 } else { md.len };
        if starts_with(ln, "```mermaid") {
            if !in_code { out.append("<div class='mermaid'>"); in_code = true; in_mermaid = true; }
            continue;
        }
        if starts_with(ln, "```") {
            if !in_code { out.append("<pre><code>"); in_code = true; }
            else if in_mermaid { out.append("</div>"); in_code = false; in_mermaid = false; }
            else { out.append("</code></pre>"); in_code = false; }
            continue;
        }
        if in_code {
            append_html_escaped(out, ln);
            out.push('\n');
            continue;
        }
        if starts_with(ln, "### ") { out.append("<h3>"); append_inline_math(out, ln[4..ln.len]); out.append("</h3>"); }
        else if starts_with(ln, "## ") { out.append("<h2>"); append_inline_math(out, ln[3..ln.len]); out.append("</h2>"); }
        else if starts_with(ln, "# ") { out.append("<h1>"); append_inline_math(out, ln[2..ln.len]); out.append("</h1>"); }
        else if starts_with(ln, "> ") { out.append("<blockquote>"); append_inline_math(out, ln[2..ln.len]); out.append("</blockquote>"); }
        else if starts_with(ln, "- ") || starts_with(ln, "* ") { out.append("<li>"); append_inline_math(out, ln[2..ln.len]); out.append("</li>"); }
        else if ln.len == 0 { out.append("<br>"); }
        else { out.append("<p>"); append_inline_math(out, ln); out.append("</p>"); }
    }
    if in_code { if in_mermaid { out.append("</div>"); } else { out.append("</code></pre>"); } }
    out.append("</body></html>");
}
