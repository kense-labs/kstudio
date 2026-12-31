// KStudio Infrastructure Layer: Full Live Pure-K DAP (Debug Adapter Protocol) Client.
// Drives `k dap` (backed by Xcode `lldb-dap`), raw `lldb-dap`, or custom `.kstudio/launch.json` adapters
// over bidirectional stdio pipes (`stdio_proc`) using `Content-Length` framing and K stdlib `json::parse`.

namespace dap_client;

import std;
import src.infrastructure.worker_lifetime;
import json;
import os;
import src.domain.debug_state;
import src.domain.lsp_protocol;
import src.infrastructure.stdio_proc;
import src.infrastructure.lsp_client;
import src.infrastructure.storage;
import src.domain.workspace_policy;

struct LaunchConfig {
    invalid_target: bool = false,
    name:           u8[..64]  = "Debug K Program",
    adapter_type:   u8[..32]  = "k",       // "k", "lldb", or custom extension debugger
    request:        u8[..16]  = "launch",  // "launch" or "attach"
    program:        u8[..256] = "",
    cwd:            u8[..256] = "",
    args_json:      u8[..256] = "",
    adapter_cmd:    u8[..128] = "k",
    adapter_arg1:   u8[..64]  = "dap",
    stop_on_entry:  bool      = false,
}

struct DapBreakpointReq {
    path:          u8[..256] = "",
    line:          i64       = 1,
    condition:     u8[..128] = "",
    hit_condition: u8[..32]  = "",
    log_message:   u8[..128] = "",
    enabled:       bool      = true,
    status:        i32       = debug_state::BP_PENDING,
    verified_line: i64       = 1,
}

struct DapStackFrame {
    id:     i64       = 0,
    name:   u8[..96]  = "",
    path:   u8[..256] = "",
    line:   i64       = 1,
    col:    i64       = 1,
}

struct DapVariable {
    name:      u8[..64]  = "",
    value:     u8[..160] = "",
    type_name: u8[..64]  = "",
    var_ref:   i64       = 0,
    depth:     i32       = 0,
    scope:     u8[..32]  = "",
}

struct DapOutputLine {
    category: u8[..16]  = "console", // "stdout", "stderr", "console", "eval"
    text:     u8[..256] = "",
}

root struct DapSession {
    state:            i32                   = debug_state::DBG_IDLE,
    next_seq:         i64                   = 1,
    active_thread_id: i64                   = 1,
    active_frame_id:  i64                   = 0,
    stopped_reason:   u8[..48]              = "",
    stopped_path:     u8[..256]             = "",
    stopped_line:     i64                   = 0,
    initialized_ev:   bool                  = false,
    proc:             stdio_proc::StdioProc = stdio_proc::StdioProc { .. },
    rx_buf:           u8[>..]               = [],
    frames:           DapStackFrame[>..]    = [],
    variables:        DapVariable[>..]      = [],
    outputs:          DapOutputLine[>..]    = [],
}

fn cp16(dst: u8[..16]&, s: const u8[:]) { dst.clear(); let n = if s.len > 16 { 16 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp32(dst: u8[..32]&, s: const u8[:]) { dst.clear(); let n = if s.len > 32 { 32 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp48(dst: u8[..48]&, s: const u8[:]) { dst.clear(); let n = if s.len > 48 { 48 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp64(dst: u8[..64]&, s: const u8[:]) { dst.clear(); let n = if s.len > 64 { 64 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp96(dst: u8[..96]&, s: const u8[:]) { dst.clear(); let n = if s.len > 96 { 96 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp128(dst: u8[..128]&, s: const u8[:]) { dst.clear(); let n = if s.len > 128 { 128 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp160(dst: u8[..160]&, s: const u8[:]) { dst.clear(); let n = if s.len > 160 { 160 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp256(dst: u8[..256]&, s: const u8[:]) { dst.clear(); let n = if s.len > 256 { 256 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }

fn launch_value_fits(size: i64, needs_file: bool, has_file: bool) -> bool
    ensures bounded: !result || (size > 0 && size <= 256)
    ensures file_required: !result || !needs_file || has_file
    ensures exact: result == (size > 0 && size <= 256 && (!needs_file || has_file))
{
    return size > 0 && size <= 256 && (!needs_file || has_file);
}

fn expand_launch_vars(src: const u8[:], root: const u8[:], active_file: const u8[:], dst: u8[..256]&) {
    let _ = resolve_launch_value(src, root, active_file, dst);
}

fn resolve_launch_value(src: const u8[:], root: const u8[:], active_file: const u8[:], dst: u8[..256]&) -> bool {
    dst.clear();
    var out: u8[>..] = [];
    var i: i64 = 0;
    var needs_file = false;
    while i < src.len {
        if out.len > 256 || src[i] == 0 { return false; }
        if src[i] == '$' && i + 1 < src.len && src[i + 1] == '{' {
            var e = i + 2;
            while e < src.len && src[e] != '}' { e += 1; }
            if e < src.len {
                let tok = src[(i + 2)..e];
                if tok == "workspaceFolder" {
                    out.append(root);
                    i = e + 1;
                    continue;
                } else if tok == "file" {
                    needs_file = true;
                    out.append(active_file);
                    i = e + 1;
                    continue;
                } else if tok == "fileBasename" {
                    needs_file = true;
                    var sl: i64 = -1;
                    for k in active_file.len { if active_file[k] == '/' { sl = k; } }
                    if sl >= 0 && sl + 1 < active_file.len { out.append(active_file[(sl + 1)..active_file.len]); }
                    else { out.append(active_file); }
                    i = e + 1;
                    continue;
                }
            }
        }
        out.push(src[i]);
        i += 1;
    }
    if !launch_value_fits(out.len, needs_file, active_file.len > 0) { return false; }
    dst.append(out[..]);
    return true;
}

// Load debug launch configurations from `<root>/.kstudio/launch.json` (fallback `<root>/.vscode/launch.json`).
fn load_launch_configs(root: const u8[:], active_file: const u8[:], out: LaunchConfig[>..]&) {
    out.clear();
    if root.len > 0 {
        if root.len > 256 { return; }
        var paths: u8[..512][2] = ["", ""];
        paths[0].append(root); paths[0].append("/.kstudio/launch.json");
        paths[1].append(root); paths[1].append("/.vscode/launch.json");
        for pi in 2 {
            if os::file_exists(paths[pi][..]) {
                var raw: u8[>..] = [];
                var clean: u8[>..] = [];
                if stat_kind(paths[pi][..], false) != 1 || stat_size(paths[pi][..], false) > workspace_policy::MAX_SETTINGS_BYTES { return; }
                if os::read_file(paths[pi][..], raw) && kense_storage::settings_json(raw[..], clean) {
                    var doc: json::Node[>..] = [];
                    var dec: u8[>..] = [];
                    let jroot, err = json::parse(clean[..], doc, dec);
                    if err.len == 0 && jroot {
                        let cfgs = json::member(jroot, "configurations");
                        if cfgs {
                            var c = cfgs.first;
                            while c && out.len < 16 {
                                var lc = LaunchConfig { .. };
                                let nm, okn = json::as_string(json::member(c, "name"));
                                if okn { cp64(lc.name, nm); }
                                let tp, okt = json::as_string(json::member(c, "type"));
                                if okt { cp32(lc.adapter_type, tp); }
                                let rq, okr = json::as_string(json::member(c, "request"));
                                if okr { cp16(lc.request, rq); }
                                let pg, okp = json::as_string(json::member(c, "program"));
                                if okp { lc.invalid_target = !resolve_launch_value(pg, root, active_file, lc.program); }
                                else if json::member(c, "program") { lc.invalid_target = true; }
                                let cw, okc = json::as_string(json::member(c, "cwd"));
                                if okc {
                                    if !resolve_launch_value(cw, root, active_file, lc.cwd) { lc.invalid_target = true; }
                                } else if json::member(c, "cwd") { lc.invalid_target = true; }
                                else { cp256(lc.cwd, root); }
                                let soe, oks = json::as_bool(json::member(c, "stopOnEntry"));
                                lc.stop_on_entry = oks && soe;
                                let args_n = json::member(c, "args");
                                if args_n {
                                    var ab: u8[>..] = [];
                                    var ac = args_n.first;
                                    var first_a = true;
                                    while ac {
                                        let aval, oka = json::as_string(ac);
                                        if oka {
                                            if !first_a { ab.push(','); }
                                            var expanded: u8[..256] = "";
                                            if aval.len > 0 && !resolve_launch_value(aval, root, active_file, expanded) {
                                                lc.invalid_target = true;
                                                break;
                                            }
                                            lsp_client::json_escape_append(ab, expanded[..]);
                                            first_a = false;
                                        } else { lc.invalid_target = true; break; }
                                        ac .= ac.next;
                                    }
                                    if ab.len > 256 { lc.invalid_target = true; }
                                    else if ab.len > 0 { lc.args_json.append(ab[..]); }
                                }
                                if lc.adapter_type[..] == "lldb" {
                                    cp128(lc.adapter_cmd, "/Applications/Xcode.app/Contents/Developer/usr/bin/lldb-dap");
                                    lc.adapter_arg1.clear();
                                } else {
                                    cp128(lc.adapter_cmd, "k");
                                    cp64(lc.adapter_arg1, "dap");
                                }
                                out.push(lc);
                                c .= c.next;
                            }
                        }
                    }
                // A broken explicit launch file must never run a default target.
                return;
                }
            }
        }
    }

    // Zero-config built-in defaults for K workspaces
    var def1 = LaunchConfig { .. };
    cp64(def1.name, "Launch K Program (k dap)");
    cp32(def1.adapter_type, "k");
    cp16(def1.request, "launch");
    if active_file.len > 0 && ends_with(active_file, ".k") {
        def1.invalid_target = !launch_value_fits(active_file.len, true, true);
        if !def1.invalid_target { cp256(def1.program, active_file); }
    } else if root.len > 0 {
        var m: u8[>..] = [];
        m.append(root); m.append("/main.k");
        def1.invalid_target = !launch_value_fits(m.len, false, false);
        if !def1.invalid_target { cp256(def1.program, m[..]); }
    }
    cp256(def1.cwd, root);
    cp128(def1.adapter_cmd, "k");
    cp64(def1.adapter_arg1, "dap");
    out.push(def1);

    var def2 = LaunchConfig { .. };
    def2.invalid_target = def1.invalid_target;
    cp64(def2.name, "Launch K (Stop on Entry)");
    cp32(def2.adapter_type, "k");
    cp16(def2.request, "launch");
    cp256(def2.program, def1.program[..]);
    cp256(def2.cwd, root);
    cp128(def2.adapter_cmd, "k");
    cp64(def2.adapter_arg1, "dap");
    def2.stop_on_entry = true;
    out.push(def2);
}

fn push_output(sess: DapSession&, cat: const u8[:], txt: const u8[:]) {
    if txt.len == 0 { return; }
    var ln = DapOutputLine { .. };
    cp16(ln.category, cat);
    cp256(ln.text, txt);
    if sess.outputs.len >= 256 {
        var kept: DapOutputLine[>..] = [];
        for i in 64..sess.outputs.len { kept.push(sess.outputs[i]); }
        sess.outputs.clear();
        for i in kept.len { sess.outputs.push(kept[i]); }
    }
    sess.outputs.push(ln);
}

fn next_seq(sess: DapSession&) -> i64 {
    let s = sess.next_seq;
    sess.next_seq += 1;
    return s;
}

fn send_dap_json(sess: DapSession&, body: const u8[:]) -> bool {
    if !sess.proc.alive { return false; }
    var frame: u8[>..] = [];
    lsp_client::encode_lsp_message(body, frame);
    return stdio_proc::write_all(sess.proc, frame[..]);
}

fn handle_dap_event(sess: DapSession&, root: json::Node?) {
    let ev_name, ok_e = json::as_string(json::member(root, "event"));
    if !ok_e { return; }
    let body = json::member(root, "body");
    if ev_name == "initialized" {
        sess.initialized_ev = true;
    } else if ev_name == "stopped" {
        sess.state = debug_state::transition_dbg_state(sess.state, debug_state::DBGEV_STOPPED);
        let rsn, ok_r = json::as_string(json::member(body, "reason"));
        if ok_r { cp48(sess.stopped_reason, rsn); } else { cp48(sess.stopped_reason, "breakpoint"); }
        let tid, ok_t = json::as_i64(json::member(body, "threadId"));
        if ok_t && tid > 0 { sess.active_thread_id = tid; }
    } else if ev_name == "continued" {
        sess.state = debug_state::transition_dbg_state(sess.state, debug_state::DBGEV_CONTINUED);
        sess.stopped_line = 0;
    } else if ev_name == "terminated" || ev_name == "exited" {
        sess.state = debug_state::transition_dbg_state(sess.state, debug_state::DBGEV_TERMINATED);
        sess.stopped_line = 0;
    } else if ev_name == "output" {
        let cat, ok_c = json::as_string(json::member(body, "category"));
        let out_s, ok_o = json::as_string(json::member(body, "output"));
        if ok_o && out_s.len > 0 {
            push_output(sess, if ok_c { cat } else { "console" }, out_s);
        }
    }
}

fn wait_for_dap_response(sess: DapSession&, req_seq: i64, timeout_ms: i32, raw_out: u8[>..]&) -> bool {
    raw_out.clear();
    var elapsed: i32 = 0;
    var body: u8[>..] = [];
    while elapsed <= timeout_ms {
        if worker_lifetime::cancelled() { return false; }
        let _ = stdio_proc::read_stdout_nonblock(sess.proc, sess.rx_buf);
        while lsp_client::try_decode_lsp_message(sess.rx_buf, body) {
            var doc: json::Node[>..] = [];
            var dec: u8[>..] = [];
            let root, err = json::parse(body[..], doc, dec);
            if err.len == 0 && root {
                let mtype, _ = json::as_string(json::member(root, "type"));
                if mtype == "event" {
                    handle_dap_event(sess, root);
                } else if mtype == "response" {
                    let rseq, ok_r = json::as_i64(json::member(root, "request_seq"));
                    if ok_r && rseq == req_seq {
                        raw_out.append(body[..]);
                        return true;
                    }
                }
            }
        }
        if !sess.proc.alive {
            sess.state = debug_state::transition_dbg_state(sess.state, debug_state::DBGEV_TERMINATED);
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

// Poll asynchronous DAP events (`stopped`, `output`, `terminated`, etc.). Returns true if state changed.
fn poll_events(sess: DapSession&) -> bool {
    if !sess.proc.alive { return false; }
    let prev_state = sess.state;
    let prev_out = sess.outputs.len;
    let r = stdio_proc::read_stdout_nonblock(sess.proc, sess.rx_buf);
    var err_chunk: u8[>..] = [];
    if stdio_proc::read_stderr_nonblock(sess.proc, err_chunk) > 0 {
        push_output(sess, "stderr", err_chunk[..]);
    }
    if r < 0 && !sess.proc.alive {
        sess.state = debug_state::transition_dbg_state(sess.state, debug_state::DBGEV_TERMINATED);
        return true;
    }
    var body: u8[>..] = [];
    while lsp_client::try_decode_lsp_message(sess.rx_buf, body) {
        var doc: json::Node[>..] = [];
        var dec: u8[>..] = [];
        let root, err = json::parse(body[..], doc, dec);
        if err.len == 0 && root {
            let mtype, _ = json::as_string(json::member(root, "type"));
            if mtype == "event" { handle_dap_event(sess, root); }
        }
    }
    return sess.state != prev_state || sess.outputs.len != prev_out;
}

// --- Breakpoints & Launch Handshake ---------------------------------------------

fn set_breakpoints_for_file(sess: DapSession&, file_path: const u8[:], bps: DapBreakpointReq[>..]&) -> bool {
    if !sess.proc.alive || file_path.len == 0 { return false; }
    let seq = next_seq(sess);
    var body: u8[>..] = [];
    body.append("{\"seq\":");
    format(body, seq);
    body.append(",\"type\":\"request\",\"command\":\"setBreakpoints\",\"arguments\":{\"source\":{\"path\":");
    lsp_client::json_escape_append(body, file_path);
    body.append("},\"breakpoints\":[");
    var first = true;
    for i in bps.len {
        if bps[i].enabled && bps[i].path[..] == file_path {
            if !first { body.push(','); }
            first = false;
            body.append("{\"line\":");
            format(body, debug_state::clamp_bp_line(bps[i].line));
            if bps[i].condition.len > 0 {
                body.append(",\"condition\":");
                lsp_client::json_escape_append(body, bps[i].condition[..]);
            }
            if bps[i].hit_condition.len > 0 {
                body.append(",\"hitCondition\":");
                lsp_client::json_escape_append(body, bps[i].hit_condition[..]);
            }
            if bps[i].log_message.len > 0 {
                body.append(",\"logMessage\":");
                lsp_client::json_escape_append(body, bps[i].log_message[..]);
            }
            body.push('}');
        }
    }
    body.append("]}}");
    if !send_dap_json(sess, body[..]) { return false; }

    var resp: u8[>..] = [];
    if !wait_for_dap_response(sess, seq, 3000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len == 0 && root {
        let rb = json::member(root, "body");
        let arr = json::member(rb, "breakpoints");
        if arr {
            var c = arr.first;
            for i in bps.len {
                if bps[i].enabled && bps[i].path[..] == file_path && c {
                    let ver, ok_v = json::as_bool(json::member(c, "verified"));
                    bps[i].status = debug_state::bp_status_from_adapter(ok_v && ver);
                    let vln, ok_l = json::as_i64(json::member(c, "line"));
                    if ok_l && vln > 0 { bps[i].verified_line = vln; }
                    c .= c.next;
                }
            }
        }
    }
    return true;
}

fn start_session(sess: DapSession&, cfg: const LaunchConfig&, bps: DapBreakpointReq[>..]&) -> bool {
    stop_session(sess);
    sess.state = debug_state::transition_dbg_state(debug_state::DBG_IDLE, debug_state::DBGEV_LAUNCH);
    sess.next_seq = 1;
    sess.active_thread_id = 1;
    sess.active_frame_id = 0;
    sess.stopped_reason.clear();
    sess.stopped_path.clear();
    sess.stopped_line = 0;
    sess.initialized_ev = false;
    sess.rx_buf.clear();
    sess.frames.clear();
    sess.variables.clear();
    sess.outputs.clear();

    if !stdio_proc::spawn(sess.proc, cfg.adapter_cmd[..], cfg.adapter_arg1[..], "", "", "", cfg.cwd[..]) {
        push_output(sess, "stderr", "Failed to spawn debug adapter");
        sess.state = debug_state::DBG_IDLE;
        return false;
    }

    // 1. DAP initialize
    let init_seq = next_seq(sess);
    var init_req: u8[>..] = [];
    init_req.append("{\"seq\":");
    format(init_req, init_seq);
    init_req.append(",\"type\":\"request\",\"command\":\"initialize\",\"arguments\":{\"clientID\":\"kstudio\",\"clientName\":\"KStudio\",\"adapterID\":");
    lsp_client::json_escape_append(init_req, cfg.adapter_type[..]);
    init_req.append(",\"pathFormat\":\"path\",\"linesStartAt1\":true,\"columnsStartAt1\":true,\"supportsVariableType\":true}}");
    if !send_dap_json(sess, init_req[..]) { stop_session(sess); return false; }
    var resp: u8[>..] = [];
    if !wait_for_dap_response(sess, init_seq, 5000, resp) { stop_session(sess); return false; }

    // 2. DAP launch (Note: k dap / lldb-dap may emit `initialized` during initialize OR during launch; handle both!)
    let lseq = next_seq(sess);
    var lreq: u8[>..] = [];
    lreq.append("{\"seq\":");
    format(lreq, lseq);
    lreq.append(",\"type\":\"request\",\"command\":");
    lsp_client::json_escape_append(lreq, if cfg.request.len > 0 { cfg.request[..] } else { "launch" });
    lreq.append(",\"arguments\":{\"program\":");
    lsp_client::json_escape_append(lreq, cfg.program[..]);
    if cfg.cwd.len > 0 {
        lreq.append(",\"cwd\":");
        lsp_client::json_escape_append(lreq, cfg.cwd[..]);
    }
    if cfg.args_json.len > 0 {
        lreq.append(",\"args\":[");
        lreq.append(cfg.args_json[..]);
        lreq.push(']');
    }
    lreq.append(",\"stopOnEntry\":");
    lreq.append(if cfg.stop_on_entry { "true" } else { "false" });
    lreq.append("}}");
    if !send_dap_json(sess, lreq[..]) { stop_session(sess); return false; }

    // Wait briefly for either `initialized` event or launch response (lldb-dap sends initialized BEFORE launch response, then waits for configurationDone!)
    var waited: i32 = 0;
    var launch_done = false;
    var msg: u8[>..] = [];
    while waited < 12000 && !sess.initialized_ev && !launch_done {
        if worker_lifetime::cancelled() { stop_session(sess); return false; }
        let _ = stdio_proc::read_stdout_nonblock(sess.proc, sess.rx_buf);
        while lsp_client::try_decode_lsp_message(sess.rx_buf, msg) {
            var doc: json::Node[>..] = [];
            var dec: u8[>..] = [];
            let root, err = json::parse(msg[..], doc, dec);
            if err.len == 0 && root {
                let mt, _ = json::as_string(json::member(root, "type"));
                if mt == "event" {
                    handle_dap_event(sess, root);
                } else if mt == "response" {
                    let rseq, ok_r = json::as_i64(json::member(root, "request_seq"));
                    if ok_r && rseq == lseq {
                        launch_done = true;
                        let succ, ok_s = json::as_bool(json::member(root, "success"));
                        if ok_s && !succ {
                            let em, ok_em = json::as_string(json::member(root, "message"));
                            if ok_em { push_output(sess, "stderr", em); }
                            stop_session(sess);
                            return false;
                        }
                    }
                }
            }
        }
        if !sess.proc.alive { stop_session(sess); return false; }
        if !stdio_proc::wait_readable(sess.proc, 25) { waited += 25; } else { waited += 2; }
    }

    // 3. Send setBreakpoints grouped by unique file path
    var sent_paths: u8[..256][>..] = [];
    for i in bps.len {
        if !bps[i].enabled || bps[i].path.len == 0 { continue; }
        var seen = false;
        for j in sent_paths.len {
            if sent_paths[j][..] == bps[i].path[..] { seen = true; break; }
        }
        if !seen {
            sent_paths.push(bps[i].path);
            let _ = set_breakpoints_for_file(sess, bps[i].path[..], bps);
        }
    }

    // 4. DAP configurationDone
    let cseq = next_seq(sess);
    var creq: u8[>..] = [];
    creq.append("{\"seq\":");
    format(creq, cseq);
    creq.append(",\"type\":\"request\",\"command\":\"configurationDone\",\"arguments\":{}}");
    let _ = send_dap_json(sess, creq[..]);
    let _ = wait_for_dap_response(sess, cseq, 5000, resp);

    if sess.state == debug_state::DBG_LAUNCHING {
        sess.state = debug_state::transition_dbg_state(sess.state, debug_state::DBGEV_CONFIG_DONE);
    }
    if !launch_done {
        let _ = wait_for_dap_response(sess, lseq, 3000, resp);
    }
    return true;
}

// --- Execution Control & Inspection ---------------------------------------------

fn send_thread_cmd(sess: DapSession&, cmd: const u8[:]) -> bool {
    if !sess.proc.alive { return false; }
    let seq = next_seq(sess);
    var body: u8[>..] = [];
    body.append("{\"seq\":");
    format(body, seq);
    body.append(",\"type\":\"request\",\"command\":");
    lsp_client::json_escape_append(body, cmd);
    body.append(",\"arguments\":{\"threadId\":");
    format(body, sess.active_thread_id);
    body.append("}}");
    if !send_dap_json(sess, body[..]) { return false; }
    var resp: u8[>..] = [];
    let ok = wait_for_dap_response(sess, seq, 3000, resp);
    if ok && (cmd == "continue" || cmd == "next" || cmd == "stepIn" || cmd == "stepOut") {
        if sess.state == debug_state::DBG_PAUSED {
            sess.state = debug_state::transition_dbg_state(sess.state, debug_state::DBGEV_CONTINUED);
        }
    }
    return ok;
}

fn cmd_continue(sess: DapSession&) -> bool { return send_thread_cmd(sess, "continue"); }
fn cmd_pause(sess: DapSession&) -> bool    { return send_thread_cmd(sess, "pause"); }
fn cmd_next(sess: DapSession&) -> bool     { return send_thread_cmd(sess, "next"); }
fn cmd_step_in(sess: DapSession&) -> bool  { return send_thread_cmd(sess, "stepIn"); }
fn cmd_step_out(sess: DapSession&) -> bool { return send_thread_cmd(sess, "stepOut"); }

fn fetch_stack_trace(sess: DapSession&) -> bool {
    sess.frames.clear();
    if !sess.proc.alive { return false; }
    // Ensure we have a valid threadId
    let tseq = next_seq(sess);
    var treq: u8[>..] = [];
    treq.append("{\"seq\":"); format(treq, tseq); treq.append(",\"type\":\"request\",\"command\":\"threads\"}");
    if send_dap_json(sess, treq[..]) {
        var tresp: u8[>..] = [];
        if wait_for_dap_response(sess, tseq, 2000, tresp) {
            var doc: json::Node[>..] = [];
            var dec: u8[>..] = [];
            let root, err = json::parse(tresp[..], doc, dec);
            if err.len == 0 && root {
                let ths = json::member(json::member(root, "body"), "threads");
                if ths && ths.first {
                    let tid, ok_t = json::as_i64(json::member(ths.first, "id"));
                    if ok_t && tid > 0 { sess.active_thread_id = tid; }
                }
            }
        }
    }

    let seq = next_seq(sess);
    var body: u8[>..] = [];
    body.append("{\"seq\":");
    format(body, seq);
    body.append(",\"type\":\"request\",\"command\":\"stackTrace\",\"arguments\":{\"threadId\":");
    format(body, sess.active_thread_id);
    body.append(",\"startFrame\":0,\"levels\":32}}");
    if !send_dap_json(sess, body[..]) { return false; }
    var resp: u8[>..] = [];
    if !wait_for_dap_response(sess, seq, 3000, resp) { return false; }

    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    let sfs = json::member(json::member(root, "body"), "stackFrames");
    if !sfs { return false; }
    var c = sfs.first;
    while c && sess.frames.len < debug_state::MAX_STACK_FRAMES {
        var f = DapStackFrame { .. };
        let fid, _ = json::as_i64(json::member(c, "id"));
        let nm, okn = json::as_string(json::member(c, "name"));
        let ln, _ = json::as_i64(json::member(c, "line"));
        let cl, _ = json::as_i64(json::member(c, "column"));
        let src = json::member(c, "source");
        let sp, okp = json::as_string(json::member(src, "path"));
        f.id = fid;
        if okn { cp96(f.name, nm); }
        if okp { cp256(f.path, sp); }
        f.line = if ln > 0 { ln } else { 1 };
        f.col = if cl > 0 { cl } else { 1 };
        sess.frames.push(f);
        c .= c.next;
    }
    if sess.frames.len > 0 {
        sess.active_frame_id = sess.frames[0].id;
        cp256(sess.stopped_path, sess.frames[0].path[..]);
        sess.stopped_line = sess.frames[0].line;
    }
    return sess.frames.len > 0;
}

fn fetch_variables_for_ref(sess: DapSession&, var_ref: i64, scope_name: const u8[:], depth: i32, out: DapVariable[>..]&) -> bool {
    if !sess.proc.alive || var_ref <= 0 { return false; }
    let seq = next_seq(sess);
    var body: u8[>..] = [];
    body.append("{\"seq\":");
    format(body, seq);
    body.append(",\"type\":\"request\",\"command\":\"variables\",\"arguments\":{\"variablesReference\":");
    format(body, var_ref);
    body.append("}}");
    if !send_dap_json(sess, body[..]) { return false; }
    var resp: u8[>..] = [];
    if !wait_for_dap_response(sess, seq, 3000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    let vars = json::member(json::member(root, "body"), "variables");
    if !vars { return false; }
    var c = vars.first;
    var added = false;
    let d = debug_state::clamp_var_depth(depth);
    while c && out.len < 256 {
        let nm, okn = json::as_string(json::member(c, "name"));
        let vl, okv = json::as_string(json::member(c, "value"));
        let tp, okt = json::as_string(json::member(c, "type"));
        let vr, _ = json::as_i64(json::member(c, "variablesReference"));
        if okn {
            var v = DapVariable { var_ref: vr, depth: d, .. };
            cp64(v.name, nm);
            if okv { cp160(v.value, vl); }
            if okt { cp64(v.type_name, tp); }
            cp32(v.scope, scope_name);
            out.push(v);
            added = true;
        }
        c .= c.next;
    }
    return added;
}

fn fetch_scopes_and_variables(sess: DapSession&, frame_id: i64) -> bool {
    sess.variables.clear();
    if !sess.proc.alive { return false; }
    let seq = next_seq(sess);
    var body: u8[>..] = [];
    body.append("{\"seq\":");
    format(body, seq);
    body.append(",\"type\":\"request\",\"command\":\"scopes\",\"arguments\":{\"frameId\":");
    format(body, frame_id);
    body.append("}}");
    if !send_dap_json(sess, body[..]) { return false; }
    var resp: u8[>..] = [];
    if !wait_for_dap_response(sess, seq, 3000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    let scopes = json::member(json::member(root, "body"), "scopes");
    if !scopes { return false; }
    var sc_refs: i64[>..] = [];
    var sc_names: u8[..32][>..] = [];
    var c = scopes.first;
    while c && sc_refs.len < 4 {
        let nm, okn = json::as_string(json::member(c, "name"));
        let vr, okv = json::as_i64(json::member(c, "variablesReference"));
        let exp, oke = json::as_bool(json::member(c, "expensive"));
        if okv && vr > 0 && !(oke && exp) {
            sc_refs.push(vr);
            var sn: u8[..32] = "Locals";
            if okn { cp32(sn, nm); }
            sc_names.push(sn);
        }
        c .= c.next;
    }
    for i in sc_refs.len {
        let _ = fetch_variables_for_ref(sess, sc_refs[i], sc_names[i][..], 0, sess.variables);
    }
    return sess.variables.len > 0;
}

fn evaluate(sess: DapSession&, frame_id: i64, expr: const u8[:], context: const u8[:], result_out: u8[..256]&, type_out: u8[..64]&) -> bool {
    result_out.clear();
    type_out.clear();
    if !sess.proc.alive || expr.len == 0 { return false; }
    let seq = next_seq(sess);
    var body: u8[>..] = [];
    body.append("{\"seq\":");
    format(body, seq);
    body.append(",\"type\":\"request\",\"command\":\"evaluate\",\"arguments\":{\"expression\":");
    lsp_client::json_escape_append(body, expr);
    body.append(",\"frameId\":");
    format(body, frame_id);
    body.append(",\"context\":");
    lsp_client::json_escape_append(body, if context.len > 0 { context } else { "repl" });
    body.append("}}");
    if !send_dap_json(sess, body[..]) { return false; }
    var resp: u8[>..] = [];
    if !wait_for_dap_response(sess, seq, 3000, resp) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(resp[..], doc, dec);
    if err.len > 0 || !root { return false; }
    let succ, ok_s = json::as_bool(json::member(root, "success"));
    if ok_s && !succ {
        let em, ok_e = json::as_string(json::member(root, "message"));
        if ok_e { cp256(result_out, em); }
        return false;
    }
    let rb = json::member(root, "body");
    let rv, ok_r = json::as_string(json::member(rb, "result"));
    let tv, ok_t = json::as_string(json::member(rb, "type"));
    if ok_r { cp256(result_out, rv); }
    if ok_t { cp64(type_out, tv); }
    return ok_r;
}

fn stop_session(sess: DapSession&) {
    if sess.proc.alive {
        let seq = next_seq(sess);
        var body: u8[>..] = [];
        body.append("{\"seq\":");
        format(body, seq);
        body.append(",\"type\":\"request\",\"command\":\"disconnect\",\"arguments\":{\"terminateDebuggee\":true}}");
        let _ = send_dap_json(sess, body[..]);
        stdio_proc::sleep_ms(40);
    }
    stdio_proc::terminate(sess.proc);
    sess.rx_buf.clear();
    sess.state = debug_state::DBG_IDLE;
    sess.stopped_line = 0;
}
