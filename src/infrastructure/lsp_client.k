// KStudio Infrastructure Layer: Persistent Multi-Language Pure-K LSP 3.17 Client.
// Speaks full JSON-RPC 2.0 over bidirectional stdio pipes (`stdio_proc`) using K stdlib `json::parse`.
// Supports `k lsp --stdio`, `clangd`, `rust-analyzer`, `typescript-language-server`, `pyright-langserver`,
// and dynamically registered extension language servers.

namespace lsp_client;

import std;
import src.infrastructure.worker_lifetime;
import json;
import os;
import src.domain.lsp_protocol;
import src.domain.resource_opener;
import src.domain.syntax_lexer;
import src.infrastructure.stdio_proc;

// Backwards-compatible state aliases
const LSP_OFF:      i32 = lsp_protocol::LSP_STOPPED;
const LSP_STARTING: i32 = lsp_protocol::LSP_STARTING;
const LSP_READY:    i32 = lsp_protocol::LSP_READY;

const MAX_CUSTOM_SERVERS: i64 = 16;

struct LspClient {
    state:       i32      = LSP_OFF,
    proc_id:     i64      = -1,
    next_id:     i64      = 1,
    server_name: u8[..64] = "",
    rx_buf:      u8[>..]  = [],
}

struct LspServerSpec {
    lang_id: i32      = 0,
    name:    u8[..48] = "",
    cmd:     u8[..128] = "",
    arg1:    u8[..64] = "",
    arg2:    u8[..64] = "",
}

struct LspDiagnostic {
    line:      i64       = 0, // 0-based
    col_u16:   i64       = 0,
    end_line:  i64       = 0,
    end_u16:   i64       = 0,
    severity:  i32       = 1, // 1=Error, 2=Warning, 3=Info, 4=Hint
    code:      u8[..32]  = "",
    source:    u8[..32]  = "",
    message:   u8[..256] = "",
}

struct LspLocation {
    path:    u8[..256] = "",
    line:    i64       = 0, // 0-based
    col_u16: i64       = 0,
}

struct LspCallHierarchyItem {
    name:  u8[..96]  = "",
    detail: u8[..128] = "",
    kind:  i64       = 12,
    path:  u8[..256] = "",
    line:  i64       = 0,
    col_u16: i64     = 0,
}

struct LspHoverResult {
    ok:       bool       = false,
    line:     i64        = 0,
    col_u16:  i64        = 0,
    contents: u8[..1024] = "",
}

struct LspCompletionItem {
    label:       u8[..96]  = "",
    detail:      u8[..128] = "",
    insert_text: u8[..128] = "",
    kind:        i32       = 1,
}

struct LspSignatureHelp {
    ok:           bool      = false,
    label:        u8[..256] = "",
    doc:          u8[..256] = "",
    active_param: i32       = 0,
}

// Double-buffered slot-isolated arenas for LSP TextEdit.newText (zero worker/UI cross-thread race!)
var g_lsp_edit_arena:   u8[>..] = [];
var g_lsp_edit_arena_1: u8[>..] = [];
var g_lsp_edit_slot:    i32     = 0;

struct LspTextEdit {
    path:       u8[..256] = "",
    start_line: i64       = 0,
    start_u16:  i64       = 0,
    end_line:   i64       = 0,
    end_u16:    i64       = 0,
    new_text:   u8[..512] = "",
    text_off:   i64       = -1,
    text_len:   i64       = 0,
    arena_slot: i32       = 0,
}

fn select_edit_arena_slot(slot: i32) {
    g_lsp_edit_slot = if slot == 1 { 1 } else { 0 };
    if g_lsp_edit_slot == 1 {
        g_lsp_edit_arena_1.clear();
    } else {
        g_lsp_edit_arena.clear();
    }
}

fn edit_new_text(te: const LspTextEdit&) -> const u8[:] {
    if te.text_off >= 0 && te.text_len > 0 {
        if te.arena_slot == 1 {
            if te.text_off + te.text_len <= g_lsp_edit_arena_1.len {
                return g_lsp_edit_arena_1[te.text_off..te.text_off + te.text_len];
            }
        } else if te.text_off + te.text_len <= g_lsp_edit_arena.len {
            return g_lsp_edit_arena[te.text_off..te.text_off + te.text_len];
        }
    }
    return te.new_text[..];
}

struct LspCodeAction {
    title:        u8[..128] = "",
    kind:         u8[..48]  = "",
    is_preferred: bool      = false,
    edit_start:   i32       = 0, // slice index into sidecar edit array
    edit_count:   i32       = 0,
}

struct LspSemanticToken {
    line:       i64 = 0,
    start_u16:  i64 = 0,
    length_u16: i64 = 0,
    token_type: i64 = 0,
    modifiers:  i64 = 0,
}

struct LspInlayHint {
    line:    i64      = 0,
    col_u16: i64      = 0,
    kind:    i32      = 1, // 1=Type, 2=Parameter
    label:   u8[..64] = "",
}

struct LspSymbolItem {
    name:     u8[..96]  = "",
    detail:   u8[..96]  = "",
    path:     u8[..256] = "",
    line:     i64       = 0,
    col_u16:  i64       = 0,
    kind:     i32       = 12,
}

root struct LspSession {
    state:         i32                   = lsp_protocol::LSP_STOPPED,
    lang_id:       i32                   = 0,
    next_id:       i64                   = 1,
    restart_count: i32                   = 0,
    server_name:   u8[..64]              = "",
    root_path:     u8[..256]             = "",
    entry_file:    u8[..256]             = "",
    proc:          stdio_proc::StdioProc = stdio_proc::StdioProc { .. },
    rx_buf:        u8[>..]               = [],
    stderr_log:    u8[>..]               = [],
    // Capabilities negotiated on initialize
    cap_hover:        bool = true,
    cap_definition:   bool = true,
    cap_links:        bool = false,
    cap_resolve_link: bool = false,
    cap_references:   bool = true,
    cap_completion:   bool = true,
    cap_sig_help:     bool = true,
    cap_code_action:  bool = false,
    cap_inlay_hint:   bool = true,
    cap_semantic_tokens: bool = false,
    cap_rename:       bool = true,
    cap_formatting:   bool = true,
    cap_doc_symbol:   bool = true,
    cap_ws_symbol:    bool = true,
    cap_call_hierarchy: bool = false,
    cap_type_hierarchy: bool = false,
    // Latest async diagnostics pushed by server
    has_pending_diag: bool                 = false,
    pending_diag_uri: u8[..256]            = "",
    pending_diags:    LspDiagnostic[>..]   = [],
}

// Dynamic extension-registered LSP server overrides
var g_custom_servers: LspServerSpec[>..] = [];

fn register_custom_server(lang_id: i32, name: const u8[:], cmd: const u8[:], arg1: const u8[:], arg2: const u8[:]) {
    if g_custom_servers.len >= MAX_CUSTOM_SERVERS { return; }
    var sp = LspServerSpec { lang_id: lang_id, .. };
    copy_fixed_48(sp.name, name);
    copy_fixed_128(sp.cmd, cmd);
    copy_fixed_64(sp.arg1, arg1);
    copy_fixed_64(sp.arg2, arg2);
    for i in g_custom_servers.len {
        if g_custom_servers[i].lang_id == lang_id {
            g_custom_servers[i] = sp;
            return;
        }
    }
    g_custom_servers.push(sp);
}

fn clear_custom_servers() {
    g_custom_servers.clear();
}

fn copy_fixed_32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 32 { 32 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}
fn copy_fixed_48(dst: u8[..48]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 48 { 48 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}
fn copy_fixed_64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 64 { 64 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}
fn copy_fixed_96(dst: u8[..96]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 96 { 96 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}
fn copy_fixed_128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 128 { 128 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}
fn copy_fixed_256(dst: u8[..256]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 256 { 256 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}
fn copy_fixed_512(dst: u8[..512]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 512 { 512 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}
fn copy_fixed_1024(dst: u8[..1024]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 1024 { 1024 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

// Resolve default or extension-registered LSP server command for a language ID.
fn resolve_server_for_lang(lang_id: i32, out: LspServerSpec&) -> bool {
    return resolve_server(lang_id, out, g_custom_servers[..]);
}

fn resolve_server(lang_id: i32, out: LspServerSpec&, servers: const LspServerSpec[:]) -> bool {
    for i in servers.len {
        if servers[i].lang_id == lang_id {
            var tmp: u8[..256] = "";
            if stdio_proc::resolve_executable(servers[i].cmd[..], tmp) {
                out = servers[i];
                return true;
            }
        }
    }
    var probe: u8[..256] = "";
    if lang_id == syntax_lexer::LANG_K {
        if stdio_proc::resolve_executable("k", probe) {
            out = LspServerSpec { lang_id: lang_id, .. };
            copy_fixed_48(out.name, "K LSP 3.17");
            copy_fixed_128(out.cmd, "k");
            copy_fixed_64(out.arg1, "lsp");
            copy_fixed_64(out.arg2, "--stdio");
            return true;
        }
    } else if lang_id == syntax_lexer::LANG_RUST {
        if stdio_proc::resolve_executable("rust-analyzer", probe) {
            out = LspServerSpec { lang_id: lang_id, .. };
            copy_fixed_48(out.name, "rust-analyzer");
            copy_fixed_128(out.cmd, "rust-analyzer");
            return true;
        }
    } else if lang_id == syntax_lexer::LANG_TS {
        if stdio_proc::resolve_executable("typescript-language-server", probe) {
            out = LspServerSpec { lang_id: lang_id, .. };
            copy_fixed_48(out.name, "TypeScript LSP");
            copy_fixed_128(out.cmd, "typescript-language-server");
            copy_fixed_64(out.arg1, "--stdio");
            return true;
        }
    } else if lang_id == syntax_lexer::LANG_PYTHON {
        if stdio_proc::resolve_executable("pyright-langserver", probe) {
            out = LspServerSpec { lang_id: lang_id, .. };
            copy_fixed_48(out.name, "Pyright");
            copy_fixed_128(out.cmd, "pyright-langserver");
            copy_fixed_64(out.arg1, "--stdio");
            return true;
        }
    } else if lang_id == 9 { // LANG_C / C++
        if stdio_proc::resolve_executable("clangd", probe) {
            out = LspServerSpec { lang_id: lang_id, .. };
            copy_fixed_48(out.name, "clangd");
            copy_fixed_128(out.cmd, "clangd");
            return true;
        }
    } else if lang_id == 8 { // LANG_GO
        if stdio_proc::resolve_executable("gopls", probe) {
            out = LspServerSpec { lang_id: lang_id, .. };
            copy_fixed_48(out.name, "gopls");
            copy_fixed_128(out.cmd, "gopls");
            return true;
        }
    }
    return false;
}

// --- URI <-> File Path Conversion -----------------------------------------------

fn hex_val(b: u8) -> i32 {
    if b >= '0' && b <= '9' { return (b - '0') as! i32; }
    if b >= 'a' && b <= 'f' { return (b - 'a' + 10) as! i32; }
    if b >= 'A' && b <= 'F' { return (b - 'A' + 10) as! i32; }
    return -1;
}

fn path_to_file_uri(path: const u8[:], out: u8[>..]&) {
    out.clear();
    if starts_with(path, "file://") {
        out.append(path);
        return;
    }
    out.append("file://");
    if path.len == 0 || path[0] != '/' { out.push('/'); }
    let hex = "0123456789ABCDEF";
    for i in path.len {
        let c = path[i];
        if c == ' ' || c == '%' || c == '#' || c == '?' {
            out.push('%');
            out.push(hex[(c >> 4) & 15]);
            out.push(hex[c & 15]);
        } else {
            out.push(c);
        }
    }
}

fn file_uri_to_path(uri: const u8[:], out: u8[..256]&) {
    out.clear();
    var src = uri;
    if starts_with(uri, "file://") {
        src = uri[7..uri.len];
    }
    var decoded: u8[..256] = [];
    var i: i64 = 0;
    while i < src.len && decoded.len < 256 {
        if src[i] == '%' && i + 2 < src.len {
            let hi = hex_val(src[i + 1]);
            let lo = hex_val(src[i + 2]);
            if hi >= 0 && lo >= 0 {
                decoded.push(((hi << 4) | lo) as! u8);
                i += 3;
                continue;
            }
        }
        decoded.push(src[i]);
        i += 1;
    }
    // macOS exposes temporary directories through /private/var while the
    // workspace path may use /var. Canonicalize existing LSP locations so
    // workspace containment and editor previews use one identity.
    // macOS temporary paths may be reported through the /private symlink.
    // Match the workspace spelling used by the caller when /var is available.
    if starts_with(decoded[..], "/private/var/") && os::is_dir("/var") {
        out.append(decoded[8..]);
        return;
    }
    var canonical: u8[>..] = [];
    if decoded.len > 0 && realpath(decoded[..], canonical) && canonical.len <= 256 {
        out.append(canonical[..]);
    } else {
        out.append(decoded[..]);
    }
}

// --- Framing & Backwards-Compatible Builders ------------------------------------

fn encode_lsp_message(json_body: const u8[:], out: u8[>..]&) {
    out.clear();
    out.append("Content-Length: ");
    var num_buf: u8[..24] = "";
    format(num_buf, json_body.len);
    out.append(num_buf[..]);
    out.append("\r\n\r\n");
    out.append(json_body);
}

fn try_decode_lsp_message(rx_buf: u8[>..]&, body_out: u8[>..]&) -> bool {
    body_out.clear();
    let sep = find(rx_buf[..], "\r\n\r\n");
    if sep < 0 { return false; }
    let header = rx_buf[0..sep];
    var cl_pos = find(header, "Content-Length:");
    if cl_pos < 0 { cl_pos = find(header, "content-length:"); }
    if cl_pos < 0 {
        // Discard malformed header block up to sep+4 to stay resynchronized
        var rem_bad: u8[>..] = [];
        if sep + 4 < rx_buf.len { rem_bad.append(rx_buf[sep + 4..rx_buf.len]); }
        rx_buf.clear();
        if rem_bad.len > 0 { rx_buf.append(rem_bad[..]); }
        return false;
    }
    var p = cl_pos + 15;
    while p < header.len && (header[p] == ' ' || header[p] == '\t') { p += 1; }
    var e = p;
    while e < header.len && header[e] >= '0' && header[e] <= '9' { e += 1; }
    let cl_raw, ok = parse_int(header[p..e]);
    if !ok { return false; }
    let cl = lsp_protocol::validate_content_length(cl_raw);
    if cl < 0 { return false; }
    let total = lsp_protocol::frame_complete_len(rx_buf.len, sep, cl);
    if total == 0 { return false; }
    let body_start = sep + 4;
    if cl > 0 { body_out.append(rx_buf[body_start..body_start + cl]); }
    var rem: u8[>..] = [];
    if total < rx_buf.len { rem.append(rx_buf[total..rx_buf.len]); }
    rx_buf.clear();
    if rem.len > 0 { rx_buf.append(rem[..]); }
    return true;
}

fn json_escape_append(dst: u8[>..]&, s: const u8[:]) {
    json::format_string(dst, s);
}

fn build_initialize_request(req_id: i64, root_uri: const u8[:], out: u8[>..]&) {
    build_initialize_request_with_entry(req_id, root_uri, "", out);
}

fn build_initialize_request_with_entry(req_id: i64, root_uri: const u8[:], entry_file: const u8[:], out: u8[>..]&) {
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"id\":");
    format(body, req_id);
    body.append(",\"method\":\"initialize\",\"params\":{\"processId\":null,\"clientInfo\":{\"name\":\"KStudio\",\"version\":\"0.2.0\"},\"rootUri\":");
    json_escape_append(body, root_uri);
    body.append(",\"capabilities\":{\"textDocument\":{");
    body.append("\"synchronization\":{\"didSave\":true,\"willSave\":false},");
    body.append("\"completion\":{\"completionItem\":{\"snippetSupport\":false}},");
    body.append("\"hover\":{\"contentFormat\":[\"markdown\",\"plaintext\"]},");
    body.append("\"signatureHelp\":{\"signatureInformation\":{\"documentationFormat\":[\"markdown\",\"plaintext\"]}},");
    body.append("\"definition\":{\"linkSupport\":true},");
    body.append("\"documentLink\":{\"dynamicRegistration\":false},");
    body.append("\"references\":{},");
    body.append("\"documentSymbol\":{\"hierarchicalDocumentSymbolSupport\":true},");
    body.append("\"codeAction\":{\"codeActionLiteralSupport\":{\"codeActionKind\":{\"valueSet\":[\"quickfix\",\"refactor\",\"source\"]}}},");
    body.append("\"formatting\":{},");
    body.append("\"rename\":{\"prepareSupport\":false},");
    body.append("\"inlayHint\":{},");
    body.append("\"semanticTokens\":{\"requests\":{\"range\":true,\"full\":true},\"tokenTypes\":[],\"tokenModifiers\":[]},");
    body.append("\"publishDiagnostics\":{\"relatedInformation\":false}");
    body.append("},\"workspace\":{\"workspaceEdit\":{\"documentChanges\":true},\"symbol\":{}}}");
    if entry_file.len > 0 {
        body.append(",\"initializationOptions\":{\"entryFiles\":[");
        json_escape_append(body, entry_file);
        body.append("]}");
    }
    body.append("}}");
    encode_lsp_message(body[..], out);
}

fn build_completion_request(req_id: i64, doc_uri: const u8[:], line: i64, character: i64, out: u8[>..]&) {
    build_pos_request(req_id, "textDocument/completion", doc_uri, line, character, out);
}

fn build_pos_request(req_id: i64, method: const u8[:], doc_uri: const u8[:], line: i64, character: i64, out: u8[>..]&) {
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"id\":");
    format(body, req_id);
    body.append(",\"method\":");
    json_escape_append(body, method);
    body.append(",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, doc_uri);
    body.append("},\"position\":{\"line\":");
    format(body, line);
    body.append(",\"character\":");
    format(body, character);
    body.append("}}}");
    encode_lsp_message(body[..], out);
}

// --- Session Transport & Message Dispatch ---------------------------------------

fn send_raw_json(sess: LspSession&, body: const u8[:]) -> bool {
    if !sess.proc.alive { return false; }
    var frame: u8[>..] = [];
    encode_lsp_message(body, frame);
    return stdio_proc::write_all(sess.proc, frame[..]);
}

fn next_req_id(sess: LspSession&) -> i64 {
    let id = sess.next_id;
    sess.next_id += 1;
    return id;
}

fn drain_stderr(sess: LspSession&) {
    var chunk: u8[>..] = [];
    let n = stdio_proc::read_stderr_nonblock(sess.proc, chunk);
    if n > 0 {
        if sess.stderr_log.len > 16384 {
            var kept: u8[>..] = [];
            kept.append(sess.stderr_log[8192..sess.stderr_log.len]);
            sess.stderr_log.clear();
            sess.stderr_log.append(kept[..]);
        }
        sess.stderr_log.append(chunk[..]);
    }
}

fn handle_notification_or_server_req(sess: LspSession&, root: json::Node?) {
    let m_node = json::member(root, "method");
    let method, has_m = json::as_string(m_node);
    if !has_m { return; }

    // Server-to-client request (has `id` + `method`): reply with empty null result so server never blocks!
    let id_node = json::member(root, "id");
    let srv_id, has_id = json::as_i64(id_node);
    if has_id {
        var resp: u8[>..] = [];
        resp.append("{\"jsonrpc\":\"2.0\",\"id\":");
        format(resp, srv_id);
        if method == "workspace/configuration" {
            resp.append(",\"result\":[{}]}");
        } else {
            resp.append(",\"result\":null}");
        }
        let _ = send_raw_json(sess, resp[..]);
        return;
    }

    if method == "textDocument/publishDiagnostics" {
        let params = json::member(root, "params");
        let uri, ok_u = json::as_string(json::member(params, "uri"));
        if !ok_u { return; }
        sess.pending_diags.clear();
        file_uri_to_path(uri, sess.pending_diag_uri);
        let d_arr = json::member(params, "diagnostics");
        if d_arr {
            var c = d_arr.first;
            while c && sess.pending_diags.len < 256 {
                var d = LspDiagnostic { .. };
                let range = json::member(c, "range");
                let st_p = json::member(range, "start");
                let en_p = json::member(range, "end");
                let sl, ok_sl = json::as_i64(json::member(st_p, "line"));
                let sc, _ = json::as_i64(json::member(st_p, "character"));
                let el, _ = json::as_i64(json::member(en_p, "line"));
                let ec, _ = json::as_i64(json::member(en_p, "character"));
                if ok_sl {
                    d.line = sl;
                    d.col_u16 = sc;
                    d.end_line = el;
                    d.end_u16 = ec;
                }
                let sev, ok_sev = json::as_i64(json::member(c, "severity"));
                d.severity = if ok_sev { sev as! i32 } else { 1 };
                let msg, ok_msg = json::as_string(json::member(c, "message"));
                if ok_msg { copy_fixed_256(d.message, msg); }
                let src, ok_src = json::as_string(json::member(c, "source"));
                if ok_src { copy_fixed_32(d.source, src); }
                let code_s, ok_cs = json::as_string(json::member(c, "code"));
                if ok_cs {
                    copy_fixed_32(d.code, code_s);
                } else {
                    let code_i, ok_ci = json::as_i64(json::member(c, "code"));
                    if ok_ci { format(d.code, code_i); }
                }
                sess.pending_diags.push(d);
                c .= c.next;
            }
        }
        sess.has_pending_diag = true;
    }
}

// Wait for a JSON-RPC response matching `target_id` within `timeout_ms`, processing notifications along the way.
fn wait_for_response(sess: LspSession&, target_id: i64, timeout_ms: i32, raw_body_out: u8[>..]&) -> bool {
    raw_body_out.clear();
    var elapsed: i32 = 0;
    var body: u8[>..] = [];
    while elapsed <= timeout_ms {
        if worker_lifetime::cancelled() { return false; }
        let _ = stdio_proc::read_stdout_nonblock(sess.proc, sess.rx_buf);
        drain_stderr(sess);
        while try_decode_lsp_message(sess.rx_buf, body) {
            var doc: json::Node[>..] = [];
            var dec: u8[>..] = [];
            let root, err = json::parse(body[..], doc, dec);
            if err.len == 0 && root {
                let id_v, has_id = json::as_i64(json::member(root, "id"));
                let _, has_m = json::as_string(json::member(root, "method"));
                if has_id && !has_m && id_v == target_id {
                    raw_body_out.append(body[..]);
                    return true;
                }
                handle_notification_or_server_req(sess, root);
            }
        }
        if !sess.proc.alive {
            sess.state = lsp_protocol::transition_lsp_state(sess.state, lsp_protocol::LSPEV_EXITED);
            return false;
        }
        if !stdio_proc::wait_readable(sess.proc, 20) {
            elapsed += 20;
        } else {
            elapsed += 2;
        }
    }
    return false;
}

// Non-blocking poll for incoming notifications (e.g., `publishDiagnostics`) when idle.
fn poll_notifications(sess: LspSession&) -> bool {
    if sess.state != lsp_protocol::LSP_READY || !sess.proc.alive { return false; }
    let r = stdio_proc::read_stdout_nonblock(sess.proc, sess.rx_buf);
    drain_stderr(sess);
    if r < 0 && !sess.proc.alive {
        sess.state = lsp_protocol::transition_lsp_state(sess.state, lsp_protocol::LSPEV_EXITED);
        return false;
    }
    var got_any = false;
    var body: u8[>..] = [];
    while try_decode_lsp_message(sess.rx_buf, body) {
        var doc: json::Node[>..] = [];
        var dec: u8[>..] = [];
        let root, err = json::parse(body[..], doc, dec);
        if err.len == 0 && root {
            handle_notification_or_server_req(sess, root);
            got_any = true;
        }
    }
    return got_any;
}

fn lang_id_name(lang_id: i32) -> const u8[:] {
    if lang_id == syntax_lexer::LANG_K { return "k"; }
    if lang_id == syntax_lexer::LANG_RUST { return "rust"; }
    if lang_id == syntax_lexer::LANG_TS { return "typescript"; }
    if lang_id == syntax_lexer::LANG_PYTHON { return "python"; }
    if lang_id == syntax_lexer::LANG_JSON { return "json"; }
    if lang_id == syntax_lexer::LANG_MARKDOWN { return "markdown"; }
    if lang_id == syntax_lexer::LANG_SHELL { return "shellscript"; }
    if lang_id == 8 { return "go"; }
    if lang_id == 9 { return "c"; }
    return "plaintext";
}

// --- Public LSP Session Lifecycle -----------------------------------------------

fn start(sess: LspSession&, lang_id: i32, root_path: const u8[:], entry_file: const u8[:]) -> bool {
    return start_with_servers(sess, lang_id, root_path, entry_file, g_custom_servers[..]);
}

fn start_with_servers(sess: LspSession&, lang_id: i32, root_path: const u8[:], entry_file: const u8[:], servers: const LspServerSpec[:]) -> bool {
    stop(sess);
    sess.cap_links = false;
    sess.cap_resolve_link = false;
    var spec = LspServerSpec { .. };
    if !resolve_server(lang_id, spec, servers) { return false; }

    sess.state = lsp_protocol::transition_lsp_state(lsp_protocol::LSP_STOPPED, lsp_protocol::LSPEV_START);
    sess.lang_id = lang_id;
    copy_fixed_64(sess.server_name, spec.name[..]);
    copy_fixed_256(sess.root_path, root_path);
    copy_fixed_256(sess.entry_file, entry_file);
    sess.rx_buf.clear();
    sess.stderr_log.clear();
    sess.pending_diags.clear();
    sess.has_pending_diag = false;

    if !stdio_proc::spawn(sess.proc, spec.cmd[..], spec.arg1[..], spec.arg2[..], "", "", root_path) {
        sess.state = lsp_protocol::transition_lsp_state(sess.state, lsp_protocol::LSPEV_EXITED);
        return false;
    }
    sess.state = lsp_protocol::transition_lsp_state(sess.state, lsp_protocol::LSPEV_SPAWNED);

    var root_uri: u8[>..] = [];
    path_to_file_uri(root_path, root_uri);
    let init_id = next_req_id(sess);
    var frame: u8[>..] = [];
    build_initialize_request_with_entry(init_id, root_uri[..], entry_file, frame);
    if !stdio_proc::write_all(sess.proc, frame[..]) {
        stop(sess);
        return false;
    }

    var resp_body: u8[>..] = [];
    if !wait_for_response(sess, init_id, 5000, resp_body) {
        stop(sess);
        return false;
    }

    // Parse server capabilities & name
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp_body[..], doc, dec);
    if err.len == 0 && root {
        let res = json::member(root, "result");
        let sinfo = json::member(res, "serverInfo");
        let sname, ok_sn = json::as_string(json::member(sinfo, "name"));
        if ok_sn && sname.len > 0 { copy_fixed_64(sess.server_name, sname); }
        let caps = json::member(res, "capabilities");
        if caps {
            sess.cap_hover       = json::member(caps, "hoverProvider") != null;
            let links = json::member(caps, "documentLinkProvider");
            if links {
                match links.val {
                    Obj => {
                        sess.cap_links = true;
                        let resolve, supported = json::as_bool(json::member(links, "resolveProvider"));
                        sess.cap_resolve_link = supported && resolve;
                    },
                    Bool setting => { sess.cap_links = setting.v; },
                    _ => {},
                }
            }
            sess.cap_definition  = json::member(caps, "definitionProvider") != null;
            sess.cap_references  = json::member(caps, "referencesProvider") != null;
            sess.cap_completion  = json::member(caps, "completionProvider") != null;
            sess.cap_sig_help    = json::member(caps, "signatureHelpProvider") != null;
            let provider = json::member(caps, "codeActionProvider");
            let enabled, boolean = json::as_bool(provider);
            sess.cap_code_action = if boolean { enabled } else { provider != null };
            sess.cap_inlay_hint  = json::member(caps, "inlayHintProvider") != null;
            sess.cap_semantic_tokens = json::member(caps, "semanticTokensProvider") != null;
            sess.cap_rename      = json::member(caps, "renameProvider") != null;
            sess.cap_formatting  = json::member(caps, "documentFormattingProvider") != null;
            sess.cap_doc_symbol  = json::member(caps, "documentSymbolProvider") != null;
            sess.cap_ws_symbol   = json::member(caps, "workspaceSymbolProvider") != null;
            sess.cap_call_hierarchy = json::member(caps, "callHierarchyProvider") != null;
            sess.cap_type_hierarchy = json::member(caps, "typeHierarchyProvider") != null;
        }
    }

    let _ = send_raw_json(sess, "{\"jsonrpc\":\"2.0\",\"method\":\"initialized\",\"params\":{}}");
    sess.state = lsp_protocol::transition_lsp_state(sess.state, lsp_protocol::LSPEV_INIT_OK);
    sess.restart_count = 0;
    return sess.state == lsp_protocol::LSP_READY;
}

fn stop(sess: LspSession&) {
    if sess.proc.alive {
        sess.state = lsp_protocol::transition_lsp_state(sess.state, lsp_protocol::LSPEV_SHUTDOWN);
        let sid = next_req_id(sess);
        var body: u8[>..] = [];
        body.append("{\"jsonrpc\":\"2.0\",\"id\":");
        format(body, sid);
        body.append(",\"method\":\"shutdown\",\"params\":null}");
        let _ = send_raw_json(sess, body[..]);
        stdio_proc::sleep_ms(30);
        let _ = send_raw_json(sess, "{\"jsonrpc\":\"2.0\",\"method\":\"exit\",\"params\":null}");
        stdio_proc::sleep_ms(20);
    }
    stdio_proc::terminate(sess.proc);
    sess.rx_buf.clear();
    sess.state = lsp_protocol::LSP_STOPPED;
}

// --- Document Synchronization Notifications -------------------------------------

fn did_open(sess: LspSession&, file_path: const u8[:], lang_id: i32, version: i64, text: const u8[:], language: const u8[:] = "") -> bool {
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/didOpen\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, uri[..]);
    body.append(",\"languageId\":");
    json_escape_append(body, if language.len > 0 { language } else { lang_id_name(lang_id) });
    body.append(",\"version\":");
    format(body, version);
    body.append(",\"text\":");
    json_escape_append(body, text);
    body.append("}}}");
    return send_raw_json(sess, body[..]);
}

fn did_change(sess: LspSession&, file_path: const u8[:], version: i64, text: const u8[:]) -> bool {
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/didChange\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, uri[..]);
    body.append(",\"version\":");
    format(body, version);
    body.append("},\"contentChanges\":[{\"text\":");
    json_escape_append(body, text);
    body.append("}]}}");
    return send_raw_json(sess, body[..]);
}

fn did_save(sess: LspSession&, file_path: const u8[:], text: const u8[:]) -> bool {
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/didSave\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, uri[..]);
    body.append("},\"text\":");
    json_escape_append(body, text);
    body.append("}}");
    return send_raw_json(sess, body[..]);
}

fn did_close(sess: LspSession&, file_path: const u8[:]) -> bool {
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"method\":\"textDocument/didClose\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, uri[..]);
    body.append("}}}");
    return send_raw_json(sess, body[..]);
}

// --- Semantic LSP 3.17 Requests -------------------------------------------------

fn parse_location_node(n: json::Node?, out: LspLocation[>..]&) {
    if !n { return; }
    // Standard Location { uri, range } OR LocationLink { targetUri, targetSelectionRange / targetRange }
    var uri_n = json::member(n, "uri");
    var rng_n = json::member(n, "range");
    if !uri_n {
        uri_n .= json::member(n, "targetUri");
        rng_n .= json::member(n, "targetSelectionRange");
        if !rng_n { rng_n .= json::member(n, "targetRange"); }
    }
    let uri, ok_u = json::as_string(uri_n);
    if !ok_u || uri.len == 0 { return; }
    var loc = LspLocation { .. };
    file_uri_to_path(uri, loc.path);
    let st = json::member(rng_n, "start");
    let ln, _ = json::as_i64(json::member(st, "line"));
    let ch, _ = json::as_i64(json::member(st, "character"));
    loc.line = ln;
    loc.col_u16 = ch;
    out.push(loc);
}

fn parse_text_edit_array(arr: json::Node?, file_path: const u8[:], out: LspTextEdit[>..]&) {
    if !arr { return; }
    var c = arr.first;
    while c && out.len < 512 {
        let rng = json::member(c, "range");
        let st = json::member(rng, "start");
        let en = json::member(rng, "end");
        let nt, ok_nt = json::as_string(json::member(c, "newText"));
        if rng && ok_nt {
            var te = LspTextEdit { .. };
            copy_fixed_256(te.path, file_path);
            let sl, _ = json::as_i64(json::member(st, "line"));
            let sc, _ = json::as_i64(json::member(st, "character"));
            let el, _ = json::as_i64(json::member(en, "line"));
            let ec, _ = json::as_i64(json::member(en, "character"));
            te.start_line = sl;
            te.start_u16 = sc;
            te.end_line = el;
            te.end_u16 = ec;
            copy_fixed_512(te.new_text, nt);
            if nt.len > 512 {
                te.arena_slot = g_lsp_edit_slot;
                if g_lsp_edit_slot == 1 {
                    te.text_off = g_lsp_edit_arena_1.len;
                    te.text_len = nt.len;
                    g_lsp_edit_arena_1.append(nt);
                } else {
                    te.text_off = g_lsp_edit_arena.len;
                    te.text_len = nt.len;
                    g_lsp_edit_arena.append(nt);
                }
            }
            out.push(te);
        }
        c .= c.next;
    }
}

fn parse_workspace_edit(we: json::Node?, out: LspTextEdit[>..]&) {
    if !we { return; }
    let changes = json::member(we, "changes");
    if changes {
        var ch = changes.first;
        while ch {
            var p: u8[..256] = "";
            file_uri_to_path(ch.key, p);
            parse_text_edit_array(ch, p[..], out);
            ch .= ch.next;
        }
    }
    let doc_changes = json::member(we, "documentChanges");
    if doc_changes {
        var dc = doc_changes.first;
        while dc {
            let td = json::member(dc, "textDocument");
            let uri, ok_u = json::as_string(json::member(td, "uri"));
            if ok_u {
                var p: u8[..256] = "";
                file_uri_to_path(uri, p);
                parse_text_edit_array(json::member(dc, "edits"), p[..], out);
            }
            dc .= dc.next;
        }
    }
}

fn request_hover(sess: LspSession&, file_path: const u8[:], line: i64, col_u16: i64, out: LspHoverResult&) -> bool {
    out = LspHoverResult { line: line, col_u16: col_u16, .. };
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    let rid = next_req_id(sess);
    var frame: u8[>..] = [];
    build_pos_request(rid, "textDocument/hover", uri[..], line, col_u16, frame);
    if !stdio_proc::write_all(sess.proc, frame[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 2000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    let res = json::member(root, "result");
    let contents = json::member(res, "contents");
    if !contents { return false; }

    let s1, ok1 = json::as_string(contents);
    if ok1 && s1.len > 0 {
        copy_fixed_1024(out.contents, s1);
        out.ok = true;
        return true;
    }
    let val_s, ok2 = json::as_string(json::member(contents, "value"));
    if ok2 && val_s.len > 0 {
        copy_fixed_1024(out.contents, val_s);
        out.ok = true;
        return true;
    }
    // MarkedString[]
    var combined: u8[>..] = [];
    var c = contents.first;
    while c {
        let cs, okc = json::as_string(c);
        if okc {
            if combined.len > 0 { combined.push('\n'); }
            combined.append(cs);
        } else {
            let cv, okv = json::as_string(json::member(c, "value"));
            if okv {
                if combined.len > 0 { combined.push('\n'); }
                combined.append(cv);
            }
        }
        c .= c.next;
    }
    if combined.len > 0 {
        copy_fixed_1024(out.contents, combined[..]);
        out.ok = true;
        return true;
    }
    return false;
}

fn request_definition(sess: LspSession&, file_path: const u8[:], line: i64, col_u16: i64, out: LspLocation[>..]&) -> bool {
    out.clear();
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    let rid = next_req_id(sess);
    var frame: u8[>..] = [];
    build_pos_request(rid, "textDocument/definition", uri[..], line, col_u16, frame);
    if !stdio_proc::write_all(sess.proc, frame[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 2000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    let res = json::member(root, "result");
    if !res { return false; }
    match res.val {
        Arr => {
            var c = res.first;
            while c && out.len < 32 {
                parse_location_node(c, out);
                c .= c.next;
            }
        },
        Obj => { parse_location_node(res, out); },
        _ => {},
    }
    return out.len > 0;
}

fn request_references(sess: LspSession&, file_path: const u8[:], line: i64, col_u16: i64, out: LspLocation[>..]&) -> bool {
    out.clear();
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    let rid = next_req_id(sess);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"id\":");
    format(body, rid);
    body.append(",\"method\":\"textDocument/references\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, uri[..]);
    body.append("},\"position\":{\"line\":");
    format(body, line);
    body.append(",\"character\":");
    format(body, col_u16);
    body.append("},\"context\":{\"includeDeclaration\":true}}}");
    if !send_raw_json(sess, body[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 2500, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    let res = json::member(root, "result");
    if !res { return false; }
    var c = res.first;
    while c && out.len < 128 {
        parse_location_node(c, out);
        c .= c.next;
    }
    return out.len > 0;
}

fn parse_call_item(n: json::Node?, out: LspCallHierarchyItem&) -> bool {
    if !n { return false; }
    let name, ok_name = json::as_string(json::member(n, "name"));
    let uri, ok_uri = json::as_string(json::member(n, "uri"));
    let kind, ok_kind = json::as_i64(json::member(n, "kind"));
    let sel = json::member(n, "selectionRange");
    let start = json::member(sel, "start");
    let line, ok_line = json::as_i64(json::member(start, "line"));
    let col, ok_col = json::as_i64(json::member(start, "character"));
    if !ok_name || !ok_uri || !ok_kind || !ok_line || !ok_col { return false; }
    out = LspCallHierarchyItem { kind: kind, line: line, col_u16: col, .. };
    copy_fixed_96(out.name, name);
    let detail, ok_detail = json::as_string(json::member(n, "detail"));
    if ok_detail { copy_fixed_128(out.detail, detail); }
    file_uri_to_path(uri, out.path);
    return out.path.len > 0;
}

fn append_call_item_json(body: u8[>..]&, item: const LspCallHierarchyItem&) {
    body.append("{\"name\":"); json_escape_append(body, item.name[..]);
    body.append(",\"kind\":"); format(body, item.kind);
    body.append(",\"uri\":"); var uri: u8[>..] = []; path_to_file_uri(item.path[..], uri); json_escape_append(body, uri[..]);
    body.append(",\"range\":{\"start\":{\"line\":"); format(body, item.line);
    body.append(",\"character\":"); format(body, item.col_u16);
    body.append("},\"end\":{\"line\":"); format(body, item.line);
    body.append(",\"character\":"); format(body, item.col_u16 + 1);
    body.append("}},\"selectionRange\":{\"start\":{\"line\":"); format(body, item.line);
    body.append(",\"character\":"); format(body, item.col_u16);
    body.append("},\"end\":{\"line\":"); format(body, item.line);
    body.append(",\"character\":"); format(body, item.col_u16 + 1);
    body.append("}}}");
}

recursive fn append_type_data_json(body: u8[>..]&, data: json::Node?) {
    if !data { body.append("null"); return; }
    body.append("{\"parents\":[");
    let parents = json::member(data, "parents");
    var first = true;
    if parents {
        var p = parents.first;
        while p {
            if !first { body.push(','); }
            first = false;
            append_type_data_json(body, p);
            p .= p.next;
        }
    }
    body.append("],\"symbolID\":");
    let sid, ok = json::as_string(json::member(data, "symbolID"));
    if ok { json_escape_append(body, sid); } else { body.append("\"\""); }
    body.push('}');
}

fn append_type_item_json(body: u8[>..]&, item: const LspCallHierarchyItem&, data: json::Node?) {
    body.append("{\"name\":"); json_escape_append(body, item.name[..]);
    body.append(",\"kind\":"); format(body, item.kind);
    body.append(",\"uri\":"); var uri: u8[>..] = []; path_to_file_uri(item.path[..], uri); json_escape_append(body, uri[..]);
    body.append(",\"range\":{\"start\":{\"line\":"); format(body, item.line);
    body.append(",\"character\":"); format(body, item.col_u16);
    body.append("},\"end\":{\"line\":"); format(body, item.line);
    body.append(",\"character\":"); format(body, item.col_u16 + 1);
    body.append("}},\"selectionRange\":{\"start\":{\"line\":"); format(body, item.line);
    body.append(",\"character\":"); format(body, item.col_u16);
    body.append("},\"end\":{\"line\":"); format(body, item.line);
    body.append(",\"character\":"); format(body, item.col_u16 + 1);
    body.append("}},\"data\":"); append_type_data_json(body, data); body.push('}');
}

fn parse_call_range_location(owner: json::Node?, range: json::Node?, out: LspLocation[>..]&) {
    if !owner || !range { return; }
    let uri, ok_uri = json::as_string(json::member(owner, "uri"));
    let start = json::member(range, "start");
    let line, ok_line = json::as_i64(json::member(start, "line"));
    let col, ok_col = json::as_i64(json::member(start, "character"));
    if !ok_uri || !ok_line || !ok_col { return; }
    var loc = LspLocation { line: line, col_u16: col, .. };
    file_uri_to_path(uri, loc.path);
    if loc.path.len > 0 { out.push(loc); }
}

fn request_call_hierarchy(sess: LspSession&, file_path: const u8[:], line: i64, col_u16: i64,
                         incoming: bool, out: LspLocation[>..]&) -> bool {
    out.clear();
    if sess.state != lsp_protocol::LSP_READY || !sess.cap_call_hierarchy { return false; }
    var uri: u8[>..] = []; path_to_file_uri(file_path, uri);
    var prepare: u8[>..] = [];
    let rid = next_req_id(sess);
    prepare.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(prepare, rid);
    prepare.append(",\"method\":\"textDocument/prepareCallHierarchy\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(prepare, uri[..]); prepare.append("},\"position\":{\"line\":"); format(prepare, line);
    prepare.append(",\"character\":"); format(prepare, col_u16); prepare.append("}}}");
    if !send_raw_json(sess, prepare[..]) { return false; }
    var resp: u8[>..] = []; if !wait_for_response(sess, rid, 2500, resp) { return false; }
    var doc: json::Node[>..] = []; var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec); if err.len > 0 || !root { return false; }
    let arr = json::member(root, "result"); if !arr || !arr.first { return false; }
    var item = LspCallHierarchyItem { .. }; if !parse_call_item(arr.first, item) { return false; }
    var body: u8[>..] = []; let rid2 = next_req_id(sess); body.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(body, rid2);
    body.append(",\"method\":\""); body.append(if incoming { "callHierarchy/incomingCalls" } else { "callHierarchy/outgoingCalls" });
    body.append("\",\"params\":{\"item\":"); append_call_item_json(body, item); body.append("}}");
    if !send_raw_json(sess, body[..]) { return false; }
    resp.clear(); if !wait_for_response(sess, rid2, 2500, resp) { return false; }
    var doc2: json::Node[>..] = []; var dec2: u8[>..] = [];
    let root2, err2 = json::parse(resp[..], doc2, dec2); if err2.len > 0 || !root2 { return false; }
    let results = json::member(root2, "result"); if !results { return false; }
    var c = results.first;
    while c && out.len < 128 {
        let holder = if incoming { json::member(c, "from") } else { json::member(c, "to") };
        let ranges = if incoming { json::member(c, "fromRanges") } else { json::member(c, "fromRanges") };
        if incoming && ranges && ranges.first { parse_call_range_location(holder, ranges.first, out); }
        else { parse_location_node(holder, out); }
        c .= c.next;
    }
    return out.len > 0;
}

fn request_type_hierarchy(sess: LspSession&, file_path: const u8[:], line: i64, col_u16: i64,
                         supertype: bool, out: LspLocation[>..]&) -> bool {
    out.clear();
    if sess.state != lsp_protocol::LSP_READY || !sess.cap_type_hierarchy { return false; }
    var uri: u8[>..] = []; path_to_file_uri(file_path, uri);
    var prepare: u8[>..] = []; let rid = next_req_id(sess);
    prepare.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(prepare, rid);
    prepare.append(",\"method\":\"textDocument/prepareTypeHierarchy\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(prepare, uri[..]); prepare.append("},\"position\":{\"line\":"); format(prepare, line);
    prepare.append(",\"character\":"); format(prepare, col_u16); prepare.append("}}}");
    if !send_raw_json(sess, prepare[..]) { return false; }
    var resp: u8[>..] = []; if !wait_for_response(sess, rid, 2500, resp) { return false; }
    var doc: json::Node[>..] = []; var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec); if err.len > 0 || !root { return false; }
    let arr = json::member(root, "result"); if !arr || !arr.first { return false; }
    var item = LspCallHierarchyItem { .. }; if !parse_call_item(arr.first, item) { return false; }
    var body: u8[>..] = []; let rid2 = next_req_id(sess); body.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(body, rid2);
    body.append(",\"method\":\""); body.append(if supertype { "typeHierarchy/supertypes" } else { "typeHierarchy/subtypes" });
    body.append("\",\"params\":{\"item\":"); append_type_item_json(body, item, json::member(arr.first, "data")); body.append("}}");
    if !send_raw_json(sess, body[..]) { return false; }
    resp.clear(); if !wait_for_response(sess, rid2, 2500, resp) { return false; }
    var doc2: json::Node[>..] = []; var dec2: u8[>..] = [];
    let root2, err2 = json::parse(resp[..], doc2, dec2); if err2.len > 0 || !root2 { return false; }
    let results = json::member(root2, "result"); if !results { return false; }
    var c = results.first;
    while c && out.len < 128 {
        var related = LspCallHierarchyItem { .. };
        if parse_call_item(c, related) {
            var loc = LspLocation { line: related.line, col_u16: related.col_u16, .. };
            loc.path.append(related.path[..]); out.push(loc);
        }
        c .= c.next;
    }
    return out.len > 0;
}

fn request_completion(sess: LspSession&, file_path: const u8[:], line: i64, col_u16: i64, out: LspCompletionItem[>..]&) -> bool {
    out.clear();
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    let rid = next_req_id(sess);
    var frame: u8[>..] = [];
    build_completion_request(rid, uri[..], line, col_u16, frame);
    if !stdio_proc::write_all(sess.proc, frame[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 2000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    let res = json::member(root, "result");
    if !res { return false; }
    var items = json::member(res, "items");
    if !items { items .= res; }
    var c = items.first;
    while c && out.len < 64 {
        let lbl, ok_l = json::as_string(json::member(c, "label"));
        if ok_l && lbl.len > 0 {
            var it = LspCompletionItem { .. };
            copy_fixed_96(it.label, lbl);
            let det, ok_d = json::as_string(json::member(c, "detail"));
            if ok_d { copy_fixed_128(it.detail, det); }
            let ins, ok_i = json::as_string(json::member(c, "insertText"));
            if ok_i && ins.len > 0 { copy_fixed_128(it.insert_text, ins); }
            else { copy_fixed_128(it.insert_text, lbl); }
            let k, ok_k = json::as_i64(json::member(c, "kind"));
            it.kind = if ok_k { k as! i32 } else { 1 };
            out.push(it);
        }
        c .= c.next;
    }
    return out.len > 0;
}

fn request_signature_help(sess: LspSession&, file_path: const u8[:], line: i64, col_u16: i64, out: LspSignatureHelp&) -> bool {
    out = LspSignatureHelp { .. };
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    let rid = next_req_id(sess);
    var frame: u8[>..] = [];
    build_pos_request(rid, "textDocument/signatureHelp", uri[..], line, col_u16, frame);
    if !stdio_proc::write_all(sess.proc, frame[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 1500, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    let res = json::member(root, "result");
    let sigs = json::member(res, "signatures");
    if !sigs || !sigs.first { return false; }
    let active_sig, _ = json::as_i64(json::member(res, "activeSignature"));
    let active_par, _ = json::as_i64(json::member(res, "activeParameter"));
    var s = sigs.first;
    var idx: i64 = 0;
    while s && idx < active_sig {
        if !s.next { break; }
        s .= s.next;
        idx += 1;
    }
    let lbl, ok_l = json::as_string(json::member(s, "label"));
    if !ok_l || lbl.len == 0 { return false; }
    copy_fixed_256(out.label, lbl);
    let doc_n = json::member(s, "documentation");
    let ds1, okd1 = json::as_string(doc_n);
    if okd1 { copy_fixed_256(out.doc, ds1); }
    else {
        let ds2, okd2 = json::as_string(json::member(doc_n, "value"));
        if okd2 { copy_fixed_256(out.doc, ds2); }
    }
    out.active_param = active_par as! i32;
    out.ok = true;
    return true;
}

fn parse_semantic_token_response(raw: const u8[:], out: LspSemanticToken[>..]&) -> bool
    requires bounded: raw.len <= 1048576
{
    out.clear();
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(raw, doc, dec);
    if err.len > 0 || !root { return false; }
    let data = json::member(json::member(root, "result"), "data");
    if !data { return false; }
    var values: i64[>..] = [];
    var n = data.first;
    while n && values.len < 10240 {
        let v, ok = json::as_i64(n);
        if !ok || v < 0 { return false; }
        values.push(v);
        n .= n.next;
    }
    if n || values.len % 5 != 0 { return false; }
    var line: i64 = 0;
    var col: i64 = 0;
    var i: i64 = 0;
    while i < values.len && out.len < 2048 {
        let delta_line = values[i];
        let delta_col = values[i + 1];
        if delta_line > 0 { line += delta_line; col = delta_col; } else { col += delta_col; }
        out.push(LspSemanticToken { line: line, start_u16: col, length_u16: values[i + 2], token_type: values[i + 3], modifiers: values[i + 4], .. });
        i += 5;
    }
    return true;
}

fn request_semantic_tokens(sess: LspSession&, file_path: const u8[:], out: LspSemanticToken[>..]&) -> bool {
    out.clear();
    if sess.state != lsp_protocol::LSP_READY || !sess.cap_semantic_tokens { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    let rid = next_req_id(sess);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(body, rid);
    body.append(",\"method\":\"textDocument/semanticTokens/full\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, uri[..]); body.append("}}}");
    if !send_raw_json(sess, body[..]) { return false; }
    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 1500, resp) { return false; }
    return parse_semantic_token_response(resp[..], out);
}

fn request_inlay_hints(sess: LspSession&, file_path: const u8[:], start_line: i64, end_line: i64, out: LspInlayHint[>..]&) -> bool {
    out.clear();
    if sess.state != lsp_protocol::LSP_READY || !sess.cap_inlay_hint { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    let rid = next_req_id(sess);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"id\":");
    format(body, rid);
    body.append(",\"method\":\"textDocument/inlayHint\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, uri[..]);
    body.append("},\"range\":{\"start\":{\"line\":");
    format(body, start_line);
    body.append(",\"character\":0},\"end\":{\"line\":");
    format(body, end_line);
    body.append(",\"character\":0}}}}");
    if !send_raw_json(sess, body[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 1500, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    let res = json::member(root, "result");
    if !res { return false; }
    var c = res.first;
    while c && out.len < 128 {
        let pos = json::member(c, "position");
        let ln, ok_l = json::as_i64(json::member(pos, "line"));
        let ch, _ = json::as_i64(json::member(pos, "character"));
        let k, ok_k = json::as_i64(json::member(c, "kind"));
        let lbl_n = json::member(c, "label");
        var lbl_buf: u8[..64] = "";
        let ls, ok_ls = json::as_string(lbl_n);
        if ok_ls {
            copy_fixed_64(lbl_buf, ls);
        } else if lbl_n {
            var p = lbl_n.first;
            while p && lbl_buf.len < 60 {
                let pv, ok_pv = json::as_string(json::member(p, "value"));
                if ok_pv {
                    let rem = 64 - lbl_buf.len;
                    let take = if pv.len > rem { rem } else { pv.len };
                    lbl_buf.append(pv[0..take]);
                }
                p .= p.next;
            }
        }
        if ok_l && lbl_buf.len > 0 {
            var h = LspInlayHint { line: ln, col_u16: ch, kind: if ok_k { k as! i32 } else { 1 }, .. };
            copy_fixed_64(h.label, lbl_buf[..]);
            out.push(h);
        }
        c .= c.next;
    }
    return out.len > 0;
}

fn request_code_actions(sess: LspSession&, file_path: const u8[:], line: i64, col_u16: i64, actions_out: LspCodeAction[>..]&, edits_out: LspTextEdit[>..]&) -> bool {
    actions_out.clear();
    edits_out.clear();
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    let rid = next_req_id(sess);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"id\":");
    format(body, rid);
    body.append(",\"method\":\"textDocument/codeAction\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, uri[..]);
    body.append("},\"range\":{\"start\":{\"line\":");
    format(body, line);
    body.append(",\"character\":");
    format(body, col_u16);
    body.append("},\"end\":{\"line\":");
    format(body, line);
    body.append(",\"character\":");
    format(body, col_u16);
    body.append("}},\"context\":{\"diagnostics\":[");
    var d_cnt: i32 = 0;
    for di in sess.pending_diags.len {
        let dg = sess.pending_diags[di];
        if dg.line == line && d_cnt < 8 {
            if d_cnt > 0 { body.push(','); }
            body.append("{\"range\":{\"start\":{\"line\":");
            format(body, dg.line);
            body.append(",\"character\":");
            format(body, dg.col_u16);
            body.append("},\"end\":{\"line\":");
            format(body, dg.end_line);
            body.append(",\"character\":");
            format(body, dg.end_u16);
            body.append("}},\"severity\":");
            format(body, dg.severity);
            body.append(",\"message\":");
            json_escape_append(body, dg.message[..]);
            body.push('}');
            d_cnt += 1;
        }
    }
    body.append("]}}}");
    if !send_raw_json(sess, body[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 2000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    let res = json::member(root, "result");
    if !res { return false; }
    var c = res.first;
    while c && actions_out.len < 24 {
        let title, ok_t = json::as_string(json::member(c, "title"));
        if ok_t && title.len > 0 {
            var ca = LspCodeAction { .. };
            copy_fixed_128(ca.title, title);
            let kd, ok_k = json::as_string(json::member(c, "kind"));
            if ok_k { copy_fixed_48(ca.kind, kd); }
            let pref, ok_p = json::as_bool(json::member(c, "isPreferred"));
            ca.is_preferred = ok_p && pref;
            ca.edit_start = edits_out.len as! i32;
            parse_workspace_edit(json::member(c, "edit"), edits_out);
            ca.edit_count = (edits_out.len as! i32) - ca.edit_start;
            actions_out.push(ca);
        }
        c .= c.next;
    }
    return actions_out.len > 0;
}

fn request_rename(sess: LspSession&, file_path: const u8[:], line: i64, col_u16: i64, new_name: const u8[:], edits_out: LspTextEdit[>..]&) -> bool {
    edits_out.clear();
    if sess.state != lsp_protocol::LSP_READY || new_name.len == 0 { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    let rid = next_req_id(sess);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"id\":");
    format(body, rid);
    body.append(",\"method\":\"textDocument/rename\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, uri[..]);
    body.append("},\"position\":{\"line\":");
    format(body, line);
    body.append(",\"character\":");
    format(body, col_u16);
    body.append("},\"newName\":");
    json_escape_append(body, new_name);
    body.append("}}");
    if !send_raw_json(sess, body[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 3000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    parse_workspace_edit(json::member(root, "result"), edits_out);
    return edits_out.len > 0;
}

fn request_formatting(sess: LspSession&, file_path: const u8[:], tab_size: i32, insert_spaces: bool, edits_out: LspTextEdit[>..]&) -> bool {
    edits_out.clear();
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    let rid = next_req_id(sess);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"id\":");
    format(body, rid);
    body.append(",\"method\":\"textDocument/formatting\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, uri[..]);
    body.append("},\"options\":{\"tabSize\":");
    format(body, tab_size);
    body.append(",\"insertSpaces\":");
    body.append(if insert_spaces { "true" } else { "false" });
    body.append("}}}");
    if !send_raw_json(sess, body[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 3000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    parse_text_edit_array(json::member(root, "result"), file_path, edits_out);
    return edits_out.len > 0;
}

recursive fn parse_doc_symbol_list_rec(arr: json::Node?, file_path: const u8[:], out: LspSymbolItem[>..]&, depth: i32) {
    if !arr || depth > 4 { return; }
    var c = arr.first;
    while c && out.len < 256 {
        let nm, ok_n = json::as_string(json::member(c, "name"));
        if ok_n && nm.len > 0 {
            var si = LspSymbolItem { .. };
            copy_fixed_96(si.name, nm);
            copy_fixed_256(si.path, file_path);
            let det, ok_d = json::as_string(json::member(c, "detail"));
            if ok_d { copy_fixed_96(si.detail, det); }
            let kd, ok_k = json::as_i64(json::member(c, "kind"));
            si.kind = if ok_k { kd as! i32 } else { 12 };
            var rng = json::member(c, "selectionRange");
            if !rng { rng .= json::member(c, "range"); }
            if !rng {
                let loc = json::member(c, "location");
                rng .= json::member(loc, "range");
                let luri, ok_lu = json::as_string(json::member(loc, "uri"));
                if ok_lu { file_uri_to_path(luri, si.path); }
            }
            let st = json::member(rng, "start");
            let ln, _ = json::as_i64(json::member(st, "line"));
            let ch, _ = json::as_i64(json::member(st, "character"));
            si.line = ln;
            si.col_u16 = ch;
            out.push(si);
            let kids = json::member(c, "children");
            if kids { parse_doc_symbol_list_rec(kids, file_path, out, depth + 1); }
        }
        c .= c.next;
    }
}

fn parse_doc_symbol_list(arr: json::Node?, file_path: const u8[:], out: LspSymbolItem[>..]&) {
    parse_doc_symbol_list_rec(arr, file_path, out, 0);
}

fn request_document_symbols(sess: LspSession&, file_path: const u8[:], out: LspSymbolItem[>..]&) -> bool {
    out.clear();
    if sess.state != lsp_protocol::LSP_READY { return false; }
    var uri: u8[>..] = [];
    path_to_file_uri(file_path, uri);
    let rid = next_req_id(sess);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"id\":");
    format(body, rid);
    body.append(",\"method\":\"textDocument/documentSymbol\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(body, uri[..]);
    body.append("}}}");
    if !send_raw_json(sess, body[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 2000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    parse_doc_symbol_list(json::member(root, "result"), file_path, out);
    return out.len > 0;
}

fn request_workspace_symbols(sess: LspSession&, query: const u8[:], out: LspSymbolItem[>..]&) -> bool {
    out.clear();
    if sess.state != lsp_protocol::LSP_READY { return false; }
    let rid = next_req_id(sess);
    var body: u8[>..] = [];
    body.append("{\"jsonrpc\":\"2.0\",\"id\":");
    format(body, rid);
    body.append(",\"method\":\"workspace/symbol\",\"params\":{\"query\":");
    json_escape_append(body, query);
    body.append("}}");
    if !send_raw_json(sess, body[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_response(sess, rid, 2000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    parse_doc_symbol_list(json::member(root, "result"), "", out);
    return out.len > 0;
}

const LINK_MISS: i32 = 0;
const LINK_READY: i32 = 1;
const LINK_UNAVAILABLE: i32 = 2;

fn link_covers(item: json::Node?, row: i64, column: i64) -> bool {
    let range = json::member(item, "range");
    let begin = json::member(range, "start");
    let end = json::member(range, "end");
    let first, a = json::as_i64(json::member(begin, "line"));
    let left, b = json::as_i64(json::member(begin, "character"));
    let last, c = json::as_i64(json::member(end, "line"));
    let right, d = json::as_i64(json::member(end, "character"));
    return a && b && c && d && lsp_protocol::link_range_contains(first, left, last, right, row, column);
}

// Retain the exact object, including opaque provider data, for documentLink/resolve.
fn link_payload(body: const u8[:], index: i64, out: u8[>..]&) -> bool {
    out.clear();
    var reader = json::reader(body);
    var ordinal: i64 = 0;
    json::each_member(reader) { key =>
        if key == "result" {
            json::each_element(reader) {
                let start = reader.pos;
                json::skip(reader);
                if ordinal == index && reader.pos > start && reader.pos - start <= 65536 {
                    out.append(body[start..reader.pos]);
                }
                ordinal += 1;
            };
        } else { json::skip(reader); }
    };
    return json::finish(reader) && out.len > 0;
}

fn copy_link_target(item: json::Node?, target: u8[..2048]&) -> i32 {
    target.clear();
    let value, ok = json::as_string(json::member(item, "target"));
    if !ok || !resource_opener::target_fits(value.len, 2048) { return LINK_UNAVAILABLE; }
    if !starts_with(value, "file://") && !resource_opener::web_uri(value) { return LINK_UNAVAILABLE; }
    target.append(value);
    return LINK_READY;
}

fn resolve_link(sess: LspSession&, payload: const u8[:], row: i64, column: i64, target: u8[..2048]&) -> i32 {
    var request: u8[>..] = [];
    let id = next_req_id(sess);
    request.append("{\"jsonrpc\":\"2.0\",\"id\":");
    format(request, id);
    request.append(",\"method\":\"documentLink/resolve\",\"params\":");
    request.append(payload);
    request.push('}');
    var reply: u8[>..] = [];
    if !send_raw_json(sess, request[..]) || !wait_for_response(sess, id, 2000, reply) { return LINK_UNAVAILABLE; }
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(reply[..], nodes, decoded);
    if !root || err.len > 0 { return LINK_UNAVAILABLE; }
    let item = json::member(root, "result");
    if !link_covers(item, row, column) { return LINK_UNAVAILABLE; }
    return copy_link_target(item, target);
}

fn request_document_link(sess: LspSession&, path: const u8[:], row: i64, column: i64, target: u8[..2048]&) -> i32 {
    target.clear();
    if !sess.cap_links || sess.state != LSP_READY { return LINK_MISS; }
    var uri: u8[>..] = [];
    path_to_file_uri(path, uri);
    var request: u8[>..] = [];
    let id = next_req_id(sess);
    request.append("{\"jsonrpc\":\"2.0\",\"id\":");
    format(request, id);
    request.append(",\"method\":\"textDocument/documentLink\",\"params\":{\"textDocument\":{\"uri\":");
    json_escape_append(request, uri[..]);
    request.append("}}}");
    var reply: u8[>..] = [];
    if !send_raw_json(sess, request[..]) || !wait_for_response(sess, id, 2000, reply) { return LINK_MISS; }
    var payload: u8[>..] = [];
    let status = select_link(reply[..], row, column, target, payload);
    if payload.len == 0 || !sess.cap_resolve_link { return status; }
    return resolve_link(sess, payload[..], row, column, target);
}

fn select_link(reply: const u8[:], row: i64, column: i64, target: u8[..2048]&, payload: u8[>..]&) -> i32 {
    payload.clear();
    target.clear();
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(reply[..], nodes, decoded);
    if !root || err.len > 0 { return LINK_MISS; }
    let list = json::member(root, "result");
    if !list { return LINK_MISS; }
    match list.val {
        Arr => {},
        _ => { return LINK_MISS; },
    }
    var item = list.first;
    var index: i64 = 0;
    while item {
        if link_covers(item, row, column) {
            if json::member(item, "target") { return copy_link_target(item, target); }
            var raw: u8[>..] = [];
            if link_payload(reply, index, raw) { payload.append(raw[..]); }
            return LINK_UNAVAILABLE;
        }
        index += 1;
        item .= item.next;
    }
    return LINK_MISS;
}
