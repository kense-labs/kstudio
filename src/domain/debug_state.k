// KStudio Domain Layer: Pure-K DAP Debugger State Machine & Breakpoint/Frame Safety Invariants.
// Zero I/O, standalone formally verified by `k verify --solver builtin --stats`.

namespace debug_state;

import std;

// DAP Session Lifecycle States
const DBG_IDLE:       i32 = 0;
const DBG_LAUNCHING:  i32 = 1;
const DBG_RUNNING:    i32 = 2;
const DBG_PAUSED:     i32 = 3;
const DBG_TERMINATED: i32 = 4;

// DAP Session Events
const DBGEV_LAUNCH:      i32 = 1;
const DBGEV_CONFIG_DONE: i32 = 2;
const DBGEV_STOPPED:     i32 = 3;
const DBGEV_CONTINUED:   i32 = 4;
const DBGEV_TERMINATED:  i32 = 5;
const DBGEV_RESET:       i32 = 6;

// Breakpoint Verification States
const BP_PENDING:    i32 = 0;
const BP_VERIFIED:   i32 = 1;
const BP_UNVERIFIED: i32 = 2;

const MAX_STACK_FRAMES: i64 = 256;
const MAX_WATCH_ITEMS:  i64 = 64;

fn clamp_dbg_state(s: i32) -> i32
    ensures valid: result >= DBG_IDLE && result <= DBG_TERMINATED
{
    if s < DBG_IDLE { return DBG_IDLE; }
    if s > DBG_TERMINATED { return DBG_TERMINATED; }
    return s;
}

fn is_session_active(s: i32) -> bool
    requires valid: s >= DBG_IDLE && s <= DBG_TERMINATED
    ensures exact: result == (s == DBG_LAUNCHING || s == DBG_RUNNING || s == DBG_PAUSED)
{
    return s == DBG_LAUNCHING || s == DBG_RUNNING || s == DBG_PAUSED;
}

fn can_step(s: i32) -> bool
    requires valid: s >= DBG_IDLE && s <= DBG_TERMINATED
    ensures paused_only: result == (s == DBG_PAUSED)
{
    return s == DBG_PAUSED;
}

fn transition_dbg_state(cur: i32, ev: i32) -> i32
    requires valid_cur: cur >= DBG_IDLE && cur <= DBG_TERMINATED
    requires valid_ev: ev >= DBGEV_LAUNCH && ev <= DBGEV_RESET
    ensures valid_out: result >= DBG_IDLE && result <= DBG_TERMINATED
    ensures reset_idle: !(ev == DBGEV_RESET) || result == DBG_IDLE
    ensures term_ends: !(ev == DBGEV_TERMINATED) || result == DBG_TERMINATED
    ensures launch_from_idle: !(cur == DBG_IDLE && ev == DBGEV_LAUNCH) || result == DBG_LAUNCHING
    ensures stop_pauses: !((cur == DBG_LAUNCHING || cur == DBG_RUNNING) && ev == DBGEV_STOPPED) || result == DBG_PAUSED
    ensures cont_runs: !(cur == DBG_PAUSED && ev == DBGEV_CONTINUED) || result == DBG_RUNNING
{
    if ev == DBGEV_RESET { return DBG_IDLE; }
    if ev == DBGEV_TERMINATED { return DBG_TERMINATED; }
    if cur == DBG_IDLE {
        if ev == DBGEV_LAUNCH { return DBG_LAUNCHING; }
        return DBG_IDLE;
    }
    if cur == DBG_LAUNCHING {
        if ev == DBGEV_CONFIG_DONE { return DBG_RUNNING; }
        if ev == DBGEV_STOPPED { return DBG_PAUSED; }
        return DBG_LAUNCHING;
    }
    if cur == DBG_RUNNING {
        if ev == DBGEV_STOPPED { return DBG_PAUSED; }
        return DBG_RUNNING;
    }
    if cur == DBG_PAUSED {
        if ev == DBGEV_CONTINUED { return DBG_RUNNING; }
        if ev == DBGEV_STOPPED { return DBG_PAUSED; }
        return DBG_PAUSED;
    }
    if ev == DBGEV_LAUNCH { return DBG_LAUNCHING; }
    return DBG_TERMINATED;
}

fn bp_status_from_adapter(verified: bool) -> i32
    ensures valid: result == BP_VERIFIED || result == BP_UNVERIFIED
    ensures exact: (result == BP_VERIFIED) == verified
{
    if verified { return BP_VERIFIED; }
    return BP_UNVERIFIED;
}

fn clamp_stack_frame(idx: i64, frame_count: i64) -> i64
    requires valid: frame_count >= 0 && frame_count <= MAX_STACK_FRAMES && idx >= -100 && idx <= MAX_STACK_FRAMES
    ensures empty_neg1: !(frame_count == 0) || result == -1
    ensures non_empty_bounded: !(frame_count > 0) || (result >= 0 && result < frame_count)
{
    if frame_count <= 0 { return -1; }
    if idx < 0 { return 0; }
    if idx >= frame_count { return frame_count - 1; }
    return idx;
}

fn clamp_bp_line(line: i64) -> i64
    requires valid: line >= -1000 && line <= 1000000
    ensures positive: result >= 1 && result <= 1000000
{
    if line < 1 { return 1; }
    return line;
}

fn clamp_var_depth(depth: i32) -> i32
    requires valid: depth >= -10 && depth <= 100
    ensures bounded: result >= 0 && result <= 6
{
    if depth < 0 { return 0; }
    if depth > 6 { return 6; }
    return depth;
}
