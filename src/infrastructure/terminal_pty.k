// KStudio Infrastructure Layer: Pure-K Interactive Terminal Engine.
// Uses thread-safe POSIX `openpty` + `posix_spawn` on macOS/Linux and a
// redirected Win32 pipe process on Windows. The shared path has non-blocking
// polling and pure-K ANSI SGR/CSI scrollback parsing. Windows intentionally
// does not claim ConPTY console-device semantics.

namespace terminal_pty;

import std;
import src.domain.profile_catalog;
import src.domain.resource_opener;
import ffi;
import os;
import src.domain.ide_state;
import src.domain.text_buffer;
import src.infrastructure.stdio_proc;

// Verified macOS ARM64/x86_64 POSIX constants (from macOS SDK headers)
const F_GETFL:             i32 = 3;
const F_SETFL:             i32 = 4;
const O_NONBLOCK:          i32 = 4;
const TIOCSWINSZ_DARWIN:   u64 = 0x80087467;
const TIOCSWINSZ_LINUX:    u64 = 0x5414;
const POSIX_SPAWN_SETSID:  i16 = 0x0400;
const POSIX_SPAWN_CLOEXEC_DEFAULT: i16 = 0x4000;
const WNOHANG:             i32 = 1;
const SIGHUP:              i32 = 1;
const SIGINT:              i32 = 2;
const SIGKILL:             i32 = 9;
const SIGTERM:             i32 = 15;

const MAX_TERM_LINES: i64 = 2000;
const MAX_TERM_COLS:  i64 = 320;
const MAX_LINE_RUNS:  i64 = 24;

// ANSI foreground color index (0 = default theme ink, 1..8 = standard/bright colors)
const ANSI_DEFAULT: i32 = 0;
const ANSI_RED:     i32 = 1;
const ANSI_GREEN:   i32 = 2;
const ANSI_YELLOW:  i32 = 3;
const ANSI_BLUE:    i32 = 4;
const ANSI_MAGENTA: i32 = 5;
const ANSI_CYAN:    i32 = 6;
const ANSI_MUTED:   i32 = 7;

// Per-span style bitflags
const STYLE_BOLD:      u8 = 1;
const STYLE_DIM:       u8 = 2;
const STYLE_ITALIC:    u8 = 4;
const STYLE_UNDERLINE: u8 = 8;
const STYLE_INVERSE:   u8 = 16;

struct WinSize {
    ws_row:    u16 = 24,
    ws_col:    u16 = 80,
    ws_xpixel: u16 = 0,
    ws_ypixel: u16 = 0,
}

extern ptr fn call_i32_5u(fp: u64, a: u64, b: u64, c: u64, d: u64, e: u64) -> i32;
extern ptr fn call_i32_1i(fp: u64, a: i32) -> i32;
extern ptr fn call_i64_i_u_u(fp: u64, fd: i32, buf: u64, cnt: u64) -> i64;
extern ptr fn call_i32_3i(fp: u64, a: i32, b: i32, c: i32) -> i32;
extern ptr fn call_i32_i_u_u(fp: u64, a: i32, b: u64, c: u64) -> i32;
extern ptr fn call_i32_2i(fp: u64, a: i32, b: i32) -> i32;
extern ptr fn call_i32_i_u_i(fp: u64, a: i32, b: u64, c: i32) -> i32;
extern ptr fn call_i32_1u(fp: u64, a: u64) -> i32;
extern ptr fn call_i32_u_2i(fp: u64, a: u64, b: i32, c: i32) -> i32;
extern ptr fn call_i32_u_i(fp: u64, a: u64, b: i32) -> i32;
extern ptr fn call_i32_2u(fp: u64, a: u64, b: u64) -> i32;
extern ptr fn call_i32_u_s(fp: u64, a: u64, b: i16) -> i32;
extern ptr fn call_i32_6u(fp: u64, a: u64, b: u64, c: u64, d: u64, e: u64, f: u64) -> i32;
extern ptr fn call_i32_u_u_i(fp: u64, a: u64, b: u32, c: i32) -> i32;
extern ptr fn call_u64_0(fp: u64) -> u64;
extern ptr fn call_u64_1i(fp: u64, a: i32) -> u64;

struct PtyApi {
    loaded:        bool = false,
    fn_openpty:    u64  = 0,
    fn_ptsname:    u64  = 0,
    fn_close:      u64  = 0,
    fn_read:       u64  = 0,
    fn_write:      u64  = 0,
    fn_fcntl:      u64  = 0,
    fn_ioctl:      u64  = 0,
    fn_poll:       u64  = 0,
    fn_kill:       u64  = 0,
    fn_waitpid:    u64  = 0,
    fn_fa_init:    u64  = 0,
    fn_fa_destroy: u64  = 0,
    fn_fa_dup2:    u64  = 0,
    fn_fa_close:   u64  = 0,
    fn_fa_chdir:   u64  = 0,
    fn_attr_init:  u64  = 0,
    fn_attr_dest:  u64  = 0,
    fn_attr_flags: u64  = 0,
    fn_spawn:      u64  = 0,
    fn_environ:    u64  = 0,
}

var g_api = PtyApi { .. };

fn posix_library() -> u64 {
    var name: u8[>..] = [];
    var os_name: u8[>..] = [];
    if host_os(os_name) && os_name[..] == "linux" { name.append("libc.so.6"); }
    else if host_os(os_name) && (os_name[..] == "windows" || os_name[..] == "win32") { name.append("msvcrt.dll"); }
    else { name.append("/usr/lib/libSystem.B.dylib"); }
    return ffi::dlopen(name[..]);
}

fn pty_library() -> u64 {
    var os_name: u8[>..] = [];
    if host_os(os_name) && os_name[..] == "linux" { return ffi::dlopen("libutil.so.1"); }
    return posix_library();
}

fn is_linux_host() -> bool {
    var os_name: u8[>..] = [];
    return host_os(os_name) && os_name[..] == "linux";
}

fn ensure_pty_api() -> bool {
    if g_api.loaded { return g_api.fn_openpty != 0 && g_api.fn_spawn != 0; }
    g_api.loaded = true;
    let lib = posix_library();
    let pty = pty_library();
    if lib == 0 || pty == 0 { return false; }
    g_api.fn_openpty    = ffi::dlsym(pty, "openpty");
    g_api.fn_ptsname    = ffi::dlsym(pty, "ptsname");
    g_api.fn_close      = ffi::dlsym(lib, "close");
    g_api.fn_read       = ffi::dlsym(lib, "read");
    g_api.fn_write      = ffi::dlsym(lib, "write");
    g_api.fn_fcntl      = ffi::dlsym(lib, "fcntl");
    g_api.fn_ioctl      = ffi::dlsym(lib, "ioctl");
    g_api.fn_poll       = ffi::dlsym(lib, "poll");
    g_api.fn_kill       = ffi::dlsym(lib, "kill");
    g_api.fn_waitpid    = ffi::dlsym(lib, "waitpid");
    g_api.fn_fa_init    = ffi::dlsym(lib, "posix_spawn_file_actions_init");
    g_api.fn_fa_destroy = ffi::dlsym(lib, "posix_spawn_file_actions_destroy");
    g_api.fn_fa_dup2    = ffi::dlsym(lib, "posix_spawn_file_actions_adddup2");
    g_api.fn_fa_close   = ffi::dlsym(lib, "posix_spawn_file_actions_addclose");
    g_api.fn_fa_chdir   = ffi::dlsym(lib, "posix_spawn_file_actions_addchdir_np");
    g_api.fn_attr_init  = ffi::dlsym(lib, "posix_spawnattr_init");
    g_api.fn_attr_dest  = ffi::dlsym(lib, "posix_spawnattr_destroy");
    g_api.fn_attr_flags = ffi::dlsym(lib, "posix_spawnattr_setflags");
    g_api.fn_spawn      = ffi::dlsym(lib, "posix_spawn");
    g_api.fn_environ    = ffi::dlsym(lib, "_NSGetEnviron");
    return g_api.fn_openpty != 0 && g_api.fn_spawn != 0;
}

struct TermRun {
    start: u16 = 0, // byte start in TermLine.text
    end:   u16 = 0, // byte end in TermLine.text
    fg:    u32 = 0, // 0 = default, 0x01RRGGBB = TrueColor/256, 0x0200000X = ANSI_X
    bg:    u32 = 0, // 0 = default, 0x01RRGGBB = TrueColor/256, 0x0200000X = ANSI_X
    flags: u8  = 0, // STYLE_* bitmask
}

struct TermLine {
    text:     u8[..320]      = "",
    color:    i32            = ANSI_DEFAULT,
    rgb:      u32            = 0, // 0 = ANSI index, 0x01RRGGBB = 256-color / 24-bit TrueColor
    bold:     bool           = false,
    rev:      bool           = false,
    run_len:  i32            = 0,
    runs:     TermRun[24]    = [TermRun { .. }; 24],
}

struct TermSession {
    id:              i64       = 0,
    content_version: i64       = 0,
    is_task:         bool      = false,
    slot:            i32       = -1,
    title:           u8[..48]  = "zsh",
    cwd:             u8[..256] = "",
    slave_tty:       u8[..64]  = "",
    master_fd:       i32       = -1,
    pid:             i32       = -1,
    alive:           bool      = false,
    // Windows uses the shared pure-K stdio transport because Win32 has no
    // POSIX PTY.  The POSIX fields above remain the canonical openpty path.
    win_proc:        stdio_proc::StdioProc = stdio_proc::StdioProc { .. },
    cols:            i64       = 80,
    rows:            i64       = 18,
    cur_color:       i32       = ANSI_DEFAULT,
    cur_rgb:         u32       = 0,
    cur_bg_rgb:      u32       = 0,
    cur_flags:       u8        = 0,
    cur_bold:        bool      = false,
    cur_rev:         bool      = false,
    esc_state:       i32       = 0, // 0=normal, 1=ESC, 2=CSI, 3=OSC, 4=OSC_ESC
    csi_buf:         u8[..48]  = "",
    osc_buf:         u8[..256] = "",
    utf8_carry:      u8[4]     = [0; 4],
    utf8_len:        i32       = 0,
    utf8_need:       i32       = 0,
    cursor_row:      i64       = 0,
    cursor_col:      i64       = 0,
    saved_row:       i64       = 0,
    saved_col:       i64       = 0,
    main_saved_row:  i64       = 0,
    main_saved_col:  i64       = 0,
    alt_screen:      bool      = false,
    bracketed_paste: bool      = false,
    decckm:          bool      = false,
    cursor_visible:  bool      = true,
    mouse_mode:      i32       = 0,
    last_exit_code:  i32       = 0,
    osc133_has_status: bool    = false,
    osc133_cmd_running: bool   = false,
    osc133_prompt_row: i64     = -1,
    osc133_last_done_row: i64  = -1,
    scroll_r_top:    i64       = 0,
    scroll_r_bot:    i64       = 17,
    scroll_offset:   i64       = 0, // lines scrolled UP into scrollback (0 = live bottom)
    scroll_top:      i64       = 0,
    follow_tail:     bool      = true,
    sel_active:      bool      = false,
    sel_r0:          i64       = 0,
    sel_c0:          i64       = 0,
    sel_r1:          i64       = 0,
    sel_c1:          i64       = 0,
}

fn is_windows_host() -> bool {
    var os_name: u8[>..] = [];
    return host_os(os_name) && (os_name[..] == "windows" || os_name[..] == "win32");
}

// 6 pre-allocated terminal slots: scrollback ring + 2D main screen grid + 2D alternate screen grid
var g_slot_used: bool[6] = [false; 6];
var g_lines_0: TermLine[>..] = [];
var g_lines_1: TermLine[>..] = [];
var g_lines_2: TermLine[>..] = [];
var g_lines_3: TermLine[>..] = [];
var g_lines_4: TermLine[>..] = [];
var g_lines_5: TermLine[>..] = [];
var g_grid_0:  TermLine[>..] = [];
var g_grid_1:  TermLine[>..] = [];
var g_grid_2:  TermLine[>..] = [];
var g_grid_3:  TermLine[>..] = [];
var g_grid_4:  TermLine[>..] = [];
var g_grid_5:  TermLine[>..] = [];
var g_alt_0:   TermLine[>..] = [];
var g_alt_1:   TermLine[>..] = [];
var g_alt_2:   TermLine[>..] = [];
var g_alt_3:   TermLine[>..] = [];
var g_alt_4:   TermLine[>..] = [];
var g_alt_5:   TermLine[>..] = [];

fn alloc_slot() -> i32 {
    for i in 0..6 {
        if !g_slot_used[i] {
            g_slot_used[i] = true;
            return i as! i32;
        }
    }
    return -1;
}

fn slot_lines_mut(slot: i32) -> TermLine[>..]& {
    if slot == 1 { return g_lines_1; }
    if slot == 2 { return g_lines_2; }
    if slot == 3 { return g_lines_3; }
    if slot == 4 { return g_lines_4; }
    if slot == 5 { return g_lines_5; }
    return g_lines_0;
}

fn slot_grid_mut(slot: i32) -> TermLine[>..]& {
    if slot == 1 { return g_grid_1; }
    if slot == 2 { return g_grid_2; }
    if slot == 3 { return g_grid_3; }
    if slot == 4 { return g_grid_4; }
    if slot == 5 { return g_grid_5; }
    return g_grid_0;
}

fn slot_alt_mut(slot: i32) -> TermLine[>..]& {
    if slot == 1 { return g_alt_1; }
    if slot == 2 { return g_alt_2; }
    if slot == 3 { return g_alt_3; }
    if slot == 4 { return g_alt_4; }
    if slot == 5 { return g_alt_5; }
    return g_alt_0;
}

fn active_grid_mut(t: const TermSession&) -> TermLine[>..]& {
    if t.alt_screen { return slot_alt_mut(t.slot); }
    return slot_grid_mut(t.slot);
}

fn free_slot(slot: i32) {
    if slot >= 0 && slot < 6 {
        g_slot_used[slot] = false;
        slot_lines_mut(slot).clear();
        slot_grid_mut(slot).clear();
        slot_alt_mut(slot).clear();
    }
}

fn ensure_grids(t: TermSession&) {
    if t.slot < 0 { t.slot = alloc_slot(); if t.slot < 0 { return; } }
    let r = ide_state::clamp_term_rows(t.rows);
    t.rows = r;
    t.cols = ide_state::clamp_term_cols(t.cols);
    let mg .= slot_grid_mut(t.slot);
    while mg.len < r { mg.push(TermLine { .. }); }
    if mg.len > r { mg.resize(r); }
    let ag .= slot_alt_mut(t.slot);
    while ag.len < r { ag.push(TermLine { .. }); }
    if ag.len > r { ag.resize(r); }
    if t.scroll_r_bot <= 0 || t.scroll_r_bot >= r { t.scroll_r_bot = r - 1; }
    if t.scroll_r_top < 0 || t.scroll_r_top >= t.scroll_r_bot { t.scroll_r_top = 0; }
    if t.cursor_row < 0 { t.cursor_row = 0; }
    if t.cursor_row >= r { t.cursor_row = r - 1; }
    if t.cursor_col < 0 { t.cursor_col = 0; }
    if t.cursor_col >= t.cols { t.cursor_col = t.cols - 1; }
}

fn main_used_rows(t: const TermSession&) -> i64 {
    if t.slot < 0 || t.slot >= 6 { return 0; }
    let g .= slot_grid_mut(t.slot);
    var used = t.cursor_row + 1;
    var r = g.len - 1;
    while r >= used {
        if g[r].text.len > 0 { used = r + 1; break; }
        r -= 1;
    }
    if used > g.len { used = g.len; }
    return used;
}

fn line_count(t: const TermSession&) -> i64 {
    if t.slot < 0 || t.slot >= 6 { return 0; }
    if t.alt_screen { return slot_alt_mut(t.slot).len; }
    return slot_lines_mut(t.slot).len + main_used_rows(t);
}

fn get_line(t: const TermSession&, idx: i64) -> TermLine {
    if t.slot < 0 || t.slot >= 6 || idx < 0 { return TermLine { .. }; }
    if t.alt_screen {
        let ag .= slot_alt_mut(t.slot);
        if idx < ag.len { return ag[idx]; }
        return TermLine { .. };
    }
    let sb .= slot_lines_mut(t.slot);
    if idx < sb.len { return sb[idx]; }
    let gi = idx - sb.len;
    let mg .= slot_grid_mut(t.slot);
    if gi >= 0 && gi < mg.len { return mg[gi]; }
    return TermLine { .. };
}

fn scroll_history(t: TermSession&, delta: i64) {
    if t.alt_screen || t.slot < 0 { t.scroll_offset = 0; return; }
    let max_off = slot_lines_mut(t.slot).len;
    var next = t.scroll_offset + delta;
    if next < 0 { next = 0; }
    if next > max_off { next = max_off; }
    t.scroll_offset = next;
    t.follow_tail = (next == 0);
}

fn cstr_buf(s: const u8[:], out: u8[>..]&) {
    out.clear();
    out.append(s);
    out.push(0);
}

fn push_scrollback(t: TermSession&, ln: TermLine) {
    if t.slot < 0 || t.alt_screen { return; }
    let sb .= slot_lines_mut(t.slot);
    if sb.len >= MAX_TERM_LINES {
        let drop: i64 = 250;
        let rem = sb.len - drop;
        for i in rem { sb[i] = sb[i + drop]; }
        sb.resize(rem);
    }
    sb.push(ln);
}

fn scroll_region_up(t: TermSession&, top: i64, bot: i64, count: i64) {
    if t.slot < 0 || count <= 0 { return; }
    let g .= active_grid_mut(t);
    let rtop = if top < 0 { 0 } else if top >= g.len { g.len - 1 } else { top };
    let rbot = if bot < rtop { rtop } else if bot >= g.len { g.len - 1 } else { bot };
    let steps = if count > (rbot - rtop + 1) { rbot - rtop + 1 } else { count };
    for _ in steps {
        if !t.alt_screen && rtop == 0 && rbot == g.len - 1 {
            push_scrollback(t, g[0]);
        }
        var r = rtop;
        while r < rbot {
            g[r] = g[r + 1];
            r += 1;
        }
        g[rbot] = TermLine { .. };
    }
}

fn scroll_region_down(t: TermSession&, top: i64, bot: i64, count: i64) {
    if t.slot < 0 || count <= 0 { return; }
    let g .= active_grid_mut(t);
    let rtop = if top < 0 { 0 } else if top >= g.len { g.len - 1 } else { top };
    let rbot = if bot < rtop { rtop } else if bot >= g.len { g.len - 1 } else { bot };
    let steps = if count > (rbot - rtop + 1) { rbot - rtop + 1 } else { count };
    for _ in steps {
        var r = rbot;
        while r > rtop {
            g[r] = g[r - 1];
            r -= 1;
        }
        g[rtop] = TermLine { .. };
    }
}

fn line_feed(t: TermSession&) {
    if t.cursor_row == t.scroll_r_bot {
        scroll_region_up(t, t.scroll_r_top, t.scroll_r_bot, 1);
    } else if t.cursor_row + 1 < t.rows {
        t.cursor_row += 1;
    }
}

fn xterm256_to_rgb(idx: i64) -> u32 {
    if idx < 0 || idx > 255 { return 0; }
    if idx < 16 {
        if idx == 0 { return 0x0118181B; }
        if idx == 1 { return 0x01EF4444; }
        if idx == 2 { return 0x0122C55E; }
        if idx == 3 { return 0x01F59E0B; }
        if idx == 4 { return 0x013B82F6; }
        if idx == 5 { return 0x01A855F7; }
        if idx == 6 { return 0x0106B6D4; }
        if idx == 7 { return 0x01E4E4E7; }
        if idx == 8 { return 0x0171717A; }
        if idx == 9 { return 0x01F87171; }
        if idx == 10 { return 0x014ADE80; }
        if idx == 11 { return 0x01FBBF24; }
        if idx == 12 { return 0x0160A5FA; }
        if idx == 13 { return 0x01C084FC; }
        if idx == 14 { return 0x0122D3EE; }
        return 0x01FFFFFF;
    }
    if idx >= 232 {
        let g = (8 + (idx - 232) * 10) as! u32;
        return 0x01000000 | (g << 16) | (g << 8) | g;
    }
    let c = idx - 16;
    let r6 = c / 36;
    let g6 = (c / 6) % 6;
    let b6 = c % 6;
    let rv: u32 = if r6 == 0 { 0 } else { (55 + r6 * 40) as! u32 };
    let gv: u32 = if g6 == 0 { 0 } else { (55 + g6 * 40) as! u32 };
    let bv: u32 = if b6 == 0 { 0 } else { (55 + b6 * 40) as! u32 };
    return 0x01000000 | (rv << 16) | (gv << 8) | bv;
}

fn parse_csi_params(params: const u8[:], out: i64[16]&) -> i64 {
    var cnt: i64 = 0;
    if params.len == 0 { return 0; }
    var pos: i64 = 0;
    while pos <= params.len && cnt < 16 {
        var end = pos;
        while end < params.len && params[end] != ';' { end += 1; }
        let v, ok = parse_int(params[pos..end]);
        out[cnt] = if ok { v } else { 0 };
        cnt += 1;
        pos = end + 1;
    }
    return cnt;
}

fn cur_fg_packed(t: const TermSession&) -> u32 {
    if t.cur_rgb != 0 { return t.cur_rgb; }
    if t.cur_color != ANSI_DEFAULT { return 0x02000000 | (t.cur_color as! u32); }
    return 0;
}

fn record_line_run(ln: TermLine&, b_start: i64, b_end: i64, fg: u32, bg: u32, flags: u8) {
    if b_end <= b_start || b_start < 0 || b_end > MAX_TERM_COLS { return; }
    // Coalesce with trailing run if contiguous and identical style
    if ln.run_len > 0 {
        let last = ln.run_len - 1;
        let last_end: i64 = ln.runs[last].end;
        let last_start: i64 = ln.runs[last].start;
        if last_end == b_start &&
           ln.runs[last].fg == fg && ln.runs[last].bg == bg && ln.runs[last].flags == flags {
            ln.runs[last].end = b_end as! u16;
            return;
        }
        // If overwriting earlier bytes, truncate or append cleanly
        if last_end > b_start && last_start <= b_start &&
           ln.runs[last].fg == fg && ln.runs[last].bg == bg && ln.runs[last].flags == flags {
            if b_end > last_end { ln.runs[last].end = b_end as! u16; }
            return;
        }
    }
    if ln.run_len < MAX_LINE_RUNS {
        let idx = ln.run_len;
        ln.runs[idx] = TermRun {
            start: b_start as! u16,
            end:   b_end as! u16,
            fg:    fg,
            bg:    bg,
            flags: flags,
        };
        ln.run_len = idx + 1;
    } else {
        ln.runs[MAX_LINE_RUNS - 1].end = b_end as! u16;
    }
}

fn splice_line_runs(ln: TermLine&, old_b0: i64, old_b1: i64, new_len: i64, fg: u32, bg: u32, flags: u8) {
    let delta: i64 = new_len - (old_b1 - old_b0);
    var out_runs: TermRun[32] = [TermRun { .. }; 32];
    var out_n: i32 = 0;
    var inserted = false;
    for i in ln.run_len {
        let r = ln.runs[i];
        let rs: i64 = r.start;
        let re: i64 = r.end;
        // Left piece completely before splice
        if rs < old_b0 {
            let le = if re < old_b0 { re } else { old_b0 };
            if le > rs && out_n < MAX_LINE_RUNS {
                out_runs[out_n] = TermRun { start: rs as! u16, end: le as! u16, fg: r.fg, bg: r.bg, flags: r.flags };
                out_n += 1;
            }
        }
        // Insert new styled span once we reach or pass old_b0
        if !inserted && re >= old_b0 {
            if new_len > 0 && out_n < MAX_LINE_RUNS {
                let ns = old_b0;
                let ne = old_b0 + new_len;
                if out_n > 0 && out_runs[out_n - 1].end == ns &&
                   out_runs[out_n - 1].fg == fg && out_runs[out_n - 1].bg == bg && out_runs[out_n - 1].flags == flags {
                    out_runs[out_n - 1].end = ne as! u16;
                } else {
                    out_runs[out_n] = TermRun { start: ns as! u16, end: ne as! u16, fg: fg, bg: bg, flags: flags };
                    out_n += 1;
                }
            }
            inserted = true;
        }
        // Right piece completely after splice, shifted by delta
        if re > old_b1 {
            let rr_s = (if rs > old_b1 { rs } else { old_b1 }) + delta;
            let rr_e = re + delta;
            if rr_e > rr_s && rr_s >= 0 && rr_e <= MAX_TERM_COLS && out_n < MAX_LINE_RUNS {
                if out_n > 0 && out_runs[out_n - 1].end == rr_s &&
                   out_runs[out_n - 1].fg == r.fg && out_runs[out_n - 1].bg == r.bg && out_runs[out_n - 1].flags == r.flags {
                    out_runs[out_n - 1].end = rr_e as! u16;
                } else {
                    out_runs[out_n] = TermRun { start: rr_s as! u16, end: rr_e as! u16, fg: r.fg, bg: r.bg, flags: r.flags };
                    out_n += 1;
                }
            }
        }
    }
    if !inserted && new_len > 0 && out_n < MAX_LINE_RUNS {
        let ns = old_b0;
        let ne = old_b0 + new_len;
        if out_n > 0 && out_runs[out_n - 1].end == ns &&
           out_runs[out_n - 1].fg == fg && out_runs[out_n - 1].bg == bg && out_runs[out_n - 1].flags == flags {
            out_runs[out_n - 1].end = ne as! u16;
        } else {
            out_runs[out_n] = TermRun { start: ns as! u16, end: ne as! u16, fg: fg, bg: bg, flags: flags };
            out_n += 1;
        }
    }
    ln.run_len = out_n;
    for i in out_n { ln.runs[i] = out_runs[i]; }
}

fn trim_runs_to(ln: TermLine&, max_bytes: i64) {
    var keep: i32 = 0;
    for i in ln.run_len {
        let s: i64 = ln.runs[i].start;
        if s >= max_bytes { break; }
        var r = ln.runs[i];
        let re: i64 = r.end;
        if re > max_bytes { r.end = max_bytes as! u16; }
        if r.end > r.start {
            ln.runs[keep] = r;
            keep += 1;
        }
    }
    ln.run_len = keep;
}

fn is_wide_cp(cp: u32) -> bool {
    // East Asian Wide / Fullwidth + CJK Unified Ideographs + common Emoji ranges
    return (cp >= 0x1100 && cp <= 0x115F) ||
           (cp >= 0x2E80 && cp <= 0xA4CF) ||
           (cp >= 0xAC00 && cp <= 0xD7A3) ||
           (cp >= 0xF900 && cp <= 0xFAFF) ||
           (cp >= 0xFE10 && cp <= 0xFE6F) ||
           (cp >= 0xFF00 && cp <= 0xFF60) ||
           (cp >= 0x1F300 && cp <= 0x1FAFF) ||
           (cp >= 0x20000 && cp <= 0x2FFFD);
}

fn decode_utf8_cp(bytes: const u8[:]) -> u32 {
    if bytes.len == 0 { return 0; }
    let b0 = bytes[0] as u32;
    if b0 < 0x80 { return b0; }
    if bytes.len >= 2 && (b0 & 0xE0) == 0xC0 {
        return ((b0 & 0x1F) << 6) | ((bytes[1] as u32) & 0x3F);
    }
    if bytes.len >= 3 && (b0 & 0xF0) == 0xE0 {
        return ((b0 & 0x0F) << 12) | (((bytes[1] as u32) & 0x3F) << 6) | ((bytes[2] as u32) & 0x3F);
    }
    if bytes.len >= 4 && (b0 & 0xF8) == 0xF0 {
        return ((b0 & 0x07) << 18) | (((bytes[1] as u32) & 0x3F) << 12) |
               (((bytes[2] as u32) & 0x3F) << 6) | ((bytes[3] as u32) & 0x3F);
    }
    return 0xFFFD;
}

fn utf8_seq_len(b: u8) -> i64 {
    if b < 0x80 { return 1; }
    if (b & 0xE0) == 0xC0 { return 2; }
    if (b & 0xF0) == 0xE0 { return 3; }
    if (b & 0xF8) == 0xF0 { return 4; }
    return 1;
}

// Map a terminal display column (`target_col`) to UTF-8 byte offset and current column count.
// Returns (byte_off, reached_col). If line ends before target_col, byte_off == line.len and reached_col < target_col.
fn col_to_byte_off(line: const u8[:], target_col: i64) -> i64, i64 {
    var bi: i64 = 0;
    var col: i64 = 0;
    while bi < line.len && col < target_col {
        var slen = utf8_seq_len(line[bi]);
        if bi + slen > line.len { slen = line.len - bi; }
        let cp = decode_utf8_cp(line[bi..bi + slen]);
        let w: i64 = if is_wide_cp(cp) { 2 } else { 1 };
        if col + w > target_col { break; }
        col += w;
        bi += slen;
    }
    return bi, col;
}

fn hex_val(b: u8) -> i32 {
    if b >= '0' && b <= '9' { return (b - '0') as! i32; }
    if b >= 'a' && b <= 'f' { return (b - 'a' + 10) as! i32; }
    if b >= 'A' && b <= 'F' { return (b - 'A' + 10) as! i32; }
    return -1;
}

fn handle_osc(t: TermSession&) {
    let raw = t.osc_buf[..];
    let semi = find(raw, ";");
    if semi <= 0 || semi + 1 >= raw.len { return; }
    let code_str = raw[0..semi];
    let payload = raw[semi + 1..raw.len];
    // OSC 0 / 2: Set window/tab title (extract clean trailing path segment before 48B cap!)
    if code_str == "0" || code_str == "2" {
        var clean = trim(payload);
        while clean.len > 1 && clean[clean.len - 1] == '/' {
            clean = clean[0..(clean.len - 1)];
        }
        if clean.len > 0 {
            var last_sl: i64 = -1;
            var has_sep = false;
            for ci in clean.len {
                if clean[ci] == '/' && ci + 1 < clean.len { last_sl = ci; }
                if clean[ci] == ':' || clean[ci] == '/' { has_sep = true; }
            }
            let base = if has_sep && last_sl >= 0 { clean[(last_sl + 1)..clean.len] } else { clean };
            t.title.clear();
            let n = if base.len > 48 { 48 } else { base.len };
            t.title.append(base[0..n]);
        }
        return;
    }
    // OSC 133: FinalTerm / VS Code Shell Integration (`133;A` prompt, `B` cmd start, `C` exec, `D;<exit>` done)
    if code_str == "133" && payload.len > 0 {
        let tag = payload[0];
        if tag == 'A' {
            t.osc133_prompt_row = t.cursor_row;
            t.osc133_cmd_running = false;
        } else if tag == 'C' {
            t.osc133_cmd_running = true;
        } else if tag == 'D' {
            t.osc133_cmd_running = false;
            t.osc133_has_status = true;
            t.osc133_last_done_row = t.cursor_row;
            if payload.len >= 3 && payload[1] == ';' {
                let ec, okc = parse_int(trim(payload[2..payload.len]));
                if okc { t.last_exit_code = ec as! i32; }
            } else {
                t.last_exit_code = 0;
            }
        }
        return;
    }
    // OSC 7: Current working directory (`file://hostname/path/to/dir`)
    if code_str == "7" && starts_with(payload, "file://") {
        let rest = payload[7..payload.len];
        let slash = find(rest, "/");
        if slash >= 0 {
            let enc = rest[slash..rest.len];
            t.cwd.clear();
            var i: i64 = 0;
            while i < enc.len && t.cwd.len < 255 {
                if enc[i] == '%' && i + 2 < enc.len {
                    let h1 = hex_val(enc[i + 1]);
                    let h2 = hex_val(enc[i + 2]);
                    if h1 >= 0 && h2 >= 0 {
                        t.cwd.push(((h1 << 4) | h2) as! u8);
                        i += 3;
                        continue;
                    }
                }
                t.cwd.push(enc[i]);
                i += 1;
            }
        }
    }
}

fn apply_sgr(t: TermSession&, params: const u8[:]) {
    if params.len == 0 || params == "0" {
        t.cur_color = ANSI_DEFAULT;
        t.cur_rgb = 0;
        t.cur_bg_rgb = 0;
        t.cur_flags = 0;
        t.cur_bold = false;
        t.cur_rev = false;
        return;
    }
    var nums: i64[16] = [0; 16];
    let n = parse_csi_params(params, nums);
    var i: i64 = 0;
    while i < n {
        let code = nums[i];
        if code == 0 {
            t.cur_color = ANSI_DEFAULT; t.cur_rgb = 0; t.cur_bg_rgb = 0;
            t.cur_flags = 0; t.cur_bold = false; t.cur_rev = false;
        } else if code == 1 { t.cur_bold = true; t.cur_flags |= STYLE_BOLD; }
        else if code == 2 { t.cur_color = ANSI_MUTED; t.cur_rgb = 0; t.cur_flags |= STYLE_DIM; }
        else if code == 3 { t.cur_flags |= STYLE_ITALIC; }
        else if code == 4 { t.cur_flags |= STYLE_UNDERLINE; }
        else if code == 7 { t.cur_rev = true; t.cur_flags |= STYLE_INVERSE; }
        else if code == 22 { t.cur_bold = false; t.cur_flags &= ~(STYLE_BOLD | STYLE_DIM); }
        else if code == 23 { t.cur_flags &= ~STYLE_ITALIC; }
        else if code == 24 { t.cur_flags &= ~STYLE_UNDERLINE; }
        else if code == 27 { t.cur_rev = false; t.cur_flags &= ~STYLE_INVERSE; }
        else if code == 39 { t.cur_color = ANSI_DEFAULT; t.cur_rgb = 0; }
        else if code == 49 { t.cur_bg_rgb = 0; }
        else if code == 30 { t.cur_rgb = 0x0118181B; }
        else if code == 31 || code == 91 { t.cur_color = ANSI_RED; t.cur_rgb = 0; }
        else if code == 32 || code == 92 { t.cur_color = ANSI_GREEN; t.cur_rgb = 0; }
        else if code == 33 || code == 93 { t.cur_color = ANSI_YELLOW; t.cur_rgb = 0; }
        else if code == 34 || code == 94 { t.cur_color = ANSI_BLUE; t.cur_rgb = 0; }
        else if code == 35 || code == 95 { t.cur_color = ANSI_MAGENTA; t.cur_rgb = 0; }
        else if code == 36 || code == 96 { t.cur_color = ANSI_CYAN; t.cur_rgb = 0; }
        else if code == 37 || code == 97 { t.cur_color = ANSI_DEFAULT; t.cur_rgb = 0; }
        else if code == 90 { t.cur_color = ANSI_MUTED; t.cur_rgb = 0; }
        else if code >= 40 && code <= 47 { t.cur_bg_rgb = xterm256_to_rgb(code - 40); }
        else if code >= 100 && code <= 107 { t.cur_bg_rgb = xterm256_to_rgb(code - 100 + 8); }
        else if code == 38 && i + 2 < n && nums[i + 1] == 5 {
            t.cur_rgb = xterm256_to_rgb(nums[i + 2]);
            i += 2;
        } else if code == 38 && i + 4 < n && nums[i + 1] == 2 {
            let rv = (if nums[i + 2] < 0 { 0 } else if nums[i + 2] > 255 { 255 } else { nums[i + 2] }) as! u32;
            let gv = (if nums[i + 3] < 0 { 0 } else if nums[i + 3] > 255 { 255 } else { nums[i + 3] }) as! u32;
            let bv = (if nums[i + 4] < 0 { 0 } else if nums[i + 4] > 255 { 255 } else { nums[i + 4] }) as! u32;
            t.cur_rgb = 0x01000000 | (rv << 16) | (gv << 8) | bv;
            i += 4;
        } else if code == 48 && i + 2 < n && nums[i + 1] == 5 {
            t.cur_bg_rgb = xterm256_to_rgb(nums[i + 2]);
            i += 2;
        } else if code == 48 && i + 4 < n && nums[i + 1] == 2 {
            let rv = (if nums[i + 2] < 0 { 0 } else if nums[i + 2] > 255 { 255 } else { nums[i + 2] }) as! u32;
            let gv = (if nums[i + 3] < 0 { 0 } else if nums[i + 3] > 255 { 255 } else { nums[i + 3] }) as! u32;
            let bv = (if nums[i + 4] < 0 { 0 } else if nums[i + 4] > 255 { 255 } else { nums[i + 4] }) as! u32;
            t.cur_bg_rgb = 0x01000000 | (rv << 16) | (gv << 8) | bv;
            i += 4;
        }
        i += 1;
    }
}

fn handle_csi(t: TermSession&, cmd: u8) {
    let raw = t.csi_buf[..];
    let is_priv = raw.len > 0 && raw[0] == '?';
    let body = if is_priv { raw[1..raw.len] } else { raw };
    var nums: i64[16] = [0; 16];
    let n = parse_csi_params(body, nums);
    let p0 = if n >= 1 { nums[0] } else { 0 };
    let p1 = if n >= 2 { nums[1] } else { 0 };
    let g .= active_grid_mut(t);

    if is_priv {
        if (cmd == 'h' || cmd == 'l') && body == "1" {
            t.decckm = (cmd == 'h');
            return;
        }
        if (cmd == 'h' || cmd == 'l') && body == "25" {
            t.cursor_visible = (cmd == 'h');
            return;
        }
        if (cmd == 'h' || cmd == 'l') && (body == "1000" || body == "1002" || body == "1003" || body == "1006") {
            t.mouse_mode = if cmd == 'h' { 1 } else { 0 };
            return;
        }
        if (cmd == 'h' || cmd == 'l') && body == "2004" {
            t.bracketed_paste = (cmd == 'h');
            return;
        }
        if (cmd == 'h' || cmd == 'l') && (body == "1049" || body == "47" || body == "1047") {
            let enter_alt = (cmd == 'h');
            if enter_alt && !t.alt_screen {
                t.main_saved_row = t.cursor_row;
                t.main_saved_col = t.cursor_col;
                t.alt_screen = true;
                t.scroll_offset = 0;
                let ag .= slot_alt_mut(t.slot);
                for r in ag.len { ag[r] = TermLine { .. }; }
                t.cursor_row = 0;
                t.cursor_col = 0;
                t.scroll_r_top = 0;
                t.scroll_r_bot = t.rows - 1;
            } else if !enter_alt && t.alt_screen {
                t.alt_screen = false;
                t.cursor_row = if t.main_saved_row >= t.rows { t.rows - 1 } else { t.main_saved_row };
                t.cursor_col = if t.main_saved_col >= t.cols { t.cols - 1 } else { t.main_saved_col };
                t.scroll_r_top = 0;
                t.scroll_r_bot = t.rows - 1;
            }
        }
        return;
    }

    if cmd == 'm' {
        apply_sgr(t, body);
    } else if cmd == 'H' || cmd == 'f' {
        let nr = if p0 > 0 { p0 - 1 } else { 0 };
        let nc = if p1 > 0 { p1 - 1 } else { 0 };
        t.cursor_row = if nr < 0 { 0 } else if nr >= t.rows { t.rows - 1 } else { nr };
        t.cursor_col = if nc < 0 { 0 } else if nc >= t.cols { t.cols - 1 } else { nc };
    } else if cmd == 'A' {
        let d = if p0 > 0 { p0 } else { 1 };
        t.cursor_row = if t.cursor_row - d < 0 { 0 } else { t.cursor_row - d };
    } else if cmd == 'B' {
        let d = if p0 > 0 { p0 } else { 1 };
        t.cursor_row = if t.cursor_row + d >= t.rows { t.rows - 1 } else { t.cursor_row + d };
    } else if cmd == 'C' {
        let d = if p0 > 0 { p0 } else { 1 };
        t.cursor_col = if t.cursor_col + d >= t.cols { t.cols - 1 } else { t.cursor_col + d };
    } else if cmd == 'D' {
        let d = if p0 > 0 { p0 } else { 1 };
        t.cursor_col = if t.cursor_col - d < 0 { 0 } else { t.cursor_col - d };
    } else if cmd == 'E' {
        let d = if p0 > 0 { p0 } else { 1 };
        t.cursor_row = if t.cursor_row + d >= t.rows { t.rows - 1 } else { t.cursor_row + d };
        t.cursor_col = 0;
    } else if cmd == 'F' {
        let d = if p0 > 0 { p0 } else { 1 };
        t.cursor_row = if t.cursor_row - d < 0 { 0 } else { t.cursor_row - d };
        t.cursor_col = 0;
    } else if cmd == 'G' || cmd == '`' {
        let nc = if p0 > 0 { p0 - 1 } else { 0 };
        t.cursor_col = if nc < 0 { 0 } else if nc >= t.cols { t.cols - 1 } else { nc };
    } else if cmd == 'd' {
        let nr = if p0 > 0 { p0 - 1 } else { 0 };
        t.cursor_row = if nr < 0 { 0 } else if nr >= t.rows { t.rows - 1 } else { nr };
    } else if cmd == 'K' {
        let r = t.cursor_row;
        if r >= 0 && r < g.len {
            let cut_b, reached = col_to_byte_off(g[r].text[..], t.cursor_col);
            if p0 == 0 {
                if cut_b < g[r].text.len {
                    g[r].text.resize(cut_b);
                    trim_runs_to(g[r], cut_b);
                    // If cursor landed on 2nd half of a wide CJK glyph, replace left half with 1 space
                    if reached < t.cursor_col && g[r].text.len < MAX_TERM_COLS {
                        let sp_s = g[r].text.len;
                        g[r].text.push(' ');
                        record_line_run(g[r], sp_s, sp_s + 1, 0, 0, 0);
                    }
                }
            } else if p0 == 1 {
                let end_b, _ = col_to_byte_off(g[r].text[..], t.cursor_col + 1);
                var rebuilt: u8[..320] = "";
                for _ in (t.cursor_col + 1) { if rebuilt.len < MAX_TERM_COLS { rebuilt.push(' '); } }
                if end_b < g[r].text.len {
                    let take = if rebuilt.len + (g[r].text.len - end_b) > MAX_TERM_COLS { MAX_TERM_COLS - rebuilt.len } else { g[r].text.len - end_b };
                    if take > 0 { rebuilt.append(g[r].text[end_b..end_b + take]); }
                }
                g[r].text.clear(); g[r].text.append(rebuilt[..]); g[r].run_len = 0;
            } else if p0 == 2 {
                g[r] = TermLine { .. };
            }
        }
    } else if cmd == 'J' {
        if p0 == 2 || p0 == 3 {
            if p0 == 3 && !t.alt_screen { slot_lines_mut(t.slot).clear(); }
            for r in g.len { g[r] = TermLine { .. }; }
            t.cursor_row = 0;
            t.cursor_col = 0;
            t.scroll_offset = 0;
        } else if p0 == 0 {
            if t.cursor_row < g.len {
                let cut_b, _ = col_to_byte_off(g[t.cursor_row].text[..], t.cursor_col);
                if cut_b < g[t.cursor_row].text.len {
                    g[t.cursor_row].text.resize(cut_b);
                    trim_runs_to(g[t.cursor_row], cut_b);
                }
            }
            for r in (t.cursor_row + 1)..g.len { g[r] = TermLine { .. }; }
        } else if p0 == 1 {
            for r in 0..t.cursor_row { g[r] = TermLine { .. }; }
            if t.cursor_row < g.len {
                let end_b, _ = col_to_byte_off(g[t.cursor_row].text[..], t.cursor_col + 1);
                var rebuilt: u8[..320] = "";
                for _ in (t.cursor_col + 1) { if rebuilt.len < MAX_TERM_COLS { rebuilt.push(' '); } }
                if end_b < g[t.cursor_row].text.len {
                    let take = if rebuilt.len + (g[t.cursor_row].text.len - end_b) > MAX_TERM_COLS { MAX_TERM_COLS - rebuilt.len } else { g[t.cursor_row].text.len - end_b };
                    if take > 0 { rebuilt.append(g[t.cursor_row].text[end_b..end_b + take]); }
                }
                g[t.cursor_row].text.clear(); g[t.cursor_row].text.append(rebuilt[..]); g[t.cursor_row].run_len = 0;
            }
        }
    } else if cmd == 'L' {
        let d = if p0 > 0 { p0 } else { 1 };
        scroll_region_down(t, t.cursor_row, t.scroll_r_bot, d);
    } else if cmd == 'M' {
        let d = if p0 > 0 { p0 } else { 1 };
        scroll_region_up(t, t.cursor_row, t.scroll_r_bot, d);
    } else if cmd == 'S' {
        let d = if p0 > 0 { p0 } else { 1 };
        scroll_region_up(t, t.scroll_r_top, t.scroll_r_bot, d);
    } else if cmd == 'T' {
        let d = if p0 > 0 { p0 } else { 1 };
        scroll_region_down(t, t.scroll_r_top, t.scroll_r_bot, d);
    } else if cmd == 'P' {
        let d = if p0 > 0 { p0 } else { 1 };
        let r = t.cursor_row;
        if r >= 0 && r < g.len {
            let s_b, _ = col_to_byte_off(g[r].text[..], t.cursor_col);
            let e_b, _ = col_to_byte_off(g[r].text[..], t.cursor_col + d);
            if s_b < g[r].text.len && e_b > s_b {
                var rebuilt: u8[..320] = "";
                if s_b > 0 { rebuilt.append(g[r].text[0..s_b]); }
                if e_b < g[r].text.len { rebuilt.append(g[r].text[e_b..g[r].text.len]); }
                g[r].text.clear(); g[r].text.append(rebuilt[..]); g[r].run_len = 0;
            }
        }
    } else if cmd == '@' {
        let d = if p0 > 0 { p0 } else { 1 };
        let r = t.cursor_row;
        if r >= 0 && r < g.len {
            var rebuilt: u8[..320] = "";
            let cut, _ = col_to_byte_off(g[r].text[..], t.cursor_col);
            if cut > 0 { rebuilt.append(g[r].text[0..cut]); }
            for _ in d { if rebuilt.len < MAX_TERM_COLS { rebuilt.push(' '); } }
            if cut < g[r].text.len {
                let take = if rebuilt.len + (g[r].text.len - cut) > MAX_TERM_COLS { MAX_TERM_COLS - rebuilt.len } else { g[r].text.len - cut };
                if take > 0 { rebuilt.append(g[r].text[cut..cut + take]); }
            }
            g[r].text.clear();
            g[r].text.append(rebuilt[..]);
            g[r].run_len = 0;
        }
    } else if cmd == 'X' {
        // ECH: Erase N character cells at cursor without moving cursor
        let d = if p0 > 0 { p0 } else { 1 };
        let saved_c = t.cursor_col;
        var sp: u8[1] = [' '];
        var k: i64 = 0;
        while k < d && t.cursor_col < t.cols {
            emit_utf8_glyph(t, sp[..], 1);
            k += 1;
        }
        t.cursor_col = saved_c;
    } else if cmd == 'r' {
        let rt = if p0 > 0 { p0 - 1 } else { 0 };
        let rb = if p1 > 0 { p1 - 1 } else { t.rows - 1 };
        if rt >= 0 && rb < t.rows && rt < rb {
            t.scroll_r_top = rt;
            t.scroll_r_bot = rb;
        } else {
            t.scroll_r_top = 0;
            t.scroll_r_bot = t.rows - 1;
        }
        t.cursor_row = 0;
        t.cursor_col = 0;
    } else if cmd == 's' {
        t.saved_row = t.cursor_row;
        t.saved_col = t.cursor_col;
    } else if cmd == 'u' {
        t.cursor_row = if t.saved_row >= t.rows { t.rows - 1 } else { t.saved_row };
        t.cursor_col = if t.saved_col >= t.cols { t.cols - 1 } else { t.saved_col };
    }
}

fn emit_utf8_glyph(t: TermSession&, bytes: const u8[:], col_width: i64) {
    if bytes.len == 0 { return; }
    if t.cursor_col + col_width > t.cols {
        t.cursor_col = 0;
        line_feed(t);
    }
    let g .= active_grid_mut(t);
    let r = t.cursor_row;
    if g[r].text.len == 0 || (t.cur_color != ANSI_DEFAULT || t.cur_rgb != 0 || t.cur_rev) {
        g[r].color = t.cur_color;
        g[r].rgb = t.cur_rgb;
        g[r].bold = t.cur_bold;
        g[r].rev = t.cur_rev;
    }
    let fg = cur_fg_packed(t);
    let bg = t.cur_bg_rgb;
    let fl = t.cur_flags;
    let b_start, reached = col_to_byte_off(g[r].text[..], t.cursor_col);
    if b_start == g[r].text.len {
        // Pad spaces if cursor jumped past current line end
        var pad_n = t.cursor_col - reached;
        while pad_n > 0 && g[r].text.len < MAX_TERM_COLS {
            let sp_s = g[r].text.len;
            g[r].text.push(' ');
            record_line_run(g[r], sp_s, sp_s + 1, 0, 0, 0);
            pad_n -= 1;
        }
        if g[r].text.len + bytes.len <= MAX_TERM_COLS {
            let pos = g[r].text.len;
            g[r].text.append(bytes);
            record_line_run(g[r], pos, pos + bytes.len, fg, bg, fl);
            t.cursor_col += col_width;
        }
        return;
    }
    // Overwrite in-place at UTF-8 cell column `t.cursor_col` with exact wide-character cell overlap handling!
    // Find byte/column span [span_b0..span_b1) covering ALL existing glyphs overlapping [col .. col + col_width).
    let txt = g[r].text[..];
    var span_b0: i64 = txt.len;
    var span_c0: i64 = 0;
    var span_b1: i64 = txt.len;
    var span_c1: i64 = 0;
    var bi: i64 = 0;
    var col: i64 = 0;
    let tgt0 = t.cursor_col;
    let tgt1 = t.cursor_col + col_width;
    var found_start = false;
    while bi < txt.len {
        var slen = utf8_seq_len(txt[bi]);
        if bi + slen > txt.len { slen = txt.len - bi; }
        let cp = decode_utf8_cp(txt[bi..bi + slen]);
        let gw: i64 = if is_wide_cp(cp) { 2 } else { 1 };
        let g_end_col = col + gw;
        if !found_start && g_end_col > tgt0 {
            span_b0 = bi;
            span_c0 = col;
            found_start = true;
        }
        bi += slen;
        col = g_end_col;
        if found_start {
            span_b1 = bi;
            span_c1 = col;
            if col >= tgt1 { break; }
        }
    }
    let lead_pad: i64 = if tgt0 > span_c0 { tgt0 - span_c0 } else { 0 };
    let trail_pad: i64 = if span_c1 > tgt1 { span_c1 - tgt1 } else { 0 };
    // Fast path: 1-byte ASCII overwriting 1-byte ASCII with zero padding
    if lead_pad == 0 && trail_pad == 0 && bytes.len == 1 && (span_b1 - span_b0) == 1 {
        g[r].text[span_b0] = bytes[0];
        splice_line_runs(g[r], span_b0, span_b1, 1, fg, bg, fl);
        t.cursor_col += col_width;
        return;
    }
    var mid: u8[..16] = "";
    for _ in lead_pad { if mid.len < 16 { mid.push(' '); } }
    if mid.len + bytes.len <= 16 { mid.append(bytes); }
    for _ in trail_pad { if mid.len < 16 { mid.push(' '); } }

    var rebuilt: u8[..320] = "";
    if span_b0 > 0 { rebuilt.append(txt[0..span_b0]); }
    let mid_take = if rebuilt.len + mid.len > MAX_TERM_COLS { MAX_TERM_COLS - rebuilt.len } else { mid.len };
    if mid_take > 0 { rebuilt.append(mid[0..mid_take]); }
    if span_b1 < txt.len {
        let rem = txt.len - span_b1;
        let take = if rebuilt.len + rem > MAX_TERM_COLS { MAX_TERM_COLS - rebuilt.len } else { rem };
        if take > 0 { rebuilt.append(txt[span_b1..span_b1 + take]); }
    }
    g[r].text.clear();
    g[r].text.append(rebuilt[..]);
    splice_line_runs(g[r], span_b0, span_b1, mid_take, fg, bg, fl);
    t.cursor_col += col_width;
}

fn feed_bytes(t: TermSession&, data: const u8[:]) {
    ensure_grids(t);
    if t.slot < 0 { return; }
    t.content_version += 1;
    for i in data.len {
        let b = data[i];
        if t.esc_state == 0 {
            // Complete an in-flight multi-byte UTF-8 sequence across read() chunks
            if t.utf8_need > 0 {
                if (b & 0xC0) == 0x80 && t.utf8_len < 4 {
                    t.utf8_carry[t.utf8_len] = b;
                    t.utf8_len += 1;
                    if t.utf8_len >= t.utf8_need {
                        let sl = t.utf8_carry[0..t.utf8_len];
                        let cp = decode_utf8_cp(sl);
                        let w: i64 = if is_wide_cp(cp) { 2 } else { 1 };
                        emit_utf8_glyph(t, sl, w);
                        t.utf8_len = 0;
                        t.utf8_need = 0;
                    }
                    continue;
                } else {
                    t.utf8_len = 0;
                    t.utf8_need = 0;
                }
            }
            if b == 27 { // ESC
                t.esc_state = 1;
                t.csi_buf.clear();
            } else if b == '\n' {
                if !t.alt_screen { t.cursor_col = 0; }
                line_feed(t);
            } else if b == '\r' {
                t.cursor_col = 0;
            } else if b == 8 { // Backspace
                if t.cursor_col > 0 { t.cursor_col -= 1; }
            } else if b == '\t' {
                var sp = 4 - (t.cursor_col % 4);
                var sp_b: u8[1] = [' '];
                while sp > 0 && t.cursor_col < t.cols {
                    emit_utf8_glyph(t, sp_b[..], 1);
                    sp -= 1;
                }
            } else if b >= 0xC0 {
                // Start multi-byte UTF-8 sequence
                t.utf8_carry[0] = b;
                t.utf8_len = 1;
                t.utf8_need = if (b & 0xF8) == 0xF0 { 4 } else if (b & 0xF0) == 0xE0 { 3 } else { 2 };
            } else if b >= 32 && b < 127 {
                var one: u8[1] = [b];
                emit_utf8_glyph(t, one[..], 1);
            }
        } else if t.esc_state == 1 {
            if b == '[' {
                t.esc_state = 2;
                t.csi_buf.clear();
            } else if b == ']' {
                t.esc_state = 3;
                t.osc_buf.clear();
            } else if b == '7' {
                t.saved_row = t.cursor_row; t.saved_col = t.cursor_col; t.esc_state = 0;
            } else if b == '8' {
                t.cursor_row = if t.saved_row >= t.rows { t.rows - 1 } else { t.saved_row };
                t.cursor_col = if t.saved_col >= t.cols { t.cols - 1 } else { t.saved_col };
                t.esc_state = 0;
            } else if b == 'M' {
                if t.cursor_row == t.scroll_r_top { scroll_region_down(t, t.scroll_r_top, t.scroll_r_bot, 1); }
                else if t.cursor_row > 0 { t.cursor_row -= 1; }
                t.esc_state = 0;
            } else if b == 'c' {
                t.alt_screen = false;
                let mg .= slot_grid_mut(t.slot);
                for r in mg.len { mg[r] = TermLine { .. }; }
                t.cursor_row = 0; t.cursor_col = 0; t.cur_color = ANSI_DEFAULT; t.cur_rgb = 0; t.cur_bg_rgb = 0; t.cur_flags = 0;
                t.esc_state = 0;
            } else {
                t.esc_state = 0;
            }
        } else if t.esc_state == 2 {
            if b >= 0x40 && b <= 0x7E {
                handle_csi(t, b);
                t.esc_state = 0;
                t.csi_buf.clear();
            } else if t.csi_buf.len < 48 {
                t.csi_buf.push(b);
            }
        } else if t.esc_state == 3 {
            if b == 7 { // BEL terminates OSC
                handle_osc(t);
                t.esc_state = 0;
                t.osc_buf.clear();
            } else if b == 27 { // ESC \ (ST)
                t.esc_state = 4;
            } else if t.osc_buf.len < 256 {
                t.osc_buf.push(b);
            }
        } else if t.esc_state == 4 {
            if b == '\\' {
                handle_osc(t);
            }
            t.esc_state = 0;
            t.osc_buf.clear();
        }
    }
}

struct FindSpan {
    start: u16 = 0,
    stop: u16 = 0,
}

fn valid_find_span(cursor: i64, start: i64, stop: i64, size: i64) -> bool
    ensures advances: !result || (cursor >= 0 && cursor <= start && start < stop)
    ensures inside_line: !result || (stop <= size && size <= 320)
    ensures complete: !(cursor >= 0 && cursor <= start && start < stop && stop <= size && size <= 320) || result
{
    return cursor >= 0 && cursor <= start && start < stop && stop <= size && size <= 320;
}

// Use the editor's atom grammar, greedy order, 48-atom and 256-repeat limits.
// Compute each suffix once per byte to avoid exponential backtracking on a*a*...b.
fn terminal_regex_ends(line: const u8[:], pattern: const u8[:], match_case: bool, ends: i64[321]&) -> bool {
    if line.len > 320 || pattern.len == 0 || pattern.len > 128 { return false; }
    var atoms: i64[48] = [0; 48];
    var count: i64 = 0;
    var pos: i64 = if pattern[0] == '^' { 1 } else { 0 };
    while pos < pattern.len && !(pattern[pos] == '$' && pos + 1 == pattern.len) {
        if count >= 48 { return false; }
        atoms[count] = pos;
        count += 1;
        pos = text_buffer::regex_atom_end(pattern, pos);
        if pos < pattern.len && (pattern[pos] == '*' || pattern[pos] == '+' || pattern[pos] == '?') { pos += 1; }
    }
    let n = line.len;
    for i in (n + 1) { ends[i] = if pos == pattern.len || i == n { i } else { -1 }; }
    var previous: i64[321] = [-1; 321];
    var nearest: i64[321] = [-1; 321];
    while count > 0 {
        count -= 1;
        let pi = atoms[count];
        let next = text_buffer::regex_atom_end(pattern, pi);
        let quant = if next < pattern.len { pattern[next] } else { 0 };
        let optional = quant == '*' || quant == '?';
        let repeat = quant == '*' || quant == '+';
        var last: i64 = -1;
        for c in (n + 1) {
            previous[c] = ends[c];
            if ends[c] >= 0 { last = c; }
            nearest[c] = last;
        }
        var run_end = n;
        var i = n + 1;
        while i > 0 {
            i -= 1;
            if i < n {
                let ok, _ = text_buffer::regex_match_atom(pattern, pi, line[i], match_case);
                if !ok { run_end = i; }
            }
            let limit = i + (if repeat { 256 } else { 1 });
            let choice = nearest[if run_end < limit { run_end } else { limit }];
            ends[i] = if choice > i || (optional && choice == i) { previous[choice] } else { -1 };
        }
    }
    return true;
}

fn find_terminal_spans(t: const TermSession&, query: const u8[:], match_case: bool, whole_word: bool,
                       use_regex: bool, out_rows: i64[>..]&, spans: FindSpan[>..]&) -> i64 {
    out_rows.clear();
    spans.clear();
    if query.len == 0 || query.len > 128 || t.slot < 0 { return 0; }
    let total = line_count(t);
    var ends: i64[321] = [-1; 321];
    for r in total {
        let tl = get_line(t, r);
        let txt = tl.text[..];
        if txt.len == 0 { continue; }
        if use_regex && !terminal_regex_ends(txt, query, match_case, ends) { return 0; }
        var i: i64 = 0;
        while i < txt.len {
            var start = i;
            var stop: i64 = -1;
            if use_regex {
                if i > 0 && query[0] == '^' { break; }
                stop = ends[i];
                if stop <= i || (whole_word && ((i > 0 && text_buffer::is_word_ch(txt[i - 1])) ||
                   (stop < txt.len && text_buffer::is_word_ch(txt[stop])))) { i += 1; continue; }
            } else {
                start, stop = text_buffer::find_span_in_line_ex(txt, query, i, match_case, whole_word, false);
            }
            if !valid_find_span(i, start, stop, txt.len) { break; }
            // The regex grammar is byte based. Never highlight half a UTF-8 character.
            if text_buffer::snap_utf8_boundary(txt, start) != start { i += 1; continue; }
            while stop < txt.len && (txt[stop] & 0xC0) == 0x80 { stop += 1; }
            out_rows.push(r);
            spans.push(FindSpan { start: start as! u16, stop: stop as! u16 });
            i = stop;
        }
    }
    return out_rows.len;
}

fn find_in_terminal(t: const TermSession&, query: const u8[:], out_rows: i64[>..]&) -> i64 {
    var spans: FindSpan[>..] = [];
    return find_terminal_spans(t, query, false, false, false, out_rows, spans);
}

fn extract_selection(t: const TermSession&, out: u8[>..]&) -> bool {
    out.clear();
    if !t.sel_active || t.slot < 0 { return false; }
    var r0 = t.sel_r0;
    var c0 = t.sel_c0;
    var r1 = t.sel_r1;
    var c1 = t.sel_c1;
    if r0 > r1 || (r0 == r1 && c0 > c1) {
        let tr = r0; r0 = r1; r1 = tr;
        let tc = c0; c0 = c1; c1 = tc;
    }
    let total = line_count(t);
    if r0 < 0 { r0 = 0; }
    if r1 >= total { r1 = total - 1; }
    for r in r0..(r1 + 1) {
        let tl = get_line(t, r);
        let txt = tl.text[..];
        let s: i64 = if r == r0 { if c0 < 0 { 0 } else if c0 > txt.len { txt.len } else { c0 } } else { 0 };
        let e: i64 = if r == r1 { if c1 < s { s } else if c1 > txt.len { txt.len } else { c1 } } else { txt.len };
        if e > s { out.append(txt[s..e]); }
        if r < r1 { out.push('\n'); }
    }
    return out.len > 0;
}

// Detect clickable `path/to/file.ext:line` references inside terminal output lines
fn detect_file_link(line: const u8[:], path_out: u8[..256]&, line_out: i64&) -> bool {
    var col: i64 = 0;
    return detect_file_location(line, path_out, line_out, col);
}

fn detect_file_location(line: const u8[:], path_out: u8[..256]&, line_out: i64&, col_out: i64&) -> bool {
    path_out.clear();
    col_out = 0;
    line_out = 1;
    var i: i64 = 0;
    while i < line.len {
        if line[i] == ':' && i > 2 && i + 1 < line.len && line[i + 1] >= '0' && line[i + 1] <= '9' {
            // Walk back to start of path token
            var s = i - 1;
            while s > 0 {
                let c = line[s - 1];
                if c == ' ' || c == '\t' || c == '(' || c == '[' || c == '"' || c == '\'' || c == '>' { break; }
                s -= 1;
            }
            let cand = line[s..i];
            if cand.len >= 3 && (find(cand, ".") > 0) && !starts_with(cand, "http") {
                var e = i + 1;
                while e < line.len && line[e] >= '0' && line[e] <= '9' { e += 1; }
                let ln = resource_opener::position(line[i + 1..e]);
                if ln > 0 {
                    if !resource_opener::target_fits(cand.len, 256) || find(cand, "://") >= 0 { return false; }
                    if e + 1 < line.len && line[e] == ':' && line[e+1] >= '0' && line[e+1] <= '9' {
                        var end = e + 1;
                        while end < line.len && line[end] >= '0' && line[end] <= '9' { end += 1; }
                        col_out = resource_opener::position(line[e+1..end]);
                        if col_out < 0 { return false; }
                    }
                    path_out.append(cand);
                    line_out = ln;
                    return true;
                }
            }
        }
        i += 1;
    }
    return false;
}

// Detect clickable `https://` or `http://` URLs inside terminal output lines
fn detect_url_link(line: const u8[:], url_out: u8[..256]&) -> bool {
    url_out.clear();
    var url: u8[>..] = [];
    if !resource_opener::link_at(line, -1, false, url) || !resource_opener::target_fits(url.len, 256) { return false; }
    url_out.append(url[..]);
    return true;
}

// Windows does not expose a POSIX PTY.  Use the shared pure-K Win32 pipe
// transport for an interactive shell so terminal input, output and lifetime
// still follow the same TermSession parser and renderer.  This intentionally
// uses redirected pipes instead of claiming ConPTY semantics.  Full-screen
// applications that require a console device can opt into a future ConPTY
// backend without changing the session model.
fn spawn_windows_shell(t: TermSession&, shell_path: const u8[:], cwd: const u8[:], command: const u8[:]) -> bool {
    var shell: u8[..256] = "";
    if shell_path.len > 0 {
        let n = if shell_path.len > 256 { 256 } else { shell_path.len };
        shell.append(shell_path[0..n]);
    } else {
        shell.append("cmd.exe");
    }
    var base_start = shell.len;
    while base_start > 0 && shell[(base_start - 1) as! i64] != '\\' && shell[(base_start - 1) as! i64] != '/' {
        base_start -= 1;
    }
    let base = shell[base_start..shell.len];
    var base_lower: u8[>..] = [];
    base_lower.append(base);
    to_lower(base_lower[..]);
    let is_cmd = ends_with(base_lower[..], "cmd.exe") || ends_with(base_lower[..], "cmd");
    let is_powershell = find(base_lower[..], "powershell") >= 0 || find(base_lower[..], "pwsh") >= 0;
    var arg1: u8[>..] = [];
    var arg2: u8[>..] = [];
    var arg3: u8[>..] = [];
    var arg4: u8[>..] = [];
    if t.is_task {
        if is_cmd {
            arg1.append("/D"); arg2.append("/Q"); arg3.append("/C"); arg4.append(command);
        } else if is_powershell {
            arg1.append("-NoLogo"); arg2.append("-NoProfile"); arg3.append("-Command"); arg4.append(command);
        } else {
            arg1.append("-c"); arg2.append(command);
        }
    } else if is_cmd {
        arg1.append("/D"); arg2.append("/Q");
    } else if is_powershell {
        arg1.append("-NoLogo"); arg2.append("-NoProfile"); arg3.append("-NoExit");
    }
    if !stdio_proc::spawn(t.win_proc, shell[..], arg1[..], arg2[..], arg3[..], arg4[..], cwd) {
        return false;
    }
    t.master_fd = -1;
    t.slave_tty.clear();
    t.pid = t.win_proc.pid;
    t.alive = t.win_proc.alive;
    return t.alive;
}

fn overridden(exports: const profile_catalog::Export[:], profile: const u8[:], key: const u8[:]) -> bool {
    if profile.len == 0 { return false; }
    for entry in exports {
        if entry.profile[..] == profile && entry.key[..] == key { return true; }
    }
    return false;
}

fn spawn_shell(t: TermSession&, id: i64, shell_path: const u8[:], cwd: const u8[:], cols: i64, rows: i64,
               command: const u8[:] = "", profile: const u8[:] = "",
               exports: const profile_catalog::Export[:] = []) -> bool {
    if t.alive || t.master_fd >= 0 || cwd.len > 256 { return false; }
    for i in command.len { if command[i] == 0 { return false; } }
    for i in cwd.len { if cwd[i] == 0 { return false; } }
    for i in shell_path.len { if shell_path[i] == 0 { return false; } }
    t.is_task = command.len > 0;
    let windows = is_windows_host();
    if t.is_task && cwd.len == 0 { return false; }
    if t.is_task && !windows && (shell_path.len == 0 || shell_path[0] != '/' || !os::file_exists(shell_path)) { return false; }
    let sh = if windows {
        if shell_path.len > 0 { shell_path } else { "cmd.exe" }
    } else if t.is_task || (shell_path.len > 0 && os::file_exists(shell_path)) {
        shell_path
    } else if os::file_exists("/bin/zsh") {
        "/bin/zsh"
    } else {
        "/bin/sh"
    };

    t.id = id;
    t.title.clear();
    // Use shell basename as tab title
    var slash: i64 = sh.len - 1;
    while slash > 0 && sh[slash] != '/' && sh[slash] != '\\' { slash -= 1; }
    let base = if (sh[slash] == '/' || sh[slash] == '\\') && slash + 1 < sh.len { sh[slash + 1..sh.len] } else { sh };
    let tn = if base.len > 48 { 48 } else { base.len };
    t.title.append(base[0..tn]);
    t.cols = ide_state::clamp_term_cols(cols);
    t.rows = ide_state::clamp_term_rows(rows);
    if t.slot < 0 { t.slot = alloc_slot(); }
    if t.slot < 0 { return false; }
    defer {
        if !t.alive {
            free_slot(t.slot);
            t.slot = -1;
        }
    };
    let lines .= slot_lines_mut(t.slot);
    lines.clear();
    slot_grid_mut(t.slot).clear();
    slot_alt_mut(t.slot).clear();
    t.alt_screen = false;
    t.cursor_row = 0;
    t.cursor_col = 0;
    t.scroll_r_top = 0;
    t.scroll_r_bot = t.rows - 1;
    t.scroll_offset = 0;
    t.scroll_top = 0;
    t.follow_tail = true;
    t.cur_color = ANSI_DEFAULT;
    t.cur_rgb = 0;
    t.cur_bg_rgb = 0;
    t.cur_flags = 0;
    t.cur_bold = false;
    t.cur_rev = false;
    t.esc_state = 0;
    t.utf8_len = 0;
    t.utf8_need = 0;
    t.bracketed_paste = false;
    t.sel_active = false;
    t.cwd.clear();
    if cwd.len > 0 {
        let cn = if cwd.len > 256 { 256 } else { cwd.len };
        t.cwd.append(cwd[0..cn]);
    }
    ensure_grids(t);

    if windows {
        return spawn_windows_shell(t, sh, cwd, command);
    }

    if !ensure_pty_api() || (cwd.len > 0 && g_api.fn_fa_chdir == 0) { return false; }
    var master_b: u8[4] = [0; 4];
    var slave_b:  u8[4] = [0; 4];
    var ws_b:     u8[8] = [0; 8];
    let r16 = t.rows as! u16;
    let c16 = t.cols as! u16;
    ws_b[0] = (r16 & 0xFF) as! u8;
    ws_b[1] = ((r16 >> 8) & 0xFF) as! u8;
    ws_b[2] = (c16 & 0xFF) as! u8;
    ws_b[3] = ((c16 >> 8) & 0xFF) as! u8;
    if call_i32_5u(g_api.fn_openpty, ffi::slice_ptr(master_b[..]), ffi::slice_ptr(slave_b[..]), 0, 0, ffi::slice_ptr(ws_b[..])) != 0 {
        return false;
    }
    let master = ffi::load_i32(ffi::slice_ptr(master_b[..]));
    let slave  = ffi::load_i32(ffi::slice_ptr(slave_b[..]));
    defer {
        let _ = call_i32_1i(g_api.fn_close, slave);
        if !t.alive { let _ = call_i32_1i(g_api.fn_close, master); }
    };

    // Capture slave PTY path via non-variadic `ptsname(master)` for ARM64-safe TIOCSWINSZ resize
    t.slave_tty.clear();
    if g_api.fn_ptsname != 0 {
        let sp = call_u64_1i(g_api.fn_ptsname, master);
        if sp != 0 {
            var sn: u8[>..] = [];
            if ffi::cstr(sp, sn) && sn.len > 0 {
                let take = if sn.len > 64 { 64 } else { sn.len };
                t.slave_tty.append(sn[0..take]);
            }
        }
    }

    // Non-blocking I/O is enforced via non-variadic POSIX `poll()` before read/write
    // (avoiding ARM64 variadic `fcntl(..., O_NONBLOCK)` register-vs-stack ABI mismatch).

    var fa_b:   u8[8] = [0; 8];
    var attr_b: u8[8] = [0; 8];
    let fa_p = ffi::slice_ptr(fa_b[..]);
    let attr_p = ffi::slice_ptr(attr_b[..]);
    if call_i32_1u(g_api.fn_fa_init, fa_p) != 0 { return false; }
    defer { let _ = call_i32_1u(g_api.fn_fa_destroy, fa_p); };

    if call_i32_1u(g_api.fn_attr_init, attr_p) != 0 { return false; }
    defer { let _ = call_i32_1u(g_api.fn_attr_dest, attr_p); };

    // Never hand a task the IDE's other terminal masters or worker descriptors.
    if call_i32_u_s(g_api.fn_attr_flags, attr_p, POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT) != 0 ||
       call_i32_u_2i(g_api.fn_fa_dup2, fa_p, slave, 0) != 0 ||
       call_i32_u_2i(g_api.fn_fa_dup2, fa_p, slave, 1) != 0 ||
       call_i32_u_2i(g_api.fn_fa_dup2, fa_p, slave, 2) != 0 ||
       call_i32_u_i(g_api.fn_fa_close, fa_p, master) != 0 ||
       call_i32_u_i(g_api.fn_fa_close, fa_p, slave) != 0 { return false; }

    var cwd_c: u8[>..] = [];
    if cwd.len > 0 {
        cstr_buf(cwd, cwd_c);
        if call_i32_2u(g_api.fn_fa_chdir, fa_p, ffi::slice_ptr(cwd_c[..])) != 0 { return false; }
    }

    var sh_c: u8[>..] = [];
    cstr_buf(sh, sh_c);
    var arg1_c: u8[>..] = [];
    // Submit a complete task as one argument at spawn time. No shell prompt,
    // line discipline or pending user input can consume part of the command.
    var command_c: u8[>..] = [];
    if t.is_task {
        cstr_buf(if base == "zsh" { "-fc" } else { "-c" }, arg1_c);
        cstr_buf(command, command_c);
    } else {
        cstr_buf("-i", arg1_c);
    }
    var argv_b: u8[32] = [0; 32];
    let argv_p = ffi::slice_ptr(argv_b[..]);
    ffi::store_u64(argv_p, ffi::slice_ptr(sh_c[..]));
    ffi::store_u64(argv_p + 8, ffi::slice_ptr(arg1_c[..]));
    if t.is_task { ffi::store_u64(argv_p + 16, ffi::slice_ptr(command_c[..])); }

    // Inherit full parent environment via `_NSGetEnviron()` (preserving SSH_AUTH_SOCK, TMPDIR, API keys, proxies)
    // while guaranteeing TERM=xterm-256color, COLORTERM=truecolor, LANG=en_US.UTF-8 & Homebrew PATH.
    var e_term: u8[>..] = []; cstr_buf("TERM=xterm-256color", e_term);
    var e_ct:   u8[>..] = []; cstr_buf("COLORTERM=truecolor", e_ct);
    var e_lang: u8[>..] = []; cstr_buf("LANG=en_US.UTF-8", e_lang);
    var e_lct:  u8[>..] = []; cstr_buf("LC_CTYPE=UTF-8", e_lct);
    var e_path: u8[>..] = [];
    var tmp_v: u8[>..] = [];
    e_path.append("PATH=");
    if env("PATH", tmp_v) && tmp_v.len > 0 {
        if find(tmp_v[..], "/opt/homebrew/bin") < 0 { e_path.append("/opt/homebrew/bin:/usr/local/bin:"); }
        e_path.append(tmp_v[..]);
    } else {
        e_path.append("/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin");
    }
    e_path.push(0);

    var env_ptrs: u64[>..] = [];
    for i in exports.len {
        if profile.len > 0 && exports[i].profile[..] == profile {
            env_ptrs.push(ffi::slice_ptr(exports[i].entry[..]));
        }
    }
    if !overridden(exports, profile, "TERM") { env_ptrs.push(ffi::slice_ptr(e_term[..])); }
    if !overridden(exports, profile, "COLORTERM") { env_ptrs.push(ffi::slice_ptr(e_ct[..])); }
    if !overridden(exports, profile, "LANG") { env_ptrs.push(ffi::slice_ptr(e_lang[..])); }
    if !overridden(exports, profile, "LC_CTYPE") { env_ptrs.push(ffi::slice_ptr(e_lct[..])); }
    if !overridden(exports, profile, "PATH") { env_ptrs.push(ffi::slice_ptr(e_path[..])); }
    if g_api.fn_environ != 0 {
        let ep_ptr = call_u64_0(g_api.fn_environ);
        if ep_ptr != 0 {
            let env_arr = ffi::load_u64(ep_ptr);
            if env_arr != 0 {
                var ei: u64 = 0;
                var ev_s: u8[>..] = [];
                while ei < 240 {
                    let cur_p = ffi::load_u64(env_arr + ei * 8);
                    if cur_p == 0 { break; }
                    ev_s.clear();
                    if ffi::cstr(cur_p, ev_s) {
                        let separator = find(ev_s[..], "=");
                        if separator > 0 && !overridden(exports, profile, ev_s[0..separator]) &&
                           !starts_with(ev_s[..], "TERM=") &&
                           !starts_with(ev_s[..], "COLORTERM=") &&
                           !starts_with(ev_s[..], "LANG=") &&
                           !starts_with(ev_s[..], "LC_CTYPE=") &&
                           !starts_with(ev_s[..], "PATH=") {
                            env_ptrs.push(cur_p);
                        }
                    }
                    ei += 1;
                }
            }
        }
    }
    env_ptrs.push(0);
    var envp_b: u8[>..] = [];
    envp_b.resize(env_ptrs.len * 8, 0);
    let envp: u64 = ffi::slice_ptr(envp_b[..]);
    for pi in env_ptrs.len {
        ffi::store_u64(envp + (pi as u64) * 8, env_ptrs[pi]);
    }

    var pid_b: u8[4] = [0; 4];
    let rc = call_i32_6u(
        g_api.fn_spawn,
        ffi::slice_ptr(pid_b[..]),
        ffi::slice_ptr(sh_c[..]),
        fa_p,
        attr_p,
        argv_p,
        envp,
    );
    let child_pid = ffi::load_i32(ffi::slice_ptr(pid_b[..]));
    if rc != 0 || child_pid <= 0 { return false; }
    t.master_fd = master;
    t.pid = child_pid;
    t.alive = true;
    return true;
}

// Non-variadic POSIX `poll(fd, events, 0)` (100% Apple Silicon ARM64 ABI safe).
// Prevents UI-thread deadlock when variadic `fcntl(..., O_NONBLOCK)` cannot pass stack args via register ABI.
fn pty_poll_revents(fd: i32, ev_mask: u8) -> i32 {
    if fd < 0 || g_api.fn_poll == 0 { return 0; }
    var pfd: u8[8] = [0; 8];
    let base = ffi::slice_ptr(pfd[..]);
    ffi::store_i32(base, fd);
    pfd[4] = ev_mask;
    pfd[5] = 0;
    let rc = call_i32_u_u_i(g_api.fn_poll, base, 1, 0);
    if rc <= 0 { return 0; }
    let lo: i32 = pfd[6];
    let hi: i32 = pfd[7];
    return lo | (hi << 8);
}

fn write_bytes(t: TermSession&, data: const u8[:]) -> bool {
    if is_windows_host() {
        if !t.alive || data.len == 0 { return false; }
        t.scroll_offset = 0;
        t.follow_tail = true;
        return stdio_proc::write_all(t.win_proc, data);
    }
    if !t.alive || t.master_fd < 0 || data.len == 0 || !ensure_pty_api() { return false; }
    // Never block UI thread if PTY write buffer is full (POLLOUT = 0x04)
    if (pty_poll_revents(t.master_fd, 4) & 4) == 0 { return false; }
    t.scroll_offset = 0;
    t.follow_tail = true;
    let n = call_i64_i_u_u(g_api.fn_write, t.master_fd, ffi::slice_ptr(data), data.len as u64);
    return n == data.len;
}

// ARM64-safe real TIOCSWINSZ + SIGWINCH delivery via non-variadic `posix_spawn("/bin/stty", ["-f", slave_tty, "rows", R, "cols", C])`
fn apply_pty_winsize_stty(master_fd: i32, slave_tty: const u8[:], cols: i64, rows: i64) {
    if !ensure_pty_api() { return; }
    if is_linux_host() {
        if master_fd < 0 || g_api.fn_ioctl == 0 { return; }
        var ws_b: u8[8] = [0; 8];
        let r16 = rows as! u16;
        let c16 = cols as! u16;
        ws_b[0] = (r16 & 0xFF) as! u8;
        ws_b[1] = ((r16 >> 8) & 0xFF) as! u8;
        ws_b[2] = (c16 & 0xFF) as! u8;
        ws_b[3] = ((c16 >> 8) & 0xFF) as! u8;
        let _ = call_i32_i_u_u(g_api.fn_ioctl, master_fd, TIOCSWINSZ_LINUX, ffi::slice_ptr(ws_b[..]));
        return;
    }
    if slave_tty.len == 0 || g_api.fn_spawn == 0 { return; }
    var bin_c:  u8[>..] = []; cstr_buf("/bin/stty", bin_c);
    var f_c:    u8[>..] = []; cstr_buf("-f", f_c);
    var tty_c:  u8[>..] = []; cstr_buf(slave_tty, tty_c);
    var rk_c:   u8[>..] = []; cstr_buf("rows", rk_c);
    var rv_s:   u8[..16] = ""; format(rv_s, rows);
    var rv_c:   u8[>..] = []; cstr_buf(rv_s[..], rv_c);
    var ck_c:   u8[>..] = []; cstr_buf("cols", ck_c);
    var cv_s:   u8[..16] = ""; format(cv_s, cols);
    var cv_c:   u8[>..] = []; cstr_buf(cv_s[..], cv_c);
    var argv_b: u8[64] = [0; 64];
    let ap = ffi::slice_ptr(argv_b[..]);
    ffi::store_u64(ap,      ffi::slice_ptr(bin_c[..]));
    ffi::store_u64(ap + 8,  ffi::slice_ptr(f_c[..]));
    ffi::store_u64(ap + 16, ffi::slice_ptr(tty_c[..]));
    ffi::store_u64(ap + 24, ffi::slice_ptr(rk_c[..]));
    ffi::store_u64(ap + 32, ffi::slice_ptr(rv_c[..]));
    ffi::store_u64(ap + 40, ffi::slice_ptr(ck_c[..]));
    ffi::store_u64(ap + 48, ffi::slice_ptr(cv_c[..]));
    ffi::store_u64(ap + 56, 0);
    var envp_b: u8[8] = [0; 8];
    var pid_b: u8[4] = [0; 4];
    let rc = call_i32_6u(g_api.fn_spawn, ffi::slice_ptr(pid_b[..]), ffi::slice_ptr(bin_c[..]), 0, 0, ap, ffi::slice_ptr(envp_b[..]));
    if rc == 0 {
        let spid = ffi::load_i32(ffi::slice_ptr(pid_b[..]));
        if spid > 0 && g_api.fn_waitpid != 0 {
            var st_b: u8[4] = [0; 4];
            let _ = call_i32_i_u_i(g_api.fn_waitpid, spid, ffi::slice_ptr(st_b[..]), 0);
        }
    }
}

fn resize(t: TermSession&, cols: i64, rows: i64) {
    let nc = ide_state::clamp_term_cols(cols);
    let nr = ide_state::clamp_term_rows(rows);
    if nc == t.cols && nr == t.rows { return; }
    t.content_version += 1;
    t.cols = nc;
    t.rows = nr;
    t.scroll_r_top = 0;
    t.scroll_r_bot = nr - 1;
    ensure_grids(t);
    if is_windows_host() { return; }
    if t.alive && t.slave_tty.len > 0 {
        apply_pty_winsize_stty(t.master_fd, t.slave_tty[..], nc, nr);
    }
}

// Guaranteed non-blocking drain of available PTY bytes (safe to call at 120Hz on the UI thread!)
fn poll_read(t: TermSession&) -> bool {
    if is_windows_host() {
        var out: u8[>..] = [];
        var err: u8[>..] = [];
        let out_n = stdio_proc::read_stdout_nonblock(t.win_proc, out);
        let err_n = stdio_proc::read_stderr_nonblock(t.win_proc, err);
        if out_n > 0 { feed_bytes(t, out[..]); }
        if err_n > 0 { feed_bytes(t, err[..]); }
        var got_any = out_n > 0 || err_n > 0;
        let status = stdio_proc::capture_status(t.win_proc);
        if status != 1 && t.alive {
            t.last_exit_code = if status == 0 { 0 } else { 1 };
            t.alive = false;
            t.pid = -1;
            var exit_msg: u8[..48] = "\n[Process exited with code ";
            format(exit_msg, t.last_exit_code);
            exit_msg.append("]\n");
            feed_bytes(t, exit_msg[..]);
            got_any = true;
        }
        // Keep the redirected pipes open until the child has released its
        // final stdout/stderr bytes. The next poll drains any tail, then
        // closes the native handles once both streams report EOF.
        if !t.alive && out_n <= 0 && err_n <= 0 {
            stdio_proc::close_windows_pipes(t.win_proc);
        }
        return got_any;
    }
    if t.master_fd < 0 || !ensure_pty_api() { return false; }
    var buf: u8[4096] = [0; 4096];
    var got_any = false;
    for _ in 8 {
        let rev = pty_poll_revents(t.master_fd, 1); // POLLIN
        if (rev & 1) == 0 { break; }
        let n = call_i64_i_u_u(g_api.fn_read, t.master_fd, ffi::slice_ptr(buf[..]), 4096);
        if n > 0 {
            feed_bytes(t, buf[0..n]);
            got_any = true;
            if n < 4096 { break; }
        } else {
            break;
        }
    }
    // A PTY can report HUP before waitpid has a status. Reap the child even
    // for a silent command and leave its tab open for the user to inspect.
    if t.alive && t.pid > 0 {
        var st_b: u8[4] = [0; 4];
        let wp = call_i32_i_u_i(g_api.fn_waitpid, t.pid, ffi::slice_ptr(st_b[..]), WNOHANG);
        if wp == t.pid {
            let wstat = ffi::load_i32(ffi::slice_ptr(st_b[..]));
            let signal = wstat & 0x7F;
            t.last_exit_code = if signal > 0 { 128 + signal } else { (wstat >> 8) & 0xFF };
            t.alive = false;
            t.pid = -1;
            var exit_msg: u8[..48] = "\n[Process exited with code ";
            format(exit_msg, t.last_exit_code);
            exit_msg.append("]\n");
            feed_bytes(t, exit_msg[..]);
            got_any = true;
        }
    }
    return got_any;
}

fn paste_text(t: TermSession&, data: const u8[:]) -> bool {
    if data.len == 0 { return false; }
    if t.bracketed_paste {
        var wrapped: u8[>..] = [];
        wrapped.append("\x1b[200~");
        wrapped.append(data);
        wrapped.append("\x1b[201~");
        return write_bytes(t, wrapped[..]);
    }
    return write_bytes(t, data);
}

fn close_session(t: TermSession&) {
    if is_windows_host() {
        stdio_proc::terminate(t.win_proc);
        t.slave_tty.clear();
        free_slot(t.slot);
        t.slot = -1;
        t.master_fd = -1;
        t.pid = -1;
        t.alive = false;
        return;
    }
    if ensure_pty_api() {
        if t.pid > 0 && t.alive {
            // Terminate the entire session process group created by POSIX_SPAWN_SETSID so sub-processes never leak
            let _ = call_i32_2i(g_api.fn_kill, -t.pid, SIGHUP);
            let _ = call_i32_2i(g_api.fn_kill, -t.pid, SIGTERM);
            let _ = call_i32_2i(g_api.fn_kill, t.pid, SIGHUP);
            let killed = call_i32_2i(g_api.fn_kill, t.pid, SIGKILL) == 0;
            var st_b: u8[4] = [0; 4];
            let _ = call_i32_i_u_i(g_api.fn_waitpid, t.pid, ffi::slice_ptr(st_b[..]), if killed { 0 } else { WNOHANG });
        }
        if t.master_fd >= 0 {
            let _ = call_i32_1i(g_api.fn_close, t.master_fd);
        }
    }
    t.slave_tty.clear();
    free_slot(t.slot);
    t.slot = -1;
    t.master_fd = -1;
    t.pid = -1;
    t.alive = false;
}
