// KStudio Domain Layer: Multi-Agent Streaming State Machine, Tool Events,
// Automation Recipes, Wiki Docs & Markdown Code-Block Extractor (Zero I/O, SMT-Verified).

namespace agent_state;

import std;

// Agent execution lifecycle phases
const AGENT_IDLE:      i32 = 0;
const AGENT_STREAMING: i32 = 1;
const AGENT_TOOL_WAIT: i32 = 2;
const AGENT_DONE:      i32 = 3;
const AGENT_ERROR:     i32 = 4;
const AGENT_CANCELLED: i32 = 5;

// Agent lifecycle transition events
const AEV_START:  i32 = 0;
const AEV_DELTA:  i32 = 1;
const AEV_TOOL:   i32 = 2;
const AEV_DONE:   i32 = 3;
const AEV_ERROR:  i32 = 4;
const AEV_CANCEL: i32 = 5;
const AEV_RESET:  i32 = 6;

// Tool call execution status
const TOOL_RUNNING: i32 = 0;
const TOOL_DONE:    i32 = 1;
const TOOL_ERROR:   i32 = 2;

// Automation recipe kind
const AUTO_KIND_SHELL:  i32 = 0;
const AUTO_KIND_PROMPT: i32 = 1;
const AUTO_KIND_KTASK:  i32 = 2;
const AUTO_KIND_MAKE:   i32 = 3;

struct AgentToolEvent {
    session_id: i64       = 0,
    msg_idx:    i64       = -1,
    status:     i32       = TOOL_RUNNING,
    name:       u8[..48]  = "",
    target:     u8[..160] = "",
    summary:    u8[..160] = "",
}

struct AutomationRecipe {
    name:        u8[..64]  = "",
    kind:        i32       = AUTO_KIND_SHELL,
    command:     u8[..256] = "",
    last_status: i32       = 0, // 0=idle, 1=running, 2=pass, 3=fail
    last_output: u8[..256] = "",
}

struct WikiDocItem {
    title:      u8[..96]  = "",
    rel_path:   u8[..256] = "",
    size_bytes: i64       = 0,
}

struct CodeBlockSpan {
    lang:      u8[..24] = "",
    start_off: i64      = 0,
    end_off:   i64      = 0,
}

fn clamp_agent_phase(p: i32) -> i32
    ensures valid: result >= AGENT_IDLE && result <= AGENT_CANCELLED
{
    if p < AGENT_IDLE || p > AGENT_CANCELLED { return AGENT_IDLE; }
    return p;
}

fn is_agent_active(p: i32) -> bool
    ensures exact: result == (p == AGENT_STREAMING || p == AGENT_TOOL_WAIT)
{
    return p == AGENT_STREAMING || p == AGENT_TOOL_WAIT;
}

fn next_agent_phase(cur: i32, ev: i32) -> i32
    requires valid_cur: cur >= AGENT_IDLE && cur <= AGENT_CANCELLED
    requires valid_ev: ev >= AEV_START && ev <= AEV_RESET
    ensures valid_next: result >= AGENT_IDLE && result <= AGENT_CANCELLED
    ensures start_streams: !(ev == AEV_START) || result == AGENT_STREAMING
    ensures cancel_stops: !((cur == AGENT_STREAMING || cur == AGENT_TOOL_WAIT) && ev == AEV_CANCEL) || result == AGENT_CANCELLED
    ensures reset_idles: !(ev == AEV_RESET) || result == AGENT_IDLE
{
    if ev == AEV_RESET { return AGENT_IDLE; }
    if ev == AEV_START { return AGENT_STREAMING; }
    if cur == AGENT_STREAMING || cur == AGENT_TOOL_WAIT {
        if ev == AEV_DELTA { return AGENT_STREAMING; }
        if ev == AEV_TOOL { return AGENT_TOOL_WAIT; }
        if ev == AEV_DONE { return AGENT_DONE; }
        if ev == AEV_ERROR { return AGENT_ERROR; }
        if ev == AEV_CANCEL { return AGENT_CANCELLED; }
    }
    return cur;
}

fn clamp_tool_status(s: i32) -> i32
    ensures valid: result >= TOOL_RUNNING && result <= TOOL_ERROR
{
    if s < TOOL_RUNNING || s > TOOL_ERROR { return TOOL_RUNNING; }
    return s;
}

fn msg_slice_valid(off: i64, slen: i64, arena_len: i64) -> bool
    requires valid_arena: arena_len >= 0 && arena_len <= 1073741824
    requires valid_off: off >= -1 && off <= 1073741824
    requires valid_len: slen >= 0 && slen <= 1073741824
    ensures exact: result == (off >= 0 && slen > 0 && off <= arena_len && slen <= arena_len - off)
{
    return off >= 0 && slen > 0 && off <= arena_len && slen <= arena_len - off;
}

fn clamp_list_idx(idx: i64, count: i64) -> i64
    requires valid_count: count >= 0 && count <= 100000
    requires valid_idx: idx >= -100 && idx <= 100000
    ensures empty_neg1: !(count == 0) || result == -1
    ensures non_empty_bounded: !(count > 0) || (result >= 0 && result < count)
{
    if count <= 0 { return -1; }
    if idx < 0 { return 0; }
    if idx >= count { return count - 1; }
    return idx;
}

fn clamp_code_span(start_off: i64, end_off: i64, total_len: i64) -> i64
    requires valid_total: total_len >= 0 && total_len <= 1048576
    requires valid_start: start_off >= 0 && start_off <= total_len
    requires valid_end: end_off >= -1 && end_off <= 1048576
    ensures ordered: result >= start_off && result <= total_len
{
    if end_off < start_off { return start_off; }
    if end_off > total_len { return total_len; }
    return end_off;
}

// Worktree isolation lifecycle states (formally verified)
const WT_NONE:    i32 = 0;
const WT_ACTIVE:  i32 = 1;
const WT_MERGED:  i32 = 2;
const WT_REMOVED: i32 = 3;

const WEV_CREATE: i32 = 0;
const WEV_MERGE:  i32 = 1;
const WEV_REMOVE: i32 = 2;

fn next_worktree_state(cur: i32, ev: i32) -> i32
    requires valid_cur: cur >= WT_NONE && cur <= WT_REMOVED
    requires valid_ev: ev >= WEV_CREATE && ev <= WEV_REMOVE
    ensures valid_next: result >= WT_NONE && result <= WT_REMOVED
    ensures create_activates: !(cur == WT_NONE && ev == WEV_CREATE) || result == WT_ACTIVE
    ensures remove_cleans: !(ev == WEV_REMOVE && cur != WT_NONE) || result == WT_REMOVED
{
    if ev == WEV_CREATE && cur == WT_NONE { return WT_ACTIVE; }
    if ev == WEV_MERGE && cur == WT_ACTIVE { return WT_MERGED; }
    if ev == WEV_REMOVE && cur != WT_NONE { return WT_REMOVED; }
    return cur;
}

fn clamp_history_turns(total: i64, max_turns: i64) -> i64
    requires valid_total: total >= 0 && total <= 100000
    requires valid_max: max_turns >= 1 && max_turns <= 100
    ensures bounded: result >= 0 && result <= total && result <= max_turns
{
    if total <= max_turns { return total; }
    return max_turns;
}

// Extract up to 8 fenced Markdown code blocks (```lang\n...\n```) for Copy / Insert / Diff / Apply
fn extract_code_blocks(md: const u8[:], out: CodeBlockSpan[>..]&) {
    out.clear();
    var i: i64 = 0;
    while i + 2 < md.len && out.len < 8 {
        if md[i] == '`' && md[i + 1] == '`' && md[i + 2] == '`' && (i == 0 || md[i - 1] == '\n') {
            var ls = i + 3;
            var le = ls;
            while le < md.len && md[le] != '\n' && md[le] != '\r' { le += 1; }
            var body_s = le;
            if body_s < md.len && md[body_s] == '\r' { body_s += 1; }
            if body_s < md.len && md[body_s] == '\n' { body_s += 1; }
            var j = body_s;
            var found_end: i64 = -1;
            while j + 2 < md.len {
                if md[j] == '`' && md[j + 1] == '`' && md[j + 2] == '`' && (j == body_s || md[j - 1] == '\n') {
                    found_end = j;
                    break;
                }
                j += 1;
            }
            if found_end >= body_s {
                var body_e = found_end;
                if body_e > body_s && md[body_e - 1] == '\n' { body_e -= 1; }
                if body_e > body_s && md[body_e - 1] == '\r' { body_e -= 1; }
                var sp = CodeBlockSpan { start_off: body_s, end_off: body_e, .. };
                let lraw = trim(md[ls..le]);
                let ln = if lraw.len > 24 { 24 } else { lraw.len };
                if ln > 0 { sp.lang.append(lraw[0..ln]); }
                out.push(sp);
                i = found_end + 3;
                continue;
            } else {
                break;
            }
        }
        i += 1;
    }
}
