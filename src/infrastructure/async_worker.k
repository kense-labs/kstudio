// Kense Infrastructure Layer: Dedicated Background Worker Threads (Updater + Tools/Agent).
// Typed channels pair immutable snapshots with monotonic `seq` counters
// so network downloads, `k check`/`k verify`, search, and agent CLIs never stall the UI thread.

namespace async_worker;

import std;
import os;
import time;
import channel;
import sync;
import src.infrastructure.worker_lifetime;
import src.domain.workspace_policy;
import src.domain.workspace;
import src.infrastructure.local_fs;
import src.infrastructure.storage;
import src.domain.release_info;
import src.domain.ide_state;
import src.domain.lsp_protocol;
import src.domain.debug_state;
import src.domain.agent_state;
import src.domain.ext_model;
import src.infrastructure.updater;
import src.infrastructure.k_tools;
import src.infrastructure.git_ops;
import src.infrastructure.stdio_proc;
import src.infrastructure.lsp_client;
import src.infrastructure.dap_client;
import src.infrastructure.agent_runner;
import src.infrastructure.llm_http;
import src.infrastructure.open_vsx;
import src.infrastructure.exthost_bridge;
import src.infrastructure.test_runner;

// Updater request/response kinds
const REQ_SHUTDOWN:     i32 = 0;
const REQ_UPDATE_CHECK: i32 = 1;
const REQ_UPDATE_APPLY: i32 = 2;

const RESP_UPDATE_CHECK:    i32 = 1;
const RESP_UPDATE_PROGRESS: i32 = 2;
const RESP_UPDATE_APPLY:    i32 = 3;

// Tool / Agent worker request/response kinds
const TREQ_SHUTDOWN:    i32 = 0;
const TREQ_K_TOOL:      i32 = 1;
const TREQ_AGENT_RUN:   i32 = 2;
const TREQ_RUN_TESTS:   i32 = 3;

const TRESP_K_TOOL:     i32 = 1;
const TRESP_AGENT_RUN:  i32 = 2;
const TRESP_RUN_TESTS:  i32 = 3;

// Workspace / Git / Search / Watcher background worker kinds (zero UI-thread blocking!)
const WREQ_SHUTDOWN:     i32 = 0;
const WREQ_GIT_REFRESH:  i32 = 1;
const WREQ_GIT_ACTION:   i32 = 2;
const WREQ_SEARCH:       i32 = 3;
const WREQ_HARNESS_SCAN: i32 = 4;
const WREQ_WATCH_TICK:   i32 = 5;
const WREQ_FILE_PICKER:  i32 = 6;

const WRESP_GIT_REFRESH:  i32 = 1;
const WRESP_GIT_ACTION:   i32 = 2;
const WRESP_SEARCH:       i32 = 3;
const WRESP_HARNESS_SCAN: i32 = 4;
const WRESP_WATCH_TICK:   i32 = 5;
const WRESP_FILE_PICKER:  i32 = 6;

// Git action sub-kinds for WREQ_GIT_ACTION
const GIT_ACT_PULL:    i32 = 1;
const GIT_ACT_PUSH:    i32 = 2;
const GIT_ACT_FETCH:   i32 = 3;
const GIT_PUSH_AFTER_COMMIT: i32 = 32;
const GIT_ACT_COMMIT:  i32 = 4;
const GIT_ACT_STAGE:   i32 = 5;
const GIT_ACT_UNSTAGE: i32 = 6;
const GIT_ACT_DISCARD: i32 = 7;
const GIT_ACT_STAGEALL: i32 = 8;
const GIT_ACT_CHECKOUT: i32 = 9;
const GIT_ACT_AMEND:   i32 = 10;
const GIT_ACT_STASH_PUSH: i32 = 11;
const GIT_ACT_STASH_POP:  i32 = 12;

// Persistent LSP worker request/response kinds
const LREQ_SHUTDOWN:     i32 = 0;
const LREQ_START:        i32 = 1;
const LREQ_DID_OPEN:     i32 = 2;
const LREQ_DID_CHANGE:   i32 = 3;
const LREQ_DID_SAVE:     i32 = 4;
const LREQ_DID_CLOSE:    i32 = 5;
const LREQ_HOVER:        i32 = 6;
const LREQ_DEFINITION:   i32 = 7;
const LREQ_REFERENCES:   i32 = 8;
const LREQ_COMPLETION:   i32 = 9;
const LREQ_SIGNATURE:    i32 = 10;
const LREQ_INLAY_HINTS:  i32 = 11;
const LREQ_CODE_ACTIONS: i32 = 12;
const LREQ_RENAME:       i32 = 13;
const LREQ_FORMAT:       i32 = 14;
const LREQ_DOC_SYMBOLS:  i32 = 15;
const LREQ_WS_SYMBOLS:   i32 = 16;
const LREQ_STOP:         i32 = 17;
const LREQ_DOCUMENT_LINK: i32 = 18;
const LREQ_SEMANTIC_TOKENS: i32 = 19;
const LREQ_CALL_HIERARCHY: i32 = 20;
const LREQ_TYPE_HIERARCHY: i32 = 21;

const LRESP_STATUS:       i32 = 1;
const LRESP_DIAGNOSTICS:  i32 = 2;
const LRESP_HOVER:        i32 = 3;
const LRESP_DEFINITION:   i32 = 4;
const LRESP_REFERENCES:   i32 = 5;
const LRESP_COMPLETION:   i32 = 6;
const LRESP_SIGNATURE:    i32 = 7;
const LRESP_INLAY_HINTS:  i32 = 8;
const LRESP_CODE_ACTIONS: i32 = 9;
const LRESP_RENAME:       i32 = 10;
const LRESP_FORMAT:       i32 = 11;
const LRESP_DOC_SYMBOLS:  i32 = 12;
const LRESP_WS_SYMBOLS:   i32 = 13;
const LRESP_DOCUMENT_LINK: i32 = 14;
const LRESP_SEMANTIC_TOKENS: i32 = 15;
const LRESP_CALL_HIERARCHY: i32 = 16;
const LRESP_TYPE_HIERARCHY: i32 = 17;

// Dedicated Streaming Agent worker request/response kinds (decoupled from tools_worker!)
const AREQ_SHUTDOWN:    i32 = 0;
const AREQ_RUN_STREAM:  i32 = 1;
const AREQ_RUN_AUTO:    i32 = 2;

const ARESP_DELTA:      i32 = 1;
const ARESP_TOOL:       i32 = 2;
const ARESP_SESSION_ID: i32 = 3;
const ARESP_DONE:       i32 = 4;
const ARESP_ERR:        i32 = 5;
const ARESP_AUTO_DONE:  i32 = 6;

// Live DAP debugger worker request/response kinds
const DREQ_SHUTDOWN:     i32 = 0;
const DREQ_START:        i32 = 1;
const DREQ_STOP:         i32 = 2;
const DREQ_CONTINUE:     i32 = 3;
const DREQ_PAUSE:        i32 = 4;
const DREQ_NEXT:         i32 = 5;
const DREQ_STEP_IN:      i32 = 6;
const DREQ_STEP_OUT:     i32 = 7;
const DREQ_SELECT_FRAME: i32 = 8;
const DREQ_EXPAND_VAR:   i32 = 9;
const DREQ_EVAL:         i32 = 10;
const DREQ_SYNC_BPS:     i32 = 11;

const DRESP_STATE: i32 = 1;
const DRESP_EVAL:  i32 = 2;
const DRESP_BPS:   i32 = 3;

struct UpdateReq {
    kind:           i32                        = REQ_SHUTDOWN,
    seq:            i64                        = 0,
    current_ver:    u8[..32]                   = "",
    api_url:        u8[..256]                  = "",
    install_target: u8[..512]                  = "",
    release:        release_info::ReleaseCheck = release_info::ReleaseCheck { .. },
}

struct UpdateResp {
    kind:             i32                        = 0,
    seq:              i64                        = 0,
    ok:               bool                       = false,
    progress_pct:     i32                        = 0,
    progress_stage:   i32                        = 0,
    downloaded_bytes: i64                        = 0,
    total_bytes:      i64                        = 0,
    speed_bps:        i64                        = 0,
    release:          release_info::ReleaseCheck = release_info::ReleaseCheck { .. },
    apply:            updater::UpdateApplyResult = updater::UpdateApplyResult { .. },
    err:              u8[..256]                  = "",
}

struct ToolReq {
    kind:        i32      = TREQ_SHUTDOWN,
    seq:         i64      = 0,
    tool_kind:   i32      = 0,
    harness_idx: i32      = 0,
    session_id:  i64      = 0,
    live_cli:    bool     = false,
    path:        u8[..256] = "",
    cwd:         u8[..256] = "",
    prompt:      u8[..512] = "",
}

struct ToolResp {
    kind:        i32       = 0,
    seq:         i64       = 0,
    root_id:     i64       = 0,
    root_epoch:  i64       = 0,
    ok:          bool      = false,
    exit_code:   i32       = 0,
    elapsed_ms:  i64       = 0,
    out_slot:    i32       = -1,
    session_id:  i64       = 0,
    harness_idx: i32       = 0,
    output:      u8[..2048] = "",
}

struct WsReq {
    open_docs: k_tools::OpenDocument[..] = [],
    open_bytes: u8[..] = [],
    watch_dirs: kense_workspace::DirectoryWatch[..] = [],
    watch_file: u8[..512] = "",
    kind:        i32       = WREQ_SHUTDOWN,
    seq:         i64       = 0,
    root_id:     i64       = 0,
    root_epoch:  i64       = 0,
    sub_kind:    i32       = 0,
    flags:       i32       = 0, // bit0=match_case, bit1=whole_word, bit2=regex, bit3=create_branch
    max_lines:   i64       = 0,
    root:        u8[..256] = "",
    rel_path:    u8[..256] = "",
    arg1:        u8[..2048] = "",
    arg2:        u8[..128] = "",
    arg3:        u8[..128] = "",
}

struct WsResp {
    kind:        i32       = 0,
    seq:         i64       = 0,
    root_id:     i64       = 0,
    root_epoch:  i64       = 0,
    sub_kind:    i32       = 0,
    ok:          bool      = false,
    is_repo:     bool      = false,
    ahead:       i64       = 0,
    behind:      i64       = 0,
    harnesses:   u32       = 0,
    search_status: i32 = k_tools::SEARCH_OK,
    tree_changed: bool = false,
    push_failed: bool = false,
    watch_sig:   i64       = 0,
    branch:      u8[..64]  = "",
    msg:         u8[..256] = "",
}

// Variable-size fields are carried together with the metadata in one channel message.
struct WsPacket {
    header: WsResp,
    changes: ide_state::GitFileChange[..],
    branches: u8[..64][..],
    commits: ide_state::GitCommitItem[..],
    timeline: ide_state::GitCommitItem[..],
    gutter: u8[..],
    hits: k_tools::SearchHit[..],
}

root struct WorkspaceData {
    // The worker has private globals. Send each complete result with its sequence.
    changes:     ide_state::GitFileChange[>..] = [],
    branches:    u8[..64][>..] = [],
    commits:     ide_state::GitCommitItem[>..] = [],
    timeline:    ide_state::GitCommitItem[>..] = [],
    gutter:      u8[>..] = [],
    hits:        k_tools::SearchHit[>..] = [],
}

struct LspReq {
    kind:        i32       = LREQ_SHUTDOWN,
    seq:         i64       = 0,
    lang_id:     i32       = 0,
    version:     i64       = 1,
    line:        i64       = 0,
    col_u16:     i64       = 0,
    end_line:    i64       = 0,
    tab_size:    i32       = 4,
    root:        u8[..256] = "",
    path:        u8[..256] = "",
    arg:         u8[..128] = "",
    hierarchy_incoming: bool = true,
    hierarchy_super: bool = true,
}

struct LspResp {
    document_links: bool = false,
    link_target: u8[..2048] = "",
    code_actions: bool = false,
    lang_id:     i32        = -1,
    kind:        i32        = 0,
    seq:         i64        = 0,
    slot:        i32        = 0,
    ok:          bool       = false,
    lsp_state:   i32        = 0,
    line:        i64        = 0,
    col_u16:     i64        = 0,
    active_param: i32       = 0,
    server_name: u8[..64]   = "",
    path:        u8[..256]  = "",
    text:        u8[..1024] = "",
    extra:       u8[..256]  = "",
}

struct DapReq {
    kind:          i32       = DREQ_SHUTDOWN,
    seq:           i64       = 0,
    frame_id:      i64       = 0,
    var_ref:       i64       = 0,
    depth:         i32       = 0,
    eval_tag:      i32       = 0, // 0=repl, 1=watch, 2=hover
    watch_idx:     i32       = -1,
    stop_on_entry: bool      = false,
    path:          u8[..256] = "",
    cwd:           u8[..256] = "",
    adapter_cmd:   u8[..128] = "",
    adapter_arg1:  u8[..64]  = "",
    adapter_type:  u8[..32]  = "",
    request:       u8[..16]  = "",
    args_json:     u8[..256] = "",
    expr:          u8[..256] = "",
}

struct DapResp {
    kind:           i32       = 0,
    seq:            i64       = 0,
    slot:           i32       = 0,
    ok:             bool      = false,
    dbg_state:      i32       = 0,
    active_frame:   i64       = 0,
    stopped_line:   i64       = 0,
    eval_tag:       i32       = 0,
    watch_idx:      i32       = -1,
    stopped_reason: u8[..48]  = "",
    stopped_path:   u8[..256] = "",
    expr:           u8[..128] = "",
    result:         u8[..256] = "",
    type_name:      u8[..64]  = "",
}

// K globals belong to one thread. Each variable-size channel message owns
// the complete snapshot for its header, including text referenced by edits.
// The UI exposes its last two received snapshots via the existing slot API.
struct ToolRespPacket { header: ToolResp, output: u8[..] = [] }
struct LspReqPacket { header: LspReq, text: u8[..] = [], servers: lsp_client::LspServerSpec[..] = [] }
struct LspRespPacket {
    header: LspResp,
    diags: lsp_client::LspDiagnostic[..] = [],
    locs: lsp_client::LspLocation[..] = [],
    comp: lsp_client::LspCompletionItem[..] = [],
    hints: lsp_client::LspInlayHint[..] = [],
    tokens: lsp_client::LspSemanticToken[..] = [],
    actions: lsp_client::LspCodeAction[..] = [],
    edits: lsp_client::LspTextEdit[..] = [],
    arena: u8[..] = [],
    syms: lsp_client::LspSymbolItem[..] = [],
}
struct DapReqPacket { header: DapReq, bps: dap_client::DapBreakpointReq[..] = [] }
struct DapRespPacket {
    header: DapResp,
    bps: dap_client::DapBreakpointReq[..] = [],
    frames: dap_client::DapStackFrame[..] = [],
    variables: dap_client::DapVariable[..] = [],
    outputs: dap_client::DapOutputLine[..] = [],
}

var g_tool_out_0: u8[>..] = [];
var g_tool_out_1: u8[>..] = [];

fn tool_out_slot_mut(slot: i32) -> u8[>..]& {
    if slot == 1 { return g_tool_out_1; }
    return g_tool_out_0;
}

fn read_tool_full_output(resp: const ToolResp&, out: u8[>..]&) {
    out.clear();
    if resp.out_slot >= 0 {
        let src .= tool_out_slot_mut(resp.out_slot);
        if src.len > 0 { out.append(src[..]); return; }
    }
    if resp.output.len > 0 { out.append(resp.output[..]); }
}

var g_lsp_diags_0:   lsp_client::LspDiagnostic[>..] = [];
var g_lsp_diags_1:   lsp_client::LspDiagnostic[>..] = [];
var g_lsp_locs_0:    lsp_client::LspLocation[>..]   = [];
var g_lsp_locs_1:    lsp_client::LspLocation[>..]   = [];
var g_lsp_comp_0:    lsp_client::LspCompletionItem[>..] = [];
var g_lsp_comp_1:    lsp_client::LspCompletionItem[>..] = [];
var g_lsp_hints_0:   lsp_client::LspInlayHint[>..]  = [];
var g_lsp_hints_1:   lsp_client::LspInlayHint[>..]  = [];
var g_lsp_tokens_0:  lsp_client::LspSemanticToken[>..] = [];
var g_lsp_tokens_1:  lsp_client::LspSemanticToken[>..] = [];
var g_lsp_acts_0:    lsp_client::LspCodeAction[>..] = [];
var g_lsp_acts_1:    lsp_client::LspCodeAction[>..] = [];
var g_lsp_edits_0:   lsp_client::LspTextEdit[>..]   = [];
var g_lsp_edits_1:   lsp_client::LspTextEdit[>..]   = [];
var g_lsp_syms_0:    lsp_client::LspSymbolItem[>..] = [];
var g_lsp_syms_1:    lsp_client::LspSymbolItem[>..] = [];

var g_dap_bps_tx:    dap_client::DapBreakpointReq[>..] = [];
var g_dap_bps_rx_0:  dap_client::DapBreakpointReq[>..] = [];
var g_dap_bps_rx_1:  dap_client::DapBreakpointReq[>..] = [];
var g_dap_frames_0:  dap_client::DapStackFrame[>..]    = [];
var g_dap_frames_1:  dap_client::DapStackFrame[>..]    = [];
var g_dap_vars_0:    dap_client::DapVariable[>..]      = [];
var g_dap_vars_1:    dap_client::DapVariable[>..]      = [];
var g_dap_outs_0:    dap_client::DapOutputLine[>..]    = [];
var g_dap_outs_1:    dap_client::DapOutputLine[>..]    = [];

fn lsp_diags_mut(s: i32) -> lsp_client::LspDiagnostic[>..]& { if s == 1 { return g_lsp_diags_1; } return g_lsp_diags_0; }
fn lsp_locs_mut(s: i32) -> lsp_client::LspLocation[>..]& { if s == 1 { return g_lsp_locs_1; } return g_lsp_locs_0; }
fn lsp_comp_mut(s: i32) -> lsp_client::LspCompletionItem[>..]& { if s == 1 { return g_lsp_comp_1; } return g_lsp_comp_0; }
fn lsp_tokens_mut(s: i32) -> lsp_client::LspSemanticToken[>..]& { if s == 1 { return g_lsp_tokens_1; } return g_lsp_tokens_0; }
fn lsp_hints_mut(s: i32) -> lsp_client::LspInlayHint[>..]& { if s == 1 { return g_lsp_hints_1; } return g_lsp_hints_0; }
fn lsp_acts_mut(s: i32) -> lsp_client::LspCodeAction[>..]& { if s == 1 { return g_lsp_acts_1; } return g_lsp_acts_0; }
fn lsp_edits_mut(s: i32) -> lsp_client::LspTextEdit[>..]& { if s == 1 { return g_lsp_edits_1; } return g_lsp_edits_0; }
fn lsp_syms_mut(s: i32) -> lsp_client::LspSymbolItem[>..]& { if s == 1 { return g_lsp_syms_1; } return g_lsp_syms_0; }
fn dap_bps_rx_mut(s: i32) -> dap_client::DapBreakpointReq[>..]& { if s == 1 { return g_dap_bps_rx_1; } return g_dap_bps_rx_0; }
fn dap_frames_mut(s: i32) -> dap_client::DapStackFrame[>..]& { if s == 1 { return g_dap_frames_1; } return g_dap_frames_0; }
fn dap_vars_mut(s: i32) -> dap_client::DapVariable[>..]& { if s == 1 { return g_dap_vars_1; } return g_dap_vars_0; }
fn dap_outs_mut(s: i32) -> dap_client::DapOutputLine[>..]& { if s == 1 { return g_dap_outs_1; } return g_dap_outs_0; }

struct AgentReq {
    kind:           i32       = AREQ_SHUTDOWN,
    seq:            i64       = 0,
    session_id:     i64       = 0,
    run_target:     i32       = 1, // 0=Cloud, 1=Local
    harness_idx:    i32       = 0,
    model_idx:      i32       = 0,
    access_mode:    i32       = 1,
    sandbox_level:  i32       = 1,
    auto_idx:       i32       = -1,
    cli_session_id: u8[..128] = "",
    cwd:            u8[..256] = "",
}

struct AgentReqPacket {
    header: AgentReq,
    prompt: u8[..] = [],
}

struct AgentResp {
    kind:        i32        = 0,
    seq:         i64        = 0,
    session_id:  i64        = 0,
    auto_idx:    i32        = -1,
    ok:          bool       = false,
    tool_status: i32        = 0,
    tool_name:   u8[..48]   = "",
    tool_target: u8[..160]  = "",
    chunk:       u8[..1024] = "",
}


// --- Open VSX Marketplace & JS Extension Host Background Worker (100% Channel-Passed, Zero Shared Globals!) ---
const EREQ_SHUTDOWN:   i32 = 0;
const EREQ_QUERY:      i32 = 1;
const EREQ_INSTALL:    i32 = 2;
const EREQ_README:     i32 = 3;
const EREQ_ACTIVATE:   i32 = 4;
const EREQ_FORMAT:     i32 = 5;
const EREQ_EXEC_CMD:   i32 = 6;
const EREQ_SYNC_DOC:   i32 = 9;
const EREQ_HOVER:      i32 = 10;
const EREQ_WV_MSG:     i32 = 11;

const ERESP_QUERY:         i32 = 1;
const ERESP_INSTALL:       i32 = 2;
const ERESP_README:        i32 = 3;
const ERESP_ACTIVATE:      i32 = 4;
const ERESP_FORMAT:        i32 = 5;
const ERESP_EXEC_CMD:      i32 = 6;
const ERESP_GALLERY_ITEM:  i32 = 7;
const ERESP_README_CHUNK:  i32 = 8;
const ERESP_CL_CHUNK:      i32 = 9;
const ERESP_FMT_CHUNK:     i32 = 10;
const ERESP_DIAG_CLEAR:    i32 = 11;
const ERESP_DIAG_ITEM:     i32 = 12;
const ERESP_DECO_CLEAR:    i32 = 13;
const ERESP_DECO_ITEM:     i32 = 14;
const ERESP_TREE_ITEM:     i32 = 15;
const ERESP_TEST_ITEM:     i32 = 16;
const ERESP_WV_OPEN:       i32 = 17;
const ERESP_WV_HTML_CHUNK: i32 = 18;
const ERESP_WV_HTML_DONE:  i32 = 19;
const ERESP_WV_MSG:        i32 = 20;
const ERESP_WV_CLOSE:      i32 = 21;
const ERESP_HOVER:         i32 = 22;
const ERESP_EDIT_CHUNK:    i32 = 23;
const ERESP_EDIT_DONE:     i32 = 24;
const ERESP_SHOW_MESSAGE:  i32 = 25;
const ERESP_PROGRESS:      i32 = 26;
const ERESP_OUTPUT:        i32 = 27;
const ERESP_TERMINAL:      i32 = 28;
const ERESP_CONFIGURATION: i32 = 29;
const ERESP_INTERACTION:   i32 = 30;
const ERESP_SCM:           i32 = 33;
const ERESP_DEBUG:         i32 = 34;
const ERESP_STATUS_BAR:    i32 = 35;

const EREQ_INTERACTION_RESPONSE: i32 = 12;
const EREQ_FETCH_EXTENSION_TASKS: i32 = 13;
const EREQ_EXECUTE_EXTENSION_TASK: i32 = 14;
const ERESP_TASK_ITEM: i32 = 31;
const ERESP_TASK_LIST: i32 = 32;

struct ExtReq {
    kind:         i32      = 0,
    seq:          i64      = 0,
    page:         i64      = 1,
    page_size:    i64      = 24,
    filter_mode:  i32      = 0,
    tab_size:     i32      = 4,
    query:        u8[..128] = "",
    ext_id:       u8[..96]  = "",
    version:      u8[..24]  = "",
    pub_display:  u8[..64]  = "",
    url1:         u8[..512] = "", // vsix_url or readme_url or ext_dir/workspace
    url2:         u8[..512] = "", // changelog_url or file_path
    lang_name:    u8[..256]  = "",
    interaction_id: i64      = 0,
    interaction_kind: i32    = 0,
    interaction_index: i64   = -1,
    interaction_accepted: bool = false,
    interaction_value: u8[..512] = "",
    task_id: u8[..192] = "",
}

struct ExtReqPacket { header: ExtReq, data: u8[..] = [] }

struct ExtResp {
    progress: exthost_bridge::ExtHostProgressEv = exthost_bridge::ExtHostProgressEv { .. },
    kind:           i32       = 0,
    seq:            i64       = 0,
    ok:             bool      = false,
    changed:        bool      = false,
    page:           i64       = 1,
    total_count:    i64       = 0,
    activation_ms:  i64       = 0,
    commands_reg:   i32       = 0,
    formatters_reg: i32       = 0,
    ext_id:         u8[..96]  = "",
    display_name:   u8[..96]  = "",
    publisher:      u8[..48]  = "",
    pub_display:    u8[..64]  = "",
    version:        u8[..24]  = "",
    category:       u8[..48]  = "",
    install_str:    u8[..16]  = "",
    rating_str:     u8[..8]   = "",
    url1:           u8[..512] = "", // vsix_url or installed_dir
    url2:           u8[..512] = "", // readme_url
    url3:           u8[..512] = "", // changelog_url
    status_text:    u8[..128] = "",
    chunk:          u8[..512] = "", // description (for GALLERY_ITEM) or README/CL/FMT text chunk or err
    interaction_id: i64       = 0,
    interaction_kind: i32     = 0,
    interaction_items: u8[..2048] = "",
    interaction_buttons: u8[..1024] = "",
    interaction_value: u8[..512] = "",
}

fn cpy512(dst: u8[..512]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 512 { 512 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

struct WorkerHub {
    // Externally supplied channels already have a consumer. Only start() owns threads.
    owns_threads: bool = false,
    agent_cancel_seq: sync::AtomicI64 = sync::AtomicI64 { .. },
    workspace_cancel: sync::CancelToken = sync::CancelToken { .. },
    started:      bool                         = false,
    upd_req_ch:   channel::Channel<UpdateReq>  = channel::Channel<UpdateReq> { .. },
    upd_resp_ch:  channel::Channel<UpdateResp> = channel::Channel<UpdateResp> { .. },
    tool_req_ch:  channel::Channel<ToolReq>    = channel::Channel<ToolReq> { .. },
    tool_resp_ch: channel::Channel<ToolRespPacket>   = channel::Channel<ToolRespPacket> { .. },
    ws_req_ch:    channel::Channel<WsReq>      = channel::Channel<WsReq> { .. },
    ws_resp_ch:   channel::Channel<WsPacket>     = channel::Channel<WsPacket> { .. },
    lsp_req_ch:   channel::Channel<LspReqPacket>     = channel::Channel<LspReqPacket> { .. },
    lsp_resp_ch:  channel::Channel<LspRespPacket>    = channel::Channel<LspRespPacket> { .. },
    dap_req_ch:   channel::Channel<DapReqPacket>     = channel::Channel<DapReqPacket> { .. },
    dap_resp_ch:  channel::Channel<DapRespPacket>    = channel::Channel<DapRespPacket> { .. },
    ag_req_ch:    channel::Channel<AgentReqPacket>   = channel::Channel<AgentReqPacket> { .. },
    ag_resp_ch:   channel::Channel<AgentResp>  = channel::Channel<AgentResp> { .. },
    ext_req_ch:   channel::Channel<ExtReqPacket>     = channel::Channel<ExtReqPacket> { .. },
    ext_resp_ch:  channel::Channel<ExtResp>    = channel::Channel<ExtResp> { .. },
    ext_interaction_ch: channel::Channel<exthost_bridge::ExtHostInteractionWire> = channel::Channel<exthost_bridge::ExtHostInteractionWire> { .. },
    ext_interaction_response_ch: channel::Channel<exthost_bridge::ExtHostInteractionResponseWire> = channel::Channel<exthost_bridge::ExtHostInteractionResponseWire> { .. },
    tid_upd:      i64                          = -1,
    tid_tool:     i64                          = -1,
    tid_ws:       i64                          = -1,
    tid_lsp:      i64                          = -1,
    tid_dap:      i64                          = -1,
    tid_ag:       i64                          = -1,
    tid_ext:      i64                          = -1,
}

fn cpy128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 128 { 128 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy96(dst: u8[..96]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 96 { 96 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}
fn cpy48(dst: u8[..48]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 48 { 48 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy256(dst: u8[..256]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 256 { 256 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy2048(dst: u8[..2048]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 2048 { 2048 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy1024(dst: u8[..1024]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 1024 { 1024 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

thread_fn update_worker(req_ch: channel::Channel<UpdateReq>, resp_ch: channel::Channel<UpdateResp>) {
    loop {
        let req, ok = channel::recv_blocking<UpdateReq>(req_ch);
        if !ok || channel::is_closed<UpdateReq>(req_ch) || req.kind == REQ_SHUTDOWN { break; }
        var err: u8[>..] = [];
        if req.kind == REQ_UPDATE_CHECK {
            var resp = UpdateResp { kind: RESP_UPDATE_CHECK, seq: req.seq, .. };
            resp.ok = updater::check_latest(resp.release, err, req.current_ver[..], req.api_url[..]);
            if resp.ok && req.api_url.len == 0 && !release_info::compatible_archive(resp.release.asset_name[..]) {
                resp.release.has_update = false;
            }
            cpy256(resp.err, err[..]);
            let _ = channel::try_send<UpdateResp>(resp_ch, resp);
        } else if req.kind == REQ_UPDATE_APPLY {
            var resp = UpdateResp { kind: RESP_UPDATE_APPLY, seq: req.seq, .. };
            release_info::cpy32(resp.apply.new_version, req.release.latest_version[..]);
            let _ = channel::try_send<UpdateResp>(resp_ch, UpdateResp {
                kind: RESP_UPDATE_PROGRESS, seq: req.seq, ok: true,
                progress_pct: 5, progress_stage: release_info::UPD_STAGE_PREPARE,
                total_bytes: req.release.asset_size, ..
            });

            var target_path: u8[>..] = [];
            var is_app = false;
            var have_target = false;
            if req.install_target.len > 0 {
                target_path.append(req.install_target[..]);
                is_app = ends_with(req.install_target[..], ".app");
                have_target = true;
            } else {
                have_target = updater::detect_self_install_target(target_path, is_app);
            }
            if !have_target {
                cpy256(resp.apply.err, "could not resolve current KStudio install path");
                cpy256(resp.err, resp.apply.err[..]);
                let _ = channel::try_send<UpdateResp>(resp_ch, resp);
                continue;
            }
            updater::cpy512(resp.apply.installed_path, target_path[..]);
            resp.apply.is_app_bundle = is_app;

            var stage_dir: u8[>..] = [];
            if !os::create_temp_dir("kstudio-upd-", stage_dir) {
                cpy256(resp.apply.err, "failed to create temp update directory");
                cpy256(resp.err, resp.apply.err[..]);
                let _ = channel::try_send<UpdateResp>(resp_ch, resp);
                continue;
            }
            defer { let _ = os::remove_dir_all(stage_dir[..]); };

            var archive_path: u8[>..] = [];
            var sha_hex: u8[>..] = [];
            var last_dl: i64 = 0;
            var last_tot: i64 = req.release.asset_size;
            var last_bps: i64 = 0;
            let ok_dl = updater::download_and_verify_progress(req.release, stage_dir[..], archive_path, sha_hex, err) { dl, tot, bps =>
                last_dl = dl;
                if tot > 0 { last_tot = tot; }
                last_bps = bps;
                let clamped_dl = if dl < 0 { 0 } else if dl > 1073741824 { 1073741824 } else { dl };
                let clamped_tot = if last_tot < 0 { 0 } else if last_tot > 1073741824 { 1073741824 } else { last_tot };
                let pct = release_info::download_progress_pct(clamped_dl, clamped_tot);
                let _ = channel::try_send<UpdateResp>(resp_ch, UpdateResp {
                    kind: RESP_UPDATE_PROGRESS, seq: req.seq, ok: true,
                    progress_pct: pct, progress_stage: release_info::UPD_STAGE_DOWNLOAD,
                    downloaded_bytes: dl, total_bytes: last_tot, speed_bps: bps, ..
                });
            };
            if !ok_dl {
                cpy256(resp.apply.err, err[..]);
                cpy256(resp.err, err[..]);
                let _ = channel::try_send<UpdateResp>(resp_ch, resp);
                continue;
            }
            release_info::cpy64(resp.apply.sha256, sha_hex[..]);

            let _ = channel::try_send<UpdateResp>(resp_ch, UpdateResp {
                kind: RESP_UPDATE_PROGRESS, seq: req.seq, ok: true,
                progress_pct: 90, progress_stage: release_info::UPD_STAGE_VERIFY_INSTALL,
                downloaded_bytes: last_dl, total_bytes: last_tot, speed_bps: last_bps, ..
            });
            if !updater::install_archive_in_place(archive_path[..], stage_dir[..], target_path[..], is_app, err) {
                cpy256(resp.apply.err, err[..]);
                cpy256(resp.err, err[..]);
                let _ = channel::try_send<UpdateResp>(resp_ch, resp);
                continue;
            }
            resp.apply.ok = true;
            resp.ok = true;
            let _ = channel::try_send<UpdateResp>(resp_ch, UpdateResp {
                kind: RESP_UPDATE_PROGRESS, seq: req.seq, ok: true,
                progress_pct: 100, progress_stage: release_info::UPD_STAGE_DONE,
                downloaded_bytes: last_dl, total_bytes: last_tot, speed_bps: last_bps, ..
            });
            let _ = channel::try_send<UpdateResp>(resp_ch, resp);
        }
    }
}

thread_fn tools_worker(req_ch: channel::Channel<ToolReq>, resp_ch: channel::Channel<ToolRespPacket>, lifetime: sync::CancelToken) {
    worker_lifetime::bind(lifetime);
    loop {
        let req, ok = channel::recv_blocking<ToolReq>(req_ch);
        if !ok || !workspace_policy::can_dispatch_worker(worker_lifetime::cancelled(), channel::is_closed<ToolReq>(req_ch), req.kind == TREQ_SHUTDOWN) { break; }
        if req.kind == TREQ_K_TOOL {
            let t0 = time::monotonic_ns() / 1000000;
            var out: u8[>..] = [];
            var diags: k_tools::DiagnosticItem[>..] = [];
            var rc: i32 = -1;
            let ok_run = k_tools::run_k_tool(req.tool_kind, req.path[..], req.cwd[..], out, diags, rc);
            let elapsed = (time::monotonic_ns() / 1000000) - t0;
            let slot: i32 = (req.seq & 1) as! i32;
            var resp = ToolResp { kind: TRESP_K_TOOL, seq: req.seq, ok: ok_run, exit_code: rc, elapsed_ms: elapsed, out_slot: slot, .. };
            cpy2048(resp.output, out[..]);
            let _ = channel::send_blocking<ToolRespPacket>(resp_ch, ToolRespPacket { header: resp, output: out[..] });
        } else if req.kind == TREQ_AGENT_RUN {
            var reply: u8[>..] = [];
            let ok_cli = k_tools::run_agent_prompt(req.harness_idx, req.prompt[..], req.cwd[..], req.live_cli, reply);
            var resp = ToolResp {
                kind: TRESP_AGENT_RUN,
                seq: req.seq,
                ok: ok_cli,
                session_id: req.session_id,
                harness_idx: req.harness_idx,
                ..
            };
            cpy2048(resp.output, reply[..]);
            resp.out_slot = (req.seq & 1) as! i32;
            let _ = channel::send_blocking<ToolRespPacket>(resp_ch, ToolRespPacket { header: resp, output: reply[..] });
        } else if req.kind == TREQ_RUN_TESTS {
            var out: u8[>..] = [];
            var elapsed: i64 = 0;
            let ok_t = test_runner::run_test_target(req.cwd[..], req.tool_kind, req.path[..], out, elapsed);
            let slot: i32 = (req.seq & 1) as! i32;
            var resp = ToolResp {
                kind: TRESP_RUN_TESTS, seq: req.seq, ok: ok_t,
                exit_code: if ok_t { 0 } else { 1 }, elapsed_ms: elapsed,
                out_slot: slot, harness_idx: req.harness_idx, ..
            };
            cpy2048(resp.output, out[..]);
            let _ = channel::send_blocking<ToolRespPacket>(resp_ch, ToolRespPacket { header: resp, output: out[..] });
        }
    }
}

// Watch the rendered directory levels, including empty expanded directories.
// The snapshot travels with the request so no worker ever reads mutable UI state.
fn listing_changed(watched: const kense_workspace::DirectoryWatch[:]) -> bool {
    var items: os::DirEntry[>..] = [];
    for i in watched.len {
        if worker_lifetime::cancelled() { return false; }
        let path = watched[i].path[..];
        items.clear();
        if (i > 0 && stat_kind(path, false) != 2) || !os::read_dir(path, items) ||
           local_fs::listing_signature(items[..]) != watched[i].signature { return true; }
    }
    return false;
}

const PICKER_SUGGESTIONS: i64 = 24;
const PICKER_DIRECTORY_BUDGET: i64 = 32768;

fn picker_can_continue(results: i64, queued: i64, elapsed: i64) -> bool
    ensures bounded: !result || (results >= 0 && results < PICKER_SUGGESTIONS && queued >= 0 && queued <= PICKER_DIRECTORY_BUDGET)
    ensures timeout: elapsed < 2000 || !result
    ensures exact: result == (results >= 0 && results < PICKER_SUGGESTIONS && queued >= 0 && queued <= PICKER_DIRECTORY_BUDGET && elapsed >= 0 && elapsed < 2000)
{
    return results >= 0 && results < PICKER_SUGGESTIONS && queued >= 0 && queued <= PICKER_DIRECTORY_BUDGET && elapsed >= 0 && elapsed < 2000;
}

// Breadth-first lookup does not populate or expand the Explorer tree. Stop once
// the palette has enough matches. A time or path budget is reported explicitly.
fn find_picker_files(root: const u8[:], query: const u8[:], hits: k_tools::SearchHit[>..]&) -> i32 {
    hits.clear();
    if root.len == 0 || root.len > 256 || query.len == 0 { return k_tools::SEARCH_FAILED; }
    var q: u8[..512][>..] = [];
    var empty: u8[..512] = "";
    q.push(empty);
    var head: i64 = 0;
    var dir: u8[>..] = [];
    var rel: u8[>..] = [];
    var items: os::DirEntry[>..] = [];
    let started = time::monotonic_ns() / 1000000;
    local_fs::load_root_gitignore(root);
    var status = k_tools::SEARCH_OK;
    while head < q.len {
        if worker_lifetime::cancelled() { return k_tools::SEARCH_FAILED; }
        if !picker_can_continue(hits.len, q.len, time::monotonic_ns() / 1000000 - started) { return k_tools::SEARCH_LIMIT; }
        let parent = q[head];
        head += 1;
        dir.clear();
        dir.append(root);
        if dir[dir.len - 1] != '/' { dir.push('/'); }
        dir.append(parent[..]);
        items.clear();
        if (parent.len > 0 && stat_kind(dir[..], false) != 2) || !os::read_dir(dir[..], items) {
            status = k_tools::SEARCH_FAILED;
            continue;
        }
        sort(items[..]) { a,b => local_fs::entry_before(a,b) };
        for i in items.len {
            let e .= items[i];
            if (e.kind != 1 && e.kind != 2) || local_fs::is_ignored_name(e.name[..]) { continue; }
            rel.clear();
            if parent.len > 0 { rel.append(parent[..]); rel.push('/'); }
            rel.append(e.name[..]);
            if root.len + rel.len + 1 > 512 { status = k_tools::SEARCH_LIMIT; continue; }
            if e.kind == 2 {
                if q.len >= PICKER_DIRECTORY_BUDGET { status = k_tools::SEARCH_LIMIT; continue; }
                var sub: u8[..512] = "";
                sub.append(rel[..]);
                q.push(sub);
            } else if ide_state::path_matches_query(rel[..], query) {
                var hit = k_tools::SearchHit { .. };
                hit.file.append(rel[..]);
                hits.push(hit);
                if hits.len == PICKER_SUGGESTIONS { return status; }
            }
        }
    }
    return status;
}

fn compute_watch_sig(root: const u8[:], active_path: const u8[:] = "") -> i64 {
    if root.len == 0 && active_path.len == 0 { return 0; }
    var sig: i64 = 1469598103;
    if root.len > 0 {
        let m0 = stat_mtime(root, false);
        sig = (sig ^ m0) * 1099511628211;
        let p_src = str(root, "/src");
        let m1 = stat_mtime(p_src, false);
        sig = (sig ^ m1) * 1099511628211;
        let p_gi = str(root, "/.git/index");
        let m2 = stat_mtime(p_gi, false);
        sig = (sig ^ m2) * 1099511628211;
        let p_gh = str(root, "/.git/HEAD");
        let m3 = stat_mtime(p_gh, false);
        sig = (sig ^ m3) * 1099511628211;
    }
    if active_path.len > 0 {
        let m4 = stat_mtime(active_path, false);
        let s4 = stat_size(active_path, false);
        sig = (sig ^ m4) * 1099511628211;
        sig = (sig ^ s4) * 1099511628211;
    }
    return sig;
}

fn send_workspace_result(ch: channel::Channel<WsPacket>, resp: WsResp&, data: const WorkspaceData&) -> bool {
    return channel::send_blocking<WsPacket>(ch, WsPacket {
        header: resp, changes: copy(data.changes), branches: copy(data.branches),
        commits: copy(data.commits), timeline: copy(data.timeline), gutter: copy(data.gutter),
        hits: copy(data.hits),
    });
}

thread_fn ws_worker(req_ch: channel::Channel<WsReq>, resp_ch: channel::Channel<WsPacket>, lifetime: sync::CancelToken) {
    worker_lifetime::bind(lifetime);
    loop {
        let input = channel::recv_any_async<WsReq>(req_ch).join();
        match input {
            Value v => {
                if worker_lifetime::cancelled() || channel::is_closed<WsReq>(req_ch) ||
                   v.item.kind == WREQ_SHUTDOWN || !handle_workspace_request(v.item, resp_ch) { break; }
            },
            Empty => { continue; },
            Closed => { break; },
        }
    }
}

fn handle_workspace_request(req: const WsReq&, resp_ch: channel::Channel<WsPacket>) -> bool {
    var data = WorkspaceData { .. };
    if req.kind == WREQ_GIT_REFRESH {
        var resp = WsResp { kind: WRESP_GIT_REFRESH, seq: req.seq, root_id: req.root_id, root_epoch: req.root_epoch, .. };
        let ch .= data.changes;
        let br .= data.branches;
        let cm .= data.commits;
        let tl .= data.timeline;
        let gm .= data.gutter;
        ch.clear(); br.clear(); cm.clear(); tl.clear(); gm.clear();
        resp.ok = git_ops::git_status_ex(req.root[..], resp.is_repo, resp.branch, resp.ahead, resp.behind, ch);
        if resp.is_repo {
            let _ = git_ops::git_branches(req.root[..], br);
            let _ = git_ops::git_repo_log(req.root[..], cm);
            if req.rel_path.len > 0 {
                let _ = git_ops::git_file_timeline(req.root[..], req.rel_path[..], tl);
                if req.max_lines > 0 {
                    let _ = git_ops::git_gutter_marks(req.root[..], req.rel_path[..], req.max_lines, gm);
                }
            }
        }
        return send_workspace_result(resp_ch, resp, data);
    } else if req.kind == WREQ_GIT_ACTION {
        var resp = WsResp { kind: WRESP_GIT_ACTION, seq: req.seq, root_id: req.root_id, root_epoch: req.root_epoch, sub_kind: req.sub_kind, .. };
        var gl: u8[>..] = [];
        if req.sub_kind == GIT_ACT_PULL {
            resp.ok = git_ops::git_pull(req.root[..], gl);
        } else if req.sub_kind == GIT_ACT_PUSH {
            resp.ok = git_ops::git_push(req.root[..], gl);
        } else if req.sub_kind == GIT_ACT_COMMIT {
            resp.ok = git_ops::git_commit(req.root[..], req.arg1[..], gl);
            if resp.ok && (req.flags & GIT_PUSH_AFTER_COMMIT) != 0 {
                resp.push_failed = !git_ops::git_push(req.root[..], gl);
            }
        } else if req.sub_kind == GIT_ACT_STAGE {
            resp.ok = git_ops::git_stage(req.root[..], req.rel_path[..], gl);
        } else if req.sub_kind == GIT_ACT_UNSTAGE {
            resp.ok = git_ops::git_unstage(req.root[..], req.rel_path[..], gl);
        } else if req.sub_kind == GIT_ACT_DISCARD {
            if !discard_current(req.root[..], req.rel_path[..], req.arg1[..]) {
                gl.append("File changed. Discard cancelled.");
            } else if (req.flags & 1) != 0 {
                resp.ok = git_ops::git_discard_untracked(req.root[..], req.rel_path[..], gl);
            } else {
                resp.ok = git_ops::git_discard(req.root[..], req.rel_path[..], gl);
            }
        } else if req.sub_kind == GIT_ACT_STAGEALL {
            resp.ok = git_ops::git_stage_all(req.root[..], gl);
        } else if req.sub_kind == GIT_ACT_CHECKOUT {
            resp.ok = git_ops::git_checkout(req.root[..], req.arg1[..], (req.flags & 8) != 0, gl);
        } else if req.sub_kind == GIT_ACT_FETCH {
            var rc: i32 = -1;
            resp.ok = git_ops::run_git(req.root[..], "fetch", "--all", "--prune", "", "", gl, rc) && rc == 0;
        } else if req.sub_kind == GIT_ACT_AMEND {
            var rc: i32 = -1;
            if req.arg1.len > 0 {
                resp.ok = git_ops::run_git(req.root[..], "commit", "--amend", "-m", req.arg1[..], "", gl, rc) && rc == 0;
            } else {
                resp.ok = git_ops::run_git(req.root[..], "commit", "--amend", "--no-edit", "", "", gl, rc) && rc == 0;
            }
        } else if req.sub_kind == GIT_ACT_STASH_PUSH {
            var rc: i32 = -1;
            resp.ok = git_ops::run_git(req.root[..], "stash", "push", "-u", "", "", gl, rc) && rc == 0;
        } else if req.sub_kind == GIT_ACT_STASH_POP {
            var rc: i32 = -1;
            resp.ok = git_ops::run_git(req.root[..], "stash", "pop", "", "", "", gl, rc) && rc == 0;
        }
        cpy256(resp.msg, gl[..]);
        // Immediately refresh git status in the same worker turn
        let ch .= data.changes;
        let br .= data.branches;
        let cm .= data.commits;
        ch.clear(); br.clear(); cm.clear();
        let _ = git_ops::git_status_ex(req.root[..], resp.is_repo, resp.branch, resp.ahead, resp.behind, ch);
        if resp.is_repo {
            let _ = git_ops::git_branches(req.root[..], br);
            let _ = git_ops::git_repo_log(req.root[..], cm);
        }
        return send_workspace_result(resp_ch, resp, data);
    } else if req.kind == WREQ_FILE_PICKER {
        var resp = WsResp { kind: WRESP_FILE_PICKER, seq: req.seq, root_id: req.root_id, root_epoch: req.root_epoch, .. };
        resp.search_status = find_picker_files(req.root[..], req.arg1[..], data.hits);
        resp.ok = resp.search_status == k_tools::SEARCH_OK;
        return send_workspace_result(resp_ch, resp, data);
    } else if req.kind == WREQ_SEARCH {
        var resp = WsResp { kind: WRESP_SEARCH, seq: req.seq, root_id: req.root_id, root_epoch: req.root_epoch, .. };
        let hits .= data.hits;
        hits.clear();
        if (req.flags & 32) != 0 {
            resp.search_status = k_tools::search_open_documents(req.root[..], req.arg1[..],
                (req.flags & 1) != 0, (req.flags & 2) != 0, (req.flags & 4) != 0, req.open_docs[..], req.open_bytes[..], hits);
        } else {
            resp.search_status = k_tools::search_workspace_status(
            req.root[..], req.arg1[..],
            (req.flags & 1) != 0, (req.flags & 2) != 0, (req.flags & 4) != 0,
            req.arg2[..], req.arg3[..],
            hits, (req.flags & 16) != 0,
            );
        }
        resp.ok = resp.search_status == k_tools::SEARCH_OK;
        return send_workspace_result(resp_ch, resp, data);
    } else if req.kind == WREQ_HARNESS_SCAN {
        var resp = WsResp { kind: WRESP_HARNESS_SCAN, seq: req.seq, root_id: req.root_id, root_epoch: req.root_epoch, ok: true, .. };
        resp.harnesses = k_tools::detect_installed_harnesses();
        return send_workspace_result(resp_ch, resp, data);
    } else if req.kind == WREQ_WATCH_TICK {
        var resp = WsResp { kind: WRESP_WATCH_TICK, seq: req.seq, root_id: req.root_id, root_epoch: req.root_epoch, ok: true, .. };
        resp.watch_sig = compute_watch_sig(req.root[..], req.watch_file[..]);
        resp.tree_changed = listing_changed(req.watch_dirs[..]);
        return send_workspace_result(resp_ch, resp, data);
    }
    return true;
}

fn send_lsp_result(ch: channel::Channel<LspRespPacket>, resp: LspResp) -> bool {
    let s = resp.slot;
    if resp.kind == LRESP_DIAGNOSTICS {
        return channel::send_blocking<LspRespPacket>(ch, LspRespPacket { header: resp, diags: lsp_diags_mut(s)[..], .. });
    }
    if resp.kind == LRESP_DEFINITION || resp.kind == LRESP_REFERENCES || resp.kind == LRESP_CALL_HIERARCHY || resp.kind == LRESP_TYPE_HIERARCHY {
        return channel::send_blocking<LspRespPacket>(ch, LspRespPacket { header: resp, locs: lsp_locs_mut(s)[..], .. });
    }
    if resp.kind == LRESP_COMPLETION {
        return channel::send_blocking<LspRespPacket>(ch, LspRespPacket { header: resp, comp: lsp_comp_mut(s)[..], .. });
    }
    if resp.kind == LRESP_INLAY_HINTS {
        return channel::send_blocking<LspRespPacket>(ch, LspRespPacket { header: resp, hints: lsp_hints_mut(s)[..], .. });
    }
    if resp.kind == LRESP_SEMANTIC_TOKENS {
        return channel::send_blocking<LspRespPacket>(ch, LspRespPacket { header: resp, tokens: lsp_tokens_mut(s)[..], .. });
    }
    if resp.kind == LRESP_CODE_ACTIONS || resp.kind == LRESP_RENAME || resp.kind == LRESP_FORMAT {
        if resp.kind != LRESP_CODE_ACTIONS { lsp_acts_mut(s).clear(); }
        if s == 1 {
            return channel::send_blocking<LspRespPacket>(ch, LspRespPacket { header: resp, actions: lsp_acts_mut(s)[..], edits: lsp_edits_mut(s)[..], arena: lsp_client::g_lsp_edit_arena_1[..], .. });
        }
        return channel::send_blocking<LspRespPacket>(ch, LspRespPacket { header: resp, actions: lsp_acts_mut(s)[..], edits: lsp_edits_mut(s)[..], arena: lsp_client::g_lsp_edit_arena[..], .. });
    }
    if resp.kind == LRESP_DOC_SYMBOLS || resp.kind == LRESP_WS_SYMBOLS {
        return channel::send_blocking<LspRespPacket>(ch, LspRespPacket { header: resp, syms: lsp_syms_mut(s)[..], .. });
    }
    return channel::send_blocking<LspRespPacket>(ch, LspRespPacket { header: resp, .. });
}

fn push_lsp_pending_diags(sess: lsp_client::LspSession&, resp_ch: channel::Channel<LspRespPacket>, diag_slot: i32&) {
    if !sess.has_pending_diag { return; }
    sess.has_pending_diag = false;
    let slot = diag_slot & 1;
    diag_slot += 1;
    let dst .= lsp_diags_mut(slot);
    dst.clear();
    for i in sess.pending_diags.len { dst.push(sess.pending_diags[i]); }
    var resp = LspResp { kind: LRESP_DIAGNOSTICS, lang_id: sess.lang_id, slot: slot, ok: true, lsp_state: sess.state, .. };
    lsp_client::copy_fixed_64(resp.server_name, sess.server_name[..]);
    cpy256(resp.path, sess.pending_diag_uri[..]);
    let _ = send_lsp_result(resp_ch, resp);
}

fn lsp_pool_pick(
    s0: const lsp_client::LspSession&,
    s1: const lsp_client::LspSession&,
    s2: const lsp_client::LspSession&,
    s3: const lsp_client::LspSession&,
    active_idx: i32&,
    lang_id: i32,
    root: const u8[:],
) -> i32 {
    if lang_id > 0 {
        if s0.state == lsp_protocol::LSP_READY && s0.lang_id == lang_id && (root.len == 0 || s0.root_path[..] == root) { active_idx = 0; return 0; }
        if s1.state == lsp_protocol::LSP_READY && s1.lang_id == lang_id && (root.len == 0 || s1.root_path[..] == root) { active_idx = 1; return 1; }
        if s2.state == lsp_protocol::LSP_READY && s2.lang_id == lang_id && (root.len == 0 || s2.root_path[..] == root) { active_idx = 2; return 2; }
        if s3.state == lsp_protocol::LSP_READY && s3.lang_id == lang_id && (root.len == 0 || s3.root_path[..] == root) { active_idx = 3; return 3; }
        if s0.state != lsp_protocol::LSP_READY { active_idx = 0; return 0; }
        if s1.state != lsp_protocol::LSP_READY { active_idx = 1; return 1; }
        if s2.state != lsp_protocol::LSP_READY { active_idx = 2; return 2; }
        if s3.state != lsp_protocol::LSP_READY { active_idx = 3; return 3; }
        active_idx = (active_idx + 1) & 3;
    }
    return active_idx;
}

fn lsp_dispatch_req(
    sess: lsp_client::LspSession&,
    req: LspReq,
    servers: const lsp_client::LspServerSpec[:],
    txt: const u8[:],
    resp_ch: channel::Channel<LspRespPacket>,
    diag_slot: i32&,
) {
    let slot: i32 = (req.seq & 1) as! i32;
    if req.kind == LREQ_START {
        let need_restart = sess.state != lsp_protocol::LSP_READY || sess.lang_id != req.lang_id || sess.root_path[..] != req.root[..];
        var ok = sess.state == lsp_protocol::LSP_READY;
        if need_restart {
            ok = lsp_client::start_with_servers(sess, req.lang_id, req.root[..], req.path[..], servers);
        }
        var resp = LspResp { document_links: sess.cap_links, code_actions: sess.cap_code_action, kind: LRESP_STATUS, seq: req.seq, ok: ok, lsp_state: sess.state, .. };
        lsp_client::copy_fixed_64(resp.server_name, sess.server_name[..]);
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_DID_OPEN {
        if sess.state != lsp_protocol::LSP_READY || sess.lang_id != req.lang_id || sess.root_path[..] != req.root[..] {
            let _ = lsp_client::start_with_servers(sess, req.lang_id, req.root[..], req.path[..], servers);
        }
        // A pooled session must also acknowledge the newly selected document.
        let opened = sess.state == lsp_protocol::LSP_READY && lsp_client::did_open(sess, req.path[..], req.lang_id, req.version, txt[..], req.arg[..]);
        var sresp = LspResp { document_links: sess.cap_links, code_actions: sess.cap_code_action, kind: LRESP_STATUS, seq: req.seq, ok: opened, lsp_state: if opened { sess.state } else { lsp_protocol::LSP_STOPPED }, .. };
        lsp_client::copy_fixed_64(sresp.server_name, sess.server_name[..]);
        let _ = send_lsp_result(resp_ch, sresp);
    } else if req.kind == LREQ_DID_CHANGE || req.kind == LREQ_DID_SAVE {
        if sess.state != lsp_protocol::LSP_READY || sess.lang_id != req.lang_id || sess.root_path[..] != req.root[..] { return; }
        if req.kind == LREQ_DID_CHANGE {
            let _ = lsp_client::did_change(sess, req.path[..], req.version, txt[..]);
        } else {
            let _ = lsp_client::did_save(sess, req.path[..], txt[..]);
        }
    } else if req.kind == LREQ_DID_CLOSE {
        if sess.state == lsp_protocol::LSP_READY {
            let _ = lsp_client::did_close(sess, req.path[..]);
        }
    } else if req.kind == LREQ_HOVER {
        var hr = lsp_client::LspHoverResult { .. };
        let ok = lsp_client::request_hover(sess, req.path[..], req.line, req.col_u16, hr);
        var resp = LspResp { kind: LRESP_HOVER, seq: req.seq, ok: ok && hr.ok, lsp_state: sess.state, line: req.line, col_u16: req.col_u16, .. };
        cpy256(resp.path, req.path[..]);
        lsp_client::copy_fixed_1024(resp.text, hr.contents[..]);
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_DEFINITION || req.kind == LREQ_DOCUMENT_LINK {
        // A click outside all link ranges retains ordinary Go to Definition.
        if req.kind == LREQ_DOCUMENT_LINK {
            var link = LspResp { kind: LRESP_DOCUMENT_LINK, seq: req.seq, lsp_state: sess.state, .. };
            let result = lsp_client::request_document_link(sess, req.path[..], req.line, req.col_u16, link.link_target);
            if result != lsp_client::LINK_MISS {
                link.ok = result == lsp_client::LINK_READY;
                let _ = send_lsp_result(resp_ch, link);
                return;
            }
        }
        let locs .= lsp_locs_mut(slot);
        let ok = lsp_client::request_definition(sess, req.path[..], req.line, req.col_u16, locs);
        var resp = LspResp { kind: LRESP_DEFINITION, seq: req.seq, slot: slot, ok: ok && locs.len > 0, lsp_state: sess.state, .. };
        if locs.len > 0 {
            cpy256(resp.path, locs[0].path[..]);
            resp.line = locs[0].line;
            resp.col_u16 = locs[0].col_u16;
        }
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_REFERENCES {
        let locs .= lsp_locs_mut(slot);
        let ok = lsp_client::request_references(sess, req.path[..], req.line, req.col_u16, locs);
        var resp = LspResp { kind: LRESP_REFERENCES, seq: req.seq, slot: slot, ok: ok, lsp_state: sess.state, .. };
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_CALL_HIERARCHY {
        let locs .= lsp_locs_mut(slot);
        let ok = lsp_client::request_call_hierarchy(sess, req.path[..], req.line, req.col_u16, req.hierarchy_incoming, locs);
        var resp = LspResp { kind: LRESP_CALL_HIERARCHY, seq: req.seq, slot: slot, ok: ok, lsp_state: sess.state, .. };
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_TYPE_HIERARCHY {
        let locs .= lsp_locs_mut(slot);
        let ok = lsp_client::request_type_hierarchy(sess, req.path[..], req.line, req.col_u16, req.hierarchy_super, locs);
        var resp = LspResp { kind: LRESP_TYPE_HIERARCHY, seq: req.seq, slot: slot, ok: ok, lsp_state: sess.state, .. };
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_COMPLETION {
        let comp .= lsp_comp_mut(slot);
        let ok = lsp_client::request_completion(sess, req.path[..], req.line, req.col_u16, comp);
        var resp = LspResp { kind: LRESP_COMPLETION, seq: req.seq, slot: slot, ok: ok, lsp_state: sess.state, line: req.line, col_u16: req.col_u16, .. };
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_SIGNATURE {
        var sh = lsp_client::LspSignatureHelp { .. };
        let ok = lsp_client::request_signature_help(sess, req.path[..], req.line, req.col_u16, sh);
        var resp = LspResp { kind: LRESP_SIGNATURE, seq: req.seq, ok: ok && sh.ok, lsp_state: sess.state, active_param: sh.active_param, .. };
        lsp_client::copy_fixed_1024(resp.text, sh.label[..]);
        cpy256(resp.extra, sh.doc[..]);
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_INLAY_HINTS {
        let hints .= lsp_hints_mut(slot);
        let ok = lsp_client::request_inlay_hints(sess, req.path[..], req.line, req.end_line, hints);
        var resp = LspResp { kind: LRESP_INLAY_HINTS, seq: req.seq, slot: slot, ok: ok, lsp_state: sess.state, .. };
        cpy256(resp.path, req.path[..]);
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_SEMANTIC_TOKENS {
        let tokens .= lsp_tokens_mut(slot);
        let ok = lsp_client::request_semantic_tokens(sess, req.path[..], tokens);
        var resp = LspResp { kind: LRESP_SEMANTIC_TOKENS, seq: req.seq, slot: slot, ok: ok, lsp_state: sess.state, .. };
        cpy256(resp.path, req.path[..]);
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_CODE_ACTIONS {
        let acts .= lsp_acts_mut(slot);
        let eds .= lsp_edits_mut(slot);
        lsp_client::select_edit_arena_slot(slot);
        let ok = lsp_client::request_code_actions(sess, req.path[..], req.line, req.col_u16, acts, eds);
        var resp = LspResp { kind: LRESP_CODE_ACTIONS, seq: req.seq, slot: slot, ok: ok, lsp_state: sess.state, line: req.line, .. };
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_RENAME {
        let eds .= lsp_edits_mut(slot);
        lsp_client::select_edit_arena_slot(slot);
        let ok = lsp_client::request_rename(sess, req.path[..], req.line, req.col_u16, req.arg[..], eds);
        var resp = LspResp { kind: LRESP_RENAME, seq: req.seq, slot: slot, ok: ok, lsp_state: sess.state, .. };
        cpy256(resp.extra, req.arg[..]);
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_FORMAT {
        let eds .= lsp_edits_mut(slot);
        lsp_client::select_edit_arena_slot(slot);
        let ok = lsp_client::request_formatting(sess, req.path[..], req.tab_size, true, eds);
        var resp = LspResp { kind: LRESP_FORMAT, seq: req.seq, slot: slot, ok: ok, lsp_state: sess.state, .. };
        cpy256(resp.path, req.path[..]);
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_DOC_SYMBOLS {
        let syms .= lsp_syms_mut(slot);
        let ok = lsp_client::request_document_symbols(sess, req.path[..], syms);
        var resp = LspResp { kind: LRESP_DOC_SYMBOLS, seq: req.seq, slot: slot, ok: ok, lsp_state: sess.state, .. };
        cpy256(resp.path, req.path[..]);
        let _ = send_lsp_result(resp_ch, resp);
    } else if req.kind == LREQ_WS_SYMBOLS {
        let syms .= lsp_syms_mut(slot);
        let ok = lsp_client::request_workspace_symbols(sess, req.arg[..], syms);
        var resp = LspResp { kind: LRESP_WS_SYMBOLS, seq: req.seq, slot: slot, ok: ok, lsp_state: sess.state, .. };
        let _ = send_lsp_result(resp_ch, resp);
    }
    push_lsp_pending_diags(sess, resp_ch, diag_slot);
}

fn lsp_poll_one(sess: lsp_client::LspSession&, resp_ch: channel::Channel<LspRespPacket>, diag_slot: i32&) {
    if sess.state == lsp_protocol::LSP_READY {
        let _ = lsp_client::poll_notifications(sess);
        push_lsp_pending_diags(sess, resp_ch, diag_slot);
    }
}

thread_fn lsp_worker(req_ch: channel::Channel<LspReqPacket>, resp_ch: channel::Channel<LspRespPacket>, lifetime: sync::CancelToken) {
    worker_lifetime::bind(lifetime);
    // Multi-language LSP session pool (4 local root owners: e.g. K + Rust + TS + Python)
    var s0 = lsp_client::LspSession { .. };
    var s1 = lsp_client::LspSession { .. };
    var s2 = lsp_client::LspSession { .. };
    var s3 = lsp_client::LspSession { .. };
    var active_idx: i32 = 0;
    var diag_slot: i32 = 0;
    loop {
        var req = LspReq { .. };
        var servers: lsp_client::LspServerSpec[>..] = [];
        var payload: u8[>..] = [];
        let input = channel::try_recv_any<LspReqPacket>(req_ch);
        var got = false;
        match input {
            Value v => {
                req = v.item.header;
                payload.append(v.item.text[..]);
                if req.kind == LREQ_START || req.kind == LREQ_DID_OPEN {
                    if v.item.servers.len > 0 && kense_storage::is_workspace_trusted(req.root[..]) {
                        servers.append(v.item.servers[..]);
                    }
                }
                got = true;
            },
            Empty => {},
            Closed => { break; },
        }
        if !got {
            lsp_poll_one(s0, resp_ch, diag_slot);
            lsp_poll_one(s1, resp_ch, diag_slot);
            lsp_poll_one(s2, resp_ch, diag_slot);
            lsp_poll_one(s3, resp_ch, diag_slot);
            stdio_proc::sleep_ms(15);
            continue;
        }
        if !workspace_policy::can_dispatch_worker(worker_lifetime::cancelled(), channel::is_closed<LspReqPacket>(req_ch), req.kind == LREQ_SHUTDOWN) { break; }
        if req.kind == LREQ_STOP {
            lsp_client::stop(s0);
            lsp_client::stop(s1);
            lsp_client::stop(s2);
            lsp_client::stop(s3);
            var resp = LspResp { kind: LRESP_STATUS, seq: req.seq, ok: true, lsp_state: lsp_protocol::LSP_STOPPED, .. };
            let _ = send_lsp_result(resp_ch, resp);
            continue;
        }
        if req.kind == LREQ_START || req.kind == LREQ_DID_OPEN {
            active_idx = lsp_pool_pick(s0, s1, s2, s3, active_idx, req.lang_id, req.root[..]);
        }
        if active_idx == 0 { lsp_dispatch_req(s0, req, servers[..], payload[..], resp_ch, diag_slot); }
        else if active_idx == 1 { lsp_dispatch_req(s1, req, servers[..], payload[..], resp_ch, diag_slot); }
        else if active_idx == 2 { lsp_dispatch_req(s2, req, servers[..], payload[..], resp_ch, diag_slot); }
        else { lsp_dispatch_req(s3, req, servers[..], payload[..], resp_ch, diag_slot); }
    }
    lsp_client::stop(s0);
    lsp_client::stop(s1);
    lsp_client::stop(s2);
    lsp_client::stop(s3);
}

fn push_dap_snapshot(sess: dap_client::DapSession&, resp_ch: channel::Channel<DapRespPacket>, seq: i64, state_slot: i32&) {
    let slot = state_slot & 1;
    state_slot += 1;
    var resp = DapResp {
        kind: DRESP_STATE, seq: seq, slot: slot, ok: true,
        dbg_state: sess.state, active_frame: sess.active_frame_id,
        stopped_line: sess.stopped_line, ..
    };
    dap_client::cp48(resp.stopped_reason, sess.stopped_reason[..]);
    cpy256(resp.stopped_path, sess.stopped_path[..]);
    let _ = channel::send_blocking<DapRespPacket>(resp_ch, DapRespPacket {
        header: resp, frames: sess.frames[..], variables: sess.variables[..], outputs: sess.outputs[..], ..
    });
}

fn dap_launch_config(req: const DapReq&) -> dap_client::LaunchConfig {
    var cfg = dap_client::LaunchConfig { stop_on_entry: req.stop_on_entry, .. };
    if req.request.len > 0 { dap_client::cp16(cfg.request, req.request[..]); }
    dap_client::cp256(cfg.args_json, req.args_json[..]);
    dap_client::cp256(cfg.program, req.path[..]);
    dap_client::cp256(cfg.cwd, req.cwd[..]);
    dap_client::cp128(cfg.adapter_cmd, if req.adapter_cmd.len > 0 { req.adapter_cmd[..] } else { "k" });
    dap_client::cp64(cfg.adapter_arg1, req.adapter_arg1[..]);
    dap_client::cp32(cfg.adapter_type, if req.adapter_type.len > 0 { req.adapter_type[..] } else { "k" });
    return cfg;
}

// DAP replaces the complete breakpoint set of one source at a time. A removed
// or renamed source still needs an explicit empty set at the old path.
fn changed_breakpoint_paths(before: const dap_client::DapBreakpointReq[:], after: const dap_client::DapBreakpointReq[:],
                            paths: u8[..256][>..]&) {
    for i in before.len {
        let bp .= before[i];
        if bp.path.len == 0 { continue; }
        var found = false;
        for j in paths.len { if paths[j][..] == bp.path[..] { found = true; break; } }
        if found { continue; }
        for j in after.len {
            let other .= after[j];
            if bp.path[..] == other.path[..] && bp.line == other.line && bp.enabled == other.enabled &&
               bp.condition[..] == other.condition[..] && bp.hit_condition[..] == other.hit_condition[..] &&
               bp.log_message[..] == other.log_message[..] { found = true; break; }
        }
        if !found { paths.push(bp.path); }
    }
}

thread_fn dap_worker(req_ch: channel::Channel<DapReqPacket>, resp_ch: channel::Channel<DapRespPacket>, lifetime: sync::CancelToken) {
    worker_lifetime::bind(lifetime);
    var sess = dap_client::DapSession { .. };
    var installed: dap_client::DapBreakpointReq[>..] = [];
    var state_slot: i32 = 0;
    var last_pushed_state: i32 = debug_state::DBG_IDLE;
    loop {
        var req = DapReq { .. };
        var payload: dap_client::DapBreakpointReq[>..] = [];
        let input = channel::try_recv_any<DapReqPacket>(req_ch);
        var got = false;
        match input {
            Value v => { req = v.item.header; payload.append(v.item.bps[..]); got = true; },
            Empty => {},
            Closed => { break; },
        }
        if !got {
            if sess.proc.alive {
                let changed = dap_client::poll_events(sess);
                if sess.state == debug_state::DBG_PAUSED && last_pushed_state != debug_state::DBG_PAUSED {
                    let _ = dap_client::fetch_stack_trace(sess);
                    if sess.frames.len > 0 {
                        let _ = dap_client::fetch_scopes_and_variables(sess, sess.frames[0].id);
                    }
                    push_dap_snapshot(sess, resp_ch, 0, state_slot);
                    last_pushed_state = sess.state;
                } else if changed {
                    push_dap_snapshot(sess, resp_ch, 0, state_slot);
                    last_pushed_state = sess.state;
                }
            }
            stdio_proc::sleep_ms(15);
            continue;
        }
        if !workspace_policy::can_dispatch_worker(worker_lifetime::cancelled(), channel::is_closed<DapReqPacket>(req_ch), req.kind == DREQ_SHUTDOWN) { break; }
        if req.kind == DREQ_START {
            let cfg = dap_launch_config(req);
            var bps: dap_client::DapBreakpointReq[>..] = [];
            bps.append(payload[..]);
            let ok = dap_client::start_session(sess, cfg, bps);
            installed.clear();
            if ok { installed.append(bps[..]); }
            // Return updated breakpoint verified states
            let bslot = (req.seq & 1) as! i32;
            let _ = channel::send_blocking<DapRespPacket>(resp_ch, DapRespPacket { header: DapResp { kind: DRESP_BPS, seq: req.seq, slot: bslot, ok: ok, dbg_state: sess.state, .. }, bps: bps[..], .. });
            if sess.state == debug_state::DBG_PAUSED {
                let _ = dap_client::fetch_stack_trace(sess);
                if sess.frames.len > 0 { let _ = dap_client::fetch_scopes_and_variables(sess, sess.frames[0].id); }
            }
            push_dap_snapshot(sess, resp_ch, req.seq, state_slot);
            last_pushed_state = sess.state;
        } else if req.kind == DREQ_STOP {
            installed.clear();
            dap_client::stop_session(sess);
            push_dap_snapshot(sess, resp_ch, req.seq, state_slot);
            last_pushed_state = sess.state;
        } else if req.kind == DREQ_CONTINUE {
            let _ = dap_client::cmd_continue(sess);
            push_dap_snapshot(sess, resp_ch, req.seq, state_slot);
            last_pushed_state = sess.state;
        } else if req.kind == DREQ_PAUSE {
            let _ = dap_client::cmd_pause(sess);
        } else if req.kind == DREQ_NEXT {
            let _ = dap_client::cmd_next(sess);
            push_dap_snapshot(sess, resp_ch, req.seq, state_slot);
            last_pushed_state = sess.state;
        } else if req.kind == DREQ_STEP_IN {
            let _ = dap_client::cmd_step_in(sess);
            push_dap_snapshot(sess, resp_ch, req.seq, state_slot);
            last_pushed_state = sess.state;
        } else if req.kind == DREQ_STEP_OUT {
            let _ = dap_client::cmd_step_out(sess);
            push_dap_snapshot(sess, resp_ch, req.seq, state_slot);
            last_pushed_state = sess.state;
        } else if req.kind == DREQ_SELECT_FRAME {
            sess.active_frame_id = req.frame_id;
            for i in sess.frames.len {
                if sess.frames[i].id == req.frame_id {
                    dap_client::cp256(sess.stopped_path, sess.frames[i].path[..]);
                    sess.stopped_line = sess.frames[i].line;
                    break;
                }
            }
            let _ = dap_client::fetch_scopes_and_variables(sess, req.frame_id);
            push_dap_snapshot(sess, resp_ch, req.seq, state_slot);
        } else if req.kind == DREQ_EXPAND_VAR {
            var kids: dap_client::DapVariable[>..] = [];
            if dap_client::fetch_variables_for_ref(sess, req.var_ref, "Child", req.depth + 1, kids) && kids.len > 0 {
                // Insert children right after the matching parent variable
                var merged: dap_client::DapVariable[>..] = [];
                var inserted = false;
                for i in sess.variables.len {
                    merged.push(sess.variables[i]);
                    if !inserted && sess.variables[i].var_ref == req.var_ref {
                        inserted = true;
                        for k in kids.len { merged.push(kids[k]); }
                    }
                }
                sess.variables.clear();
                for i in merged.len { sess.variables.push(merged[i]); }
                push_dap_snapshot(sess, resp_ch, req.seq, state_slot);
            }
        } else if req.kind == DREQ_EVAL {
            var res_s: u8[..256] = "";
            var typ_s: u8[..64]  = "";
            let ctx = if req.eval_tag == 1 { "watch" } else if req.eval_tag == 2 { "hover" } else { "repl" };
            let fid = if req.frame_id > 0 { req.frame_id } else { sess.active_frame_id };
            let ok = dap_client::evaluate(sess, fid, req.expr[..], ctx, res_s, typ_s);
            var resp = DapResp {
                kind: DRESP_EVAL, seq: req.seq, ok: ok, dbg_state: sess.state,
                eval_tag: req.eval_tag, watch_idx: req.watch_idx, ..
            };
            cpy128(resp.expr, req.expr[..]);
            cpy256(resp.result, res_s[..]);
            dap_client::cp64(resp.type_name, typ_s[..]);
            let _ = channel::send_blocking<DapRespPacket>(resp_ch, DapRespPacket { header: resp, .. });
        } else if req.kind == DREQ_SYNC_BPS {
            var paths: u8[..256][>..] = [];
            if req.path.len > 0 { paths.push(req.path); }
            changed_breakpoint_paths(installed[..], payload[..], paths);
            changed_breakpoint_paths(payload[..], installed[..], paths);
            var ok = sess.proc.alive;
            for i in paths.len {
                if !sess.proc.alive || worker_lifetime::cancelled() { ok = false; break; }
                if !dap_client::set_breakpoints_for_file(sess, paths[i][..], payload) { ok = false; }
            }
            if ok { installed.clear(); installed.append(payload[..]); }
            let bslot = (req.seq & 1) as! i32;
            let _ = channel::send_blocking<DapRespPacket>(resp_ch, DapRespPacket { header: DapResp { kind: DRESP_BPS, seq: req.seq, slot: bslot, ok: ok, dbg_state: sess.state, .. }, bps: payload[..], .. });
        }
    }
    dap_client::stop_session(sess);
}

var g_ag_cur_ch:  channel::Channel<AgentResp> = channel::Channel<AgentResp> { .. };
var g_ag_cur_seq: i64 = 0;
var g_ag_cur_sid: i64 = 0;

fn ag_emit_delta(txt: const u8[:]) {
    var off: i64 = 0;
    while off < txt.len {
        let take = if txt.len - off > 1000 { 1000 } else { txt.len - off };
        var r = AgentResp { kind: ARESP_DELTA, seq: g_ag_cur_seq, session_id: g_ag_cur_sid, ok: true, .. };
        r.chunk.append(txt[off..off + take]);
        if !channel::send_blocking<AgentResp>(g_ag_cur_ch, r) { return; }
        off += take;
    }
}

fn ag_emit_tool(name: const u8[:], tgt: const u8[:], st: i32) {
    var r = AgentResp { kind: ARESP_TOOL, seq: g_ag_cur_seq, session_id: g_ag_cur_sid, ok: true, tool_status: st, .. };
    let n1 = if name.len > 48 { 48 } else { name.len };
    let n2 = if tgt.len > 160 { 160 } else { tgt.len };
    if n1 > 0 { r.tool_name.append(name[0..n1]); }
    if n2 > 0 { r.tool_target.append(tgt[0..n2]); }
    let _ = channel::send_blocking<AgentResp>(g_ag_cur_ch, r);
}

fn ag_emit_sid(sid: const u8[:]) {
    var r = AgentResp { kind: ARESP_SESSION_ID, seq: g_ag_cur_seq, session_id: g_ag_cur_sid, ok: true, .. };
    let n = if sid.len > 128 { 128 } else { sid.len };
    if n > 0 { r.chunk.append(sid[0..n]); }
    let _ = channel::send_blocking<AgentResp>(g_ag_cur_ch, r);
}

thread_fn agent_worker(req_ch: channel::Channel<AgentReqPacket>, resp_ch: channel::Channel<AgentResp>, lifetime: sync::CancelToken, cancel_seq: sync::AtomicI64) {
    worker_lifetime::bind(lifetime);
    loop {
        let input = channel::try_recv_any<AgentReqPacket>(req_ch);
        var req = AgentReq { .. };
        var content: u8[>..] = [];
        match input {
            Value v => { req = v.item.header; content.append(v.item.prompt[..]); },
            Empty => { stdio_proc::sleep_ms(15); continue; },
            Closed => { break; },
        }
        if !workspace_policy::can_dispatch_worker(worker_lifetime::cancelled(), channel::is_closed<AgentReqPacket>(req_ch), req.kind == AREQ_SHUTDOWN) { break; }
        g_ag_cur_ch = resp_ch;
        g_ag_cur_seq = req.seq;
        g_ag_cur_sid = req.session_id;
        let prompt = content[..];
        if req.kind == AREQ_RUN_AUTO {
            var argv: u8[>..] = [];
            argv.append("/bin/sh"); argv.push(0);
            argv.append("-c"); argv.push(0);
            k_tools::push_arg(argv, prompt);
            var out: u8[>..] = [];
            var rc: i32 = -1;
            let ran = k_tools::run_capture(argv[..], req.cwd[..], 45000, 16384, out, rc);
            var resp = AgentResp {
                kind: ARESP_AUTO_DONE, seq: req.seq, session_id: req.session_id,
                auto_idx: req.auto_idx, ok: ran && rc == 0, ..
            };
            let take = if out.len > 1000 { 1000 } else { out.len };
            if take > 0 { resp.chunk.append(out[0..take]); }
            let _ = channel::send_blocking<AgentResp>(resp_ch, resp);
            continue;
        }
        var err: u8[>..] = [];
        var ran_ok = false;
        if sync::atomic_i64_load(cancel_seq) >= req.seq {
            err.append("cancelled");
        } else if req.run_target == 0 {
            // Cloud / Direct API SSE streaming mode
            ran_ok = llm_http::stream_chat(req.model_idx, prompt, cancel_seq, req.seq, err) { delta =>
                ag_emit_delta(delta);
            };
        } else {
            // Local CLI Harness streaming mode (all 12 harnesses + Claude/Codex JSON + --resume!)
            ran_ok = agent_runner::stream_harness_turn(
                req.harness_idx, req.access_mode, req.sandbox_level, req.cli_session_id[..], prompt, req.cwd[..], cancel_seq, req.seq, err,
            ) { ev_k, a, b, code =>
                if ev_k == 0 { ag_emit_delta(a); }
                else if ev_k == 1 { ag_emit_tool(a, b, code); }
                else if ev_k == 2 { ag_emit_sid(a); }
            };
        }
        if ran_ok {
            let _ = channel::send_blocking<AgentResp>(resp_ch, AgentResp {
                kind: ARESP_DONE, seq: req.seq, session_id: req.session_id, ok: true, ..
            });
        } else {
            var eresp = AgentResp {
                kind: ARESP_ERR, seq: req.seq, session_id: req.session_id, ok: false, ..
            };
            let en = if err.len > 1000 { 1000 } else { err.len };
            if en > 0 { eresp.chunk.append(err[0..en]); }
            let _ = channel::send_blocking<AgentResp>(resp_ch, eresp);
        }
    }
}

fn send_text_chunks(resp_ch: channel::Channel<ExtResp>, kind: i32, seq: i64, data: const u8[:]) {
    var off: i64 = 0;
    while off < data.len {
        let rem = data.len - off;
        let take = if rem > 512 { 512 } else { rem };
        var r = ExtResp { kind: kind, seq: seq, ok: true, .. };
        r.chunk.append(data[off..(off + take)]);
        if !channel::send_blocking<ExtResp>(resp_ch, r) { return; }
        off += take;
    }
}

fn send_text_chunks_id(resp_ch: channel::Channel<ExtResp>, kind: i32, seq: i64, id_tag: const u8[:], data: const u8[:]) {
    var off: i64 = 0;
    while off < data.len {
        let rem = data.len - off;
        let take = if rem > 512 { 512 } else { rem };
        var r = ExtResp { kind: kind, seq: seq, ok: true, .. };
        let idn = if id_tag.len > 96 { 96 } else { id_tag.len };
        if idn > 0 { r.ext_id.append(id_tag[0..idn]); }
        r.chunk.append(data[off..(off + take)]);
        if !channel::send_blocking<ExtResp>(resp_ch, r) { return; }
        off += take;
    }
}

fn progress_response(p: exthost_bridge::ExtHostProgressEv) -> ExtResp {
        var r = ExtResp {
            kind: ERESP_PROGRESS, progress: p,
            ok: p.ok,
            changed: p.active,
            page: p.increment,
            total_count: p.id,
            commands_reg: p.location,
            formatters_reg: if p.cancellable { 1 } else { 0 },
            ..
        };
        var label: u8[>..] = [];
        if p.title.len > 0 { label.append(p.title[..]); }
        if p.message.len > 0 {
            if label.len > 0 { label.append(": "); }
            label.append(p.message[..]);
        }
        cpy128(r.status_text, label[..]);
        cpy512(r.chunk, p.error[..]);
        return r;
}

fn send_progress_cancel(hub: WorkerHub&, id: i64, ticket: i64) -> bool {
    if ticket <= 0 { return false; }
    return send_ext_interaction_response(hub, 0, id, exthost_bridge::INTERACTION_PROGRESS, false, ticket, "");
}

fn flush_exthost_notifications(host: exthost_bridge::ExtHostSession&, resp_ch: channel::Channel<ExtResp>) {
    for i in host.pending_progress.len {
        let _ = channel::send_blocking<ExtResp>(resp_ch, progress_response(host.pending_progress[i]));
    }
    host.pending_progress.clear();
    for i in host.pending_outputs.len {
        let o = host.pending_outputs[i];
        var r = ExtResp { kind: ERESP_OUTPUT, ok: true, page: o.kind, total_count: o.id, .. };
        cpy96(r.display_name, o.name[..]);
        cpy512(r.chunk, o.text[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_outputs.clear();
    for i in host.pending_scm.len {
        let s = host.pending_scm[i];
        var r = ExtResp { kind: ERESP_SCM, ok: true, page: s.kind, total_count: s.group_count, .. };
        cpy96(r.display_name, s.id[..]);
        cpy512(r.chunk, s.label[..]);
        cpy512(r.url1, s.root_uri[..]);
        r.commands_reg = s.resource_count;
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_scm.clear();
    for i in host.pending_debug.len {
        let d = host.pending_debug[i];
        var r = ExtResp { kind: ERESP_DEBUG, ok: true, page: d.kind, .. };
        r.category.append(d.debug_type[..]);
        r.display_name.append(d.name[..]);
        r.install_str.append(d.request[..]);
        r.url1.append(d.program[..]);
        r.url2.append(d.cwd[..]);
        r.chunk.append(d.args_json[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_debug.clear();
    for i in host.pending_terminals.len {
        let t = host.pending_terminals[i];
        var r = ExtResp {
            kind: ERESP_TERMINAL,
            ok: true,
            page: t.kind,
            total_count: t.id,
            changed: t.add_new_line,
            formatters_reg: if t.preserve_focus { 1 } else { 0 },
            commands_reg: t.exit_code as! i32,
            ..
        };
        cpy96(r.display_name, t.name[..]);
        cpy512(r.chunk, t.text[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_terminals.clear();
    for i in host.pending_configuration.len {
        let c = host.pending_configuration[i];
        var r = ExtResp { kind: ERESP_CONFIGURATION, ok: true, .. };
        cpy96(r.display_name, c.section[..]);
        cpy128(r.status_text, c.key[..]);
        cpy512(r.chunk, c.value[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_configuration.clear();
    for i in host.pending_tasks.len {
        let t = host.pending_tasks[i];
        var r = ExtResp {
            kind: ERESP_TASK_ITEM,
            ok: t.ok,
            page: t.kind,
            total_count: t.id,
            activation_ms: t.pid,
            commands_reg: t.exit_code as! i32,
            ..
        };
        cpy96(r.display_name, t.label[..]);
        cpy48(r.category, t.stream[..]);
        cpy512(r.chunk, if t.output.len > 0 { t.output[..] } else { t.error[..] });
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_tasks.clear();
    for i in host.pending_interactions.len {
        let q = host.pending_interactions[i];
        var r = ExtResp {
            kind: ERESP_INTERACTION,
            ok: true,
            interaction_id: q.id,
            interaction_kind: q.kind,
            ..
        };
        cpy96(r.display_name, q.title[..]);
        cpy128(r.status_text, q.prompt[..]);
        cpy2048(r.interaction_items, q.items_json[..]);
        cpy1024(r.interaction_buttons, q.buttons_json[..]);
        cpy512(r.interaction_value, q.value[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_interactions.clear();
    if host.interaction_cancelled || host.last_toast.len > 0 {
        var msg = ExtResp {
            kind: ERESP_SHOW_MESSAGE,
            ok: !host.interaction_cancelled,
            interaction_id: host.interaction_cancelled_id,
            ..
        };
        msg.chunk.append(host.last_toast[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, msg);
        host.last_toast.clear();
        host.interaction_cancelled = false;
        host.interaction_cancelled_id = 0;
    }
    if host.has_diag_clear {
        host.has_diag_clear = false;
        var cr = ExtResp { kind: ERESP_DIAG_CLEAR, ok: true, .. };
        cpy512(cr.url1, host.diag_clear_path[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, cr);
    }
    for i in host.pending_diags.len {
        let d = host.pending_diags[i];
        var r = ExtResp { kind: ERESP_DIAG_ITEM, ok: true, page: d.line, total_count: d.col, commands_reg: d.severity, .. };
        cpy512(r.url1, d.path[..]);
        let sn = if d.source.len > 48 { 48 } else { d.source.len };
        if sn > 0 { r.category.append(d.source[0..sn]); }
        cpy512(r.chunk, d.message[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_diags.clear();

    if host.has_deco_clear {
        host.has_deco_clear = false;
        var cr = ExtResp { kind: ERESP_DECO_CLEAR, ok: true, .. };
        cpy512(cr.url1, host.deco_clear_path[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, cr);
    }
    for i in host.pending_decos.len {
        let dc = host.pending_decos[i];
        var r = ExtResp { kind: ERESP_DECO_ITEM, ok: true, page: dc.line, .. };
        cpy512(r.url1, dc.path[..]);
        let kn = if dc.key.len > 48 { 48 } else { dc.key.len };
        if kn > 0 { r.publisher.append(dc.key[0..kn]); }
        let cn = if dc.color.len > 48 { 48 } else { dc.color.len };
        if cn > 0 { r.category.append(dc.color[0..cn]); }
        cpy512(r.chunk, dc.text[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_decos.clear();

    for i in host.pending_trees.len {
        let ti = host.pending_trees[i];
        var r = ExtResp { kind: ERESP_TREE_ITEM, ok: true, .. };
        let vn = if ti.view_id.len > 64 { 64 } else { ti.view_id.len };
        if vn > 0 { r.pub_display.append(ti.view_id[0..vn]); }
        let ln = if ti.label.len > 96 { 96 } else { ti.label.len };
        if ln > 0 { r.display_name.append(ti.label[0..ln]); }
        let dn = if ti.desc.len > 96 { 96 } else { ti.desc.len };
        if dn > 0 { r.ext_id.append(ti.desc[0..dn]); }
        cpy128(r.status_text, ti.command[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_trees.clear();

    for i in host.pending_tests.len {
        let ts = host.pending_tests[i];
        var r = ExtResp { kind: ERESP_TEST_ITEM, ok: true, page: ts.line, commands_reg: ts.status, .. };
        let cn = if ts.ctrl_id.len > 64 { 64 } else { ts.ctrl_id.len };
        if cn > 0 { r.pub_display.append(ts.ctrl_id[0..cn]); }
        let idn = if ts.id.len > 96 { 96 } else { ts.id.len };
        if idn > 0 { r.ext_id.append(ts.id[0..idn]); }
        let ln = if ts.label.len > 96 { 96 } else { ts.label.len };
        if ln > 0 { r.display_name.append(ts.label[0..ln]); }
        cpy512(r.url1, ts.path[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_tests.clear();

    for i in host.pending_wvs.len {
        let wv = host.pending_wvs[i];
        if wv.kind == exthost_bridge::WV_EV_OPEN || wv.kind == exthost_bridge::WV_EV_REVEAL {
            var r = ExtResp { kind: ERESP_WV_OPEN, ok: true, changed: wv.is_view, .. };
            let idn = if wv.id.len > 96 { 96 } else { wv.id.len };
            if idn > 0 { r.ext_id.append(wv.id[0..idn]); }
            let tn = if wv.title.len > 96 { 96 } else { wv.title.len };
            if tn > 0 { r.display_name.append(wv.title[0..tn]); }
            let vn = if wv.view_type.len > 64 { 64 } else { wv.view_type.len };
            if vn > 0 { r.pub_display.append(wv.view_type[0..vn]); }
            let _ = channel::send_blocking<ExtResp>(resp_ch, r);
        } else if wv.kind == exthost_bridge::WV_EV_HTML {
            if wv.payload_len > 0 && wv.payload_off + wv.payload_len <= host.wv_arena.len {
                send_text_chunks_id(resp_ch, ERESP_WV_HTML_CHUNK, 0, wv.id[..], host.wv_arena[wv.payload_off..(wv.payload_off + wv.payload_len)]);
            }
            var r = ExtResp { kind: ERESP_WV_HTML_DONE, ok: true, changed: wv.is_view, .. };
            let idn = if wv.id.len > 96 { 96 } else { wv.id.len };
            if idn > 0 { r.ext_id.append(wv.id[0..idn]); }
            let tn = if wv.title.len > 96 { 96 } else { wv.title.len };
            if tn > 0 { r.display_name.append(wv.title[0..tn]); }
            let vn = if wv.view_type.len > 64 { 64 } else { wv.view_type.len };
            if vn > 0 { r.pub_display.append(wv.view_type[0..vn]); }
            cpy512(r.url1, wv.root_dir[..]);
            let _ = channel::send_blocking<ExtResp>(resp_ch, r);
        } else if wv.kind == exthost_bridge::WV_EV_MESSAGE {
            var r = ExtResp { kind: ERESP_WV_MSG, ok: true, .. };
            let idn = if wv.id.len > 96 { 96 } else { wv.id.len };
            if idn > 0 { r.ext_id.append(wv.id[0..idn]); }
            if wv.payload_len > 0 && wv.payload_off + wv.payload_len <= host.wv_arena.len {
                cpy512(r.chunk, host.wv_arena[wv.payload_off..(wv.payload_off + wv.payload_len)]);
            }
            let _ = channel::send_blocking<ExtResp>(resp_ch, r);
        } else if wv.kind == exthost_bridge::WV_EV_DISPOSE {
            var r = ExtResp { kind: ERESP_WV_CLOSE, ok: true, .. };
            let idn = if wv.id.len > 96 { 96 } else { wv.id.len };
            if idn > 0 { r.ext_id.append(wv.id[0..idn]); }
            let _ = channel::send_blocking<ExtResp>(resp_ch, r);
        }
    }
    host.pending_wvs.clear();
    host.wv_arena.clear();

    for i in host.pending_edits.len {
        let ed = host.pending_edits[i];
        if ed.text_len > 0 && ed.text_off + ed.text_len <= host.edit_arena.len {
            send_text_chunks_id(resp_ch, ERESP_EDIT_CHUNK, 0, "", host.edit_arena[ed.text_off..(ed.text_off + ed.text_len)]);
        }
        var r = ExtResp { kind: ERESP_EDIT_DONE, ok: true, .. };
        cpy512(r.url1, ed.path[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
    }
    host.pending_edits.clear();
    host.edit_arena.clear();
    if host.pending_status_bar {
        var r = ExtResp { kind: ERESP_STATUS_BAR, ok: true, .. };
        cpy512(r.chunk, host.status_text[..]);
        let _ = channel::send_blocking<ExtResp>(resp_ch, r);
        host.pending_status_bar = false;
    }
}

thread_fn ext_worker(req_ch: channel::Channel<ExtReqPacket>, resp_ch: channel::Channel<ExtResp>, interaction_ch: channel::Channel<exthost_bridge::ExtHostInteractionWire>, interaction_response_ch: channel::Channel<exthost_bridge::ExtHostInteractionResponseWire>, lifetime: sync::CancelToken) {
    worker_lifetime::bind(lifetime);
    var host = exthost_bridge::ExtHostSession { .. };
    host.stream_progress = true;
    host.interaction_sink = interaction_ch;
    host.interaction_response_sink = interaction_response_ch;
    loop {
        var req = ExtReq { .. };
        var data: u8[>..] = [];
        let input = channel::try_recv_any<ExtReqPacket>(req_ch);
        match input {
            Value v => { req = v.item.header; data.append(v.item.data[..]); },
            Empty => {
                if host.running {
                    exthost_bridge::pump_response(host);
                    let _ = exthost_bridge::poll_notifications(host);
                    flush_exthost_notifications(host, resp_ch);
                }
                stdio_proc::sleep_ms(20);
                continue;
            },
            Closed => { exthost_bridge::stop_host(host); break; },
        }
        if !workspace_policy::can_dispatch_worker(worker_lifetime::cancelled(), channel::is_closed<ExtReqPacket>(req_ch), req.kind == EREQ_SHUTDOWN) {
            exthost_bridge::stop_host(host);
            break;
        }

        if req.kind == EREQ_QUERY {
            var spec = ext_model::ExtQueryParsed { .. };
            ext_model::parse_ext_query(req.query[..], req.filter_mode, spec);
            var out_items: open_vsx::GalleryItem[>..] = [];
            var tot: i64 = 0;
            var err: u8[>..] = [];
            let qok = open_vsx::query_gallery(spec, req.page, req.page_size, out_items, tot, err);
            if qok {
                for i in out_items.len {
                    let it = out_items[i];
                    var ir = ExtResp { kind: ERESP_GALLERY_ITEM, seq: req.seq, ok: true, page: req.page, .. };
                    ir.ext_id.append(it.id[..]);
                    ir.display_name.append(it.display_name[..]);
                    ir.publisher.append(it.publisher[..]);
                    ir.pub_display.append(it.publisher_display[..]);
                    ir.version.append(it.version[..]);
                    ir.category.append(it.category[..]);
                    ir.install_str.append(it.install_str[..]);
                    ir.rating_str.append(it.rating_str[..]);
                    cpy512(ir.url1, it.vsix_url[..]);
                    cpy512(ir.url2, it.readme_url[..]);
                    cpy512(ir.url3, it.changelog_url[..]);
                    cpy512(ir.chunk, it.description[..]);
                    let _ = channel::send_blocking<ExtResp>(resp_ch, ir);
                }
            }
            var resp = ExtResp { kind: ERESP_QUERY, seq: req.seq, ok: qok, page: req.page, total_count: tot, .. };
            if !qok { cpy512(resp.chunk, err[..]); }
            let _ = channel::send_blocking<ExtResp>(resp_ch, resp);
        } else if req.kind == EREQ_INSTALL {
            var item = open_vsx::GalleryItem { .. };
            item.id.append(req.ext_id[..]);
            item.version.append(req.version[..]);
            item.publisher_display.append(req.pub_display[..]);
            item.vsix_url.append(req.url1[..]);
            var inst_dir: u8[>..] = [];
            var err: u8[>..] = [];
            let iok = open_vsx::install_gallery_vsix(item, inst_dir, err);
            var resp = ExtResp { kind: ERESP_INSTALL, seq: req.seq, ok: iok, .. };
            resp.ext_id.append(req.ext_id[..]);
            if iok { cpy512(resp.url1, inst_dir[..]); }
            else { cpy512(resp.chunk, err[..]); }
            let _ = channel::send_blocking<ExtResp>(resp_ch, resp);
        } else if req.kind == EREQ_README {
            var rbuf: u8[>..] = [];
            var cbuf: u8[>..] = [];
            var err: u8[>..] = [];
            var rok = false;
            if req.url1.len > 0 {
                rok = open_vsx::fetch_text_asset(req.url1[..], 32768, rbuf, err);
                if rok && rbuf.len > 0 { send_text_chunks(resp_ch, ERESP_README_CHUNK, req.seq, rbuf[..]); }
            }
            if req.url2.len > 0 {
                var cerr: u8[>..] = [];
                if open_vsx::fetch_text_asset(req.url2[..], 16384, cbuf, cerr) && cbuf.len > 0 {
                    send_text_chunks(resp_ch, ERESP_CL_CHUNK, req.seq, cbuf[..]);
                }
            }
            var resp = ExtResp { kind: ERESP_README, seq: req.seq, ok: rok, .. };
            resp.ext_id.append(req.ext_id[..]);
            if !rok { cpy512(resp.chunk, err[..]); }
            let _ = channel::send_blocking<ExtResp>(resp_ch, resp);
        } else if req.kind == EREQ_ACTIVATE {
            var ares = exthost_bridge::ExtHostActivateResult { .. };
            let aok = exthost_bridge::activate_workspace_extension(host, req.url2[..], req.url1[..], req.ext_id[..], ares);
            var resp = ExtResp {
                kind: ERESP_ACTIVATE, seq: req.seq, ok: aok,
                activation_ms: ares.activation_ms,
                commands_reg: ares.commands_reg,
                formatters_reg: ares.formatters_reg, ..
            };
            resp.ext_id.append(req.ext_id[..]);
            cpy128(resp.status_text, host.status_text[..]);
            if !aok { cpy512(resp.chunk, ares.err[..]); }
            let _ = channel::send_blocking<ExtResp>(resp_ch, resp);
        } else if req.kind == EREQ_FORMAT {
            var fres = exthost_bridge::ExtHostFormatResult { .. };
            let fok = exthost_bridge::format_document(host, req.url2[..], req.lang_name[..], data[..], req.tab_size, fres);
            if fok && fres.changed && fres.new_text.len > 0 {
                send_text_chunks(resp_ch, ERESP_FMT_CHUNK, req.seq, fres.new_text[..]);
            }
            var resp = ExtResp {
                kind: ERESP_FORMAT, seq: req.seq, ok: fok, changed: fres.changed,
                activation_ms: fres.elapsed_ms, ..
            };
            if !fok { cpy512(resp.chunk, fres.err[..]); }
            let _ = channel::send_blocking<ExtResp>(resp_ch, resp);
        } else if req.kind == EREQ_EXEC_CMD {
            var msg: u8[>..] = [];
            let cok = exthost_bridge::execute_command(host, req.query[..], data[..], msg);
            var resp = ExtResp { kind: ERESP_EXEC_CMD, seq: req.seq, ok: cok, .. };
            cpy512(resp.chunk, msg[..]);
            let _ = channel::send_blocking<ExtResp>(resp_ch, resp);
            flush_exthost_notifications(host, resp_ch);
        } else if req.kind == EREQ_SYNC_DOC {
            let _ = exthost_bridge::sync_document(host, req.query[..], req.url2[..], req.lang_name[..], data[..], req.page, req.page_size);
            flush_exthost_notifications(host, resp_ch);
        } else if req.kind == EREQ_HOVER {
            var htxt: u8[>..] = [];
            let hok = exthost_bridge::hover_document(host, req.url2[..], req.lang_name[..], req.page, req.page_size, htxt);
            var resp = ExtResp { kind: ERESP_HOVER, seq: req.seq, ok: hok, page: req.page, total_count: req.page_size, .. };
            cpy512(resp.url1, req.url2[..]);
            cpy512(resp.chunk, htxt[..]);
            let _ = channel::send_blocking<ExtResp>(resp_ch, resp);
            flush_exthost_notifications(host, resp_ch);
        } else if req.kind == EREQ_WV_MSG {
            let _ = exthost_bridge::send_webview_message(host, req.ext_id[..], data[..]);
            flush_exthost_notifications(host, resp_ch);
        } else if req.kind == EREQ_FETCH_EXTENSION_TASKS {
            var tasks: exthost_bridge::ExtHostTask[>..] = [];
            let ok = exthost_bridge::fetch_extension_tasks(host, tasks);
            if ok {
                for i in tasks.len {
                    let task = tasks[i];
                    var item = ExtResp { kind: ERESP_TASK_ITEM, seq: req.seq, ok: true, page: i, .. };
                    cpy96(item.ext_id, task.id[..]);
                    cpy96(item.display_name, task.label[..]);
                    cpy48(item.publisher, task.source[..]);
                    cpy48(item.category, task.task_type[..]);
                    cpy512(item.url1, task.command[..]);
                    cpy512(item.url2, task.cwd[..]);
                    cpy512(item.chunk, if task.command_line.len > 0 { task.command_line[..] } else { task.command[..] });
                    let _ = channel::send_blocking<ExtResp>(resp_ch, item);
                }
            }
            var list = ExtResp { kind: ERESP_TASK_LIST, seq: req.seq, ok: ok, total_count: tasks.len, .. };
            if !ok { cpy512(list.chunk, "extension task discovery failed"); }
            let _ = channel::send_blocking<ExtResp>(resp_ch, list);
        } else if req.kind == EREQ_EXECUTE_EXTENSION_TASK {
            var run_id: i64 = -1;
            var pid: i64 = -1;
            let ok = exthost_bridge::execute_extension_task(host, req.task_id[..], run_id, pid);
            var task_resp = ExtResp { kind: ERESP_TASK_LIST, seq: req.seq, ok: ok, page: run_id, total_count: pid, .. };
            cpy96(task_resp.ext_id, req.task_id[..]);
            if !ok {
                if host.last_error.len > 0 { cpy512(task_resp.chunk, host.last_error[..]); }
                else { cpy512(task_resp.chunk, "extension task execution failed"); }
            }
            let _ = channel::send_blocking<ExtResp>(resp_ch, task_resp);
        } else if req.kind == EREQ_INTERACTION_RESPONSE {
            let _ = exthost_bridge::respond_interaction(host, req.interaction_id,
                req.interaction_accepted, req.interaction_index,
                req.interaction_value[..], data[..]);
            flush_exthost_notifications(host, resp_ch);
        }
        if host.running {
            flush_exthost_notifications(host, resp_ch);
        }
    }
}

// Thread creation is confined to the dispatching UI thread. No polling or
// layout operation may create a consumer for an idle queue.
fn needs_consumer(started: bool, owned: bool, thread_id: i64) -> bool
    ensures stopped: started || !result
    ensures external: owned || !result
    ensures reuse: thread_id < 0 || !result
    ensures first_request: !started || !owned || thread_id >= 0 || result
{
    return started && owned && thread_id < 0;
}

fn ensure_update_worker(hub: WorkerHub&) -> bool {
    if !hub.started { return false; }
    if needs_consumer(hub.started, hub.owns_threads, hub.tid_upd) {
        hub.tid_upd = thread_spawn(update_worker, hub.upd_req_ch, hub.upd_resp_ch);
    }
    return !hub.owns_threads || hub.tid_upd >= 0;
}

fn ensure_tool_worker(hub: WorkerHub&) -> bool {
    if !hub.started { return false; }
    if needs_consumer(hub.started, hub.owns_threads, hub.tid_tool) {
        hub.tid_tool = thread_spawn(tools_worker, hub.tool_req_ch, hub.tool_resp_ch, hub.workspace_cancel);
    }
    return !hub.owns_threads || hub.tid_tool >= 0;
}

fn ensure_workspace_worker(hub: WorkerHub&) -> bool {
    if !hub.started { return false; }
    if needs_consumer(hub.started, hub.owns_threads, hub.tid_ws) {
        hub.tid_ws = thread_spawn(ws_worker, hub.ws_req_ch, hub.ws_resp_ch, hub.workspace_cancel);
    }
    return !hub.owns_threads || hub.tid_ws >= 0;
}

fn ensure_lsp_worker(hub: WorkerHub&) -> bool {
    if !hub.started { return false; }
    if needs_consumer(hub.started, hub.owns_threads, hub.tid_lsp) {
        hub.tid_lsp = thread_spawn(lsp_worker, hub.lsp_req_ch, hub.lsp_resp_ch, hub.workspace_cancel);
    }
    return !hub.owns_threads || hub.tid_lsp >= 0;
}

fn ensure_dap_worker(hub: WorkerHub&) -> bool {
    if !hub.started { return false; }
    if needs_consumer(hub.started, hub.owns_threads, hub.tid_dap) {
        hub.tid_dap = thread_spawn(dap_worker, hub.dap_req_ch, hub.dap_resp_ch, hub.workspace_cancel);
    }
    return !hub.owns_threads || hub.tid_dap >= 0;
}

fn ensure_extension_worker(hub: WorkerHub&) -> bool {
    if !hub.started { return false; }
    if needs_consumer(hub.started, hub.owns_threads, hub.tid_ext) {
        hub.tid_ext = thread_spawn(ext_worker, hub.ext_req_ch, hub.ext_resp_ch, hub.ext_interaction_ch, hub.ext_interaction_response_ch, hub.workspace_cancel);
    }
    return !hub.owns_threads || hub.tid_ext >= 0;
}

fn start_workspace_workers(hub: WorkerHub&) {
    // Agent requests are retained for legacy decoding only. The editor must
    // never start an agent process, allocate its queues or accept work for it.
    hub.tid_ag = -1;
    hub.workspace_cancel = sync::cancel_token_new();
    assert(sync::cancel_token_valid(hub.workspace_cancel));
    hub.tool_req_ch = channel::open<ToolReq>(16);
    hub.tool_resp_ch = channel::open<ToolRespPacket>(32);
    hub.ws_req_ch = channel::open<WsReq>(32);
    hub.ws_resp_ch = channel::open<WsPacket>(64);
    hub.lsp_req_ch = channel::open<LspReqPacket>(32);
    hub.lsp_resp_ch = channel::open<LspRespPacket>(64);
    hub.dap_req_ch = channel::open<DapReqPacket>(32);
    hub.dap_resp_ch = channel::open<DapRespPacket>(64);
    hub.ext_req_ch = channel::open<ExtReqPacket>(256);
    hub.ext_resp_ch = channel::open<ExtResp>(256);
    hub.ext_interaction_ch = channel::open<exthost_bridge::ExtHostInteractionWire>(64);
    hub.ext_interaction_response_ch = channel::open<exthost_bridge::ExtHostInteractionResponseWire>(64);
}

// A closed channel can still yield buffered messages. Each worker also
// checks the shared token after receiving and before dispatching a request.
fn stop_workspace_workers(hub: WorkerHub&) {
    sync::cancel_token_cancel(hub.workspace_cancel);
    channel::close<ToolReq>(hub.tool_req_ch);
    channel::close<ToolRespPacket>(hub.tool_resp_ch);
    channel::close<WsReq>(hub.ws_req_ch);
    channel::close<WsPacket>(hub.ws_resp_ch);
    channel::close<LspReqPacket>(hub.lsp_req_ch);
    channel::close<LspRespPacket>(hub.lsp_resp_ch);
    channel::close<DapReqPacket>(hub.dap_req_ch);
    channel::close<DapRespPacket>(hub.dap_resp_ch);
    channel::close<ExtReqPacket>(hub.ext_req_ch);
    channel::close<ExtResp>(hub.ext_resp_ch);
    channel::close<exthost_bridge::ExtHostInteractionWire>(hub.ext_interaction_ch);
    channel::close<exthost_bridge::ExtHostInteractionResponseWire>(hub.ext_interaction_response_ch);
    if hub.tid_tool >= 0 { thread_wait(hub.tid_tool); }
    hub.tid_tool = -1;
    if hub.tid_ws >= 0 { thread_wait(hub.tid_ws); }
    hub.tid_ws = -1;
    if hub.tid_lsp >= 0 { thread_wait(hub.tid_lsp); }
    hub.tid_lsp = -1;
    if hub.tid_dap >= 0 { thread_wait(hub.tid_dap); }
    hub.tid_dap = -1;
    if hub.tid_ext >= 0 { thread_wait(hub.tid_ext); }
    hub.tid_ext = -1;
    channel::release<ToolReq>(hub.tool_req_ch);
    channel::release<ToolRespPacket>(hub.tool_resp_ch);
    channel::release<WsReq>(hub.ws_req_ch);
    channel::release<WsPacket>(hub.ws_resp_ch);
    channel::release<LspReqPacket>(hub.lsp_req_ch);
    channel::release<LspRespPacket>(hub.lsp_resp_ch);
    channel::release<DapReqPacket>(hub.dap_req_ch);
    channel::release<DapRespPacket>(hub.dap_resp_ch);
    channel::release<ExtReqPacket>(hub.ext_req_ch);
    channel::release<ExtResp>(hub.ext_resp_ch);
    channel::release<exthost_bridge::ExtHostInteractionWire>(hub.ext_interaction_ch);
    channel::release<exthost_bridge::ExtHostInteractionResponseWire>(hub.ext_interaction_response_ch);
    sync::cancel_token_release(hub.workspace_cancel);
}

fn reset_workspace_workers(hub: WorkerHub&) {
    if !hub.started { return; }
    stop_workspace_workers(hub);
    start_workspace_workers(hub);
}

fn start(hub: WorkerHub&) {
    if hub.started { return; }
    hub.owns_threads = true;
    hub.upd_req_ch = channel::open<UpdateReq>(8);
    hub.upd_resp_ch = channel::open<UpdateResp>(64);
    start_workspace_workers(hub);
    hub.started = true;
}

fn stop(hub: WorkerHub&) {
    if !hub.started { return; }
    channel::close<UpdateReq>(hub.upd_req_ch);
    channel::close<UpdateResp>(hub.upd_resp_ch);
    stop_workspace_workers(hub);
    if hub.tid_upd >= 0 { thread_wait(hub.tid_upd); }
    hub.tid_upd = -1;
    channel::release<UpdateReq>(hub.upd_req_ch);
    channel::release<UpdateResp>(hub.upd_resp_ch);
    hub.owns_threads = false;
    hub.started = false;
}

fn send_update_check(hub: WorkerHub&, seq: i64, current_ver: const u8[:] = "", api_url: const u8[:] = "") -> bool {
    if !hub.started { return false; }
    var req = UpdateReq { kind: REQ_UPDATE_CHECK, seq: seq, .. };
    if current_ver.len > 0 { release_info::cpy32(req.current_ver, current_ver); }
    if api_url.len > 0 { cpy256(req.api_url, api_url); }
    return ensure_update_worker(hub) && channel::try_send<UpdateReq>(hub.upd_req_ch, req) > 0;
}

fn send_update_apply(hub: WorkerHub&, seq: i64, rel: const release_info::ReleaseCheck&,
                     install_target: const u8[:] = "") -> bool {
    if !hub.started { return false; }
    var req = UpdateReq { kind: REQ_UPDATE_APPLY, seq: seq, release: rel, .. };
    if install_target.len > 0 { updater::cpy512(req.install_target, install_target); }
    return ensure_update_worker(hub) && channel::try_send<UpdateReq>(hub.upd_req_ch, req) > 0;
}

fn poll_update(hub: WorkerHub&, out: UpdateResp&) -> bool {
    if !hub.started { return false; }
    let r, ok = channel::try_recv<UpdateResp>(hub.upd_resp_ch);
    if ok <= 0 { return false; }
    out = r;
    return true;
}

fn send_k_tool(hub: WorkerHub&, seq: i64, tool_kind: i32, file_path: const u8[:], cwd: const u8[:]) -> bool {
    if !hub.started { return false; }
    var req = ToolReq { kind: TREQ_K_TOOL, seq: seq, tool_kind: tool_kind, .. };
    cpy256(req.path, file_path);
    cpy256(req.cwd, cwd);
    return ensure_tool_worker(hub) && channel::try_send<ToolReq>(hub.tool_req_ch, req) > 0;
}

fn send_test_run(hub: WorkerHub&, seq: i64, framework: i32, item_idx: i32, file_path: const u8[:], cwd: const u8[:]) -> bool {
    if !hub.started { return false; }
    var req = ToolReq { kind: TREQ_RUN_TESTS, seq: seq, tool_kind: framework, harness_idx: item_idx, .. };
    cpy256(req.path, file_path);
    cpy256(req.cwd, cwd);
    return ensure_tool_worker(hub) && channel::try_send<ToolReq>(hub.tool_req_ch, req) > 0;
}

fn poll_tool(hub: WorkerHub&, out: ToolResp&) -> bool {
    if !hub.started { return false; }
    let packet = channel::try_recv_any<ToolRespPacket>(hub.tool_resp_ch);
    match packet {
        Value v => {
            out = v.item.header;
            let dst .= tool_out_slot_mut(out.out_slot);
            dst.clear();
            dst.append(v.item.output[..]);
            return true;
        },
        _ => { return false; },
    }
}

fn send_ws_git_refresh(hub: WorkerHub&, seq: i64, root: const u8[:], rel_path: const u8[:], max_lines: i64, root_id: i64 = 0, root_epoch: i64 = 0) -> bool {
    if !hub.started { return false; }
    var req = WsReq { kind: WREQ_GIT_REFRESH, seq: seq, root_id: root_id, root_epoch: root_epoch, max_lines: max_lines, .. };
    cpy256(req.root, root);
    cpy256(req.rel_path, rel_path);
    return ensure_workspace_worker(hub) && channel::try_send<WsReq>(hub.ws_req_ch, copy(req)) > 0;
}

// Bind a discard confirmation to the exact disk bytes and to the index
// entry Git would restore, including a missing worktree file or index entry.
fn discard_version(root: const u8[:], rel: const u8[:], out: u8[..64]&) -> bool {
    out.clear();
    if !git_ops::valid_diff_path(root, rel) { return false; }
    var stage: u8[>..] = [];
    var rc: i32 = -1;
    if !git_ops::run_git(root, "ls-files", "-z", "--stage", "--", rel, stage, rc, true) || rc != 0 { return false; }
    let path = str(root, "/", rel);
    var content: u8[>..] = [];
    let exists = stat_kind(path, false) == 1;
    if exists && !os::read_file(path, content) { return false; }
    var source: u8[>..] = [];
    source.append(root);
    source.push(0);
    source.append(rel);
    source.push(0);
    source.append(stage[..]);
    source.push(0);
    source.push(if exists { 1 } else { 0 });
    source.append(content[..]);
    var hex: u8[>..] = [];
    updater::compute_sha256_hex(source[..], hex);
    out.append(hex[..]);
    return out.len == 64;
}

fn discard_current(root: const u8[:], rel: const u8[:], version: const u8[:]) -> bool {
    var current: u8[..64] = "";
    return discard_version(root, rel, current) && version == current[..];
}

fn git_request_fits(path_len: i64, arg_len: i64) -> bool
    ensures path: !result || (path_len >= 0 && path_len <= 256)
    ensures message: !result || (arg_len >= 0 && arg_len <= 2048)
    ensures complete: result == (path_len >= 0 && path_len <= 256 && arg_len >= 0 && arg_len <= 2048)
{
    return path_len >= 0 && path_len <= 256 && arg_len >= 0 && arg_len <= 2048;
}

fn send_ws_git_action(hub: WorkerHub&, seq: i64, sub_kind: i32, root: const u8[:],
                      rel_path: const u8[:], arg1: const u8[:], flags: i32 = 0, root_id: i64 = 0, root_epoch: i64 = 0) -> bool {
    if !hub.started || root.len > 256 || !git_request_fits(rel_path.len, arg1.len) { return false; }
    var req = WsReq { kind: WREQ_GIT_ACTION, seq: seq, root_id: root_id, root_epoch: root_epoch, sub_kind: sub_kind, flags: flags, .. };
    cpy256(req.root, root);
    cpy256(req.rel_path, rel_path);
    req.arg1.append(arg1);
    return ensure_workspace_worker(hub) && channel::try_send<WsReq>(hub.ws_req_ch, copy(req)) > 0;
}

fn send_picker_request(hub: WorkerHub&, seq: i64, root: const u8[:], query: const u8[:], root_id: i64 = 0, root_epoch: i64 = 0) -> bool {
    if !hub.started || root.len == 0 || root.len > 256 || query.len == 0 || query.len > 128 { return false; }
    var req = WsReq { kind: WREQ_FILE_PICKER, seq: seq, root_id: root_id, root_epoch: root_epoch, .. };
    req.root.append(root);
    req.arg1.append(query);
    return ensure_workspace_worker(hub) && channel::try_send<WsReq>(hub.ws_req_ch, copy(req)) > 0;
}

fn send_open_search(hub: WorkerHub&, seq: i64, root: const u8[:], query: const u8[:],
                    match_case: bool, whole_word: bool, use_regex: bool,
                    docs: k_tools::OpenDocument[:], bytes: u8[:], root_id: i64 = 0, root_epoch: i64 = 0) -> bool {
    if !hub.started || root.len > 256 || query.len > 128 { return false; }
    var req = WsReq { open_docs: docs, open_bytes: bytes, kind: WREQ_SEARCH, seq: seq, root_id: root_id, root_epoch: root_epoch, flags: 32, .. };
    if match_case { req.flags |= 1; }
    if whole_word { req.flags |= 2; }
    if use_regex { req.flags |= 4; }
    req.root.append(root);
    req.arg1.append(query);
    return ensure_workspace_worker(hub) && channel::try_send<WsReq>(hub.ws_req_ch, copy(req)) > 0;
}

fn send_ws_search(hub: WorkerHub&, seq: i64, root: const u8[:], query: const u8[:],
                  match_case: bool, whole_word: bool, regex: bool,
                  include_glob: const u8[:], exclude_glob: const u8[:],
                  use_excludes: bool = true, root_id: i64 = 0, root_epoch: i64 = 0) -> bool {
    if !hub.started { return false; }
    var fl: i32 = 0;
    if match_case { fl |= 1; }
    if whole_word { fl |= 2; }
    if regex { fl |= 4; }
    if use_excludes { fl |= 16; }
    var req = WsReq { kind: WREQ_SEARCH, seq: seq, root_id: root_id, root_epoch: root_epoch, flags: fl, .. };
    cpy256(req.root, root);
    if query.len > 128 || include_glob.len > 128 || exclude_glob.len > 128 { return false; }
    req.arg1.append(query);
    cpy128(req.arg2, include_glob);
    cpy128(req.arg3, exclude_glob);
    return ensure_workspace_worker(hub) && channel::try_send<WsReq>(hub.ws_req_ch, copy(req)) > 0;
}

fn send_ws_watch_tick(hub: WorkerHub&, seq: i64, root: const u8[:], active_path: const u8[:],
                      root_signature: u64, entries: const kense_workspace::FileEntry[:], root_id: i64 = 0, root_epoch: i64 = 0) -> bool {
    if !hub.started || root.len == 0 || root.len > 256 || active_path.len > 512 { return false; }
    var dirs: kense_workspace::DirectoryWatch[>..] = [];
    var base = kense_workspace::DirectoryWatch { signature: root_signature, .. };
    base.path.append(root);
    dirs.push(base);
    var hidden_depth: i32 = -1;
    for i in entries.len {
        let e .= entries[i];
        if hidden_depth >= 0 && e.depth > hidden_depth { continue; }
        hidden_depth = -1;
        if !e.is_dir { continue; }
        if !e.expanded || e.full_path.len == 0 { hidden_depth = e.depth; continue; }
        dirs.push(kense_workspace::DirectoryWatch { path: e.full_path, signature: e.listing_signature });
    }
    var req = WsReq { watch_dirs: dirs[..], kind: WREQ_WATCH_TICK, seq: seq, root_id: root_id, root_epoch: root_epoch, .. };
    req.root.append(root);
    req.watch_file.append(active_path);
    return ensure_workspace_worker(hub) && channel::try_send<WsReq>(hub.ws_req_ch, copy(req)) > 0;
}

fn poll_ws(hub: WorkerHub&, out: WsResp&, data: WorkspaceData&) -> bool {
    if !hub.started { return false; }
    let packet = channel::try_recv_any<WsPacket>(hub.ws_resp_ch);
    match packet {
        Value v => {
            out = v.item.header;
            data.changes.clear(); data.changes.append(v.item.changes[..]);
            data.branches.clear(); data.branches.append(v.item.branches[..]);
            data.commits.clear(); data.commits.append(v.item.commits[..]);
            data.timeline.clear(); data.timeline.append(v.item.timeline[..]);
            data.gutter.clear(); data.gutter.append(v.item.gutter[..]);
            data.hits.clear(); data.hits.append(v.item.hits[..]);
            return true;
        },
        _ => { return false; },
    }
}

// --- Public LSP & DAP Worker Dispatchers ---

fn send_lsp_req(hub: WorkerHub&, req: const LspReq&) -> bool {
    if !hub.started { return false; }
    if req.kind == LREQ_START || req.kind == LREQ_DID_OPEN {
        return ensure_lsp_worker(hub) && channel::try_send<LspReqPacket>(hub.lsp_req_ch, LspReqPacket { header: req, servers: lsp_client::g_custom_servers[..], .. }) > 0;
    }
    return ensure_lsp_worker(hub) && channel::try_send<LspReqPacket>(hub.lsp_req_ch, LspReqPacket { header: req, .. }) > 0;
}

fn send_lsp_doc_text(hub: WorkerHub&, kind: i32, seq: i64, lang_id: i32, version: i64,
                     root: const u8[:], path: const u8[:], text: const u8[:], language: const u8[:] = "") -> bool {
    if !hub.started { return false; }
    var req = LspReq { kind: kind, seq: seq, lang_id: lang_id, version: version, .. };
    cpy256(req.root, root);
    cpy256(req.path, path);
    if kind == LREQ_DID_OPEN {
        if language.len > 128 { return false; }
        req.arg.append(language);
        return ensure_lsp_worker(hub) && channel::try_send<LspReqPacket>(hub.lsp_req_ch, LspReqPacket { header: req, text: text, servers: lsp_client::g_custom_servers[..] }) > 0;
    }
    return ensure_lsp_worker(hub) && channel::try_send<LspReqPacket>(hub.lsp_req_ch, LspReqPacket { header: req, text: text, .. }) > 0;
}

fn poll_lsp(hub: WorkerHub&, out: LspResp&) -> bool {
    if !hub.started { return false; }
    let packet = channel::try_recv_any<LspRespPacket>(hub.lsp_resp_ch);
    match packet {
        Value v => {
            out = v.item.header;
            let s = out.slot;
            if out.kind == LRESP_DIAGNOSTICS {
                let dst .= lsp_diags_mut(s); dst.clear(); dst.append(v.item.diags[..]);
            } else if out.kind == LRESP_DEFINITION || out.kind == LRESP_REFERENCES || out.kind == LRESP_CALL_HIERARCHY || out.kind == LRESP_TYPE_HIERARCHY {
                let dst .= lsp_locs_mut(s); dst.clear(); dst.append(v.item.locs[..]);
            } else if out.kind == LRESP_COMPLETION {
                let dst .= lsp_comp_mut(s); dst.clear(); dst.append(v.item.comp[..]);
            } else if out.kind == LRESP_INLAY_HINTS {
                let dst .= lsp_hints_mut(s); dst.clear(); dst.append(v.item.hints[..]);
            } else if out.kind == LRESP_SEMANTIC_TOKENS {
                let dst .= lsp_tokens_mut(s); dst.clear(); dst.append(v.item.tokens[..]);
            } else if out.kind == LRESP_CODE_ACTIONS || out.kind == LRESP_RENAME || out.kind == LRESP_FORMAT {
                let acts .= lsp_acts_mut(s); acts.clear(); acts.append(v.item.actions[..]);
                let edits .= lsp_edits_mut(s); edits.clear(); edits.append(v.item.edits[..]);
                if s == 1 {
                    lsp_client::g_lsp_edit_arena_1.clear();
                    lsp_client::g_lsp_edit_arena_1.append(v.item.arena[..]);
                } else {
                    lsp_client::g_lsp_edit_arena.clear();
                    lsp_client::g_lsp_edit_arena.append(v.item.arena[..]);
                }
            } else if out.kind == LRESP_DOC_SYMBOLS || out.kind == LRESP_WS_SYMBOLS {
                let dst .= lsp_syms_mut(s); dst.clear(); dst.append(v.item.syms[..]);
            }
            return true;
        },
        _ => { return false; },
    }
}

fn send_dap_req(hub: WorkerHub&, req: const DapReq&) -> bool {
    if !hub.started { return false; }
    if req.kind == DREQ_START || req.kind == DREQ_SYNC_BPS {
        return ensure_dap_worker(hub) && channel::try_send<DapReqPacket>(hub.dap_req_ch, DapReqPacket { header: req, bps: g_dap_bps_tx[..] }) > 0;
    }
    return ensure_dap_worker(hub) && channel::try_send<DapReqPacket>(hub.dap_req_ch, DapReqPacket { header: req, .. }) > 0;
}

fn poll_dap(hub: WorkerHub&, out: DapResp&) -> bool {
    if !hub.started { return false; }
    let packet = channel::try_recv_any<DapRespPacket>(hub.dap_resp_ch);
    match packet {
        Value v => {
            out = v.item.header;
            let s = out.slot;
            if out.kind == DRESP_BPS {
                let dst .= dap_bps_rx_mut(s); dst.clear(); dst.append(v.item.bps[..]);
            } else if out.kind == DRESP_STATE {
                let fr .= dap_frames_mut(s); fr.clear(); fr.append(v.item.frames[..]);
                let vr .= dap_vars_mut(s); vr.clear(); vr.append(v.item.variables[..]);
                let ou .= dap_outs_mut(s); ou.clear(); ou.append(v.item.outputs[..]);
            }
            return true;
        },
        _ => { return false; },
    }
}

// --- Public Streaming Agent Worker Dispatchers ---

fn send_agent_stream(
    hub: WorkerHub&,
    seq: i64,
    session_id: i64,
    run_target: i32,
    harness_idx: i32,
    model_idx: i32,
    access_mode: i32,
    sandbox_level: i32,
    cli_session_id: const u8[:],
    prompt: const u8[:],
    cwd: const u8[:],
) -> bool {
    if !hub.started || hub.tid_ag < 0 { return false; }
    var req = AgentReq {
        kind: AREQ_RUN_STREAM, seq: seq, session_id: session_id,
        run_target: run_target, harness_idx: harness_idx, model_idx: model_idx,
        access_mode: access_mode, sandbox_level: sandbox_level, ..
    };
    cpy128(req.cli_session_id, cli_session_id);
    cpy256(req.cwd, cwd);
    return channel::try_send<AgentReqPacket>(hub.ag_req_ch, AgentReqPacket { header: req, prompt: prompt }) > 0;
}

fn send_automation_run(hub: WorkerHub&, seq: i64, auto_idx: i32, command: const u8[:], cwd: const u8[:]) -> bool {
    if !hub.started || hub.tid_ag < 0 { return false; }
    var req = AgentReq { kind: AREQ_RUN_AUTO, seq: seq, auto_idx: auto_idx, .. };
    cpy256(req.cwd, cwd);
    return channel::try_send<AgentReqPacket>(hub.ag_req_ch, AgentReqPacket { header: req, prompt: command }) > 0;
}

fn cancel_agent_run(hub: WorkerHub&, seq: i64) {
    if hub.started && hub.tid_ag >= 0 && seq > sync::atomic_i64_load(hub.agent_cancel_seq) {
        sync::atomic_i64_store(hub.agent_cancel_seq, seq);
    }
}

fn poll_agent(hub: WorkerHub&, out: AgentResp&) -> bool {
    if !hub.started || hub.tid_ag < 0 { return false; }
    let r, ok = channel::try_recv<AgentResp>(hub.ag_resp_ch);
    if ok <= 0 { return false; }
    out = r;
    return true;
}

// --- Public Open VSX Marketplace & Extension Host Dispatchers ---

fn send_ext_query(hub: WorkerHub&, seq: i64, query: const u8[:], filter_mode: i32, page: i64, page_size: i64 = 24) -> bool {
    if !hub.started { return false; }
    var req = ExtReq { kind: EREQ_QUERY, seq: seq, page: page, page_size: page_size, filter_mode: filter_mode, .. };
    cpy128(req.query, query);
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, .. }) > 0;
}

fn send_ext_install(hub: WorkerHub&, seq: i64, item: const open_vsx::GalleryItem&) -> bool {
    if !hub.started { return false; }
    var req = ExtReq { kind: EREQ_INSTALL, seq: seq, .. };
    req.ext_id.append(item.id[..]);
    req.version.append(item.version[..]);
    req.pub_display.append(item.publisher_display[..]);
    cpy512(req.url1, item.vsix_url[..]);
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, .. }) > 0;
}

fn send_ext_readme(hub: WorkerHub&, seq: i64, item: const open_vsx::GalleryItem&) -> bool {
    if !hub.started { return false; }
    var req = ExtReq { kind: EREQ_README, seq: seq, .. };
    req.ext_id.append(item.id[..]);
    cpy512(req.url1, item.readme_url[..]);
    cpy512(req.url2, item.changelog_url[..]);
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, .. }) > 0;
}

fn send_ext_activate(hub: WorkerHub&, seq: i64, workspace: const u8[:], ext_dir: const u8[:], ext_id: const u8[:]) -> bool {
    if !hub.started { return false; }
    if workspace.len > 256 || ext_dir.len > 512 || ext_id.len > 96 { return false; }
    var req = ExtReq { kind: EREQ_ACTIVATE, seq: seq, .. };
    cpy512(req.url1, ext_dir);
    cpy512(req.url2, workspace);
    let n = if ext_id.len > 96 { 96 } else { ext_id.len };
    if n > 0 { req.ext_id.append(ext_id[0..n]); }
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, .. }) > 0;
}

// Never turn a long language ID into the ID of an unrelated provider.
fn language_fits(size: i64) -> bool
    ensures transport_id: !result || (size >= 0 && size <= 256)
    ensures transport_complete: !(size >= 0 && size <= 256) || result
{
    return size >= 0 && size <= 256;
}

fn send_ext_format(hub: WorkerHub&, seq: i64, file_path: const u8[:], lang_name: const u8[:],
                   text: const u8[:], tab_size: i32) -> bool {
    if !hub.started { return false; }
    var req = ExtReq { kind: EREQ_FORMAT, seq: seq, tab_size: tab_size, .. };
    cpy512(req.url2, file_path);
    if !language_fits(lang_name.len) { return false; }
    req.lang_name.append(lang_name);
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, data: text }) > 0;
}

fn send_ext_exec_cmd(hub: WorkerHub&, seq: i64, cmd_id: const u8[:]) -> bool {
    if !hub.started { return false; }
    var req = ExtReq { kind: EREQ_EXEC_CMD, seq: seq, .. };
    cpy128(req.query, cmd_id);
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, .. }) > 0;
}

fn send_ext_exec_cmd_with_args(hub: WorkerHub&, seq: i64, cmd_id: const u8[:], args_json: const u8[:]) -> bool
    requires args_bounded: args_json.len <= 4096
{
    if !hub.started || args_json.len > 4096 { return false; }
    var req = ExtReq { kind: EREQ_EXEC_CMD, seq: seq, .. };
    cpy128(req.query, cmd_id);
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, data: args_json }) > 0;
}

fn send_ext_sync_doc(hub: WorkerHub&, seq: i64, event_name: const u8[:], file_path: const u8[:],
                     lang_name: const u8[:], text: const u8[:], cursor_line: i64, cursor_col: i64) -> bool {
    if !hub.started { return false; }
    var req = ExtReq { kind: EREQ_SYNC_DOC, seq: seq, page: cursor_line, page_size: cursor_col, .. };
    cpy128(req.query, event_name);
    cpy512(req.url2, file_path);
    if !language_fits(lang_name.len) { return false; }
    req.lang_name.append(lang_name);
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, data: text }) > 0;
}

fn send_ext_hover(hub: WorkerHub&, seq: i64, file_path: const u8[:], lang_name: const u8[:], line: i64, col: i64) -> bool {
    if !hub.started { return false; }
    var req = ExtReq { kind: EREQ_HOVER, seq: seq, page: line, page_size: col, .. };
    cpy512(req.url2, file_path);
    if !language_fits(lang_name.len) { return false; }
    req.lang_name.append(lang_name);
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, .. }) > 0;
}

fn send_ext_webview_msg(hub: WorkerHub&, seq: i64, wv_id: const u8[:], msg_json: const u8[:]) -> bool {
    if !hub.started { return false; }
    var req = ExtReq { kind: EREQ_WV_MSG, seq: seq, .. };
    let idn = if wv_id.len > 96 { 96 } else { wv_id.len };
    if idn > 0 { req.ext_id.append(wv_id[0..idn]); }
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, data: msg_json }) > 0;
}

// Answer an interaction surfaced by the extension host. `values_json` is an
// optional JSON array used by multi-select QuickPick responses.
fn send_ext_interaction_response(hub: WorkerHub&, seq: i64, interaction_id: i64,
                                 kind: i32, accepted: bool, index: i64,
                                 value: const u8[:], values_json: const u8[:] = "") -> bool {
    if !hub.started || interaction_id <= 0 || value.len > 512 || values_json.len > 2048 { return false; }
    var reply = exthost_bridge::ExtHostInteractionResponseWire {
        id: interaction_id, kind: kind, accepted: accepted, index: index, ..
    };
    reply.value.append(value);
    if values_json.len > 0 { reply.values_json.append(values_json); }
    return channel::try_send<exthost_bridge::ExtHostInteractionResponseWire>(hub.ext_interaction_response_ch, reply) > 0;
}

fn send_ext_fetch_tasks(hub: WorkerHub&, seq: i64) -> bool {
    if !hub.started { return false; }
    let req = ExtReq { kind: EREQ_FETCH_EXTENSION_TASKS, seq: seq, .. };
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, .. }) > 0;
}

fn send_ext_execute_task(hub: WorkerHub&, seq: i64, task_id: const u8[:]) -> bool {
    if !hub.started || task_id.len == 0 || task_id.len > 192 { return false; }
    var req = ExtReq { kind: EREQ_EXECUTE_EXTENSION_TASK, seq: seq, .. };
    req.task_id.append(task_id);
    return ensure_extension_worker(hub) && channel::try_send<ExtReqPacket>(hub.ext_req_ch, ExtReqPacket { header: req, .. }) > 0;
}

fn poll_ext(hub: WorkerHub&, out: ExtResp&) -> bool {
    if !hub.started { return false; }
    let interaction, interaction_ok = channel::try_recv<exthost_bridge::ExtHostInteractionWire>(hub.ext_interaction_ch);
    if interaction_ok > 0 {
        if interaction.kind == exthost_bridge::INTERACTION_PROGRESS {
            out = progress_response(interaction.progress);
            return true;
        }
        out = ExtResp { kind: ERESP_INTERACTION, ok: !interaction.cancelled,
            interaction_id: interaction.id, interaction_kind: interaction.kind, .. };
        cpy96(out.display_name, interaction.title[..]);
        cpy128(out.status_text, interaction.prompt[..]);
        cpy2048(out.interaction_items, interaction.items_json[..]);
        cpy1024(out.interaction_buttons, interaction.buttons_json[..]);
        cpy512(out.interaction_value, interaction.value[..]);
        return true;
    }
    let r, ok = channel::try_recv<ExtResp>(hub.ext_resp_ch);
    if ok <= 0 { return false; }
    out = r;
    return true;
}
