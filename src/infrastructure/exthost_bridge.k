// KStudio Infrastructure Layer: Pure-K On-Demand VS Code Extension Host v2 Bridge.
// Spawns a single persistent Node.js/Bun host (`assets/exthost/kstudio_exthost.mjs`) ONLY when an
// installed Open VSX extension declares a `main` JS entry point and matches an activation event.
// Full-duplex JSON-RPC 2.0 over POSIX stdio pipes (`stdio_proc`) supporting ESLint, Pyright,
// GitLens, Prettier, Webview panels/views, TreeViews, and Testing controllers.

namespace exthost_bridge;

import std;
import src.domain.text_buffer;
import os;
import time;
import channel;
import json;
import src.infrastructure.stdio_proc;
import src.infrastructure.storage;
import src.infrastructure.worker_lifetime;
import src.domain.workspace_policy;
import src.infrastructure.platform_adapter;

const WV_EV_OPEN:    i32 = 1;
const WV_EV_HTML:    i32 = 2;
const WV_EV_MESSAGE: i32 = 3;
const WV_EV_DISPOSE: i32 = 4;
const WV_EV_REVEAL:  i32 = 5;

struct ExtHostDiagItem {
    path:     u8[..256] = "",
    line:     i64       = 1,
    col:      i64       = 1,
    severity: i32       = 0, // 0=error, 1=warn, 2=info, 3=hint
    source:   u8[..32]  = "",
    message:  u8[..256] = "",
}

struct ExtHostDecoItem {
    key:   u8[..32]  = "",
    path:  u8[..256] = "",
    line:  i64       = 0, // 0-based
    text:  u8[..128] = "",
    color: u8[..32]  = "",
}

struct ExtHostTreeItem {
    view_id: u8[..64] = "",
    label:   u8[..96] = "",
    desc:    u8[..96] = "",
    command: u8[..96] = "",
}

struct ExtHostTestItem {
    ctrl_id: u8[..64]  = "",
    id:      u8[..96]  = "",
    label:   u8[..96]  = "",
    path:    u8[..256] = "",
    line:    i64       = 0,
    status:  i32       = 0,
}

struct ExtHostWebviewEv {
    kind:        i32       = 0,
    is_view:     bool      = false,
    id:          u8[..32]  = "",
    view_type:   u8[..64]  = "",
    title:       u8[..96]  = "",
    root_dir:    u8[..256] = "",
    payload_off: i64       = 0,
    payload_len: i64       = 0,
}

struct ExtHostEditEv {
    path:     u8[..256] = "",
    text_off: i64       = 0,
    text_len: i64       = 0,
}

struct ExtHostProgressEv {
    ticket: i64 = 0,
    total: i64 = 0,
    cancel_requested: bool = false,
    id:          i64       = 0,
    active:      bool      = false,
    ok:          bool      = true,
    cancelled:   bool      = false,
    cancellable: bool      = false,
    location:    i32       = 15,
    increment:   i64       = 0,
    title:       u8[..96]  = "",
    message:     u8[..128] = "",
    error:       u8[..256] = "",
}

const DOWNLOAD_EV_START: i32 = 1;
const DOWNLOAD_EV_PROGRESS: i32 = 2;
const DOWNLOAD_EV_DONE: i32 = 3;

struct ExtHostDownloadEv {
    kind: i32 = 0,
    id: i64 = 0,
    uri: u8[..512] = "",
    bytes: i64 = 0,
    total: i64 = 0,
    ok: bool = true,
    error: u8[..256] = "",
}

const COMMENT_EV_OPEN: i32 = 1;
const COMMENT_EV_UPDATE: i32 = 2;
const COMMENT_EV_DISPOSE: i32 = 3;

struct ExtHostCommentEv {
    kind: i32 = 0,
    thread_id: u8[..96] = "",
    uri: u8[..256] = "",
    body: u8[..512] = "",
    line: i64 = 0,
    resolved: bool = false,
}

const NOTEBOOK_EV_OPEN: i32 = 1;
const NOTEBOOK_EV_CHANGE: i32 = 2;
const NOTEBOOK_EV_CLOSE: i32 = 3;
const NOTEBOOK_EV_KERNEL: i32 = 4;
const NOTEBOOK_EV_RENDERER: i32 = 5;

struct ExtHostNotebookEv {
    kind: i32 = 0,
    notebook_id: u8[..96] = "",
    uri: u8[..256] = "",
    cell_count: i64 = 0,
    kernel_id: u8[..96] = "",
    renderer_id: u8[..96] = "",
}

const INTERACTIVE_EV_OPEN: i32 = 1;
const INTERACTIVE_EV_EVALUATE: i32 = 2;
const INTERACTIVE_EV_CLOSE: i32 = 3;

struct ExtHostInteractiveEv {
    kind: i32 = 0,
    id: u8[..96] = "",
    uri: u8[..256] = "",
    code: u8[..2048] = "",
    result: u8[..2048] = "",
}

const SYSTEM_EV_INSETS: i32 = 1;
const SYSTEM_EV_METERED: i32 = 2;
const SYSTEM_EV_GITHUB: i32 = 3;
const SYSTEM_EV_POWER: i32 = 4;

struct ExtHostSystemEv {
    kind: i32 = 0,
    key: u8[..96] = "",
    value: u8[..512] = "",
    enabled: bool = false,
    number: i64 = 0,
}

const OUT_EV_CREATE:  i32 = 1;
const OUT_EV_APPEND:  i32 = 2;
const OUT_EV_CLEAR:   i32 = 3;
const OUT_EV_SHOW:    i32 = 4;
const OUT_EV_HIDE:    i32 = 5;
const OUT_EV_DISPOSE: i32 = 6;
const OUT_EV_REPLACE: i32 = 7;

struct ExtHostOutputEv {
    kind: i32       = 0,
    id:   i64       = 0,
    name: u8[..96]  = "",
    text: u8[..512] = "",
}

const SCM_EV_CREATE: i32 = 1;
const SCM_EV_UPDATE: i32 = 2;
const SCM_EV_DISPOSE: i32 = 3;

struct ExtHostScmEv {
    kind: i32 = 0,
    id: u8[..96] = "",
    label: u8[..128] = "",
    root_uri: u8[..512] = "",
    group_count: i32 = 0,
    resource_count: i32 = 0,
}

const DEBUG_EV_START: i32 = 1;
const DEBUG_EV_STOP: i32 = 2;
const DEBUG_EV_SERVER_READY: i32 = 3;

struct ExtHostDebugEv {
    kind: i32 = 0,
    debug_type: u8[..32] = "",
    name: u8[..128] = "",
    request: u8[..16] = "",
    program: u8[..256] = "",
    cwd: u8[..256] = "",
    args_json: u8[..256] = "",
    host: u8[..128] = "",
    port: i64 = 0,
}

const TERM_EV_OPEN:  i32 = 1;
const TERM_EV_SEND:  i32 = 2;
const TERM_EV_SHOW:  i32 = 3;
const TERM_EV_HIDE:  i32 = 4;
const TERM_EV_CLOSE: i32 = 5;
const TERM_EV_SHELL: i32 = 6;

struct ExtHostTerminalEv {
    kind:          i32       = 0,
    id:            i64       = 0,
    name:          u8[..96]  = "",
    text:          u8[..512] = "",
    add_new_line:  bool      = true,
    preserve_focus: bool     = false,
    exit_code:      i64      = -1,
}

const TASK_EV_START: i32 = 1;
const TASK_EV_PROCESS_START: i32 = 2;
const TASK_EV_OUTPUT: i32 = 3;
const TASK_EV_PROCESS_END: i32 = 4;
const TASK_EV_END: i32 = 5;

struct ExtHostTask {
    id:          u8[..192] = "",
    label:       u8[..128] = "",
    name:        u8[..128] = "",
    source:      u8[..128] = "",
    task_type:   u8[..64]  = "",
    command:     u8[..1024] = "",
    command_line:u8[..8192] = "",
    cwd:         u8[..512] = "",
    args_json:   u8[..8192] = "",
}

struct ExtHostTaskEv {
    kind:      i32       = 0,
    id:        i64       = 0,
    pid:       i64       = 0,
    exit_code: i64       = -1,
    ok:        bool      = false,
    stream:    u8[..16]  = "",
    label:     u8[..128] = "",
    output:    u8[..4096] = "",
    error:     u8[..256] = "",
}

struct ExtHostConfigurationEv {
    section: u8[..96]  = "",
    key:     u8[..128] = "",
    value:   u8[..512] = "",
}

const INTERACTION_MESSAGE:     i32 = 1;
const INTERACTION_QUICK_PICK:  i32 = 2;
const INTERACTION_INPUT_BOX:   i32 = 3;
const INTERACTION_OPEN_DIALOG: i32 = 4;
const INTERACTION_SAVE_DIALOG: i32 = 5;

struct ExtHostInteractionEv {
    id:              i64        = 0,
    kind:            i32        = 0,
    can_select_many: bool       = false,
    title:           u8[256]  = [0; 256],
    prompt:          u8[512]  = [0; 512],
    value:           u8[4096] = [0; 4096],
    items_json:      u8[8192] = [0; 8192],
    buttons_json:    u8[4096] = [0; 4096],
}

const INTERACTION_PROGRESS: i32 = 6;

struct ExtHostInteractionWire {
    progress: ExtHostProgressEv = ExtHostProgressEv { .. },
    id:              i64       = 0,
    cancelled:       bool      = false,
    kind:            i32       = 0,
    title:           u8[..96]  = "",
    prompt:          u8[..128] = "",
    items_json:      u8[..2048] = "",
    buttons_json:    u8[..1024] = "",
    value:           u8[..512] = "",
}

struct ExtHostInteractionResponseWire {
    id:        i64       = 0,
    kind:      i32       = 0,
    accepted:  bool      = false,
    index:     i64       = -1,
    value:     u8[..512] = "",
    values_json: u8[..2048] = "",
}

root struct ExtHostSession {
    proc:            stdio_proc::StdioProc  = stdio_proc::StdioProc { .. },
    running:         bool                   = false,
    next_id:         i64                    = 1,
    workspace_root:  u8[..512]              = "",
    runtime_bin:     u8[..256]              = "",
    host_script:     u8[..256]              = "",
    last_error:      u8[..256]              = "",
    status_text:     u8[..128]              = "",
    last_toast:      u8[..256]              = "",
    interaction_cancelled: bool             = false,
    interaction_cancelled_id: i64           = 0,
    last_output:     u8[..512]              = "",
    active_count:    i32                    = 0,
    diag_clear_path: u8[..256]              = "",
    has_diag_clear:  bool                   = false,
    deco_clear_path: u8[..256]              = "",
    has_deco_clear:  bool                   = false,
    pending_diags:   ExtHostDiagItem[>..]   = [],
    pending_decos:   ExtHostDecoItem[>..]   = [],
    pending_trees:   ExtHostTreeItem[>..]   = [],
    pending_tests:   ExtHostTestItem[>..]   = [],
    pending_wvs:     ExtHostWebviewEv[>..]  = [],
    pending_edits:   ExtHostEditEv[>..]     = [],
    stream_progress: bool = false,
    progress_ticket: i64 = 0,
    active_progress: ExtHostProgressEv[>..] = [],
    pending_progress: ExtHostProgressEv[>..] = [],
    pending_downloads: ExtHostDownloadEv[>..] = [],
    pending_comments: ExtHostCommentEv[>..] = [],
    pending_notebooks: ExtHostNotebookEv[>..] = [],
    pending_interactive: ExtHostInteractiveEv[>..] = [],
    pending_system: ExtHostSystemEv[>..] = [],
    pending_outputs:  ExtHostOutputEv[>..]   = [],
    pending_scm: ExtHostScmEv[>..] = [],
    pending_debug: ExtHostDebugEv[>..] = [],
    pending_terminals: ExtHostTerminalEv[>..] = [],
    pending_tasks:     ExtHostTaskEv[>..]      = [],
    pending_configuration: ExtHostConfigurationEv[>..] = [],
    pending_interactions: ExtHostInteractionEv[>..] = [],
    interaction_sink: channel::Channel<ExtHostInteractionWire> = channel::Channel<ExtHostInteractionWire> { .. },
    interaction_response_sink: channel::Channel<ExtHostInteractionResponseWire> = channel::Channel<ExtHostInteractionResponseWire> { .. },
    wv_arena:        u8[>..]                = [],
    edit_arena:      u8[>..]                = [],
    rx_buf:          u8[>..]                = [],
    pending_status_bar: bool                = false,
}

struct ExtHostFormatResult {
    ok:         bool      = false,
    changed:    bool      = false,
    err:        u8[..256] = "",
    elapsed_ms: i64       = 0,
    new_text:   u8[>..]   = [],
}

struct ExtHostActivateResult {
    ok:             bool      = false,
    activation_ms:  i64       = 0,
    commands_reg:   i32       = 0,
    formatters_reg: i32       = 0,
    err:            u8[..256] = "",
}

fn cpy32(dst: u8[..32]&, s: const u8[:])   { dst.clear(); let n = if s.len > 32  { 32  } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy16(dst: u8[..16]&, s: const u8[:])   { dst.clear(); let n = if s.len > 16  { 16  } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy64(dst: u8[..64]&, s: const u8[:])   { dst.clear(); let n = if s.len > 64  { 64  } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy96(dst: u8[..96]&, s: const u8[:])   { dst.clear(); let n = if s.len > 96  { 96  } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy128(dst: u8[..128]&, s: const u8[:]) { dst.clear(); let n = if s.len > 128 { 128 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy192(dst: u8[..192]&, s: const u8[:]) { dst.clear(); let n = if s.len > 192 { 192 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy2048(dst: u8[..2048]&, s: const u8[:]) { dst.clear(); let n = if s.len > 2048 { 2048 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy4096(dst: u8[..4096]&, s: const u8[:]) { dst.clear(); let n = if s.len > 4096 { 4096 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy8192(dst: u8[..8192]&, s: const u8[:]) { dst.clear(); let n = if s.len > 8192 { 8192 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn append_json_item(dst: u8[..8192]&, value: const u8[:]) {
    var encoded: u8[>..] = [];
    json::format_string(encoded, value);
    let room = 8192 - dst.len;
    let n = if encoded.len > room { room } else { encoded.len };
    if n > 0 { dst.append(encoded[0..n]); }
}
fn append_json_button(dst: u8[..4096]&, value: const u8[:]) {
    var encoded: u8[>..] = [];
    json::format_string(encoded, value);
    let room = 4096 - dst.len;
    let n = if encoded.len > room { room } else { encoded.len };
    if n > 0 { dst.append(encoded[0..n]); }
}
fn cpy256(dst: u8[..256]&, s: const u8[:]) { dst.clear(); let n = if s.len > 256 { 256 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy512(dst: u8[..512]&, s: const u8[:]) { dst.clear(); let n = if s.len > 512 { 512 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy1024(dst: u8[..1024]&, s: const u8[:]) { dst.clear(); let n = if s.len > 1024 { 1024 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }

fn copy_fixed256(dst: u8[256]&, s: const u8[:]) { let n = if s.len > 256 { 256 } else { s.len }; for i in 256 { dst[i] = if i < n { s[i] } else { 0 }; } }
fn copy_fixed512(dst: u8[512]&, s: const u8[:]) { let n = if s.len > 512 { 512 } else { s.len }; for i in 512 { dst[i] = if i < n { s[i] } else { 0 }; } }
fn copy_fixed4096(dst: u8[4096]&, s: const u8[:]) { let n = if s.len > 4096 { 4096 } else { s.len }; for i in 4096 { dst[i] = if i < n { s[i] } else { 0 }; } }
fn copy_fixed8192(dst: u8[8192]&, s: const u8[:]) { let n = if s.len > 8192 { 8192 } else { s.len }; for i in 8192 { dst[i] = if i < n { s[i] } else { 0 }; } }

fn clamp_progress_increment(current: i64, raw: i64) -> i64
    requires current_range: current >= 0 && current <= 100
    ensures lower: result >= 0
    ensures upper: result <= 100 - current
    ensures negative: raw > 0 || result == 0
    ensures fits: !(raw >= 0 && raw <= 100 - current) || result == raw
    ensures saturate: raw <= 100 - current || result == 100 - current
{
    if raw <= 0 { return 0; }
    let room = 100 - current;
    return if raw > room { room } else { raw };
}

fn configuration_event_lengths_fit(section_len: i64, key_len: i64, value_len: i64) -> bool
    requires section_nonnegative: section_len >= 0
    requires key_nonnegative: key_len >= 0
    requires value_nonnegative: value_len >= 0
    ensures exact: result == (section_len <= 96 && key_len <= 128 && value_len <= 512)
{
    return section_len <= 96 && key_len <= 128 && value_len <= 512;
}

fn detect_js_runtime(out: u8[>..]&) -> bool {
    out.clear();
    // Prefer Node.js first for full `child_process.fork` + `worker_threads` compatibility
    // required by heavy vscode-languageclient extensions (ESLint, Pyright, GitLens), with Bun fallback.
    let node_cands = [
        "/opt/homebrew/bin/node",
        "/usr/local/bin/node",
        "/usr/bin/node",
    ];
    for c in node_cands {
        if os::file_exists(c) { out.append(c); return true; }
    }
    var home: u8[>..] = [];
    if env("HOME", home) && home.len > 0 {
        var b1: u8[>..] = []; b1.append(home[..]); b1.append("/.bun/bin/bun");
        if os::file_exists(b1[..]) { out.append(b1[..]); return true; }
    }
    let bun_cands = [
        "/opt/homebrew/bin/bun",
        "/usr/local/bin/bun",
    ];
    for c in bun_cands {
        if os::file_exists(c) { out.append(c); return true; }
    }
    return false;
}

fn resolve_host_script(out: u8[>..]&) -> bool {
    out.clear();
    var env_p: u8[>..] = [];
    if env("KSTUDIO_EXTHOST_SCRIPT", env_p) && env_p.len > 0 && os::file_exists(env_p[..]) {
        if !realpath(env_p[..], out) || out.len == 0 { out.append(env_p[..]); }
        return true;
    }
    // Resolve the signed resource relative to the actual bundle, even outside /Applications.
    var program: u8[>..] = [];
    var resolved: u8[>..] = [];
    if arg_count() > 0 { arg(0, program); }
    if realpath(program[..], resolved) {
        let marker = find(resolved[..], "/Contents/MacOS/");
        if marker > 0 && marker <= resolved.len {
            let script = str(resolved[0..marker], "/Contents/Resources/exthost/kstudio_exthost.mjs");
            if !os::file_exists(script) { return false; }
            out.append(script);
            return true;
        }
    }
    let cands = [
        "assets/exthost/kstudio_exthost.mjs",
        "../Resources/exthost/kstudio_exthost.mjs",
    ];
    for c in cands {
        if os::file_exists(c) {
            if !realpath(c, out) || out.len == 0 { out.append(c); }
            return true;
        }
    }
    return false;
}

fn start_host(s: ExtHostSession&, workspace_root: const u8[:]) -> bool {
    if workspace_root.len == 0 || workspace_root.len > 512 { return false; }
    if s.running && s.proc.alive {
        if workspace_root == s.workspace_root[..] { return true; }
        stop_host(s);
    }
    var rt: u8[>..] = [];
    if !detect_js_runtime(rt) {
        cpy256(s.last_error, "Node.js or Bun runtime not found for JS extensions");
        return false;
    }
    var script: u8[>..] = [];
    if !resolve_host_script(script) {
        cpy256(s.last_error, "kstudio_exthost.mjs runtime script missing");
        return false;
    }
    cpy256(s.runtime_bin, rt[..]);
    cpy256(s.host_script, script[..]);
    s.rx_buf.clear();
    // The child changes cwd to the workspace. Resolve the launch profile first.
    var profile: u8[>..] = [];
    var absolute_profile: u8[>..] = [];
    if !kense_storage::data_dir(profile) || !os::make_dir_all(profile[..]) ||
       !realpath(profile[..], absolute_profile) || absolute_profile.len == 0 {
        cpy256(s.last_error, "extension profile unavailable");
        return false;
    }
    let ok = stdio_proc::spawn(s.proc, rt[..], script[..], workspace_root, "--trusted-workspace", absolute_profile[..], workspace_root);
    if !ok {
        cpy256(s.last_error, "failed to spawn extension host process");
        return false;
    }
    s.workspace_root.clear();
    s.workspace_root.append(workspace_root);
    s.running = true;
    return true;
}

fn stop_host(s: ExtHostSession&) {
    if s.running {
        let _ = stdio_proc::write_all(s.proc, "{\"jsonrpc\":\"2.0\",\"id\":0,\"method\":\"shutdown\"}\n");
        stdio_proc::terminate(s.proc);
    }
    s.running = false;
    s.active_count = 0;
    s.last_toast.clear();
    s.status_text.clear();
    s.pending_status_bar = false;
    s.interaction_cancelled = false;
    s.interaction_cancelled_id = 0;
    close_progress(s);
    s.pending_progress.clear();
    s.pending_outputs.clear();
    s.pending_scm.clear();
    s.pending_debug.clear();
    s.pending_terminals.clear();
    s.pending_tasks.clear();
    s.pending_configuration.clear();
    s.pending_interactions.clear();
    s.rx_buf.clear();
}

fn pop_buffered_line(s: ExtHostSession&, line_out: u8[>..]&) -> bool {
    line_out.clear();
    var nl: i64 = -1;
    for i in s.rx_buf.len {
        if s.rx_buf[i] == '\n' { nl = i; break; }
    }
    if nl < 0 { return false; }
    if nl > 0 { line_out.append(s.rx_buf[0..nl]); }
    let rem = s.rx_buf.len - (nl + 1);
    if rem > 0 {
        for k in rem { s.rx_buf[k] = s.rx_buf[nl + 1 + k]; }
    }
    s.rx_buf.resize(rem);
    return true;
}

fn read_rpc_line(s: ExtHostSession&, line_out: u8[>..]&, timeout_ms: i32) -> bool {
    line_out.clear();
    let deadline = time::monotonic_ns() + (timeout_ms as i64) * 1000000;
    while true {
        if worker_lifetime::cancelled() { return false; }
        if pop_buffered_line(s, line_out) { return true; }
        let n = stdio_proc::read_stdout_nonblock(s.proc, s.rx_buf);
        if n > 0 { continue; }
        if !stdio_proc::check_alive(s.proc) {
            s.running = false;
            close_progress(s);
            return false;
        }
        if time::monotonic_ns() > deadline { return false; }
        stdio_proc::sleep_ms(5);
    }
    return false;
}

// A command can wait for its cancellation token. Deliver snapshots while
// send_and_wait owns the pipe, without queuing cancellation behind that command.
fn publish_progress(s: ExtHostSession&, ev: ExtHostProgressEv, essential: bool) {
    if !s.stream_progress {
        if s.pending_progress.len < 64 { s.pending_progress.push(ev); }
        return;
    }
    let wire = ExtHostInteractionWire { kind: INTERACTION_PROGRESS, id: ev.id, progress: ev, .. };
    if essential {
        let _ = channel::send_blocking<ExtHostInteractionWire>(s.interaction_sink, wire);
    } else {
        let _ = channel::try_send<ExtHostInteractionWire>(s.interaction_sink, wire);
    }
}

fn close_progress(s: ExtHostSession&) {
    for i in s.active_progress.len {
        var ev = s.active_progress[i];
        ev.active = false;
        ev.ok = false;
        ev.cancelled = true;
        publish_progress(s, ev, true);
    }
    s.active_progress.clear();
}

fn receive_progress(s: ExtHostSession&, method: const u8[:], params: json::Node?) {
    let pid, valid = json::as_i64(json::member(params, "id"));
    if !valid || pid <= 0 { return; }
    var index: i64 = -1;
    for i in s.active_progress.len {
        if s.active_progress[i].id == pid { index = i; break; }
    }
    if method == "progress/start" {
        if index >= 0 || s.active_progress.len >= 64 || s.progress_ticket >= 9223372036854775807 { return; }
        s.progress_ticket += 1;
        var ev = ExtHostProgressEv { id: pid, ticket: s.progress_ticket, active: true, .. };
        let title, _ = json::as_string(json::member(params, "title"));
        let loc, _ = json::as_i64(json::member(params, "location"));
        let can, _ = json::as_bool(json::member(params, "cancellable"));
        cpy96(ev.title, title[0..text_buffer::snap_utf8_boundary(title, 96)]);
        ev.location = if loc == 1 { 1 } else if loc == 10 { 10 } else { 15 };
        ev.cancellable = can;
        s.active_progress.push(ev);
        publish_progress(s, ev, true);
        return;
    }
    if index < 0 { return; }
    var ev = s.active_progress[index];
    if method == "progress/report" {
        let raw, _ = json::as_i64(json::member(params, "increment"));
        let msg, _ = json::as_string(json::member(params, "message"));
        ev.increment = clamp_progress_increment(ev.total, raw);
        ev.total += ev.increment;
        if msg.len > 0 { cpy128(ev.message, msg[0..text_buffer::snap_utf8_boundary(msg, 128)]); }
        s.active_progress[index] = ev;
        publish_progress(s, ev, false);
    } else if method == "progress/end" {
        let ok, _ = json::as_bool(json::member(params, "ok"));
        let cancelled, _ = json::as_bool(json::member(params, "cancelled"));
        let err, _ = json::as_string(json::member(params, "error"));
        ev.active = false;
        ev.ok = ok;
        ev.cancelled = cancelled;
        ev.increment = ev.total;
        cpy256(ev.error, err[0..text_buffer::snap_utf8_boundary(err, 256)]);
        for j in (index + 1)..s.active_progress.len { s.active_progress[j - 1] = s.active_progress[j]; }
        s.active_progress.resize(s.active_progress.len - 1);
        publish_progress(s, ev, true);
    }
}

fn pump_response(s: ExtHostSession&) {
    let reply, received = channel::try_recv<ExtHostInteractionResponseWire>(s.interaction_response_sink);
    if received <= 0 { return; }
    if reply.kind != INTERACTION_PROGRESS {
        let _ = write_interaction_response(s, reply.id, reply.accepted, reply.index, reply.value[..], reply.values_json[..]);
        return;
    }
    for i in s.active_progress.len {
        let p = s.active_progress[i];
        if p.id != reply.id || p.ticket != reply.index || !p.cancellable || p.cancel_requested { continue; }
        var request: u8[>..] = [];
        request.append("{\"jsonrpc\":\"2.0\",\"id\":");
        format(request, s.next_id);
        s.next_id += 1;
        request.append(",\"method\":\"cancelProgress\",\"params\":{\"id\":");
        format(request, p.id);
        request.append("}}\n");
        if stdio_proc::write_all(s.proc, request[..]) {
            s.active_progress[i].cancel_requested = true;
        } else {
            s.running = false;
            close_progress(s);
        }
        return;
    }
}

fn process_notification(s: ExtHostSession&, meth: const u8[:], params: json::Node?) {
    if !params { return; }
    if meth == "clipboard/read" {
        let id, ok_id = json::as_i64(json::member(params, "id"));
        if !ok_id || !s.running || !s.proc.alive { return; }
        var clip: u8[>..] = [];
        let _ = platform_adapter::clipboard_get(clip);
        var reply: u8[>..] = [];
        reply.append("{\"jsonrpc\":\"2.0\",\"method\":\"clipboard/readResult\",\"params\":{\"id\":");
        format(reply, id);
        reply.append(",\"text\":"); json::format_string(reply, clip[..]); reply.append("}}\n");
        let _ = stdio_proc::write_all(s.proc, reply[..]);
    } else if meth == "clipboard/write" {
        let text, ok_text = json::as_string(json::member(params, "text"));
        if ok_text { let _ = platform_adapter::clipboard_set(text); }
    } else if meth == "url/open" {
        let id, ok_id = json::as_i64(json::member(params, "id"));
        let url, ok_url = json::as_string(json::member(params, "url"));
        if !ok_id || !ok_url || !s.running || !s.proc.alive { return; }
        let opened = platform_adapter::open_url(url);
        var reply: u8[>..] = [];
        reply.append("{\"jsonrpc\":\"2.0\",\"method\":\"url/openResult\",\"params\":{\"id\":");
        format(reply, id);
        reply.append(",\"ok\":");
        reply.append(if opened { "true" } else { "false" });
        reply.append("}}\n");
        let _ = stdio_proc::write_all(s.proc, reply[..]);
    } else if meth == "window/interaction/request" {
        if s.pending_interactions.len >= 16 { return; }
        let id, okid = json::as_i64(json::member(params, "id"));
        let kind, okind = json::as_string(json::member(params, "kind"));
        if !okid || !okind { return; }
        var ev = ExtHostInteractionEv { id: id, .. };
        if kind == "message" { ev.kind = INTERACTION_MESSAGE; }
        else if kind == "quickPick" { ev.kind = INTERACTION_QUICK_PICK; }
        else if kind == "inputBox" { ev.kind = INTERACTION_INPUT_BOX; }
        else if kind == "openDialog" { ev.kind = INTERACTION_OPEN_DIALOG; }
        else if kind == "saveDialog" { ev.kind = INTERACTION_SAVE_DIALOG; }
        else { return; }
        let title, _ = json::as_string(json::member(params, "title"));
        let prompt, _ = json::as_string(json::member(params, "prompt"));
        let value, _ = json::as_string(json::member(params, "value"));
        let many, _ = json::as_bool(json::member(params, "canSelectMany"));
        copy_fixed256(ev.title, title);
        copy_fixed512(ev.prompt, prompt);
        copy_fixed4096(ev.value, value);
        ev.can_select_many = many;
        var items_json: u8[>..] = [];
        var arr = json::member(params, "items");
        if arr {
            items_json.push('[');
            var item = arr.first;
            var count: i32 = 0;
            while item && count < 128 {
                if count > 0 { items_json.push(','); }
                let label, ok_label = json::as_string(item);
                if ok_label { json::format_string(items_json, label); }
                else {
                    let nested = json::member(item, "label");
                    let nested_label, ok_nested = json::as_string(nested);
                    if ok_nested { json::format_string(items_json, nested_label); }
                    else { json::format_string(items_json, ""); }
                }
                count += 1;
                item .= item.next;
            }
            items_json.push(']');
        }
        copy_fixed8192(ev.items_json, items_json[..]);
        var buttons_json: u8[>..] = [];
        var buttons = json::member(params, "buttons");
        if buttons {
            buttons_json.push('[');
            var button = buttons.first;
            var count: i32 = 0;
            while button && count < 32 {
                if count > 0 { buttons_json.push(','); }
                let label, ok_label = json::as_string(button);
                if ok_label { json::format_string(buttons_json, label); }
                else {
                    let nested = json::member(button, "title");
                    let nested_label, ok_nested = json::as_string(nested);
                    if ok_nested { json::format_string(buttons_json, nested_label); }
                    else { json::format_string(buttons_json, ""); }
                }
                count += 1;
                button .= button.next;
            }
            buttons_json.push(']');
        }
        copy_fixed4096(ev.buttons_json, buttons_json[..]);
        s.pending_interactions.push(ev);
    } else if meth == "window/interaction/cancelled" {
        s.interaction_cancelled = true;
        let cid, okcid = json::as_i64(json::member(params, "id"));
        if okcid { s.interaction_cancelled_id = cid; }
    } else if meth == "window/showMessage" {
        let msg, okm = json::as_string(json::member(params, "message"));
        let cancelled, _ = json::as_bool(json::member(params, "interactionCancelled"));
        if !s.interaction_cancelled && okm { cpy256(s.last_toast, msg); }
        if cancelled { s.interaction_cancelled = true; }
    } else if meth == "statusBar/set" {
        let stxt, oks = json::as_string(json::member(params, "text"));
        if oks { cpy128(s.status_text, stxt); s.pending_status_bar = true; }
    } else if meth == "configuration/change" {
        if s.pending_configuration.len >= 64 { return; }
        let section, _ = json::as_string(json::member(params, "section"));
        let key, _ = json::as_string(json::member(params, "key"));
        let value, _ = json::as_string(json::member(params, "value"));
        if !configuration_event_lengths_fit(section.len, key.len, value.len) { return; }
        var ev = ExtHostConfigurationEv { .. };
        cpy96(ev.section, section);
        cpy128(ev.key, key);
        cpy512(ev.value, value);
        s.pending_configuration.push(ev);
    } else if meth == "output/create" || meth == "output/append" || meth == "output/dispose" {
        if s.pending_outputs.len >= 64 { return; }
        var ev = ExtHostOutputEv { .. };
        let id, _ = json::as_i64(json::member(params, "id"));
        let name, _ = json::as_string(json::member(params, "name"));
        ev.id = id;
        cpy96(ev.name, name);
        if meth == "output/create" {
            ev.kind = OUT_EV_CREATE;
        } else if meth == "output/dispose" {
            ev.kind = OUT_EV_DISPOSE;
        } else {
            ev.kind = OUT_EV_APPEND;
            let kind, _ = json::as_string(json::member(params, "kind"));
            if kind == "clear" { ev.kind = OUT_EV_CLEAR; }
            else if kind == "show" { ev.kind = OUT_EV_SHOW; }
            else if kind == "hide" { ev.kind = OUT_EV_HIDE; }
            else if kind == "replace" { ev.kind = OUT_EV_REPLACE; }
            let text, _ = json::as_string(json::member(params, "text"));
            cpy512(ev.text, text);
        }
        s.pending_outputs.push(ev);
    } else if meth == "scm/create" || meth == "scm/update" || meth == "scm/dispose" {
        if s.pending_scm.len >= 64 { return; }
        var ev = ExtHostScmEv { .. };
        let id, _ = json::as_string(json::member(params, "id"));
        let label, _ = json::as_string(json::member(params, "label"));
        let root, _ = json::as_string(json::member(params, "rootUri"));
        cpy96(ev.id, id);
        cpy128(ev.label, label);
        cpy512(ev.root_uri, root);
        if meth == "scm/create" { ev.kind = SCM_EV_CREATE; }
        else if meth == "scm/dispose" { ev.kind = SCM_EV_DISPOSE; }
        else {
            ev.kind = SCM_EV_UPDATE;
            let groups = json::member(params, "groups");
            if groups {
                var group = groups.first;
                while group {
                    ev.group_count += 1;
                    let resources = json::member(group, "resources");
                    if resources {
                        var resource = resources.first;
                        while resource { ev.resource_count += 1; resource .= resource.next; }
                    }
                    group .= group.next;
                }
            }
        }
        s.pending_scm.push(ev);
    } else if meth == "debug/start" || meth == "debug/stop" || meth == "debug/serverReady" {
        if s.pending_debug.len >= 32 { return; }
        var ev = ExtHostDebugEv { kind: if meth == "debug/start" { DEBUG_EV_START } else if meth == "debug/stop" { DEBUG_EV_STOP } else { DEBUG_EV_SERVER_READY }, .. };
        if meth == "debug/serverReady" {
            let typ, _ = json::as_string(json::member(params, "type"));
            let name, _ = json::as_string(json::member(params, "name"));
            let host, _ = json::as_string(json::member(params, "host"));
            let port, _ = json::as_i64(json::member(params, "port"));
            cpy32(ev.debug_type, typ); cpy128(ev.name, name); cpy128(ev.host, host); ev.port = port;
        } else if meth == "debug/start" {
            let cfg = json::member(params, "config");
            if cfg {
                let typ, _ = json::as_string(json::member(cfg, "type"));
                let name, _ = json::as_string(json::member(cfg, "name"));
                let req, _ = json::as_string(json::member(cfg, "request"));
                let program, _ = json::as_string(json::member(cfg, "program"));
                let cwd, _ = json::as_string(json::member(cfg, "cwd"));
                let args, _ = json::as_string(json::member(cfg, "args"));
                cpy32(ev.debug_type, typ);
                cpy128(ev.name, name);
                cpy16(ev.request, req);
                cpy256(ev.program, program);
                cpy256(ev.cwd, cwd);
                cpy256(ev.args_json, args);
            }
        }
        s.pending_debug.push(ev);
    } else if meth == "terminal/open" || meth == "terminal/sendText" || meth == "terminal/show" ||
              meth == "terminal/hide" || meth == "terminal/close" || meth == "terminal/shellExecution" {
        if s.pending_terminals.len >= 64 { return; }
        var ev = ExtHostTerminalEv { .. };
        let id, _ = json::as_i64(json::member(params, "id"));
        let name, _ = json::as_string(json::member(params, "name"));
        ev.id = id;
        cpy96(ev.name, name);
        if meth == "terminal/open" { ev.kind = TERM_EV_OPEN; }
        else if meth == "terminal/sendText" {
            ev.kind = TERM_EV_SEND;
            let text, _ = json::as_string(json::member(params, "text"));
            let add_nl, _ = json::as_bool(json::member(params, "addNewLine"));
            cpy512(ev.text, text);
            ev.add_new_line = add_nl;
        } else if meth == "terminal/show" {
            ev.kind = TERM_EV_SHOW;
            let pf, _ = json::as_bool(json::member(params, "preserveFocus"));
            ev.preserve_focus = pf;
        } else if meth == "terminal/hide" { ev.kind = TERM_EV_HIDE; }
        else if meth == "terminal/shellExecution" {
            ev.kind = TERM_EV_SHELL;
            let text, _ = json::as_string(json::member(params, "output"));
            let code, _ = json::as_i64(json::member(params, "exitCode"));
            cpy512(ev.text, text);
            ev.exit_code = code;
        } else { ev.kind = TERM_EV_CLOSE; }
        s.pending_terminals.push(ev);
    } else if meth == "task/start" || meth == "task/process/start" || meth == "task/output" ||
              meth == "task/process/end" || meth == "task/end" {
        if s.pending_tasks.len >= 128 { return; }
        var ev = ExtHostTaskEv { .. };
        let id, _ = json::as_i64(json::member(params, "id"));
        ev.id = id;
        if meth == "task/start" {
            ev.kind = TASK_EV_START;
            let task = json::member(params, "task");
            if task {
                let lb, _ = json::as_string(json::member(task, "label"));
                cpy128(ev.label, lb);
            }
        } else if meth == "task/process/start" {
            ev.kind = TASK_EV_PROCESS_START;
            let pid, _ = json::as_i64(json::member(params, "pid"));
            ev.pid = pid;
        } else if meth == "task/output" {
            ev.kind = TASK_EV_OUTPUT;
            let stream, _ = json::as_string(json::member(params, "stream"));
            let text, _ = json::as_string(json::member(params, "text"));
            cpy16(ev.stream, stream);
            cpy4096(ev.output, text);
        } else if meth == "task/process/end" {
            ev.kind = TASK_EV_PROCESS_END;
            let code, _ = json::as_i64(json::member(params, "exitCode"));
            ev.exit_code = code;
        } else {
            ev.kind = TASK_EV_END;
            let ok, _ = json::as_bool(json::member(params, "ok"));
            let code, _ = json::as_i64(json::member(params, "exitCode"));
            let err, _ = json::as_string(json::member(params, "error"));
            ev.ok = ok;
            ev.exit_code = code;
            cpy256(ev.error, err);
        }
        s.pending_tasks.push(ev);
    } else if meth == "progress/start" || meth == "progress/report" || meth == "progress/end" {
        receive_progress(s, meth, params);
    } else if meth == "diagnostics/publish" {
        let fp, okf = json::as_string(json::member(params, "fsPath"));
        let src, _  = json::as_string(json::member(params, "source"));
        if okf {
            cpy256(s.diag_clear_path, fp);
            s.has_diag_clear = true;
            let arr = json::member(params, "diagnostics");
            if arr {
                var di = arr.first;
                var cnt: i32 = 0;
                while di && cnt < 64 {
                    var item = ExtHostDiagItem { .. };
                    cpy256(item.path, fp);
                    let ln, _  = json::as_i64(json::member(di, "line"));
                    let cl, _  = json::as_i64(json::member(di, "col"));
                    let sv, _  = json::as_i64(json::member(di, "severity"));
                    let ms, _  = json::as_string(json::member(di, "message"));
                    let ds, okds = json::as_string(json::member(di, "source"));
                    item.line = if ln > 0 { ln } else { 1 };
                    item.col  = if cl > 0 { cl } else { 1 };
                    item.severity = sv as! i32;
                    cpy32(item.source, if okds && ds.len > 0 { ds } else { src });
                    cpy256(item.message, ms);
                    s.pending_diags.push(item);
                    cnt += 1;
                    di .= di.next;
                }
            }
        }
    } else if meth == "decorations/set" {
        let fp, okf = json::as_string(json::member(params, "fsPath"));
        let key, _  = json::as_string(json::member(params, "key"));
        if okf {
            cpy256(s.deco_clear_path, fp);
            s.has_deco_clear = true;
            let arr = json::member(params, "items");
            if arr {
                var di = arr.first;
                var cnt: i32 = 0;
                while di && cnt < 64 {
                    var item = ExtHostDecoItem { .. };
                    cpy32(item.key, key);
                    cpy256(item.path, fp);
                    let ln, _ = json::as_i64(json::member(di, "line"));
                    let tx, _ = json::as_string(json::member(di, "text"));
                    let cl, _ = json::as_string(json::member(di, "color"));
                    item.line = ln;
                    cpy128(item.text, tx);
                    cpy32(item.color, cl);
                    if item.text.len > 0 { s.pending_decos.push(item); }
                    cnt += 1;
                    di .= di.next;
                }
            }
        }
    } else if meth == "treeview/update" {
        let vid, okv = json::as_string(json::member(params, "viewId"));
        let arr = json::member(params, "items");
        if okv && arr {
            var ci = arr.first;
            var cnt: i32 = 0;
            while ci && cnt < 32 {
                var item = ExtHostTreeItem { .. };
                cpy64(item.view_id, vid);
                let lb, _ = json::as_string(json::member(ci, "label"));
                let ds, _ = json::as_string(json::member(ci, "description"));
                let cm, _ = json::as_string(json::member(ci, "command"));
                cpy96(item.label, lb);
                cpy96(item.desc, ds);
                cpy96(item.command, cm);
                if item.label.len > 0 { s.pending_trees.push(item); }
                cnt += 1;
                ci .= ci.next;
            }
        }
    } else if meth == "testing/update" {
        let cid, _ = json::as_string(json::member(params, "controllerId"));
        let arr = json::member(params, "items");
        if arr {
            var ci = arr.first;
            var cnt: i32 = 0;
            while ci && cnt < 64 {
                var item = ExtHostTestItem { .. };
                cpy64(item.ctrl_id, cid);
                let tid, _ = json::as_string(json::member(ci, "id"));
                let lb, _  = json::as_string(json::member(ci, "label"));
                let fp, _  = json::as_string(json::member(ci, "fsPath"));
                let ln, _  = json::as_i64(json::member(ci, "line"));
                let st, _  = json::as_i64(json::member(ci, "status"));
                cpy96(item.id, tid);
                cpy96(item.label, lb);
                cpy256(item.path, fp);
                item.line = ln;
                item.status = st as! i32;
                s.pending_tests.push(item);
                cnt += 1;
                ci .= ci.next;
            }
        }
    } else if meth == "editor/insets" || meth == "connection/metered" || meth == "github/action" || meth == "power/change" {
        var ev = ExtHostSystemEv { .. };
        if meth == "editor/insets" { ev.kind = SYSTEM_EV_INSETS; }
        else if meth == "connection/metered" { ev.kind = SYSTEM_EV_METERED; }
        else if meth == "github/action" { ev.kind = SYSTEM_EV_GITHUB; }
        else { ev.kind = SYSTEM_EV_POWER; }
        let key, okk = json::as_string(json::member(params, "key"));
        let value, okv = json::as_string(json::member(params, "value"));
        let enabled, oke = json::as_bool(json::member(params, "enabled"));
        let number, _ = json::as_i64(json::member(params, "number"));
        if okk { let n = if key.len > 96 { 96 } else { key.len }; if n > 0 { ev.key.append(key[0..n]); } }
        if okv { let n = if value.len > 512 { 512 } else { value.len }; if n > 0 { ev.value.append(value[0..n]); } }
        if oke { ev.enabled = enabled; }
        ev.number = number;
        s.pending_system.push(ev);
    } else if meth == "notebook/open" || meth == "notebook/change" || meth == "notebook/close" ||
              meth == "notebook/kernel" || meth == "notebook/renderer" {
        var ev = ExtHostNotebookEv { .. };
        if meth == "notebook/open" { ev.kind = NOTEBOOK_EV_OPEN; }
        else if meth == "notebook/change" { ev.kind = NOTEBOOK_EV_CHANGE; }
        else if meth == "notebook/close" { ev.kind = NOTEBOOK_EV_CLOSE; }
        else if meth == "notebook/kernel" { ev.kind = NOTEBOOK_EV_KERNEL; }
        else { ev.kind = NOTEBOOK_EV_RENDERER; }
        let nid, okn = json::as_string(json::member(params, "notebookId"));
        let uri, oku = json::as_string(json::member(params, "uri"));
        let cells, _ = json::as_i64(json::member(params, "cellCount"));
        let kid, okk = json::as_string(json::member(params, "kernelId"));
        let rid, okr = json::as_string(json::member(params, "rendererId"));
        if okn { let n = if nid.len > 96 { 96 } else { nid.len }; if n > 0 { ev.notebook_id.append(nid[0..n]); } }
        if oku { let n = if uri.len > 256 { 256 } else { uri.len }; if n > 0 { ev.uri.append(uri[0..n]); } }
        if okk { let n = if kid.len > 96 { 96 } else { kid.len }; if n > 0 { ev.kernel_id.append(kid[0..n]); } }
        if okr { let n = if rid.len > 96 { 96 } else { rid.len }; if n > 0 { ev.renderer_id.append(rid[0..n]); } }
        ev.cell_count = cells;
        s.pending_notebooks.push(ev);
    } else if meth == "interactive/open" || meth == "interactive/evaluate" || meth == "interactive/close" {
        var ev = ExtHostInteractiveEv { .. };
        if meth == "interactive/open" { ev.kind = INTERACTIVE_EV_OPEN; }
        else if meth == "interactive/evaluate" { ev.kind = INTERACTIVE_EV_EVALUATE; }
        else { ev.kind = INTERACTIVE_EV_CLOSE; }
        let iid, oki = json::as_string(json::member(params, "id"));
        let uri, oku = json::as_string(json::member(params, "uri"));
        let code, okc = json::as_string(json::member(params, "code"));
        let result, okr = json::as_string(json::member(params, "result"));
        if oki { let n = if iid.len > 96 { 96 } else { iid.len }; if n > 0 { ev.id.append(iid[0..n]); } }
        if oku { let n = if uri.len > 256 { 256 } else { uri.len }; if n > 0 { ev.uri.append(uri[0..n]); } }
        if okc { let n = if code.len > 2048 { 2048 } else { code.len }; if n > 0 { ev.code.append(code[0..n]); } }
        if okr { let n = if result.len > 2048 { 2048 } else { result.len }; if n > 0 { ev.result.append(result[0..n]); } }
        s.pending_interactive.push(ev);
    } else if meth == "comments/open" || meth == "comments/update" || meth == "comments/dispose" {
        var ev = ExtHostCommentEv { .. };
        if meth == "comments/open" { ev.kind = COMMENT_EV_OPEN; }
        else if meth == "comments/update" { ev.kind = COMMENT_EV_UPDATE; }
        else { ev.kind = COMMENT_EV_DISPOSE; }
        let tid, okt = json::as_string(json::member(params, "threadId"));
        let uri, oku = json::as_string(json::member(params, "uri"));
        let body, okb = json::as_string(json::member(params, "body"));
        let line, _ = json::as_i64(json::member(params, "line"));
        let resolved, okr = json::as_bool(json::member(params, "resolved"));
        if okt { let n = if tid.len > 96 { 96 } else { tid.len }; if n > 0 { ev.thread_id.append(tid[0..n]); } }
        if oku { let n = if uri.len > 256 { 256 } else { uri.len }; if n > 0 { ev.uri.append(uri[0..n]); } }
        if okb { let n = if body.len > 512 { 512 } else { body.len }; if n > 0 { ev.body.append(body[0..n]); } }
        ev.line = line; if okr { ev.resolved = resolved; }
        s.pending_comments.push(ev);
    } else if meth == "download/start" || meth == "download/progress" || meth == "download/done" {
        var ev = ExtHostDownloadEv { .. };
        if meth == "download/start" { ev.kind = DOWNLOAD_EV_START; }
        else if meth == "download/progress" { ev.kind = DOWNLOAD_EV_PROGRESS; }
        else { ev.kind = DOWNLOAD_EV_DONE; }
        let id, _ = json::as_i64(json::member(params, "id"));
        let uri, oku = json::as_string(json::member(params, "uri"));
        let bytes, _ = json::as_i64(json::member(params, "bytes"));
        let total, _ = json::as_i64(json::member(params, "total"));
        let ok, okb = json::as_bool(json::member(params, "ok"));
        let error, oke = json::as_string(json::member(params, "error"));
        ev.id = id; ev.bytes = bytes; ev.total = total;
        if oku { let n = if uri.len > 512 { 512 } else { uri.len }; if n > 0 { ev.uri.append(uri[0..n]); } }
        if okb { ev.ok = ok; }
        if oke { let n = if error.len > 256 { 256 } else { error.len }; if n > 0 { ev.error.append(error[0..n]); } }
        s.pending_downloads.push(ev);
    } else if meth == "webview/open" || meth == "webview/html" || meth == "webview/postMessage" ||
              meth == "webview/dispose" || meth == "webview/reveal" || meth == "webview/view/register" || meth == "webview/view/dispose" {
        var ev = ExtHostWebviewEv { .. };
        if meth == "webview/open" { ev.kind = WV_EV_OPEN; }
        else if meth == "webview/html" { ev.kind = WV_EV_HTML; }
        else if meth == "webview/postMessage" { ev.kind = WV_EV_MESSAGE; }
        else if meth == "webview/dispose" { ev.kind = WV_EV_DISPOSE; }
        else if meth == "webview/view/register" { ev.kind = WV_EV_OPEN; ev.is_view = true; }
        else if meth == "webview/view/dispose" { ev.kind = WV_EV_DISPOSE; ev.is_view = true; }
        else { ev.kind = WV_EV_REVEAL; }
        let wid, _ = json::as_string(json::member(params, "id"));
        let vt, _  = json::as_string(json::member(params, "viewType"));
        let tt, _  = json::as_string(json::member(params, "title"));
        let iv, _  = json::as_bool(json::member(params, "isView"));
        cpy32(ev.id, wid);
        cpy64(ev.view_type, vt);
        cpy96(ev.title, tt);
        ev.is_view = iv;
        if meth == "webview/view/register" || meth == "webview/view/dispose" {
            let vts, _ = json::as_string(json::member(params, "viewType"));
            ev.id.clear(); ev.id.append("view:"); ev.id.append(vts);
            ev.view_type.clear(); ev.view_type.append(vts);
            ev.is_view = true;
        }
        if ev.kind == WV_EV_HTML {
            let h, okh = json::as_string(json::member(params, "html"));
            if okh {
                let lim = if h.len > 65536 { 65536 } else { h.len };
                if lim > 0 {
                    ev.payload_off = s.wv_arena.len;
                    ev.payload_len = lim;
                    s.wv_arena.append(h[0..lim]);
                }
            }
            let rts = json::member(params, "localResourceRoots");
            if rts && rts.first {
                let r0, okr = json::as_string(rts.first);
                if okr { cpy256(ev.root_dir, r0); }
            }
        } else if ev.kind == WV_EV_MESSAGE {
            let mnode = json::member(params, "message");
            if mnode {
                let ms, okms = json::as_string(mnode);
                if okms && ms.len > 0 {
                    ev.payload_off = s.wv_arena.len;
                    ev.payload_len = ms.len;
                    s.wv_arena.append(ms);
                }
            }
        }
        s.pending_wvs.push(ev);
    } else if meth == "workspace/applyEdit" {
        let fp, okf = json::as_string(json::member(params, "fsPath"));
        let tx, okt = json::as_string(json::member(params, "text"));
        if okf && okt {
            var ev = ExtHostEditEv { .. };
            cpy256(ev.path, fp);
            let lim = if tx.len > 131072 { 131072 } else { tx.len };
            if lim > 0 {
                ev.text_off = s.edit_arena.len;
                ev.text_len = lim;
                s.edit_arena.append(tx[0..lim]);
            }
            s.pending_edits.push(ev);
        }
    }
}

fn emit_pending_interactions(s: ExtHostSession&) {
    if s.pending_interactions.len > 0 {
        for i in s.pending_interactions.len {
            let q = s.pending_interactions[i];
            var w = ExtHostInteractionWire { id: q.id, kind: q.kind, .. };
            cpy96(w.title, q.title[..]);
            cpy128(w.prompt, q.prompt[..]);
            cpy2048(w.items_json, q.items_json[..]);
            cpy1024(w.buttons_json, q.buttons_json[..]);
            cpy512(w.value, q.value[..]);
            if channel::try_send<ExtHostInteractionWire>(s.interaction_sink, w) <= 0 { break; }
        }
        s.pending_interactions.clear();
    }
    if s.interaction_cancelled_id > 0 {
        let w = ExtHostInteractionWire { id: s.interaction_cancelled_id, cancelled: true, .. };
        if channel::try_send<ExtHostInteractionWire>(s.interaction_sink, w) > 0 { s.interaction_cancelled_id = 0; }
    }
}

// Non-blocking drain of async push notifications (diagnostics, GitLens decorations, Webview events)
fn poll_notifications(s: ExtHostSession&) -> i32 {
    if !s.running || !s.proc.alive { return 0; }
    var count: i32 = 0;
    var loops: i32 = 0;
    while loops < 8 {
        let n = stdio_proc::read_stdout_nonblock(s.proc, s.rx_buf);
        if n <= 0 { break; }
        loops += 1;
    }
    var line: u8[>..] = [];
    while pop_buffered_line(s, line) {
        if line.len == 0 || line[0] != '{' { continue; }
        var doc: json::Node[>..] = [];
        var dec: u8[>..] = [];
        let root, perr = json::parse(line[..], doc, dec);
        if perr.len > 0 || !root { continue; }
        let meth, okm = json::as_string(json::member(root, "method"));
        if okm {
            // Own the method name before the handler mutates session queues.
            // Parsed strings can alias the receive arena and would otherwise
            // keep a borrow alive across a push into pending_outputs.
            var method: u8[..256] = "";
            cpy256(method, meth);
            process_notification(s, method[..], json::member(root, "params"));
            count += 1;
        }
    }
    if !stdio_proc::check_alive(s.proc) { s.running = false; close_progress(s); }
    return count;
}

fn write_interaction_response(s: ExtHostSession&, interaction_id: i64, accepted: bool,
                              index: i64, value: const u8[:], values_json: const u8[:] = "") -> bool {
    if !s.running || !s.proc.alive || interaction_id <= 0 || value.len > 4096 || values_json.len > 8192 { return false; }
    var req: u8[>..] = [];
    req.append("{\"jsonrpc\":\"2.0\",\"method\":\"interaction/respond\",\"params\":{\"id\":");
    format(req, interaction_id);
    req.append(",\"accepted\":"); json::format_bool(req, accepted);
    req.append(",\"cancelled\":"); json::format_bool(req, !accepted);
    req.append(",\"index\":"); format(req, index);
    req.append(",\"value\":"); json::format_string(req, value);
    if values_json.len > 0 { req.append(",\"values\":"); req.append(values_json); }
    req.append("}}\n");
    return stdio_proc::write_all(s.proc, req[..]);
}

fn send_and_wait(s: ExtHostSession&, req_id: i64, json_line: const u8[:], resp_out: u8[>..]&, timeout_ms: i32) -> bool {
    resp_out.clear();
    if !s.running || !s.proc.alive { return false; }
    if !stdio_proc::write_all(s.proc, json_line) {
        s.running = false;
        close_progress(s);
        return false;
    }
    let deadline = time::monotonic_ns() + (timeout_ms as i64) * 1000000;
    while time::monotonic_ns() < deadline {
        var line: u8[>..] = [];
        if worker_lifetime::cancelled() { return false; }
        pump_response(s);
        if !read_rpc_line(s, line, 25) {
            if !s.running { return false; }
            continue;
        }
        if line.len == 0 || line[0] != '{' { continue; }
        var doc: json::Node[>..] = [];
        var dec: u8[>..] = [];
        let root, perr = json::parse(line[..], doc, dec);
        if perr.len > 0 || !root { continue; }
        let meth, okm = json::as_string(json::member(root, "method"));
        if okm {
            var method: u8[..256] = "";
            cpy256(method, meth);
            process_notification(s, method[..], json::member(root, "params"));
            emit_pending_interactions(s);
            continue;
        }
        let rid, okid = json::as_i64(json::member(root, "id"));
        if okid && rid == req_id {
            resp_out.append(line[..]);
            return true;
        }
    }
    return false;
}

// Workers must re-check the persisted grant when dequeuing a request. An
// activation queued before revocation must not start a new child afterwards.
fn activate_workspace_extension(s: ExtHostSession&, workspace_root: const u8[:], ext_dir: const u8[:],
                                ext_id: const u8[:], out: ExtHostActivateResult&) -> bool {
    let trusted = kense_storage::is_workspace_trusted(workspace_root);
    if !workspace_policy::allow_extension_code(trusted, ext_dir.len > 0, ext_id.len > 0) {
        stop_host(s);
        out = ExtHostActivateResult { err: "Restricted workspace", .. };
        return false;
    }
    return activate_extension(s, workspace_root, ext_dir, ext_id, out);
}

// Low-level transport for an already authorized request or a direct bridge probe.
fn activate_extension(s: ExtHostSession&, workspace_root: const u8[:], ext_dir: const u8[:],
                      ext_id: const u8[:], out: ExtHostActivateResult&) -> bool {
    out = ExtHostActivateResult { .. };
    var absolute_ext: u8[>..] = [];
    if !realpath(ext_dir, absolute_ext) || absolute_ext.len == 0 || !os::is_dir(absolute_ext[..]) {
        cpy256(out.err, "extension directory unavailable");
        return false;
    }
    if !start_host(s, workspace_root) {
        cpy256(out.err, s.last_error[..]);
        return false;
    }
    let rid = s.next_id;
    s.next_id += 1;
    var req: u8[>..] = [];
    req.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(req, rid);
    req.append(",\"method\":\"activateExtension\",\"params\":{\"extDir\":");
    json::format_string(req, absolute_ext[..]);
    req.append(",\"extId\":"); json::format_string(req, ext_id);
    req.append(",\"workspaceRoot\":"); json::format_string(req, workspace_root);
    req.append("}}\n");

    var resp: u8[>..] = [];
    if !send_and_wait(s, rid, req[..], resp, 15000) {
        cpy256(out.err, "extension activation timed out");
        return false;
    }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(resp[..], doc, dec);
    if perr.len > 0 || !root { cpy256(out.err, "invalid host response"); return false; }
    let res = json::member(root, "result");
    if res {
        let okb, has_ok = json::as_bool(json::member(res, "ok"));
        let ams, _ = json::as_i64(json::member(res, "activationMs"));
        let creg, _ = json::as_i64(json::member(res, "commandsCount"));
        let freg, _ = json::as_i64(json::member(res, "formattersCount"));
        let errmsg, oker = json::as_string(json::member(res, "error"));
        out.ok = has_ok && okb;
        out.activation_ms = ams;
        out.commands_reg = creg as! i32;
        out.formatters_reg = freg as! i32;
        if oker { cpy256(out.err, errmsg); }
        if out.ok { s.active_count += 1; }
        return out.ok;
    }
    cpy256(out.err, "extension host returned error");
    return false;
}

fn sync_document(s: ExtHostSession&, event_name: const u8[:], file_path: const u8[:],
                 lang_name: const u8[:], text: const u8[:], cursor_line: i64, cursor_col: i64) -> bool {
    if !s.running || !s.proc.alive { return false; }
    let rid = s.next_id;
    s.next_id += 1;
    var req: u8[>..] = [];
    req.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(req, rid);
    req.append(",\"method\":\"syncDocument\",\"params\":{\"event\":");
    json::format_string(req, event_name);
    req.append(",\"filePath\":"); json::format_string(req, file_path);
    req.append(",\"languageId\":"); json::format_string(req, lang_name);
    req.append(",\"cursorLine\":"); format(req, cursor_line);
    req.append(",\"cursorCol\":"); format(req, cursor_col);
    req.append(",\"text\":"); json::format_string(req, text);
    req.append("}}\n");
    var resp: u8[>..] = [];
    return send_and_wait(s, rid, req[..], resp, 4000);
}

fn hover_document(s: ExtHostSession&, file_path: const u8[:], lang_name: const u8[:],
                  line: i64, col: i64, out_text: u8[>..]&) -> bool {
    out_text.clear();
    if !s.running || !s.proc.alive { return false; }
    let rid = s.next_id;
    s.next_id += 1;
    var req: u8[>..] = [];
    req.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(req, rid);
    req.append(",\"method\":\"hoverDocument\",\"params\":{\"filePath\":");
    json::format_string(req, file_path);
    req.append(",\"languageId\":"); json::format_string(req, lang_name);
    req.append(",\"line\":"); format(req, line);
    req.append(",\"col\":"); format(req, col);
    req.append("}}\n");
    var resp: u8[>..] = [];
    if !send_and_wait(s, rid, req[..], resp, 4000) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(resp[..], doc, dec);
    if perr.len > 0 || !root { return false; }
    let res = json::member(root, "result");
    if !res { return false; }
    let okb, has_ok = json::as_bool(json::member(res, "ok"));
    let txt, okt = json::as_string(json::member(res, "text"));
    if okt { out_text.append(txt); }
    return has_ok && okb && out_text.len > 0;
}

fn send_webview_message(s: ExtHostSession&, wv_id: const u8[:], msg_json: const u8[:]) -> bool {
    if !s.running || !s.proc.alive { return false; }
    let rid = s.next_id;
    s.next_id += 1;
    var req: u8[>..] = [];
    req.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(req, rid);
    req.append(",\"method\":\"webviewMessage\",\"params\":{\"id\":");
    json::format_string(req, wv_id);
    req.append(",\"message\":");
    if msg_json.len > 0 && (msg_json[0] == '{' || msg_json[0] == '[') {
        req.append(msg_json);
    } else {
        json::format_string(req, msg_json);
    }
    req.append("}}\n");
    var resp: u8[>..] = [];
    return send_and_wait(s, rid, req[..], resp, 4000);
}

// Respond to a queued IDE interaction without blocking the extension command
// request. The host handles this notification out of band while its command
// promise is waiting for showQuickPick/showInputBox/dialog completion.
fn respond_interaction(s: ExtHostSession&, interaction_id: i64, accepted: bool,
                       index: i64, value: const u8[:], values_json: const u8[:] = "") -> bool {
    return write_interaction_response(s, interaction_id, accepted, index, value, values_json);
}

fn format_document(s: ExtHostSession&, file_path: const u8[:], lang_name: const u8[:],
                   text: const u8[:], tab_size: i32, out: ExtHostFormatResult&) -> bool {
    out = ExtHostFormatResult { .. };
    if !s.running || !s.proc.alive {
        cpy256(out.err, "extension host not active");
        return false;
    }
    let rid = s.next_id;
    s.next_id += 1;
    var req: u8[>..] = [];
    req.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(req, rid);
    req.append(",\"method\":\"formatDocument\",\"params\":{\"filePath\":");
    json::format_string(req, file_path);
    req.append(",\"languageId\":"); json::format_string(req, lang_name);
    req.append(",\"tabSize\":"); format(req, tab_size);
    req.append(",\"text\":"); json::format_string(req, text);
    req.append("}}\n");

    var resp: u8[>..] = [];
    if !send_and_wait(s, rid, req[..], resp, 10000) {
        cpy256(out.err, "formatDocument timed out");
        return false;
    }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(resp[..], doc, dec);
    if perr.len > 0 || !root { cpy256(out.err, "invalid format response"); return false; }
    let res = json::member(root, "result");
    if res {
        let okb, has_ok = json::as_bool(json::member(res, "ok"));
        let chg, has_c  = json::as_bool(json::member(res, "changed"));
        let ntxt, okn   = json::as_string(json::member(res, "text"));
        let ems, _      = json::as_i64(json::member(res, "elapsedMs"));
        let errmsg, oke = json::as_string(json::member(res, "error"));
        out.ok = has_ok && okb;
        out.changed = has_c && chg;
        out.elapsed_ms = ems;
        if okn { out.new_text.append(ntxt); }
        if oke { cpy256(out.err, errmsg); }
        return out.ok;
    }
    return false;
}

fn execute_command(s: ExtHostSession&, command_id: const u8[:], args_json: const u8[:], msg_out: u8[>..]&) -> bool
    requires args_bounded: args_json.len <= 4096
{
    msg_out.clear();
    if !s.running || !s.proc.alive { return false; }
    let rid = s.next_id;
    s.next_id += 1;
    var req: u8[>..] = [];
    req.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(req, rid);
    req.append(",\"method\":\"executeCommand\",\"params\":{\"command\":");
    json::format_string(req, command_id);
    req.append(",\"args\":");
    if args_json.len == 0 { req.append("[]"); } else { req.append(args_json); }
    req.append("}}\n");
    var resp: u8[>..] = [];
    if !send_and_wait(s, rid, req[..], resp, 8000) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(resp[..], doc, dec);
    if perr.len > 0 || !root { return false; }
    let res = json::member(root, "result");
    if !res { return false; }
    let okb, has_ok = json::as_bool(json::member(res, "ok"));
    let ms, okm = json::as_string(json::member(res, "message"));
    let em, oke = json::as_string(json::member(res, "error"));
    if okm { msg_out.append(ms); }
    else if oke { msg_out.append(em); }
    return has_ok && okb;
}

// Compatibility entry point for callers that execute a command without arguments.
fn execute_command(s: ExtHostSession&, command_id: const u8[:], msg_out: u8[>..]&) -> bool
{
    return execute_command(s, command_id, "[]", msg_out);
}

fn fetch_extension_tasks(s: ExtHostSession&, out: ExtHostTask[>..]&) -> bool {
    out.clear();
    if !s.running || !s.proc.alive { return false; }
    let rid = s.next_id;
    s.next_id += 1;
    var req: u8[>..] = [];
    req.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(req, rid);
    req.append(",\"method\":\"fetchExtensionTasks\",\"params\":{}}\n");
    var resp: u8[>..] = [];
    if !send_and_wait(s, rid, req[..], resp, 8000) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(resp[..], doc, dec);
    if perr.len > 0 || !root { return false; }
    let result = json::member(root, "result");
    if !result { return false; }
    let ok, has_ok = json::as_bool(json::member(result, "ok"));
    if !has_ok || !ok {
        let err, _ = json::as_string(json::member(result, "error"));
        cpy256(s.last_error, err);
        return false;
    }
    let arr = json::member(result, "tasks");
    if !arr { return true; }
    var item = arr.first;
    while item && out.len < 128 {
        var task = ExtHostTask { .. };
        let id, _ = json::as_string(json::member(item, "id"));
        let label, _ = json::as_string(json::member(item, "label"));
        let name, _ = json::as_string(json::member(item, "name"));
        let source, _ = json::as_string(json::member(item, "source"));
        let typ, _ = json::as_string(json::member(item, "type"));
        cpy192(task.id, id);
        cpy128(task.label, label);
        cpy128(task.name, name);
        cpy128(task.source, source);
        cpy64(task.task_type, typ);
        let execution = json::member(item, "execution");
        if execution {
            let kind, _ = json::as_string(json::member(execution, "kind"));
            let cwd, _ = json::as_string(json::member(execution, "cwd"));
            cpy512(task.cwd, cwd);
            if kind == "shell" {
                let line, _ = json::as_string(json::member(execution, "commandLine"));
                cpy8192(task.command_line, line);
            } else {
                let command, _ = json::as_string(json::member(execution, "command"));
                cpy1024(task.command, command);
                // The K side executes the registered task by opaque task ID.
                // Keep args_json empty here because the host owns argument
                // quoting and the returned descriptor is informational.
            }
        }
        if task.id.len > 0 && task.label.len > 0 { out.push(task); }
        item .= item.next;
    }
    return true;
}

fn execute_extension_task(s: ExtHostSession&, task_id: const u8[:], run_id_out: i64&, pid_out: i64&) -> bool {
    run_id_out = -1;
    pid_out = -1;
    if !s.running || !s.proc.alive || task_id.len == 0 || task_id.len > 192 { return false; }
    let rid = s.next_id;
    s.next_id += 1;
    var req: u8[>..] = [];
    req.append("{\"jsonrpc\":\"2.0\",\"id\":"); format(req, rid);
    req.append(",\"method\":\"executeExtensionTask\",\"params\":{\"taskId\":");
    json::format_string(req, task_id);
    req.append("}}\n");
    var resp: u8[>..] = [];
    if !send_and_wait(s, rid, req[..], resp, 8000) { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(resp[..], doc, dec);
    if perr.len > 0 || !root { return false; }
    let result = json::member(root, "result");
    if !result { return false; }
    let ok, has_ok = json::as_bool(json::member(result, "ok"));
    if !has_ok || !ok {
        let err, _ = json::as_string(json::member(result, "error"));
        cpy256(s.last_error, err);
        return false;
    }
    let run, _ = json::as_i64(json::member(result, "runId"));
    let pid, _ = json::as_i64(json::member(result, "processId"));
    run_id_out = run;
    pid_out = pid;
    return true;
}
