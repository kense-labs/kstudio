// Kense Domain Layer: Editable Multi-Line Text Buffer & Undo/Redo Engine (Zero I/O).
// Provides real IDE editing semantics (insert/delete/newline/backspace, cursor navigation,
// dirty tracking, in-buffer search, and bounded Undo/Redo history) with `k verify` contracts.

namespace text_buffer;

import std;

const MAX_UNDO_DEPTH:    i64 = 128;
const MAX_LINE_LEN:      i64 = 512;
const MAX_BUF_LINES:     i64 = 1000000;
const LARGE_FILE_LINES:  i64 = 50000;
const LARGE_FILE_BYTES:  i64 = 20971520; // 20 MiB (aligned with kstudio-rust)
const MAX_EXTRA_CURSORS: i64 = 16;

// UI thread only. Slots 0..3 belong to the four panes, 4 to transient disk edits.
var g_ovf_0:  u8[>..] = [];
var g_ovf_1:  u8[>..] = [];
var g_ovf_2:  u8[>..] = [];
var g_ovf_3:  u8[>..] = [];
var g_ovf_4:  u8[>..] = [];
var g_undo_0: u8[>..] = [];
var g_undo_1: u8[>..] = [];
var g_undo_2: u8[>..] = [];
var g_undo_3: u8[>..] = [];
var g_undo_4: u8[>..] = [];

fn ovf_arena_mut(slot: i32) -> u8[>..]& {
    if slot == 1 { return g_ovf_1; }
    if slot == 2 { return g_ovf_2; }
    if slot == 3 { return g_ovf_3; }
    if slot == 4 { return g_ovf_4; }
    if slot != 0 { abort("unknown editor arena slot"); }
    return g_ovf_0;
}

fn ovf_arena_ref(slot: i32) -> const u8[:] {
    if slot == 1 { return g_ovf_1[..]; }
    if slot == 2 { return g_ovf_2[..]; }
    if slot == 3 { return g_ovf_3[..]; }
    if slot == 4 { return g_ovf_4[..]; }
    if slot != 0 { abort("unknown editor arena slot"); }
    return g_ovf_0[..];
}

fn undo_arena_mut(slot: i32) -> u8[>..]& {
    if slot == 1 { return g_undo_1; }
    if slot == 2 { return g_undo_2; }
    if slot == 3 { return g_undo_3; }
    if slot == 4 { return g_undo_4; }
    if slot != 0 { abort("unknown editor arena slot"); }
    return g_undo_0;
}

fn undo_arena_ref(slot: i32) -> const u8[:] {
    if slot == 1 { return g_undo_1[..]; }
    if slot == 2 { return g_undo_2[..]; }
    if slot == 3 { return g_undo_3[..]; }
    if slot == 4 { return g_undo_4[..]; }
    if slot != 0 { abort("unknown editor arena slot"); }
    return g_undo_0[..];
}

struct BufLine {
    // Keep the physical separator with the following line. A splice leaves
    // both delimiters outside the replaced range untouched.
    crlf_before:  bool      = false,
    text:         u8[..512] = "",
    overflow_off: i64       = -1,
    overflow_len: i64       = 0,
}

struct ExtraCursor {
    line:        i64  = 0,
    col:         i64  = 0,
    has_sel:     bool = false,
    anchor_line: i64  = 0,
    anchor_col:  i64  = 0,
}

struct UndoSnapshot {
    group_id:    i64      = 0,
    cursor_line: i64      = 0,
    cursor_col:  i64      = 0,
    after_line:  i64      = 0,
    after_col:   i64      = 0,
    line_idx:    i64      = 0,
    end_line:    i64      = 0, // inclusive end line before edit (kind == 3)
    after_end:   i64      = 0, // inclusive end line after edit (kind == 3)
    before_off:  i64      = 0, // byte offset in b.undo_arena (kind == 3)
    before_len:  i64      = 0,
    after_off:   i64      = 0, // byte offset in b.undo_arena (kind == 3)
    after_len:   i64      = 0,
    kind:        i32      = 0, // 0 = edit line, 1 = insert line, 2 = delete line, 3 = bulk range, 4 = EOL
    before_crlf: bool     = false,
    after_crlf:  bool     = false,
    before:      u8[..512] = "",
    after:       u8[..512] = "",
}

struct TextBuffer {
    arena_slot:       i32               = 0,
    cursor_line:      i64               = 0,
    cursor_col:       i64               = 0,
    has_sel:          bool              = false,
    sel_anchor_line:  i64               = 0,
    sel_anchor_col:   i64               = 0,
    eol_crlf:         bool              = false,
    load_complete:    bool              = true,
    large_file_mode:  bool              = false,
    dirty:            bool              = false,
    undo_len:         i64               = 0,
    redo_len:         i64               = 0,
    undo_group_seq:   i64               = 1,
    active_group_id:  i64               = 0,
    extra_cursor_len: i64               = 0,
    extra_cursors:    ExtraCursor[16]   = [ExtraCursor { .. }; 16],
    undo_stack:       UndoSnapshot[128] = [UndoSnapshot { .. }; 128],
    redo_stack:       UndoSnapshot[128] = [UndoSnapshot { .. }; 128],
    folded_starts:    i64[..64]         = [],
    fold_cache_s:     i64[..256]        = [],
    fold_cache_e:     i64[..256]        = [],
    fold_dirty:       bool              = true,
    // The primary view owns the arrays. Mutations invalidate their prefix here,
    // including grouped edits whose first changed line differs from the caret.
    lex_valid_lines:  i64               = 0,
    lex_last_edit:    i64               = MAX_BUF_LINES,
    lines:            BufLine[>..]      = [],
}

// A preview is never a valid replacement for the complete file.
fn save_shape_valid(complete: bool, lines: i64) -> bool
    ensures complete_only: result == (complete && lines > 0 && lines <= MAX_BUF_LINES)
{
    return complete && lines > 0 && lines <= MAX_BUF_LINES;
}

fn can_save(b: const TextBuffer&) -> bool {
    if !save_shape_valid(b.load_complete, b.lines.len) { return false; }
    let bytes = ovf_arena_ref(b.arena_slot);
    for i in b.lines.len {
        let ln .= b.lines[i];
        if ln.overflow_off >= 0 && (ln.overflow_len <= MAX_LINE_LEN ||
            ln.overflow_off > bytes.len || ln.overflow_len > bytes.len - ln.overflow_off) { return false; }
    }
    return true;
}

fn large_file_shape(complete: bool, byte_len: i64, line_count: i64) -> bool
    requires valid_bytes: byte_len >= 0
    requires valid_lines: line_count >= 0
    ensures exact: result == (!complete || byte_len > LARGE_FILE_BYTES || line_count > LARGE_FILE_LINES)
{
    return !complete || byte_len > LARGE_FILE_BYTES || line_count > LARGE_FILE_LINES;
}

// Copy all history and overflow bytes while retaining the destination's own storage.
fn clone_buffer(src: const TextBuffer&, dst: TextBuffer&) -> bool {
    let slot = dst.arena_slot;
    if src.arena_slot == slot { return false; }
    var snapshot: TextBuffer = copy(src);
    dst = copy(snapshot);
    dst.lex_valid_lines = 0;
    dst.lex_last_edit = MAX_BUF_LINES;
    dst.arena_slot = slot;
    let ovf .= ovf_arena_mut(slot);
    let undo_bytes .= undo_arena_mut(slot);
    ovf.clear();
    undo_bytes.clear();
    ovf.append(ovf_arena_ref(src.arena_slot));
    undo_bytes.append(undo_arena_ref(src.arena_slot));
    return true;
}

// Replacing a range must fit in full. Subtract first so even a huge input cannot wrap.
fn span_fits(total: i64, removed: i64, added: i64) -> bool
    requires count: total >= 1 && total <= MAX_BUF_LINES
    requires valid_range: removed >= 1 && removed <= total
    requires positive: added >= 1 && added <= MAX_BUF_LINES + 1
    ensures iff_fits: result == (total - removed + added <= MAX_BUF_LINES)
    ensures reject_oversize: !(added > MAX_BUF_LINES) || !result
{
    return added <= MAX_BUF_LINES - (total - removed);
}

fn count_lines_capped(content: const u8[:]) -> i64
    ensures bounded: result >= 1 && result <= MAX_BUF_LINES + 1
    ensures feasible: result - 1 <= content.len
{
    var count: i64 = 1;
    var i: i64 = 0;
    while i < content.len && count <= MAX_BUF_LINES
        invariant 0 <= i && i <= content.len && count >= 1 && count <= MAX_BUF_LINES + 1 && count - 1 <= i
        decreases content.len - i
    {
        if content[i] == '\n' { count += 1; }
        i += 1;
    }
    return count;
}

// Formally verified cursor line clamping
fn clamp_line(line: i64, line_count: i64) -> i64
    requires valid_count: line_count >= 0 && line_count <= 1000000
    ensures empty_zero: !(line_count == 0) || (result == 0)
    ensures in_bounds: !(line_count > 0) || (result >= 0 && result < line_count)
{
    if line_count <= 0 { return 0; }
    if line < 0 { return 0; }
    if line >= line_count { return line_count - 1; }
    return line;
}

// Formally verified cursor column clamping
fn clamp_col(col: i64, line_len: i64) -> i64
    requires valid_len: line_len >= 0
    ensures in_bounds: result >= 0 && result <= line_len
    ensures preserve: col < 0 || col > line_len || result == col
    ensures clamp_tail: col < line_len || result == line_len
{
    if col < 0 { return 0; }
    if col > line_len { return line_len; }
    return col;
}

// Formally verified scroll top line clamping for viewport
fn clamp_scroll_top(scroll_top: i64, line_count: i64, visible_lines: i64) -> i64
    requires valid_count: line_count >= 0 && line_count <= 1000000
    requires valid_vis: visible_lines >= 1 && visible_lines <= 1000
    ensures non_neg: result >= 0
    ensures fits_tail: !(line_count <= visible_lines) || (result == 0)
    ensures max_tail: !(line_count > visible_lines) || (result <= line_count - visible_lines)
{
    if line_count <= visible_lines { return 0; }
    let max_top = line_count - visible_lines;
    if scroll_top < 0 { return 0; }
    if scroll_top > max_top { return max_top; }
    return scroll_top;
}

// Formally verified next undo count (capped at MAX_UNDO_DEPTH)
fn next_undo_count(cur: i64) -> i64
    requires bounded: cur >= 0 && cur <= MAX_UNDO_DEPTH
    ensures capped: result >= 1 && result <= MAX_UNDO_DEPTH
{
    if cur >= MAX_UNDO_DEPTH { return MAX_UNDO_DEPTH; }
    return cur + 1;
}

// Formally verified selection endpoint ordering helpers
fn sel_min_line(a: i64, b: i64) -> i64
    requires valid: a >= 0 && a <= MAX_BUF_LINES && b >= 0 && b <= MAX_BUF_LINES
    ensures le_both: result <= a && result <= b
    ensures eq_one: result == a || result == b
{
    if a <= b { return a; }
    return b;
}

fn sel_max_line(a: i64, b: i64) -> i64
    requires valid: a >= 0 && a <= MAX_BUF_LINES && b >= 0 && b <= MAX_BUF_LINES
    ensures ge_both: result >= a && result >= b
    ensures eq_one: result == a || result == b
{
    if a >= b { return a; }
    return b;
}

// Formally verified extra-cursor count clamping
fn clamp_extra_cursors(cnt: i64) -> i64
    requires finite: cnt >= -100 && cnt <= 1000
    ensures bounded: result >= 0 && result <= MAX_EXTRA_CURSORS
{
    if cnt < 0 { return 0; }
    if cnt > MAX_EXTRA_CURSORS { return MAX_EXTRA_CURSORS; }
    return cnt;
}

fn clamp_undo_depth(depth: i64) -> i64
    requires finite: depth >= -10 && depth <= 10000
    ensures bounded: result >= 0 && result <= MAX_UNDO_DEPTH
{
    if depth <= 0 { return 0; }
    if depth >= MAX_UNDO_DEPTH { return MAX_UNDO_DEPTH; }
    return depth;
}

fn clamp_fold_range_end(start_line: i64, end_line: i64, line_count: i64) -> i64
    requires valid: line_count >= 1 && line_count <= MAX_BUF_LINES && start_line >= 0 && start_line < line_count && end_line >= -1 && end_line <= MAX_BUF_LINES
    ensures ordered: result == -1 || (result > start_line && result < line_count)
{
    if end_line <= start_line || end_line >= line_count { return -1; }
    return end_line;
}

fn next_group_id(cur_id: i64) -> i64
    requires valid: cur_id >= 0 && cur_id <= 1000000000
    ensures monotonic: result == cur_id + 1 && result > cur_id
{
    return cur_id + 1;
}

// Formally verified bulk-undo / overflow arena bounds check
fn bulk_slice_in_bounds(off: i64, slen: i64, arena_len: i64) -> bool
    requires valid_arena: arena_len >= 0 && arena_len <= 1073741824
    requires valid_off: off >= -1 && off <= 1073741824
    requires valid_len: slen >= 0 && slen <= 1073741824
    ensures exact: result == (off >= 0 && off <= arena_len && slen <= arena_len - off)
{
    return off >= 0 && off <= arena_len && slen <= arena_len - off;
}

fn cpy512(dst: u8[..512]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 512 { snap_utf8_boundary(src, 512) } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

// Store full unbounded line content in per-buffer overflow arena when len > 512 bytes
fn set_line_full(arena: u8[>..]&, ln: BufLine&, src: const u8[:]) {
    cpy512(ln.text, src);
    if src.len > 512 {
        ln.overflow_off = arena.len;
        ln.overflow_len = src.len;
        arena.append(src);
    } else {
        ln.overflow_off = -1;
        ln.overflow_len = 0;
    }
}

fn line_full_slice(arena: const u8[:], ln: const BufLine&) -> const u8[:] {
    if ln.overflow_off >= 0 && ln.overflow_len > 0 && ln.overflow_off + ln.overflow_len <= arena.len {
        return arena[ln.overflow_off..ln.overflow_off + ln.overflow_len];
    }
    return ln.text[..];
}

// A column is a UTF-8 byte offset into the complete line, never its inline cache.
fn line_text(b: const TextBuffer&, idx: i64) -> const u8[:] {
    return line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[idx]);
}

fn separator_for_edit(exact: bool, incoming: bool, keep: bool, existing: bool, fallback: bool) -> bool
    ensures history: !exact || result == incoming
    ensures untouched: exact || !keep || result == existing
    ensures inserted: exact || keep || result == fallback
{
    if exact { return incoming; }
    if keep { return existing; }
    return fallback;
}

fn append_line_range(b: const TextBuffer&, first: i64, last: i64, dst: u8[>..]&) {
    for i in first..(last + 1) {
        if i > first {
            if b.lines[i].crlf_before { dst.push('\r'); }
            dst.push('\n');
        }
        dst.append(line_text(b, i));
    }
}

// Splice `lines[sl..=el]` with newline-separated `new_text` (preserving >512B overflow lines).
// Returns the inserted line count, or -1 without modifying the buffer on failure.
fn splice_line_range_raw(b: TextBuffer&, sl: i64, el: i64, new_text: const u8[:], exact_breaks: bool = false) -> i64 {
    if !b.load_complete || sl < 0 || el < sl || el >= b.lines.len { return -1; }
    if !span_fits(b.lines.len, el - sl + 1, count_lines_capped(new_text)) { return -1; }
    var repl: BufLine[>..] = [];
    var crlf = b.lines[sl].crlf_before;
    var start: i64 = 0;
    var i: i64 = 0;
    while i <= new_text.len {
        if i == new_text.len || new_text[i] == '\n' {
            var end = i;
            if i < new_text.len && end > start && new_text[end - 1] == '\r' { end -= 1; }
            var ln = BufLine { crlf_before: crlf, .. };
            crlf = end < i;
            if end > start { set_line_full(ovf_arena_mut(b.arena_slot), ln, new_text[start..end]); }
            repl.push(ln);
            start = i + 1;
        }
        i += 1;
    }
    if repl.len == 0 { repl.push(BufLine { .. }); }
    let old_cnt = el - sl + 1;
    let new_cnt = repl.len;
    for j in 1..new_cnt {
        let keep = new_cnt == old_cnt;
        let old = if keep { b.lines[sl + j].crlf_before } else { false };
        repl[j].crlf_before = separator_for_edit(exact_breaks, repl[j].crlf_before, keep, old, b.eol_crlf);
    }
    let old_total = b.lines.len;
    let new_total = old_total - old_cnt + new_cnt;
    if new_cnt > old_cnt {
        let delta = new_cnt - old_cnt;
        for _ in delta { b.lines.push(BufLine { .. }); }
        var k = old_total - 1;
        while k > el {
            b.lines[k + delta] = b.lines[k];
            k -= 1;
        }
    } else if new_cnt < old_cnt {
        let delta = old_cnt - new_cnt;
        for k in (el + 1)..old_total {
            b.lines[k - delta] = b.lines[k];
        }
        b.lines.resize(new_total);
    }
    for j in new_cnt {
        b.lines[sl + j] = repl[j];
    }
    if new_cnt != old_cnt {
        shift_folds(b, sl, new_cnt - old_cnt);
    }
    b.fold_dirty = true;
    invalidate_lex(b, sl, true);
    return new_cnt;
}

// Atomic bulk/overflow range edit recorded as 1 single UndoSnapshot (kind == 3)
fn replace_line_range_with_undo(
    b: TextBuffer&,
    sl_in: i64,
    el_in: i64,
    new_text: const u8[:],
    after_line: i64,
    after_col: i64,
    exact_breaks: bool = false,
) {
    ensure_non_empty(b);
    let sl = clamp_line(sl_in, b.lines.len);
    var el = clamp_line(el_in, b.lines.len);
    if el < sl { el = sl; }
    if !b.load_complete || !span_fits(b.lines.len, el - sl + 1, count_lines_capped(new_text)) { return; }
    let u_a .= undo_arena_mut(b.arena_slot);
    let before_off = u_a.len;
    append_line_range(b, sl, el, u_a);
    let before_len = u_a.len - before_off;
    let after_off = u_a.len;
    let orig_cl = b.cursor_line;
    let orig_cc = b.cursor_col;
    let new_cnt = splice_line_range_raw(b, sl, el, new_text, exact_breaks);
    if new_cnt < 0 { u_a.resize(before_off); return; }
    let after_end = sl + new_cnt - 1;
    append_line_range(b, sl, after_end, u_a);
    let after_len = u_a.len - after_off;
    let snap = UndoSnapshot {
        cursor_line: orig_cl,
        cursor_col:  orig_cc,
        after_line:  clamp_line(after_line, b.lines.len),
        after_col:   after_col,
        line_idx:    sl,
        end_line:    el,
        after_end:   after_end,
        before_off:  before_off,
        before_len:  before_len,
        after_off:   after_off,
        after_len:   after_len,
        kind:        3,
        ..
    };
    push_undo(b, snap);
    b.cursor_line = clamp_line(after_line, b.lines.len);
    b.cursor_col = clamp_col(after_col, line_text(b, b.cursor_line).len);
    b.dirty = true;
    b.fold_dirty = true;
}

// Snap a byte offset onto a valid UTF-8 leading byte (never lands mid-multibyte char)
fn snap_utf8_boundary(s: const u8[:], col: i64) -> i64 {
    var c = if col < 0 { 0 } else if col > s.len { s.len } else { col };
    while c > 0 && c < s.len && (s[c] & 0xC0) == 0x80 {
        c -= 1;
    }
    return c;
}

fn begin_undo_group(b: TextBuffer&) {
    if b.active_group_id == 0 {
        b.undo_group_seq += 1;
        b.active_group_id = b.undo_group_seq;
    }
}

fn end_undo_group(b: TextBuffer&) {
    b.active_group_id = 0;
}

fn clear_extra_cursors(b: TextBuffer&) {
    b.extra_cursor_len = 0;
}

fn ensure_non_empty(b: TextBuffer&) {
    if b.lines.len == 0 {
        b.lines.push(BufLine { .. });
    }
    b.cursor_line = clamp_line(b.cursor_line, b.lines.len);
    b.cursor_col = snap_utf8_boundary(line_text(b, b.cursor_line), b.cursor_col);
}

fn load_text(b: TextBuffer&, content: const u8[:]) {
    b.lines.clear();
    b.lex_valid_lines = 0;
    b.lex_last_edit = MAX_BUF_LINES;
    ovf_arena_mut(b.arena_slot).clear();
    undo_arena_mut(b.arena_slot).clear();
    b.folded_starts.clear();
    b.fold_cache_s.clear();
    b.fold_cache_e.clear();
    b.fold_dirty = true;
    b.undo_len = 0;
    b.redo_len = 0;
    b.active_group_id = 0;
    b.extra_cursor_len = 0;
    b.cursor_line = 0;
    b.cursor_col = 0;
    b.has_sel = false;
    b.sel_anchor_line = 0;
    b.sel_anchor_col = 0;
    b.dirty = false;

    b.load_complete = span_fits(1, 1, count_lines_capped(content));
    var crlf_cnt: i64 = 0;
    var crlf = false;
    var lf_cnt: i64 = 0;
    var start: i64 = 0;
    var i: i64 = 0;
    while i <= content.len {
        if i == content.len || content[i] == '\n' {
            var end = i;
            if i < content.len && end > start && content[end - 1] == '\r' {
                end -= 1;
                crlf_cnt += 1;
            } else if i < content.len {
                lf_cnt += 1;
            }
            var ln = BufLine { crlf_before: crlf, .. };
            crlf = end < i;
            if end > start { set_line_full(ovf_arena_mut(b.arena_slot), ln, content[start..end]); }
            b.lines.push(ln);
            start = i + 1;
            if !b.load_complete && b.lines.len >= LARGE_FILE_LINES { break; }
        }
        i += 1;
    }
    b.eol_crlf = crlf_cnt > lf_cnt;
    b.large_file_mode = large_file_shape(b.load_complete, content.len, b.lines.len);
    ensure_non_empty(b);
}

fn serialize_text(b: const TextBuffer&, out: u8[>..]&) {
    out.clear();
    append_line_range(b, 0, b.lines.len - 1, out);
}

fn compact_arenas_if_needed(b: TextBuffer&) {
    // Compact per-slot overflow arena if > 4 MiB so long editing sessions never leak memory
    let ovf .= ovf_arena_mut(b.arena_slot);
    if ovf.len > 4194304 {
        var next_ovf: u8[>..] = [];
        for i in b.lines.len {
            if b.lines[i].overflow_off >= 0 && b.lines[i].overflow_len > 0 &&
               b.lines[i].overflow_off + b.lines[i].overflow_len <= ovf.len {
                let noff = next_ovf.len;
                next_ovf.append(ovf[b.lines[i].overflow_off..b.lines[i].overflow_off + b.lines[i].overflow_len]);
                b.lines[i].overflow_off = noff;
            }
        }
        ovf.clear();
        if next_ovf.len > 0 { ovf.append(next_ovf[..]); }
    }
    // Compact per-slot bulk-undo arena if > 8 MiB (preserving live undo_stack & redo_stack slices!)
    let ua .= undo_arena_mut(b.arena_slot);
    if ua.len > 8388608 {
        var next_u: u8[>..] = [];
        for i in b.undo_len {
            if b.undo_stack[i].kind == 3 || b.undo_stack[i].kind == 4 {
                let bo = b.undo_stack[i].before_off;
                let bl = b.undo_stack[i].before_len;
                if bo >= 0 && bl > 0 && bo + bl <= ua.len {
                    let nbo = next_u.len;
                    next_u.append(ua[bo..bo + bl]);
                    b.undo_stack[i].before_off = nbo;
                }
                let ao = b.undo_stack[i].after_off;
                let al = b.undo_stack[i].after_len;
                if ao >= 0 && al > 0 && ao + al <= ua.len {
                    let nao = next_u.len;
                    next_u.append(ua[ao..ao + al]);
                    b.undo_stack[i].after_off = nao;
                }
            }
        }
        for i in b.redo_len {
            if b.redo_stack[i].kind == 3 || b.redo_stack[i].kind == 4 {
                let bo = b.redo_stack[i].before_off;
                let bl = b.redo_stack[i].before_len;
                if bo >= 0 && bl > 0 && bo + bl <= ua.len {
                    let nbo = next_u.len;
                    next_u.append(ua[bo..bo + bl]);
                    b.redo_stack[i].before_off = nbo;
                }
                let ao = b.redo_stack[i].after_off;
                let al = b.redo_stack[i].after_len;
                if ao >= 0 && al > 0 && ao + al <= ua.len {
                    let nao = next_u.len;
                    next_u.append(ua[ao..ao + al]);
                    b.redo_stack[i].after_off = nao;
                }
            }
        }
        ua.clear();
        if next_u.len > 0 { ua.append(next_u[..]); }
    }
}

// Clamp before adding lookahead, including when the view is beyond EOF.
fn lex_target(lines: i64, large: bool, top: i64) -> i64
    requires bounded: lines >= 0 && lines <= MAX_BUF_LINES
    ensures in_file: result >= 0 && result <= lines
    ensures small: !(!large || lines <= 4000) || result == lines
    ensures visible: !(top >= 0 && top < lines) || result > top
    ensures lookahead: !(large && top >= 4000 && top <= lines - 160) || result == top + 160
{
    if !large || lines <= 4000 || top >= lines - 160 { return lines; }
    if top <= 3840 { return 4000; }
    return top + 160;
}

// States are the inputs of each line. Resume at the first edit, or replay
// just the last cached line to recover its output when scrolling past it.
fn lex_start(same: bool, valid: i64, cached: i64, target: i64) -> i64
    requires extent: target >= 0 && target <= MAX_BUF_LINES
    ensures range: result >= 0 && result <= target
    ensures owner: result == 0 || (same && result <= valid && result < cached)
    ensures restart: !(same && valid > 0 && valid < cached && valid < target) || result == valid
    ensures extend: !(same && cached > 0 && valid == cached && target > cached) || result == cached - 1
{
    if !same || valid <= 0 || valid > cached { return 0; }
    if target < valid { return target; }
    if valid == cached { return cached - 1; }
    return valid;
}

fn invalidate_lex(b: TextBuffer&, line: i64, structural: bool) {
    if line < b.lex_valid_lines { b.lex_valid_lines = line; }
    // Inserting/removing lines changes the index of the entire suffix.
    if structural { b.lex_last_edit = MAX_BUF_LINES; }
    else if line > b.lex_last_edit { b.lex_last_edit = line; }
}

fn push_undo(b: TextBuffer&, snap_in: UndoSnapshot) {
    invalidate_lex(b, snap_in.line_idx, snap_in.kind != 0);
    var snap = snap_in;
    if b.active_group_id > 0 && snap.group_id == 0 {
        snap.group_id = b.active_group_id;
    }
    b.redo_len = 0;
    b.fold_dirty = true;
    if b.undo_len >= MAX_UNDO_DEPTH {
        for i in 1..MAX_UNDO_DEPTH {
            b.undo_stack[i - 1] = b.undo_stack[i];
        }
        b.undo_stack[MAX_UNDO_DEPTH - 1] = snap;
        b.undo_len = MAX_UNDO_DEPTH;
    } else {
        b.undo_stack[b.undo_len] = snap;
        b.undo_len += 1;
    }
    compact_arenas_if_needed(b);
}

// Insert bytes at a single (line, col) with optional single-line selection [sel_s..sel_e], pushing undo.
// Returns new column after insertion and net byte delta on that line.
fn edit_line_insert_bytes(b: TextBuffer&, li: i64, sel_s_in: i64, sel_e_in: i64, bytes: const u8[:]) -> i64, i64 {
    if !b.load_complete { return 0, 0; }
    let orig_slice = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]);
    let sel_s = if sel_s_in < 0 { 0 } else if sel_s_in > orig_slice.len { orig_slice.len } else { sel_s_in };
    let sel_e = if sel_e_in < sel_s { sel_s } else if sel_e_in > orig_slice.len { orig_slice.len } else { sel_e_in };
    let new_len = orig_slice.len - (sel_e - sel_s) + bytes.len;
    let delta = new_len - orig_slice.len;
    if b.lines[li].overflow_off >= 0 || new_len > 512 {
        var full: u8[>..] = [];
        if sel_s > 0 { full.append(orig_slice[0..sel_s]); }
        if bytes.len > 0 { full.append(bytes); }
        if sel_e < orig_slice.len { full.append(orig_slice[sel_e..orig_slice.len]); }
        replace_line_range_with_undo(b, li, li, full[..], li, clamp_col(sel_s + bytes.len, full.len));
        return sel_s + bytes.len, delta;
    }
    var snap = UndoSnapshot { cursor_line: li, cursor_col: sel_e, after_col: sel_s + bytes.len, line_idx: li, kind: 0, .. };
    cpy512(snap.before, line_text(b, li));
    var rebuilt: u8[..512] = "";
    if sel_s > 0 { rebuilt.append(b.lines[li].text[0..sel_s]); }
    if bytes.len > 0 { rebuilt.append(bytes); }
    if sel_e < line_text(b, li).len { rebuilt.append(b.lines[li].text[sel_e..line_text(b, li).len]); }
    cpy512(b.lines[li].text, rebuilt[..]);
    cpy512(snap.after, rebuilt[..]);
    push_undo(b, snap);
    return sel_s + bytes.len, delta;
}

fn insert_codepoint(b: TextBuffer&, cp: u32) {
    if !b.load_complete { return; }
    if (cp < 32 && cp != '\t') || cp == 127 || cp > 0x10FFFF { return; }
    ensure_non_empty(b);

    var encoded: u8[..4] = "";
    if cp < 0x80 {
        encoded.push(cp as! u8);
    } else if cp < 0x800 {
        encoded.push((0xC0 | (cp >> 6)) as! u8);
        encoded.push((0x80 | (cp & 0x3F)) as! u8);
    } else if cp < 0x10000 {
        encoded.push((0xE0 | (cp >> 12)) as! u8);
        encoded.push((0x80 | ((cp >> 6) & 0x3F)) as! u8);
        encoded.push((0x80 | (cp & 0x3F)) as! u8);
    } else {
        encoded.push((0xF0 | (cp >> 18)) as! u8);
        encoded.push((0x80 | ((cp >> 12) & 0x3F)) as! u8);
        encoded.push((0x80 | ((cp >> 6) & 0x3F)) as! u8);
        encoded.push((0x80 | (cp & 0x3F)) as! u8);
    }

    if b.extra_cursor_len == 0 {
        if has_non_empty_selection(b) { let _ = delete_selection(b); }
        let li = b.cursor_line;
        let col = snap_utf8_boundary(line_text(b, li), clamp_col(b.cursor_col, line_text(b, li).len));
        let new_col, _ = edit_line_insert_bytes(b, li, col, col, encoded[..]);
        b.cursor_col = clamp_col(new_col, line_text(b, li).len);
        b.dirty = true;
        return;
    }

    // Multi-cursor: wrap all cursor edits (incl. replacing extra_cursors selections) in 1 undo group!
    let owns_grp = b.active_group_id == 0;
    if owns_grp { begin_undo_group(b); }
    // Collect cursor indices (primary = -1, extra = 0..extra_cursor_len-1) sorted descending by (line, col)
    var order: i64[17] = [0; 17];
    let total_c = 1 + b.extra_cursor_len;
    order[0] = -1;
    for ci in b.extra_cursor_len { order[1 + ci] = ci; }
    for i in total_c {
        for j in (i + 1)..total_c {
            let a = order[i];
            let c = order[j];
            let al = if a < 0 { b.cursor_line } else { b.extra_cursors[a].line };
            let ac = if a < 0 { b.cursor_col } else { b.extra_cursors[a].col };
            let cl = if c < 0 { b.cursor_line } else { b.extra_cursors[c].line };
            let cc = if c < 0 { b.cursor_col } else { b.extra_cursors[c].col };
            if cl > al || (cl == al && cc > ac) {
                order[i] = c;
                order[j] = a;
            }
        }
    }
    for oi in total_c {
        let idx = order[oi];
        if idx < 0 {
            var sl = b.cursor_line;
            var sc = snap_utf8_boundary(line_text(b, sl), clamp_col(b.cursor_col, line_text(b, sl).len));
            var ec = sc;
            if b.has_sel && b.sel_anchor_line == sl {
                let ac = snap_utf8_boundary(line_text(b, sl), clamp_col(b.sel_anchor_col, line_text(b, sl).len));
                if ac < sc { sc = ac; } else { ec = ac; }
            }
            let nc, delta = edit_line_insert_bytes(b, sl, sc, ec, encoded[..]);
            b.cursor_col = clamp_col(nc, line_text(b, sl).len);
            clear_selection(b);
            for k in 0..oi {
                let prev_i = order[k];
                if prev_i >= 0 && b.extra_cursors[prev_i].line == sl {
                    b.extra_cursors[prev_i].col = clamp_col(b.extra_cursors[prev_i].col + delta, line_text(b, sl).len);
                }
            }
        } else {
            let eli = clamp_line(b.extra_cursors[idx].line, b.lines.len);
            var esc = snap_utf8_boundary(line_text(b, eli), clamp_col(b.extra_cursors[idx].col, line_text(b, eli).len));
            var eec = esc;
            if b.extra_cursors[idx].has_sel && b.extra_cursors[idx].anchor_line == eli {
                let eac = snap_utf8_boundary(line_text(b, eli), clamp_col(b.extra_cursors[idx].anchor_col, line_text(b, eli).len));
                if eac < esc { esc = eac; } else { eec = eac; }
            }
            let nc, delta = edit_line_insert_bytes(b, eli, esc, eec, encoded[..]);
            b.extra_cursors[idx].line = eli;
            b.extra_cursors[idx].col = clamp_col(nc, line_text(b, eli).len);
            b.extra_cursors[idx].has_sel = false;
            b.extra_cursors[idx].anchor_line = eli;
            b.extra_cursors[idx].anchor_col = b.extra_cursors[idx].col;
            for k in 0..oi {
                let prev_i = order[k];
                if prev_i < 0 && b.cursor_line == eli {
                    b.cursor_col = clamp_col(b.cursor_col + delta, line_text(b, eli).len);
                } else if prev_i >= 0 && b.extra_cursors[prev_i].line == eli {
                    b.extra_cursors[prev_i].col = clamp_col(b.extra_cursors[prev_i].col + delta, line_text(b, eli).len);
                }
            }
        }
    }
    if owns_grp { end_undo_group(b); }
    b.dirty = true;
}

fn insert_newline(b: TextBuffer&) {
    if !b.load_complete { return; }
    ensure_non_empty(b);
    if b.lines.len >= MAX_BUF_LINES { return; }
    let li = b.cursor_line;
    let col = clamp_col(b.cursor_col, line_text(b, li).len);

    if b.lines[li].overflow_off >= 0 {
        let full = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]);
        let split = snap_utf8_boundary(full, col);
        var joined: u8[>..] = [];
        joined.append(full[..split]);
        joined.push('\n');
        joined.append(full[split..]);
        replace_line_range_with_undo(b, li, li, joined[..], li + 1, 0);
        return;
    }
    var snap = UndoSnapshot { cursor_line: li, cursor_col: col, line_idx: li, kind: 1, .. };
    cpy512(snap.before, line_text(b, li));

    var tail = BufLine { crlf_before: b.eol_crlf, .. };
    if col < line_text(b, li).len {
        tail.text.append(b.lines[li].text[col..line_text(b, li).len]);
    }
    b.lines[li].text.resize(col);
    cpy512(snap.after, tail.text[..]);
    push_undo(b, snap);

    // Insert tail at li + 1
    b.lines.push(BufLine { .. });
    var k = b.lines.len - 1;
    while k > li + 1 {
        b.lines[k] = b.lines[k - 1];
        k -= 1;
    }
    b.lines[li + 1] = tail;
    shift_folds(b, li + 1, 1);
    b.cursor_line = li + 1;
    b.cursor_col = 0;
    b.dirty = true;
}

// Return whether a complete buffer needs the editor's final-newline command.
fn needs_final_newline(complete: bool, last_line_len: i64) -> bool
    requires nonnegative: last_line_len >= 0
    ensures exact: result == (complete && last_line_len > 0)
{
    return complete && last_line_len > 0;
}

// Add one document-ending separator while preserving the normal undo boundary.
// Empty final lines already represent a trailing separator and are left alone.
fn insert_final_newline(b: TextBuffer&) -> bool {
    if !b.load_complete { return false; }
    ensure_non_empty(b);
    let last = b.lines.len - 1;
    let last_len = line_text(b, last).len;
    if !needs_final_newline(b.load_complete, last_len) { return false; }
    b.cursor_line = last;
    b.cursor_col = last_len;
    b.has_sel = false;
    b.sel_anchor_line = last;
    b.sel_anchor_col = last_len;
    insert_newline(b);
    return true;
}

fn is_empty_auto_pair(a: u8, c: u8) -> bool {
    return (a == '(' && c == ')') || (a == '[' && c == ']') || (a == '{' && c == '}') ||
           (a == '"' && c == '"') || (a == '\'' && c == '\'') || (a == '`' && c == '`');
}

fn backspace_single(b: TextBuffer&, delete_pairs: bool = true) {
    if !b.load_complete { return; }
    ensure_non_empty(b);
    let li = b.cursor_line;
    let col = clamp_col(b.cursor_col, line_text(b, li).len);

    if col > 0 {
        var prev = col - 1;
        while prev > 0 && (line_text(b, li)[prev] & 0xC0) == 0x80 { prev -= 1; }
        // Paired Backspace: deleting `(` in `(|)` deletes both characters atomically!
        let del_end = if delete_pairs && prev == col - 1 && col < line_text(b, li).len &&
                         is_empty_auto_pair(line_text(b, li)[prev], line_text(b, li)[col]) {
            col + 1
        } else {
            col
        };
        if b.lines[li].overflow_off >= 0 {
            let _, _ = edit_line_insert_bytes(b, li, prev, del_end, "");
            b.cursor_col = clamp_col(prev, line_text(b, li).len);
            b.dirty = true;
            return;
        }
        var snap = UndoSnapshot { cursor_line: li, cursor_col: col, after_col: prev, line_idx: li, kind: 0, .. };
        cpy512(snap.before, line_text(b, li));

        var rebuilt: u8[..512] = "";
        if prev > 0 { rebuilt.append(b.lines[li].text[0..prev]); }
        if del_end < line_text(b, li).len { rebuilt.append(b.lines[li].text[del_end..line_text(b, li).len]); }
        cpy512(b.lines[li].text, rebuilt[..]);
        cpy512(snap.after, rebuilt[..]);
        push_undo(b, snap);

        b.cursor_col = prev;
        b.dirty = true;
        return;
    }

    // Join with previous line (even when combined length > 512 bytes!)
    if li > 0 {
        let prev_slice = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li - 1]);
        let cur_slice = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]);
        let prev_len = prev_slice.len;
        if b.lines[li - 1].overflow_off >= 0 || b.lines[li].overflow_off >= 0 || prev_len + cur_slice.len > 512 {
            var joined: u8[>..] = [];
            joined.append(prev_slice);
            joined.append(cur_slice);
            replace_line_range_with_undo(b, li - 1, li, joined[..], li - 1, clamp_col(prev_len, joined.len));
            return;
        }

        var snap = UndoSnapshot { cursor_line: li, cursor_col: 0, line_idx: li - 1, kind: 2, before_crlf: b.lines[li].crlf_before, .. };
        cpy512(snap.before, line_text(b, li - 1));
        cpy512(snap.after, line_text(b, li));
        push_undo(b, snap);

        b.lines[li - 1].text.append(line_text(b, li));
        for k in (li + 1)..b.lines.len {
            b.lines[k - 1] = b.lines[k];
        }
        b.lines.resize(b.lines.len - 1);
        shift_folds(b, li, -1);
        b.cursor_line = li - 1;
        b.cursor_col = prev_len;
        b.dirty = true;
    }
}

fn backspace(b: TextBuffer&, delete_pairs: bool = true) {
    if !b.load_complete { return; }
    ensure_non_empty(b);
    if b.extra_cursor_len == 0 {
        backspace_single(b, delete_pairs);
        return;
    }
    let owns_grp = b.active_group_id == 0;
    if owns_grp { begin_undo_group(b); }
    var order: i64[17] = [0; 17];
    let total_c = 1 + b.extra_cursor_len;
    order[0] = -1;
    for ci in b.extra_cursor_len { order[1 + ci] = ci; }
    for i in total_c {
        for j in (i + 1)..total_c {
            let a = order[i];
            let c = order[j];
            let al = if a < 0 { b.cursor_line } else { b.extra_cursors[a].line };
            let ac = if a < 0 { b.cursor_col } else { b.extra_cursors[a].col };
            let cl = if c < 0 { b.cursor_line } else { b.extra_cursors[c].line };
            let cc = if c < 0 { b.cursor_col } else { b.extra_cursors[c].col };
            if cl > al || (cl == al && cc > ac) { order[i] = c; order[j] = a; }
        }
    }
    for oi in total_c {
        let idx = order[oi];
        if idx < 0 {
            let sl = b.cursor_line;
            var sc = clamp_col(b.cursor_col, line_text(b, sl).len);
            var ec = sc;
            if b.has_sel && b.sel_anchor_line == sl {
                let ac = clamp_col(b.sel_anchor_col, line_text(b, sl).len);
                if ac < sc { sc = ac; } else { ec = ac; }
            }
            if ec > sc {
                let nc, delta = edit_line_insert_bytes(b, sl, sc, ec, "");
                b.cursor_col = clamp_col(nc, line_text(b, sl).len);
                clear_selection(b);
                for k in 0..oi {
                    let pi = order[k];
                    if pi >= 0 && b.extra_cursors[pi].line == sl { b.extra_cursors[pi].col = clamp_col(b.extra_cursors[pi].col + delta, line_text(b, sl).len); }
                }
            } else if sc > 0 {
                var prev = sc - 1;
                while prev > 0 && (line_text(b, sl)[prev] & 0xC0) == 0x80 { prev -= 1; }
                let nc, delta = edit_line_insert_bytes(b, sl, prev, sc, "");
                b.cursor_col = clamp_col(nc, line_text(b, sl).len);
                for k in 0..oi {
                    let pi = order[k];
                    if pi >= 0 && b.extra_cursors[pi].line == sl { b.extra_cursors[pi].col = clamp_col(b.extra_cursors[pi].col + delta, line_text(b, sl).len); }
                }
            }
        } else {
            let eli = clamp_line(b.extra_cursors[idx].line, b.lines.len);
            var esc = clamp_col(b.extra_cursors[idx].col, line_text(b, eli).len);
            var eec = esc;
            if b.extra_cursors[idx].has_sel && b.extra_cursors[idx].anchor_line == eli {
                let eac = clamp_col(b.extra_cursors[idx].anchor_col, line_text(b, eli).len);
                if eac < esc { esc = eac; } else { eec = eac; }
            }
            if eec > esc {
                let nc, delta = edit_line_insert_bytes(b, eli, esc, eec, "");
                b.extra_cursors[idx].col = clamp_col(nc, line_text(b, eli).len);
                b.extra_cursors[idx].has_sel = false;
                for k in 0..oi {
                    let pi = order[k];
                    if pi < 0 && b.cursor_line == eli { b.cursor_col = clamp_col(b.cursor_col + delta, line_text(b, eli).len); }
                    else if pi >= 0 && b.extra_cursors[pi].line == eli { b.extra_cursors[pi].col = clamp_col(b.extra_cursors[pi].col + delta, line_text(b, eli).len); }
                }
            } else if esc > 0 {
                var prev = esc - 1;
                while prev > 0 && (line_text(b, eli)[prev] & 0xC0) == 0x80 { prev -= 1; }
                let nc, delta = edit_line_insert_bytes(b, eli, prev, esc, "");
                b.extra_cursors[idx].col = clamp_col(nc, line_text(b, eli).len);
                for k in 0..oi {
                    let pi = order[k];
                    if pi < 0 && b.cursor_line == eli { b.cursor_col = clamp_col(b.cursor_col + delta, line_text(b, eli).len); }
                    else if pi >= 0 && b.extra_cursors[pi].line == eli { b.extra_cursors[pi].col = clamp_col(b.extra_cursors[pi].col + delta, line_text(b, eli).len); }
                }
            }
        }
    }
    if owns_grp { end_undo_group(b); }
    b.dirty = true;
}

fn eol_change_allowed(complete: bool, current: bool, requested: bool) -> bool
    ensures reject_preview: complete || !result
    ensures no_duplicate: current != requested || !result
    ensures apply_change: !complete || current == requested || result
{
    return complete && current != requested;
}

// Explicit conversion is a single undoable edit. Only mixed files need a
// separator map in the history arena. Snapshots carry that arena across tabs.
fn change_eol(b: TextBuffer&, crlf: bool) -> bool {
    if !can_save(b) { return false; }
    var mixed = false;
    for i in 1..b.lines.len {
        if b.lines[i].crlf_before != b.eol_crlf { mixed = true; break; }
    }
    if !mixed && !eol_change_allowed(b.load_complete, b.eol_crlf, crlf) { return false; }
    var snap = UndoSnapshot { kind: 4, before_crlf: b.eol_crlf, after_crlf: crlf, .. };
    let history .= undo_arena_mut(b.arena_slot);
    if mixed {
        snap.before_off = history.len;
        snap.before_len = b.lines.len - 1;
    }
    for i in 1..b.lines.len {
        if mixed { history.push(if b.lines[i].crlf_before { 1 } else { 0 }); }
        b.lines[i].crlf_before = crlf;
    }
    push_undo(b, snap);
    b.eol_crlf = crlf;
    b.dirty = true;
    return true;
}

fn undo_one(b: TextBuffer&) -> i64 {
    if !b.load_complete { return -1; }
    if b.undo_len <= 0 { return -1; }
    b.undo_len -= 1;
    let snap = b.undo_stack[b.undo_len];
    invalidate_lex(b, snap.line_idx, snap.kind != 0);
    if snap.kind == 0 && snap.line_idx >= 0 && snap.line_idx < b.lines.len {
        cpy512(b.lines[snap.line_idx].text, snap.before[..]);
        b.lines[snap.line_idx].overflow_off = -1;
    } else if snap.kind == 1 && snap.line_idx >= 0 && snap.line_idx + 1 < b.lines.len {
        cpy512(b.lines[snap.line_idx].text, snap.before[..]);
        b.lines[snap.line_idx].overflow_off = -1;
        for k in (snap.line_idx + 2)..b.lines.len {
            b.lines[k - 1] = b.lines[k];
        }
        b.lines.resize(b.lines.len - 1);
    } else if snap.kind == 2 && snap.line_idx >= 0 && snap.line_idx < b.lines.len {
        cpy512(b.lines[snap.line_idx].text, snap.before[..]);
        b.lines[snap.line_idx].overflow_off = -1;
        b.lines.push(BufLine { .. });
        var k = b.lines.len - 1;
        while k > snap.line_idx + 1 {
            b.lines[k] = b.lines[k - 1];
            k -= 1;
        }
        var restored = BufLine { crlf_before: snap.before_crlf, .. };
        cpy512(restored.text, snap.after[..]);
        b.lines[snap.line_idx + 1] = restored;
    } else if snap.kind == 3 && snap.line_idx >= 0 && snap.after_end < b.lines.len &&
              bulk_slice_in_bounds(snap.before_off, snap.before_len, undo_arena_ref(b.arena_slot).len) {
        var restore_tmp: u8[>..] = [];
        restore_tmp.append(undo_arena_ref(b.arena_slot)[snap.before_off..snap.before_off + snap.before_len]);
        let _ = splice_line_range_raw(b, snap.line_idx, snap.after_end, restore_tmp[..], true);
    }
    if b.redo_len < MAX_UNDO_DEPTH {
        b.redo_stack[b.redo_len] = snap;
        b.redo_len += 1;
    }
    if snap.kind == 4 {
        b.eol_crlf = snap.before_crlf;
        let history = undo_arena_ref(b.arena_slot);
        for i in 1..b.lines.len {
            b.lines[i].crlf_before = if snap.before_len > 0 { history[snap.before_off + i - 1] != 0 } else { b.eol_crlf };
        }
    } else {
        b.cursor_line = clamp_line(snap.cursor_line, b.lines.len);
        b.cursor_col = clamp_col(snap.cursor_col, line_text(b, b.cursor_line).len);
    }
    b.dirty = true;
    b.fold_dirty = true;
    return snap.group_id;
}

fn undo(b: TextBuffer&) -> bool {
    if !b.load_complete { return false; }
    if b.undo_len <= 0 { return false; }
    let gid = undo_one(b);
    if gid > 0 {
        while b.undo_len > 0 && b.undo_stack[b.undo_len - 1].group_id == gid {
            let _ = undo_one(b);
        }
    }
    clear_selection(b);
    return true;
}

fn redo_one(b: TextBuffer&) -> i64 {
    if !b.load_complete { return -1; }
    if b.redo_len <= 0 { return -1; }
    b.redo_len -= 1;
    let snap = b.redo_stack[b.redo_len];
    invalidate_lex(b, snap.line_idx, snap.kind != 0);
    if snap.kind == 0 && snap.line_idx >= 0 && snap.line_idx < b.lines.len {
        cpy512(b.lines[snap.line_idx].text, snap.after[..]);
        b.lines[snap.line_idx].overflow_off = -1;
        b.cursor_line = snap.line_idx;
        b.cursor_col = clamp_col(snap.after_col, line_text(b, snap.line_idx).len);
    } else if snap.kind == 1 && snap.line_idx >= 0 && snap.line_idx < b.lines.len {
        let split_col = clamp_col(snap.cursor_col, line_text(b, snap.line_idx).len);
        b.lines[snap.line_idx].text.resize(split_col);
        b.lines[snap.line_idx].overflow_off = -1;
        b.lines.push(BufLine { .. });
        var k = b.lines.len - 1;
        while k > snap.line_idx + 1 {
            b.lines[k] = b.lines[k - 1];
            k -= 1;
        }
        var tail = BufLine { crlf_before: b.eol_crlf, .. };
        cpy512(tail.text, snap.after[..]);
        b.lines[snap.line_idx + 1] = tail;
        b.cursor_line = snap.line_idx + 1;
        b.cursor_col = 0;
    } else if snap.kind == 2 && snap.line_idx >= 0 && snap.line_idx + 1 < b.lines.len {
        let prev_len = line_text(b, snap.line_idx).len;
        let nl = line_text(b, snap.line_idx + 1);
        let take = if prev_len + nl.len > 512 { 512 - prev_len } else { nl.len };
        if take > 0 { b.lines[snap.line_idx].text.append(nl[0..take]); }
        for k in (snap.line_idx + 2)..b.lines.len {
            b.lines[k - 1] = b.lines[k];
        }
        b.lines.resize(b.lines.len - 1);
        b.cursor_line = snap.line_idx;
        b.cursor_col = prev_len;
    } else if snap.kind == 3 && snap.line_idx >= 0 && snap.end_line < b.lines.len &&
              bulk_slice_in_bounds(snap.after_off, snap.after_len, undo_arena_ref(b.arena_slot).len) {
        var apply_tmp: u8[>..] = [];
        apply_tmp.append(undo_arena_ref(b.arena_slot)[snap.after_off..snap.after_off + snap.after_len]);
        let _ = splice_line_range_raw(b, snap.line_idx, snap.end_line, apply_tmp[..], true);
        b.cursor_line = clamp_line(snap.after_line, b.lines.len);
        b.cursor_col = clamp_col(snap.after_col, line_text(b, b.cursor_line).len);
    }
    if snap.kind == 4 {
        b.eol_crlf = snap.after_crlf;
        for i in 1..b.lines.len { b.lines[i].crlf_before = b.eol_crlf; }
    }
    if b.undo_len < MAX_UNDO_DEPTH {
        b.undo_stack[b.undo_len] = snap;
        b.undo_len += 1;
    }
    b.dirty = true;
    b.fold_dirty = true;
    return snap.group_id;
}

fn redo(b: TextBuffer&) -> bool {
    if !b.load_complete { return false; }
    if b.redo_len <= 0 { return false; }
    let gid = redo_one(b);
    if gid > 0 {
        while b.redo_len > 0 && b.redo_stack[b.redo_len - 1].group_id == gid {
            let _ = redo_one(b);
        }
    }
    clear_selection(b);
    return true;
}

fn move_cursor(b: TextBuffer&, dline: i64, dcol: i64) {
    ensure_non_empty(b);
    if dline != 0 {
        b.cursor_line = clamp_line(b.cursor_line + dline, b.lines.len);
        b.cursor_col = snap_utf8_boundary(line_text(b, b.cursor_line), b.cursor_col);
        return;
    }
    if dcol < 0 {
        let steps = -dcol;
        for _ in steps {
            if b.cursor_col > 0 {
                var p = b.cursor_col - 1;
                while p > 0 && (line_text(b, b.cursor_line)[p] & 0xC0) == 0x80 { p -= 1; }
                b.cursor_col = p;
            } else if b.cursor_line > 0 {
                b.cursor_line -= 1;
                b.cursor_col = line_text(b, b.cursor_line).len;
            } else { break; }
        }
    } else if dcol > 0 {
        for _ in dcol {
            let ln_len = line_text(b, b.cursor_line).len;
            if b.cursor_col < ln_len {
                var p = b.cursor_col + 1;
                while p < ln_len && (line_text(b, b.cursor_line)[p] & 0xC0) == 0x80 { p += 1; }
                b.cursor_col = p;
            } else if b.cursor_line + 1 < b.lines.len {
                b.cursor_line += 1;
                b.cursor_col = 0;
            } else { break; }
        }
    }
}

fn find_next(b: const TextBuffer&, needle: const u8[:], start_line: i64) -> i64 {
    if needle.len == 0 || b.lines.len == 0 { return -1; }
    let s = clamp_line(start_line, b.lines.len);
    for off in b.lines.len {
        let li = (s + off) % b.lines.len;
        if find(line_text(b, li), needle) >= 0 {
            return li;
        }
    }
    return -1;
}

fn byte_eq_ci(a: u8, b: u8, match_case: bool) -> bool {
    if match_case { return a == b; }
    let la = if a >= 'A' && a <= 'Z' { a + 32 } else { a };
    let lb = if b >= 'A' && b <= 'Z' { b + 32 } else { b };
    return la == lb;
}

fn find_col_in_line(line: const u8[:], needle: const u8[:], start_col: i64, match_case: bool) -> i64 {
    if needle.len == 0 || needle.len > line.len { return -1; }
    var i = if start_col < 0 { 0 } else { start_col };
    while i + needle.len <= line.len {
        var ok = true;
        for j in needle.len {
            if !byte_eq_ci(line[i + j], needle[j], match_case) { ok = false; break; }
        }
        if ok { return i; }
        i += 1;
    }
    return -1;
}

fn is_word_ch(b: u8) -> bool {
    return (b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z') || (b >= '0' && b <= '9') || b == '_';
}

fn is_space_ch(b: u8) -> bool {
    return b == ' ' || b == '\t' || b == '\r' || b == '\n';
}

// Match single regex atom at pat[pi] against byte ch; returns (matched, next_pi)
fn regex_match_atom(pat: const u8[:], pi: i64, ch: u8, match_case: bool) -> bool, i64 {
    if pi >= pat.len { return false, pi; }
    let p = pat[pi];
    if p == '.' { return true, pi + 1; }
    if p == '\\' && pi + 1 < pat.len {
        let esc = pat[pi + 1];
        if esc == 'd' { return ch >= '0' && ch <= '9', pi + 2; }
        if esc == 'w' { return is_word_ch(ch), pi + 2; }
        if esc == 's' { return is_space_ch(ch), pi + 2; }
        if esc == 'D' { return !(ch >= '0' && ch <= '9'), pi + 2; }
        if esc == 'W' { return !is_word_ch(ch), pi + 2; }
        if esc == 'S' { return !is_space_ch(ch), pi + 2; }
        return byte_eq_ci(ch, esc, match_case), pi + 2;
    }
    if p == '[' {
        var j = pi + 1;
        var neg = false;
        if j < pat.len && pat[j] == '^' { neg = true; j += 1; }
        var hit = false;
        while j < pat.len && pat[j] != ']' {
            if j + 2 < pat.len && pat[j + 1] == '-' && pat[j + 2] != ']' {
                let lo = pat[j];
                let hi = pat[j + 2];
                let c = if !match_case && ch >= 'A' && ch <= 'Z' { ch + 32 } else { ch };
                let l = if !match_case && lo >= 'A' && lo <= 'Z' { lo + 32 } else { lo };
                let h = if !match_case && hi >= 'A' && hi <= 'Z' { hi + 32 } else { hi };
                if c >= l && c <= h { hit = true; }
                j += 3;
            } else {
                if byte_eq_ci(ch, pat[j], match_case) { hit = true; }
                j += 1;
            }
        }
        let next_i = if j < pat.len && pat[j] == ']' { j + 1 } else { j };
        return if neg { !hit } else { hit }, next_i;
    }
    return byte_eq_ci(ch, p, match_case), pi + 1;
}

fn regex_atom_end(pat: const u8[:], pi: i64) -> i64 {
    if pi >= pat.len { return pi; }
    if pat[pi] == '\\' && pi + 1 < pat.len { return pi + 2; }
    if pat[pi] == '[' {
        var j = pi + 1;
        while j < pat.len && pat[j] != ']' { j += 1; }
        return if j < pat.len { j + 1 } else { j };
    }
    return pi + 1;
}

struct RegexState {
    cap_s: i64[10] = [-1; 10],
    cap_e: i64[10] = [-1; 10],
    stack: i64[10] = [0; 10],
    sp: i64 = 0,
    count: i64 = 0,
}

fn valid_capture_span(s: i64, e: i64, len: i64) -> bool
    ensures span_bounds: !result || (s >= 0 && e >= s && e <= len)
    ensures span_exact: result == (s >= 0 && e >= s && e <= len)
{
    return s >= 0 && e >= s && e <= len;
}

// Bounded pure-K regex matcher starting at line[li], pat[pi] with up to 9 capture groups; returns end col or -1
recursive fn regex_match_here_cap(line: const u8[:], li: i64, pat: const u8[:], pi: i64, match_case: bool, depth: i32, st: RegexState&) -> i64 {
    if depth > 64 { return -1; }
    if pi >= pat.len { return if st.sp == 0 { li } else { -1 }; }
    if pat[pi] == '(' {
        if st.sp >= 10 { return -1; }
        let saved = st;
        let g = if st.count < 9 { st.count + 1 } else { 0 };
        if g > 0 {
            st.count = g;
            st.cap_s[g] = li;
            st.cap_e[g] = -1;
        }
        st.stack[st.sp] = g;
        st.sp += 1;
        let r = regex_match_here_cap(line, li, pat, pi + 1, match_case, depth + 1, st);
        if r >= 0 { return r; }
        st = saved;
        return -1;
    }
    if pat[pi] == ')' {
        if st.sp <= 0 { return -1; }
        let saved = st;
        st.sp -= 1;
        let g = st.stack[st.sp];
        if g >= 1 && g <= 9 { st.cap_e[g] = li; }
        let r = regex_match_here_cap(line, li, pat, pi + 1, match_case, depth + 1, st);
        if r >= 0 { return r; }
        st = saved;
        return -1;
    }
    if pat[pi] == '$' && pi + 1 == pat.len {
        return if li == line.len && st.sp == 0 { li } else { -1 };
    }
    let aend = regex_atom_end(pat, pi);
    let has_q = aend < pat.len && (pat[aend] == '*' || pat[aend] == '+' || pat[aend] == '?');
    if has_q {
        let q = pat[aend];
        let after_q = aend + 1;
        if q == '?' {
            if li < line.len {
                let ok, _ = regex_match_atom(pat, pi, line[li], match_case);
                if ok {
                    let saved = st;
                    let r1 = regex_match_here_cap(line, li + 1, pat, after_q, match_case, depth + 1, st);
                    if r1 >= 0 { return r1; }
                    st = saved;
                }
            }
            return regex_match_here_cap(line, li, pat, after_q, match_case, depth + 1, st);
        }
        // Greedy * or + (bounded)
        var max_k = li;
        while max_k < line.len && (max_k - li) < 256 {
            let ok, _ = regex_match_atom(pat, pi, line[max_k], match_case);
            if !ok { break; }
            max_k += 1;
        }
        let min_k = if q == '+' { li + 1 } else { li };
        var k = max_k;
        while k >= min_k {
            let saved = st;
            let r = regex_match_here_cap(line, k, pat, after_q, match_case, depth + 1, st);
            if r >= 0 { return r; }
            st = saved;
            k -= 1;
        }
        return -1;
    }
    if li < line.len {
        let ok, next_pi = regex_match_atom(pat, pi, line[li], match_case);
        if ok { return regex_match_here_cap(line, li + 1, pat, next_pi, match_case, depth + 1, st); }
    }
    return -1;
}

fn expand_regex_replacement(dst: u8[>..]&, line: const u8[:], start: i64, stop: i64, repl: const u8[:], st: const RegexState&) {
    var i: i64 = 0;
    while i < repl.len {
        if repl[i] == '$' && i + 1 < repl.len {
            let nx = repl[i + 1];
            if nx == '$' {
                dst.push('$');
                i += 2;
                continue;
            }
            if nx == '0' {
                if valid_capture_span(start, stop, line.len) { dst.append(line[start..stop]); }
                i += 2;
                continue;
            }
            if nx >= '1' && nx <= '9' {
                let g = (nx - '0') as! i64;
                if valid_capture_span(st.cap_s[g], st.cap_e[g], line.len) {
                    dst.append(line[st.cap_s[g]..st.cap_e[g]]);
                }
                i += 2;
                continue;
            }
        }
        dst.push(repl[i]);
        i += 1;
    }
}

// Find next match (col_start, col_end) on `line` from `start_col` with regex capture state
fn find_span_in_line_cap(line: const u8[:], needle: const u8[:], start_col: i64,
                         match_case: bool, whole_word: bool, use_regex: bool, st: RegexState&) -> i64, i64 {
    st = RegexState { .. };
    if needle.len == 0 { return -1, -1; }
    var col = if start_col < 0 { 0 } else { start_col };
    if use_regex {
        let anchored = needle[0] == '^';
        let pat = if anchored { needle[1..needle.len] } else { needle };
        if anchored {
            if col > 0 { return -1, -1; }
            let e = regex_match_here_cap(line, 0, pat, 0, match_case, 0, st);
            if e > 0 {
                if whole_word && e < line.len && is_word_ch(line[e]) { return -1, -1; }
                return 0, e;
            }
            return -1, -1;
        }
        while col <= line.len {
            st = RegexState { .. };
            let e = regex_match_here_cap(line, col, pat, 0, match_case, 0, st);
            if e > col {
                var ok_w = true;
                if whole_word {
                    if col > 0 && is_word_ch(line[col - 1]) { ok_w = false; }
                    if e < line.len && is_word_ch(line[e]) { ok_w = false; }
                }
                if ok_w { return col, e; }
            }
            col += 1;
        }
        return -1, -1;
    }
    while col + needle.len <= line.len {
        let pos = find_col_in_line(line, needle, col, match_case);
        if pos < 0 { return -1, -1; }
        let end = pos + needle.len;
        var ok_w = true;
        if whole_word {
            if pos > 0 && is_word_ch(line[pos - 1]) { ok_w = false; }
            if end < line.len && is_word_ch(line[end]) { ok_w = false; }
        }
        if ok_w { return pos, end; }
        col = pos + 1;
    }
    return -1, -1;
}

// Find next match (col_start, col_end) on `line` from `start_col` supporting case, whole-word & regex
fn find_span_in_line_ex(line: const u8[:], needle: const u8[:], start_col: i64,
                        match_case: bool, whole_word: bool, use_regex: bool) -> i64, i64 {
    var st = RegexState { .. };
    return find_span_in_line_cap(line, needle, start_col, match_case, whole_word, use_regex, st);
}

fn append_preserved_case(dst: u8[>..]&, orig: const u8[:], repl: const u8[:]) {
    if repl.len == 0 { return; }
    var all_up = orig.len > 0;
    var all_lo = orig.len > 0;
    var cap_first = orig.len > 0 && orig[0] >= 'A' && orig[0] <= 'Z';
    for i in orig.len {
        let c = orig[i];
        if c >= 'a' && c <= 'z' { all_up = false; }
        if c >= 'A' && c <= 'Z' { all_lo = false; if i > 0 { cap_first = false; } }
    }
    for i in repl.len {
        var c = repl[i];
        if all_up && c >= 'a' && c <= 'z' { c -= 32; }
        else if all_lo && c >= 'A' && c <= 'Z' { c += 32; }
        else if cap_first {
            if i == 0 && c >= 'a' && c <= 'z' { c -= 32; }
            else if i > 0 && c >= 'A' && c <= 'Z' { c += 32; }
        }
        dst.push(c);
    }
}

// Column-accurate find across buffer (optionally scoped to current selection!)
fn find_all_spans_ex(b: const TextBuffer&, needle: const u8[:],
                     match_case: bool, whole_word: bool, use_regex: bool, sel_only: bool,
                     out_lines: i64[>..]&, out_c0: i64[>..]&, out_c1: i64[>..]&) {
    out_lines.clear();
    out_c0.clear();
    out_c1.clear();
    if needle.len == 0 { return; }
    var r0: i64 = 0;
    var c0_lim: i64 = 0;
    var r1: i64 = b.lines.len - 1;
    var c1_lim: i64 = 999999;
    if sel_only && b.has_sel {
        r0, c0_lim, r1, c1_lim = normalized_selection(b);
    }
    if r0 < 0 { r0 = 0; }
    if r1 >= b.lines.len { r1 = b.lines.len - 1; }
    for li in r0..(r1 + 1) {
        let txt = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]);
        var col: i64 = if sel_only && b.has_sel && li == r0 { c0_lim } else { 0 };
        let max_c: i64 = if sel_only && b.has_sel && li == r1 { c1_lim } else { txt.len };
        while col <= txt.len && out_lines.len < 4096 {
            let s, e = find_span_in_line_ex(txt, needle, col, match_case, whole_word, use_regex);
            if s < 0 || e > max_c { break; }
            out_lines.push(li);
            out_c0.push(s);
            out_c1.push(e);
            col = if e > s { e } else { s + 1 };
        }
        if out_lines.len >= 4096 { break; }
    }
}

fn replace_span_on_line_ex(b: TextBuffer&, line_idx: i64, col_s: i64, col_e: i64,
                           needle: const u8[:], repl: const u8[:],
                           match_case: bool, whole_word: bool, use_regex: bool, preserve_case: bool) -> i64 {
    if !b.load_complete { return -1; }
    if line_idx < 0 || line_idx >= b.lines.len { return -1; }
    let ln = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[line_idx]);
    if col_s < 0 || col_e < col_s || col_e > ln.len ||
       snap_utf8_boundary(ln, col_s) != col_s || snap_utf8_boundary(ln, col_e) != col_e { return -1; }
    var expanded: u8[>..] = [];
    if use_regex && needle.len > 0 {
        var rstate = RegexState { .. };
        let ms, me = find_span_in_line_cap(ln, needle, col_s, match_case, whole_word, true, rstate);
        if ms == col_s && me == col_e {
            expand_regex_replacement(expanded, ln, col_s, col_e, repl, rstate);
        } else if repl.len > 0 {
            expanded.append(repl);
        }
    } else if repl.len > 0 {
        expanded.append(repl);
    }
    var rep_bytes: u8[>..] = [];
    if preserve_case {
        append_preserved_case(rep_bytes, ln[col_s..col_e], expanded[..]);
    } else if expanded.len > 0 {
        rep_bytes.append(expanded[..]);
    }
    let new_col, _ = edit_line_insert_bytes(b, line_idx, col_s, col_e, rep_bytes[..]);
    b.cursor_line = line_idx;
    b.cursor_col = clamp_col(new_col, line_text(b, line_idx).len);
    b.dirty = true;
    return new_col;
}

fn replace_span_on_line(b: TextBuffer&, line_idx: i64, col_s: i64, col_e: i64,
                        repl: const u8[:], preserve_case: bool) -> i64 {
    return replace_span_on_line_ex(b, line_idx, col_s, col_e, "", repl, false, false, false, preserve_case);
}

fn replace_all_in_buffer_ex(b: TextBuffer&, needle: const u8[:], repl: const u8[:],
                            match_case: bool, whole_word: bool, use_regex: bool,
                            sel_only: bool, preserve_case: bool) -> i64
{
    if !b.load_complete || needle.len == 0 || b.lines.len == 0 { return 0; }
    var r0: i64 = 0;
    var c0: i64 = 0;
    var r1 = b.lines.len - 1;
    var c1: i64 = 0;
    let limit = sel_only && b.has_sel;
    if limit { r0, c0, r1, c1 = normalized_selection(b); }

    // Match against immutable input. One bulk snapshot retains the entire undo group
    // even when the number of matches exceeds MAX_UNDO_DEPTH.
    var rebuilt: u8[>..] = [];
    var count: i64 = 0;
    for li in r0..(r1 + 1) {
        if li > r0 { rebuilt.push('\n'); }
        let line = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]);
        let end = if limit && li == r1 { c1 } else { line.len };
        var pos = if limit && li == r0 { c0 } else { 0 };
        if pos > 0 { rebuilt.append(line[..pos]); }
        while pos < end {
            var rstate = RegexState { .. };
            let start, stop = find_span_in_line_cap(line, needle, pos, match_case, whole_word, use_regex, rstate);
            if start < pos || stop <= start || stop > end { break; }
            if snap_utf8_boundary(line, start) != start || snap_utf8_boundary(line, stop) != stop { return 0; }
            rebuilt.append(line[pos..start]);
            if use_regex {
                var exp: u8[>..] = [];
                expand_regex_replacement(exp, line, start, stop, repl, rstate);
                if preserve_case { append_preserved_case(rebuilt, line[start..stop], exp[..]); }
                else { rebuilt.append(exp[..]); }
            } else if preserve_case { append_preserved_case(rebuilt, line[start..stop], repl); }
            else { rebuilt.append(repl); }
            pos = stop;
            count += 1;
        }
        rebuilt.append(line[pos..]);
    }
    if count == 0 || !span_fits(b.lines.len, r1 - r0 + 1, count_lines_capped(rebuilt[..])) { return 0; }
    replace_line_range_with_undo(b, r0, r1, rebuilt[..], b.cursor_line, b.cursor_col);
    clear_selection(b);
    return count;
}

fn find_all_lines(b: const TextBuffer&, needle: const u8[:], match_case: bool, out_lines: i64[>..]&) {
    out_lines.clear();
    if needle.len == 0 { return; }
    for li in b.lines.len {
        if out_lines.len >= 256 { break; }
        if find_col_in_line(line_text(b, li), needle, 0, match_case) >= 0 {
            out_lines.push(li);
        }
    }
}

fn replace_in_line_from(b: TextBuffer&, line_idx: i64, start_col: i64, needle: const u8[:], repl: const u8[:], match_case: bool) -> i64 {
    if !b.load_complete || needle.len == 0 || line_idx < 0 || line_idx >= b.lines.len { return -1; }
    let ln = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[line_idx]);
    let col = find_col_in_line(ln, needle, start_col, match_case);
    if col < 0 { return -1; }
    return replace_span_on_line(b, line_idx, col, col + needle.len, repl, false);
}

fn replace_in_line(b: TextBuffer&, line_idx: i64, needle: const u8[:], repl: const u8[:], match_case: bool) -> bool {
    return replace_in_line_from(b, line_idx, 0, needle, repl, match_case) >= 0;
}

fn replace_all_in_buffer(b: TextBuffer&, needle: const u8[:], repl: const u8[:], match_case: bool) -> i64 {
    return replace_all_in_buffer_ex(b, needle, repl, match_case, false, false, false, false);
}

fn clear_selection(b: TextBuffer&) {
    b.has_sel = false;
    b.sel_anchor_line = b.cursor_line;
    b.sel_anchor_col = b.cursor_col;
}

fn select_all(b: TextBuffer&) {
    ensure_non_empty(b);
    b.has_sel = true;
    b.sel_anchor_line = 0;
    b.sel_anchor_col = 0;
    b.cursor_line = b.lines.len - 1;
    b.cursor_col = line_text(b, b.cursor_line).len;
    select_overflow_tail(b, 0);
}

// Keep the displayed caret addressable while the opposite endpoint can span
// the entire final line beyond its inline preview.
fn select_overflow_tail(b: TextBuffer&, first: i64) {
    let last = b.cursor_line;
    if b.lines[last].overflow_off < 0 { return; }
    b.sel_anchor_line = last;
    b.sel_anchor_col = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[last]).len;
    b.cursor_line = first;
    b.cursor_col = 0;
}

fn normalized_selection(b: const TextBuffer&) -> i64, i64, i64, i64 {
    if !b.has_sel {
        return b.cursor_line, b.cursor_col, b.cursor_line, b.cursor_col;
    }
    let al = clamp_line(b.sel_anchor_line, b.lines.len);
    let cl = clamp_line(b.cursor_line, b.lines.len);
    let ac = snap_utf8_boundary(line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[al]), b.sel_anchor_col);
    let cc = snap_utf8_boundary(line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[cl]), b.cursor_col);
    if al < cl || (al == cl && ac <= cc) {
        return al, ac, cl, cc;
    }
    return cl, cc, al, ac;
}

fn has_non_empty_selection(b: const TextBuffer&) -> bool {
    if !b.has_sel { return false; }
    return b.sel_anchor_line != b.cursor_line || b.sel_anchor_col != b.cursor_col;
}

fn should_distribute_lines(cursors: i64, lines: i64) -> bool
    ensures dist_exact: result == (cursors > 1 && lines == cursors)
{
    return cursors > 1 && lines == cursors;
}

fn copy_selection(b: const TextBuffer&, out: u8[>..]&) {
    out.clear();
    if b.lines.len == 0 { return; }
    if b.extra_cursor_len > 0 {
        // Multi-cursor copy: emit each cursor's selection (or line) in document order, separated by '\n'.
        let total = 1 + clamp_extra_cursors(b.extra_cursor_len);
        var order: i64[17] = [0; 17];
        order[0] = -1;
        for ei in (total - 1) { order[ei + 1] = ei; }
        for i in total {
            for j in (i + 1)..total {
                let a = order[i];
                let c = order[j];
                let al = if a < 0 { b.cursor_line } else { b.extra_cursors[a].line };
                let ac = if a < 0 { b.cursor_col } else { b.extra_cursors[a].col };
                let cl = if c < 0 { b.cursor_line } else { b.extra_cursors[c].line };
                let cc = if c < 0 { b.cursor_col } else { b.extra_cursors[c].col };
                if cl < al || (cl == al && cc < ac) {
                    order[i] = c;
                    order[j] = a;
                }
            }
        }
        for k in total {
            if k > 0 { out.push('\n'); }
            let id = order[k];
            if id < 0 {
                if has_non_empty_selection(b) {
                    let sl, sc, el, ec = normalized_selection(b);
                    let ln = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[sl]);
                    let cs = clamp_col(sc, ln.len);
                    let ce = if sl == el { clamp_col(ec, ln.len) } else { ln.len };
                    if ce > cs { out.append(ln[cs..ce]); }
                } else {
                    let li = clamp_line(b.cursor_line, b.lines.len);
                    out.append(line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]));
                }
            } else {
                let ec_cur = b.extra_cursors[id];
                let li = clamp_line(ec_cur.line, b.lines.len);
                let ln = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]);
                if ec_cur.has_sel && ec_cur.anchor_line == li && ec_cur.anchor_col != ec_cur.col {
                    let s0 = clamp_col(if ec_cur.anchor_col < ec_cur.col { ec_cur.anchor_col } else { ec_cur.col }, ln.len);
                    let s1 = clamp_col(if ec_cur.anchor_col < ec_cur.col { ec_cur.col } else { ec_cur.anchor_col }, ln.len);
                    if s1 > s0 { out.append(ln[s0..s1]); }
                } else {
                    out.append(ln);
                }
            }
        }
        return;
    }
    if !has_non_empty_selection(b) {
        // VS Code / kstudio-rust convention: Cmd+C with empty selection copies entire current line
        let li = clamp_line(b.cursor_line, b.lines.len);
        out.append(line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]));
        out.push('\n');
        return;
    }
    let sl, sc, el, ec = normalized_selection(b);
    if sl == el {
        let s0 = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[sl]);
        let ce = if ec > s0.len { s0.len } else { ec };
        if ce > sc { out.append(s0[sc..ce]); }
        return;
    }
    let l0 = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[sl]);
    if sc < l0.len { out.append(l0[sc..l0.len]); }
    for li in (sl + 1)..el {
        out.push('\n');
        out.append(line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]));
    }
    out.push('\n');
    let le = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[el]);
    let ce = if ec > le.len { le.len } else { ec };
    if ce > 0 { out.append(le[0..ce]); }
}

fn delete_selection(b: TextBuffer&) -> bool {
    if !b.load_complete { return false; }
    if !has_non_empty_selection(b) {
        clear_selection(b);
        return false;
    }
    ensure_non_empty(b);
    let sl, sc, el, ec = normalized_selection(b);
    if sl == el && b.lines[sl].overflow_off < 0 {
        var snap = UndoSnapshot { cursor_line: sl, cursor_col: ec, after_col: sc, line_idx: sl, kind: 0, .. };
        cpy512(snap.before, line_text(b, sl));
        var rebuilt: u8[..512] = "";
        if sc > 0 { rebuilt.append(b.lines[sl].text[0..sc]); }
        if ec < line_text(b, sl).len { rebuilt.append(b.lines[sl].text[ec..line_text(b, sl).len]); }
        cpy512(b.lines[sl].text, rebuilt[..]);
        cpy512(snap.after, rebuilt[..]);
        push_undo(b, snap);
    } else {
        // Multi-line or overflow selection deletion in 1 atomic kind=3 UndoSnapshot!
        let head = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[sl]);
        let tail = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[el]);
        var merged: u8[>..] = [];
        let cs = if sc > head.len { head.len } else { sc };
        let ce = if ec > tail.len { tail.len } else { ec };
        if cs > 0 { merged.append(head[0..cs]); }
        if ce < tail.len { merged.append(tail[ce..tail.len]); }
        replace_line_range_with_undo(b, sl, el, merged[..], sl, cs);
    }
    b.cursor_line = clamp_line(sl, b.lines.len);
    b.cursor_col = clamp_col(sc, line_text(b, b.cursor_line).len);
    clear_selection(b);
    b.dirty = true;
    return true;
}

fn delete_current_line(b: TextBuffer&) -> bool {
    if !b.load_complete { return false; }
    ensure_non_empty(b);
    let li = b.cursor_line;
    if b.lines.len == 1 {
        if line_text(b, 0).len == 0 { return false; }
        replace_line_range_with_undo(b, 0, 0, "", 0, 0);
    } else {
        let keep = if li + 1 < b.lines.len { li + 1 } else { li - 1 };
        let first = if li < keep { li } else { keep };
        var remaining: u8[>..] = [];
        remaining.append(line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[keep]));
        let col = if keep < li { remaining.len } else { 0 };
        replace_line_range_with_undo(b, first, first + 1, remaining[..], first, col);
    }
    clear_selection(b);
    return true;
}

fn cut_selection_or_line(b: TextBuffer&, out: u8[>..]&) -> bool {
    if !b.load_complete { return false; }
    ensure_non_empty(b);
    copy_selection(b, out);
    if b.extra_cursor_len > 0 {
        // Multi-cursor cut: delete each cursor's selection (or line content) in 1 atomic undo group.
        let total = 1 + clamp_extra_cursors(b.extra_cursor_len);
        var order: i64[17] = [0; 17];
        order[0] = -1;
        for ei in (total - 1) { order[ei + 1] = ei; }
        for i in total {
            for j in (i + 1)..total {
                let a = order[i];
                let c = order[j];
                let al = if a < 0 { b.cursor_line } else { b.extra_cursors[a].line };
                let ac = if a < 0 { b.cursor_col } else { b.extra_cursors[a].col };
                let cl = if c < 0 { b.cursor_line } else { b.extra_cursors[c].line };
                let cc = if c < 0 { b.cursor_col } else { b.extra_cursors[c].col };
                if cl < al || (cl == al && cc < ac) {
                    order[i] = c;
                    order[j] = a;
                }
            }
        }
        let owns_grp = b.active_group_id == 0;
        if owns_grp { begin_undo_group(b); }
        var k = total - 1;
        while k >= 0 {
            let id = order[k];
            if id < 0 {
                let sl = clamp_line(b.cursor_line, b.lines.len);
                let ln_len = line_text(b, sl).len;
                var sc: i64 = 0;
                var ec: i64 = ln_len;
                if has_non_empty_selection(b) && b.sel_anchor_line == sl {
                    let nsl, nsc, nel, nec = normalized_selection(b);
                    if nsl == nel { sc = nsc; ec = nec; }
                }
                let nc, _ = edit_line_insert_bytes(b, sl, sc, ec, "");
                b.cursor_line = sl;
                b.cursor_col = clamp_col(nc, line_text(b, sl).len);
                clear_selection(b);
            } else {
                let eli = clamp_line(b.extra_cursors[id].line, b.lines.len);
                let ln_len = line_text(b, eli).len;
                var esc: i64 = 0;
                var eec: i64 = ln_len;
                if b.extra_cursors[id].has_sel && b.extra_cursors[id].anchor_line == eli {
                    let eac = snap_utf8_boundary(line_text(b, eli), clamp_col(b.extra_cursors[id].anchor_col, ln_len));
                    let ec2 = snap_utf8_boundary(line_text(b, eli), clamp_col(b.extra_cursors[id].col, ln_len));
                    if eac < ec2 { esc = eac; eec = ec2; } else { esc = ec2; eec = eac; }
                }
                let nc, _ = edit_line_insert_bytes(b, eli, esc, eec, "");
                b.extra_cursors[id].line = eli;
                b.extra_cursors[id].col = clamp_col(nc, line_text(b, eli).len);
                b.extra_cursors[id].has_sel = false;
                b.extra_cursors[id].anchor_line = eli;
                b.extra_cursors[id].anchor_col = b.extra_cursors[id].col;
            }
            k -= 1;
        }
        if owns_grp { end_undo_group(b); }
        b.dirty = true;
        return true;
    }
    if has_non_empty_selection(b) { return delete_selection(b); }
    return delete_current_line(b);
}

fn duplicate_current_line(b: TextBuffer&) {
    if !b.load_complete || b.lines.len >= MAX_BUF_LINES { return; }
    ensure_non_empty(b);
    let li = b.cursor_line;
    let full = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]);
    var both: u8[>..] = [];
    both.append(full);
    both.push('\n');
    both.append(full);
    replace_line_range_with_undo(b, li, li, both[..], li + 1, full.len);
    clear_selection(b);
}

fn paste_budget(bytes: i64, prefix: i64) -> bool
    ensures allow_indent: result == (bytes >= 0 && bytes <= 1048576 && prefix > 0 && prefix <= 128)
{
    return bytes >= 0 && bytes <= 1048576 && prefix > 0 && prefix <= 128;
}

// Keep a single undo operation. Preserve relative indentation and skip
// blank lines. Large or unusually deep pastes retain the original bytes.
fn paste_indented(b: TextBuffer&, text: const u8[:]) {
    if !b.load_complete { return; }
    ensure_non_empty(b);
    let li, col, _, _ = normalized_selection(b);
    if !paste_budget(text.len, col) || b.extra_cursor_len != 0 || find(text, "\n") < 0 {
        paste_text(b, text);
        return;
    }
    let line = line_text(b, li);
    if col > line.len { paste_text(b, text); return; }
    for i in col {
        if line[i] != ' ' && line[i] != '\t' { paste_text(b, text); return; }
    }
    var common = text.len;
    var start: i64 = 0;
    while start < text.len {
        var pos = start;
        while pos < text.len && (text[pos] == ' ' || text[pos] == '\t') { pos += 1; }
        if pos < text.len && text[pos] != '\n' && text[pos] != '\r' && pos - start < common { common = pos - start; }
        while pos < text.len && text[pos] != '\n' { pos += 1; }
        start = pos + 1;
    }
    if common == text.len { paste_text(b, text); return; }
    var result: u8[>..] = [];
    start = 0;
    while start < text.len {
        var pos = start;
        while pos < text.len && (text[pos] == ' ' || text[pos] == '\t') { pos += 1; }
        var begin = pos;
        if pos < text.len && text[pos] != '\n' && text[pos] != '\r' {
            if start > 0 { result.append(line[0..col]); }
            begin = start + common;
        }
        while pos < text.len && text[pos] != '\n' { pos += 1; }
        if pos < text.len { pos += 1; }
        result.append(text[begin..pos]);
        if result.len > 2097152 { paste_text(b, text); return; }
        start = pos;
    }
    paste_text(b, result[..]);
}

fn paste_distributed(b: TextBuffer&, text: const u8[:]) -> bool {
    if !b.load_complete || text.len == 0 || b.extra_cursor_len <= 0 { return false; }
    ensure_non_empty(b);
    let total = 1 + clamp_extra_cursors(b.extra_cursor_len);
    // Split text into lines (stripping '\r'), ignoring a single trailing '\n' if it matches line-copy.
    var starts: i64[20] = [0; 20];
    var ends: i64[20] = [0; 20];
    var nlines: i64 = 0;
    var p: i64 = 0;
    while p <= text.len && nlines < 20 {
        let s = p;
        while p < text.len && text[p] != '\n' { p += 1; }
        var e = p;
        if e > s && text[e - 1] == '\r' { e -= 1; }
        starts[nlines] = s;
        ends[nlines] = e;
        nlines += 1;
        if p >= text.len { break; }
        p += 1;
    }
    if nlines == total + 1 && starts[nlines - 1] == ends[nlines - 1] { nlines -= 1; }
    let distribute = should_distribute_lines(total, nlines);

    // Sort cursors in ascending document order, then apply edits from bottom-right to top-left in 1 undo group.
    var order: i64[17] = [0; 17];
    order[0] = -1;
    for ei in (total - 1) { order[ei + 1] = ei; }
    for i in total {
        for j in (i + 1)..total {
            let a = order[i];
            let c = order[j];
            let al = if a < 0 { b.cursor_line } else { b.extra_cursors[a].line };
            let ac = if a < 0 { b.cursor_col } else { b.extra_cursors[a].col };
            let cl = if c < 0 { b.cursor_line } else { b.extra_cursors[c].line };
            let cc = if c < 0 { b.cursor_col } else { b.extra_cursors[c].col };
            if cl < al || (cl == al && cc < ac) {
                order[i] = c;
                order[j] = a;
            }
        }
    }
    let owns_grp = b.active_group_id == 0;
    if owns_grp { begin_undo_group(b); }
    var k = total - 1;
    while k >= 0 {
        let id = order[k];
        let payload = if distribute { text[starts[k]..ends[k]] } else { text };
        if id < 0 {
            let sl = clamp_line(b.cursor_line, b.lines.len);
            var sc = snap_utf8_boundary(line_text(b, sl), clamp_col(b.cursor_col, line_text(b, sl).len));
            var ec = sc;
            if has_non_empty_selection(b) && b.sel_anchor_line == sl {
                let nsl, nsc, nel, nec = normalized_selection(b);
                if nsl == nel { sc = nsc; ec = nec; }
            }
            let nc, _ = edit_line_insert_bytes(b, sl, sc, ec, payload);
            b.cursor_line = sl;
            b.cursor_col = clamp_col(nc, line_text(b, sl).len);
            clear_selection(b);
        } else {
            let eli = clamp_line(b.extra_cursors[id].line, b.lines.len);
            var esc = snap_utf8_boundary(line_text(b, eli), clamp_col(b.extra_cursors[id].col, line_text(b, eli).len));
            var eec = esc;
            if b.extra_cursors[id].has_sel && b.extra_cursors[id].anchor_line == eli {
                let eac = snap_utf8_boundary(line_text(b, eli), clamp_col(b.extra_cursors[id].anchor_col, line_text(b, eli).len));
                if eac < esc { eec = esc; esc = eac; } else { eec = eac; }
            }
            let nc, _ = edit_line_insert_bytes(b, eli, esc, eec, payload);
            b.extra_cursors[id].line = eli;
            b.extra_cursors[id].col = clamp_col(nc, line_text(b, eli).len);
            b.extra_cursors[id].has_sel = false;
            b.extra_cursors[id].anchor_line = eli;
            b.extra_cursors[id].anchor_col = b.extra_cursors[id].col;
        }
        k -= 1;
    }
    if owns_grp { end_undo_group(b); }
    b.dirty = true;
    return true;
}

fn paste_text(b: TextBuffer&, text: const u8[:]) {
    if b.extra_cursor_len > 0 {
        let _ = paste_distributed(b, text);
        return;
    }
    let _ = insert_text(b, text);
}

// UTF-8 continuation bytes and literal tabs must survive paste, completion
// and snippet expansion. Handle line breaks separately from this predicate.
fn insertable_byte(byte: u8) -> bool
    ensures tab: byte != 9 || result
    ensures payload: byte < 32 || result
    ensures reject_control: !result || byte >= 32 || byte == 9
{
    return byte == '\t' || byte >= 32;
}

fn insert_text(b: TextBuffer&, text: const u8[:]) -> bool {
    if !b.load_complete { return false; }
    if text.len == 0 { return false; }
    ensure_non_empty(b);
    // A literal tab is data (e.g. a Makefile recipe), independent of the tab key preference.
    var clean: u8[>..] = [];
    var extra_lines: i64 = 0;
    var last_line_len: i64 = 0;
    for i in text.len {
        let c = text[i];
        if c == '\r' { continue; }
        if c == '\n' {
            clean.push('\n');
            extra_lines += 1;
            last_line_len = 0;
        } else if insertable_byte(c) {
            clean.push(c);
            last_line_len += 1;
        }
    }
    if clean.len == 0 { return false; }

    // Atomic 1-snapshot bulk paste (handles 10,000+ chars / 500+ lines with 1 Cmd+Z undo!)
    var sl = b.cursor_line;
    var sc = snap_utf8_boundary(line_text(b, sl), b.cursor_col);
    var el = sl;
    var ec = sc;
    if has_non_empty_selection(b) {
        let nsl, nsc, nel, nec = normalized_selection(b);
        sl = nsl; sc = nsc; el = nel; ec = nec;
    }
    let head = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[sl]);
    let tail = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[el]);
    let cs = if sc > head.len { head.len } else { sc };
    let ce = if ec > tail.len { tail.len } else { ec };
    var merged: u8[>..] = [];
    if cs > 0 { merged.append(head[0..cs]); }
    merged.append(clean[..]);
    if ce < tail.len { merged.append(tail[ce..tail.len]); }
    if extra_lines >= MAX_BUF_LINES || !span_fits(b.lines.len, el - sl + 1, 1 + extra_lines) { return false; }
    let after_line = sl + extra_lines;
    let after_col = if extra_lines == 0 { cs + last_line_len } else { last_line_len };
    replace_line_range_with_undo(b, sl, el, merged[..], after_line, after_col);
    clear_selection(b);
    clear_extra_cursors(b);
    return true;
}

fn delete_forward(b: TextBuffer&) {
    if !b.load_complete { return; }
    ensure_non_empty(b);
    if b.extra_cursor_len > 0 {
        begin_undo_group(b);
        move_cursor_ext(b, 0, 1, false);
        backspace(b);
        end_undo_group(b);
        return;
    }
    if delete_selection(b) { return; }
    let li = b.cursor_line;
    let col = clamp_col(b.cursor_col, line_text(b, li).len);
    if col < line_text(b, li).len {
        move_cursor(b, 0, 1);
        backspace(b);
    } else if li + 1 < b.lines.len {
        b.cursor_line = li + 1;
        b.cursor_col = 0;
        backspace(b);
    }
}

fn move_cursor_ext(b: TextBuffer&, dline: i64, dcol: i64, extend_sel: bool) {
    ensure_non_empty(b);
    if extend_sel {
        if !b.has_sel {
            b.has_sel = true;
            b.sel_anchor_line = b.cursor_line;
            b.sel_anchor_col = b.cursor_col;
        }
    } else {
        clear_selection(b);
    }
    move_cursor(b, dline, dcol);
    // Keep all extra multi-cursors moving in lockstep!
    for ci in b.extra_cursor_len {
        if extend_sel {
            if !b.extra_cursors[ci].has_sel {
                b.extra_cursors[ci].has_sel = true;
                b.extra_cursors[ci].anchor_line = b.extra_cursors[ci].line;
                b.extra_cursors[ci].anchor_col = b.extra_cursors[ci].col;
            }
        } else {
            b.extra_cursors[ci].has_sel = false;
        }
        var nl = clamp_line(b.extra_cursors[ci].line + dline, b.lines.len);
        var nc = b.extra_cursors[ci].col + dcol;
        if dline == 0 && dcol < 0 && nc < 0 && nl > 0 {
            nl -= 1;
            nc = line_text(b, nl).len;
        } else if dline == 0 && dcol > 0 && nc > line_text(b, nl).len && nl + 1 < b.lines.len {
            nl += 1;
            nc = 0;
        } else {
            nc = clamp_col(nc, line_text(b, nl).len);
        }
        b.extra_cursors[ci].line = nl;
        b.extra_cursors[ci].col = snap_utf8_boundary(line_text(b, nl), nc);
    }
}

// Move the caret to an absolute position while preserving the selection anchor.
// This is the primitive used by mouse drag and Shift+navigation paths.  Starting
// a selection records the current caret exactly once, while subsequent endpoint
// updates leave that anchor untouched so the selection can reverse direction.
fn anchor_select_to(b: TextBuffer&, target_line: i64, target_col: i64) -> bool
    requires target_line_nonnegative: target_line >= 0
    requires target_col_nonnegative: target_col >= 0
{
    ensure_non_empty(b);
    if !b.has_sel {
        b.sel_anchor_line = b.cursor_line;
        b.sel_anchor_col = b.cursor_col;
    }
    let li = clamp_line(target_line, b.lines.len);
    let ln = line_text(b, li);
    let col = snap_utf8_boundary(ln, clamp_col(target_col, ln.len));
    b.cursor_line = li;
    b.cursor_col = col;
    b.has_sel = true;
    return true;
}

fn is_word_byte(c: u8) -> bool {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_';
}

// A word part is the smallest navigation unit used by Alt/Ctrl word motion.
// ASCII transitions are kept separate so `snake_case`, `foo42` and `fooBar`
// have stable boundaries. Non-ASCII codepoints stay together as one part.
fn word_part_class(c: u8) -> i32
    ensures bounded: result >= 0 && result <= 5
{
    if c >= 'A' && c <= 'Z' { return 1; }
    if c >= 'a' && c <= 'z' { return 2; }
    if c >= '0' && c <= '9' { return 3; }
    if c == '_' { return 4; }
    if c >= 0x80 { return 5; }
    return 0;
}

fn prev_codepoint_start(line: const u8[:], col: i64) -> i64 {
    var p = if col < 0 { 0 } else if col > line.len { line.len } else { col };
    if p > 0 { p -= 1; }
    while p > 0 && (line[p] & 0xC0) == 0x80 { p -= 1; }
    return p;
}

fn next_codepoint_end(line: const u8[:], col: i64) -> i64 {
    var p = if col < 0 { 0 } else if col > line.len { line.len } else { col };
    if p < line.len { p += 1; }
    while p < line.len && (line[p] & 0xC0) == 0x80 { p += 1; }
    return p;
}

fn word_part_left(line: const u8[:], col_in: i64) -> i64
    requires nonnegative: col_in >= 0
{
    var col = snap_utf8_boundary(line, col_in);
    while col > 0 {
        let p = prev_codepoint_start(line, col);
        if word_part_class(line[p]) != 0 { break; }
        col = p;
    }
    if col == 0 { return 0; }
    var current = prev_codepoint_start(line, col);
    while current > 0 {
        let prev = prev_codepoint_start(line, current);
        let pc = word_part_class(line[prev]);
        let cc = word_part_class(line[current]);
        // Stop before an uppercase run that follows a lowercase run. A
        // lowercase codepoint after uppercase belongs to that same part.
        if cc == 1 && pc == 2 { return current; }
        if pc == 0 || (pc != cc && !(pc == 1 && cc == 2)) { return current; }
        current = prev;
    }
    return 0;
}

fn word_part_right(line: const u8[:], col_in: i64) -> i64
    requires nonnegative: col_in >= 0
{
    var col = snap_utf8_boundary(line, col_in);
    while col < line.len {
        let p = col;
        if word_part_class(line[p]) != 0 { break; }
        col = next_codepoint_end(line, col);
    }
    if col >= line.len { return line.len; }
    var current = col;
    while current < line.len {
        let next = next_codepoint_end(line, current);
        if next >= line.len { return line.len; }
        let cc = word_part_class(line[current]);
        let nc = word_part_class(line[next]);
        if nc == 1 && cc == 2 { return next; }
        if nc == 0 || (nc != cc && !(cc == 1 && nc == 2)) { return next; }
        current = next;
    }
    return line.len;
}

fn move_word_part(b: TextBuffer&, dir: i64, extend_sel: bool) {
    ensure_non_empty(b);
    if extend_sel {
        if !b.has_sel {
            b.has_sel = true;
            b.sel_anchor_line = b.cursor_line;
            b.sel_anchor_col = b.cursor_col;
        }
    } else {
        clear_selection(b);
    }
    let ln = line_text(b, b.cursor_line);
    if dir < 0 {
        let next = word_part_left(ln, b.cursor_col);
        if next == 0 && b.cursor_col == 0 && b.cursor_line > 0 {
            b.cursor_line -= 1;
            b.cursor_col = line_text(b, b.cursor_line).len;
        } else {
            b.cursor_col = next;
        }
    } else {
        let next = word_part_right(ln, b.cursor_col);
        if next >= ln.len && b.cursor_col >= ln.len && b.cursor_line + 1 < b.lines.len {
            b.cursor_line += 1;
            b.cursor_col = 0;
        } else {
            b.cursor_col = next;
        }
    }
}

fn move_word(b: TextBuffer&, dir: i64, extend_sel: bool) {
    ensure_non_empty(b);
    if extend_sel {
        if !b.has_sel {
            b.has_sel = true;
            b.sel_anchor_line = b.cursor_line;
            b.sel_anchor_col = b.cursor_col;
        }
    } else {
        clear_selection(b);
    }
    let li = b.cursor_line;
    let ln = line_text(b, li);
    var col = clamp_col(b.cursor_col, ln.len);
    if dir < 0 {
        if col == 0 {
            if li > 0 { b.cursor_line = li - 1; b.cursor_col = line_text(b, li - 1).len; }
            return;
        }
        while col > 0 && !is_word_byte(ln[col - 1]) { col -= 1; }
        while col > 0 && is_word_byte(ln[col - 1]) { col -= 1; }
        b.cursor_col = col;
    } else {
        if col >= ln.len {
            if li + 1 < b.lines.len { b.cursor_line = li + 1; b.cursor_col = 0; }
            return;
        }
        while col < ln.len && !is_word_byte(ln[col]) { col += 1; }
        while col < ln.len && is_word_byte(ln[col]) { col += 1; }
        b.cursor_col = col;
    }
}

// Exchange the two codepoints around the caret as one undoable edit. This is
// the editor's transpose operation and deliberately works on UTF-8 boundaries.
fn transpose_characters(b: TextBuffer&) -> bool {
    if !b.load_complete || has_non_empty_selection(b) { return false; }
    ensure_non_empty(b);
    let li = b.cursor_line;
    let line = line_text(b, li);
    let col = snap_utf8_boundary(line, b.cursor_col);
    if col == 0 || line.len == 0 { return false; }
    var left = prev_codepoint_start(line, col);
    var right = col;
    var caret_after = col;
    if col >= line.len {
        right = col;
        left = prev_codepoint_start(line, right);
        if left == 0 { return false; }
        let before = prev_codepoint_start(line, left);
        left = before;
    } else {
        let next = next_codepoint_end(line, col);
        if next <= col { return false; }
        right = next;
        caret_after = next;
    }
    if left < 0 || right <= left || right > line.len { return false; }
    let first_start = left;
    let first_end = if col >= line.len { prev_codepoint_start(line, right) } else { col };
    let second_start = first_end;
    let second_end = right;
    if first_end <= first_start || second_end <= second_start { return false; }
    var replacement: u8[>..] = [];
    replacement.append(line[second_start..second_end]);
    replacement.append(line[first_start..first_end]);
    let _, _ = edit_line_insert_bytes(b, li, first_start, second_end, replacement[..]);
    b.cursor_line = li;
    b.cursor_col = caret_after;
    b.dirty = true;
    return true;
}

fn move_line_edge(b: TextBuffer&, to_end: bool, extend_sel: bool) {
    ensure_non_empty(b);
    if extend_sel {
        if !b.has_sel {
            b.has_sel = true;
            b.sel_anchor_line = b.cursor_line;
            b.sel_anchor_col = b.cursor_col;
        }
    } else {
        clear_selection(b);
    }
    let ln = line_text(b, b.cursor_line);
    if to_end {
        b.cursor_col = ln.len;
    } else {
        // Smart Home: first non-whitespace (spaces OR tabs), or col 0 if already there
        var first_nw: i64 = 0;
        while first_nw < ln.len && (ln[first_nw] == ' ' || ln[first_nw] == '\t') { first_nw += 1; }
        b.cursor_col = if b.cursor_col == first_nw { 0 } else { first_nw };
    }
}

fn select_word_at(b: TextBuffer&, line_idx: i64, col_in: i64) {
    ensure_non_empty(b);
    let li = clamp_line(line_idx, b.lines.len);
    let ln = line_text(b, li);
    var col = snap_utf8_boundary(ln, clamp_col(col_in, ln.len));
    if col >= ln.len && col > 0 { col -= 1; }
    var s = col;
    var e = col;
    if col < ln.len && is_word_byte(ln[col]) {
        while s > 0 && is_word_byte(ln[s - 1]) { s -= 1; }
        while e < ln.len && is_word_byte(ln[e]) { e += 1; }
    } else if col < ln.len {
        e = col + 1;
        while e < ln.len && (ln[e] & 0xC0) == 0x80 { e += 1; }
    }
    b.has_sel = true;
    b.sel_anchor_line = li;
    b.sel_anchor_col = s;
    b.cursor_line = li;
    b.cursor_col = e;
}

// Collect whole-word occurrences for the word under a caret. The caller owns
// the output arrays so the same primitive can feed editor decorations or a
// headless search test without allocating UI state.
fn word_highlight_spans(b: const TextBuffer&, line_idx: i64, col_in: i64,
                        out_lines: i64[>..]&, out_c0: i64[>..]&, out_c1: i64[>..]&) -> i64 {
    out_lines.clear();
    out_c0.clear();
    out_c1.clear();
    if !b.load_complete || line_idx < 0 || line_idx >= b.lines.len { return 0; }
    let ln = line_text(b, line_idx);
    var col = snap_utf8_boundary(ln, clamp_col(col_in, ln.len));
    if col >= ln.len && col > 0 { col = prev_codepoint_start(ln, col); }
    if col >= ln.len || !is_word_byte(ln[col]) { return 0; }
    var start = col;
    var stop = next_codepoint_end(ln, col);
    while start > 0 && is_word_byte(ln[prev_codepoint_start(ln, start)]) {
        start = prev_codepoint_start(ln, start);
    }
    while stop < ln.len && is_word_byte(ln[stop]) {
        stop = next_codepoint_end(ln, stop);
    }
    let needle = ln[start..stop];
    find_all_spans_ex(b, needle, true, true, false, false, out_lines, out_c0, out_c1);
    return out_lines.len;
}

// Expand a selection in the same order as the Rust editor command. The first
// invocation selects the current word, the second the containing line, and a
// later invocation selects the whole document.
fn smart_select(b: TextBuffer&) -> bool {
    if !b.load_complete { return false; }
    ensure_non_empty(b);
    if !has_non_empty_selection(b) {
        select_word_at(b, b.cursor_line, b.cursor_col);
        return true;
    }
    let sl, sc, el, ec = normalized_selection(b);
    if sl == el {
        let line_len = line_text(b, sl).len;
        if sc != 0 || ec != line_len {
            select_line_at(b, sl);
            return true;
        }
    }
    select_all(b);
    return true;
}

// Replace the active range in one undo operation, retaining the caret at the
// replacement end. This is also the common path for drop/paste-in-selection.
fn replace_selection_in_place(b: TextBuffer&, replacement: const u8[:]) -> bool {
    if !b.load_complete || !has_non_empty_selection(b) { return false; }
    let sl, sc, el, ec = normalized_selection(b);
    let head = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[sl]);
    let tail = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[el]);
    let start = if sc > head.len { head.len } else { sc };
    let end = if ec > tail.len { tail.len } else { ec };
    var merged: u8[>..] = [];
    if start > 0 { merged.append(head[..start]); }
    merged.append(replacement);
    if end < tail.len { merged.append(tail[end..]); }
    if !span_fits(b.lines.len, el - sl + 1, count_lines_capped(merged[..])) { return false; }
    var replacement_lines: i64 = 0;
    var replacement_tail: i64 = 0;
    for i in replacement.len {
        if replacement[i] == '\n' {
            replacement_lines += 1;
            replacement_tail = 0;
        } else if replacement[i] != '\r' {
            replacement_tail += 1;
        }
    }
    let after_line = sl + replacement_lines;
    let after_col = if replacement_lines == 0 { start + replacement_tail } else { replacement_tail };
    replace_line_range_with_undo(b, sl, el, merged[..], after_line, after_col);
    clear_selection(b);
    return true;
}

fn count_unusual_line_terminators(text: const u8[:]) -> i64 {
    var count: i64 = 0;
    var i: i64 = 0;
    while i < text.len {
        if i + 2 < text.len && text[i] == 0xE2 && text[i + 1] == 0x80 &&
           (text[i + 2] == 0xA8 || text[i + 2] == 0xA9) {
            count += 1;
            i += 3;
        } else if i + 1 < text.len && text[i] == 0xC2 && text[i + 1] == 0x85 {
            count += 1;
            i += 2;
        } else {
            i += 1;
        }
    }
    return count;
}

fn count_unicode_highlight_chars(text: const u8[:]) -> i64 {
    var count: i64 = 0;
    var i: i64 = 0;
    while i + 2 < text.len {
        let bidi = text[i] == 0xE2 && text[i + 1] == 0x80 &&
                   ((text[i + 2] >= 0x8B && text[i + 2] <= 0x8F) ||
                    (text[i + 2] >= 0xAA && text[i + 2] <= 0xAE));
        let zero_width = text[i] == 0xE2 && text[i + 1] == 0x80 &&
                         (text[i + 2] >= 0x8B && text[i + 2] <= 0x8F);
        if bidi || zero_width {
            count += 1;
            i += 3;
        } else if i + 2 < text.len && text[i] == 0xEF && text[i + 1] == 0xBB && text[i + 2] == 0xBF {
            count += 1;
            i += 3;
        } else {
            i += 1;
        }
    }
    return count;
}

// Return the Markdown-style section depth at a line start. Zero means the
// line is not a section header and avoids making the renderer parse text twice.
fn section_header_level(line: const u8[:]) -> i64 {
    var i: i64 = 0;
    while i < line.len && (line[i] == ' ' || line[i] == '\t') { i += 1; }
    var level: i64 = 0;
    while i < line.len && line[i] == '#' && level < 6 {
        level += 1;
        i += 1;
    }
    if level == 0 { return 0; }
    if i < line.len && line[i] != ' ' && line[i] != '\t' { return 0; }
    return level;
}

fn select_line_at(b: TextBuffer&, line_idx: i64) {
    ensure_non_empty(b);
    let li = clamp_line(line_idx, b.lines.len);
    b.has_sel = true;
    b.sel_anchor_line = li;
    b.sel_anchor_col = 0;
    b.cursor_line = li;
    b.cursor_col = line_text(b, li).len;
    select_overflow_tail(b, li);
}

fn add_extra_cursor(b: TextBuffer&, line_idx: i64, col_in: i64) {
    if b.extra_cursor_len >= MAX_EXTRA_CURSORS { return; }
    let li = clamp_line(line_idx, b.lines.len);
    let col = snap_utf8_boundary(line_text(b, li), clamp_col(col_in, line_text(b, li).len));
    if li == b.cursor_line && col == b.cursor_col { return; }
    for i in b.extra_cursor_len {
        if b.extra_cursors[i].line == li && b.extra_cursors[i].col == col { return; }
    }
    b.extra_cursors[b.extra_cursor_len] = ExtraCursor { line: li, col: col, .. };
    b.extra_cursor_len += 1;
}

fn add_next_occurrence(b: TextBuffer&) -> bool {
    ensure_non_empty(b);
    if !has_non_empty_selection(b) {
        select_word_at(b, b.cursor_line, b.cursor_col);
        return has_non_empty_selection(b);
    }
    let sl, sc, el, ec = normalized_selection(b);
    if sl != el || ec <= sc { return false; }
    var needle: u8[..128] = "";
    let nlen = if (ec - sc) > 128 { 128 } else { ec - sc };
    needle.append(line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[sl])[sc..sc + nlen]);
    if needle.len == 0 { return false; }
    var search_line = el;
    var search_col = ec;
    if b.extra_cursor_len > 0 {
        let last = b.extra_cursors[b.extra_cursor_len - 1];
        search_line = last.line;
        search_col = last.col;
    }
    let total = b.lines.len;
    for step in total + 1 {
        let li = (search_line + step) % total;
        let c0 = if step == 0 { search_col } else { 0 };
        let found = find_col_in_line(line_text(b, li), needle[..], c0, true);
        if found >= 0 {
            if li == sl && found == sc { return false; }
            add_extra_cursor(b, li, found + needle.len);
            if b.extra_cursor_len > 0 {
                let idx = b.extra_cursor_len - 1;
                b.extra_cursors[idx].has_sel = true;
                b.extra_cursors[idx].anchor_line = li;
                b.extra_cursors[idx].anchor_col = found;
            }
            return true;
        }
    }
    return false;
}

fn indent_width(tab_size: i64, spaces: bool) -> i64
    ensures indent_bounds: result >= 1 && result <= 8
    ensures literal_tab: spaces || result == 1
    ensures configured_width: !spaces || tab_size < 2 || tab_size > 8 || result == tab_size
    ensures fallback_width: !spaces || (tab_size >= 2 && tab_size <= 8) || result == 4
{
    if !spaces { return 1; }
    return if tab_size >= 2 && tab_size <= 8 { tab_size } else { 4 };
}

fn insert_newline_auto_indent(b: TextBuffer&, tab_size: i64, insert_spaces: bool = true, auto_indent: bool = true) {
    if !b.load_complete { return; }
    ensure_non_empty(b);
    let li, col, last, tail_col = normalized_selection(b);
    let full = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]);
    let tail = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[last]);
    var indent: i64 = 0;
    while auto_indent && indent < col && indent < full.len && (full[indent] == ' ' || full[indent] == '\t') { indent += 1; }
    var extra: i64 = 0;
    if auto_indent && col > 0 && (full[col - 1] == '{' || full[col - 1] == ':' || full[col - 1] == '[') {
        extra = indent_width(tab_size, insert_spaces);
    }
    let total_ind = if indent + extra > 64 { 64 } else { indent + extra };
    // Smart `{|}` / `[|]` / `(|)` 3-line expansion in 1 atomic undo snapshot!
    let between_braces = auto_indent && col > 0 && tail_col < tail.len &&
        ((full[col - 1] == '{' && tail[tail_col] == '}') ||
         (full[col - 1] == '[' && tail[tail_col] == ']') ||
         (full[col - 1] == '(' && tail[tail_col] == ')'));
    var rebuilt: u8[>..] = [];
    if col > 0 { rebuilt.append(full[0..col]); }
    rebuilt.push('\n');
    for i in total_ind {
        if i < indent { rebuilt.push(full[i]); }
        else { rebuilt.push(if insert_spaces { ' ' } else { '\t' }); }
    }
    if between_braces {
        rebuilt.push('\n');
        let base_ind = if indent > 64 { 64 } else { indent };
        for i in base_ind { rebuilt.push(full[i]); }
    }
    if tail_col < tail.len { rebuilt.append(tail[tail_col..]); }
    if !span_fits(b.lines.len, last - li + 1, if between_braces { 3 } else { 2 }) { return; }
    replace_line_range_with_undo(b, li, last, rebuilt[..], li + 1, total_ind);
    clear_selection(b);
}

fn pair_enabled(quote: bool, brackets: bool, quotes: bool) -> bool
    ensures quote_policy: !quote || result == quotes
    ensures bracket_policy: quote || result == brackets
{
    return if quote { quotes } else { brackets };
}

fn insert_codepoint_smart(b: TextBuffer&, cp: u32, brackets: bool = true, quotes: bool = true, overtype: bool = true) {
    if !b.load_complete { return; }
    ensure_non_empty(b);
    let owns_grp = b.active_group_id == 0;
    if owns_grp { begin_undo_group(b); }
    if b.extra_cursor_len == 0 {
        let _ = delete_selection(b);
    }
    let li = b.cursor_line;
    let col = clamp_col(b.cursor_col, line_text(b, li).len);
    let ln = line_text(b, li);
    if overtype && b.extra_cursor_len == 0 && (cp == ')' || cp == ']' || cp == '}' || cp == '"' || cp == '\'' || cp == '`') && col < ln.len && ln[col] == cp {
        b.cursor_col = col + 1;
        if owns_grp { end_undo_group(b); }
        return;
    }
    let at_end = col >= ln.len || ln[col] == ' ' || ln[col] == ')' || ln[col] == ']' || ln[col] == '}' || ln[col] == ',' || ln[col] == ';';
    insert_codepoint(b, cp);
    if at_end && pair_enabled(cp == '"' || cp == '\'' || cp == 96, brackets, quotes) {
        var close_cp: u32 = 0;
        if cp == '(' { close_cp = ')'; }
        else if cp == '[' { close_cp = ']'; }
        else if cp == '{' { close_cp = '}'; }
        else if cp == '"' { close_cp = '"'; }
        else if cp == '\'' { close_cp = '\''; }
        else if cp == '`' { close_cp = '`'; }
        if close_cp != 0 {
            let cur_col = b.cursor_col;
            var ex_cols: i64[16] = [0; 16];
            for ci in b.extra_cursor_len { ex_cols[ci] = b.extra_cursors[ci].col; }
            insert_codepoint(b, close_cp);
            b.cursor_col = cur_col;
            for ci in b.extra_cursor_len { b.extra_cursors[ci].col = ex_cols[ci]; }
        }
    }
    if owns_grp { end_undo_group(b); }
}

fn toggle_line_comment(b: TextBuffer&, prefix: const u8[:]) {
    if !b.load_complete || prefix.len == 0 { return; }
    ensure_non_empty(b);
    let sl, _, el, _ = normalized_selection(b);
    var rebuilt: u8[>..] = [];
    for li in sl..(el + 1) {
        if li > sl { rebuilt.push('\n'); }
        let ln = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]);
        var indent: i64 = 0;
        while indent < ln.len && ln[indent] == ' ' { indent += 1; }
        let rest = ln[indent..];
        rebuilt.append(ln[..indent]);
        if starts_with(rest, prefix) {
            var skip = prefix.len;
            if skip < rest.len && rest[skip] == ' ' { skip += 1; }
            rebuilt.append(rest[skip..]);
        } else {
            rebuilt.append(prefix);
            rebuilt.push(' ');
            rebuilt.append(rest);
        }
    }
    replace_line_range_with_undo(b, sl, el, rebuilt[..], b.cursor_line, b.cursor_col);
}

fn toggle_block_comment(b: TextBuffer&, open_tok: const u8[:], close_tok: const u8[:]) -> bool {
    if !b.load_complete || open_tok.len == 0 || close_tok.len == 0 { return false; }
    ensure_non_empty(b);
    var sl = b.cursor_line;
    var sc: i64 = 0;
    var el = b.cursor_line;
    var ec = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[el]).len;
    if b.has_sel {
        sl, sc, el, ec = normalized_selection(b);
    }
    if sl < 0 || el >= b.lines.len || sl > el { return false; }
    var span: u8[>..] = [];
    for li in sl..(el + 1) {
        if li > sl { span.push('\n'); }
        let ln = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]);
        let a = if li == sl { clamp_col(sc, ln.len) } else { 0 };
        let z = if li == el { clamp_col(ec, ln.len) } else { ln.len };
        if a < z { span.append(ln[a..z]); }
    }
    var trimmed_l: i64 = 0;
    while trimmed_l < span.len && (span[trimmed_l] == ' ' || span[trimmed_l] == '\t') { trimmed_l += 1; }
    var trimmed_r = span.len;
    while trimmed_r > trimmed_l && (span[trimmed_r - 1] == ' ' || span[trimmed_r - 1] == '\t') { trimmed_r -= 1; }
    let core = span[trimmed_l..trimmed_r];
    var replaced_span: u8[>..] = [];
    if core.len >= open_tok.len + close_tok.len && starts_with(core, open_tok) &&
       core[(core.len - close_tok.len)..core.len] == close_tok {
        replaced_span.append(span[..trimmed_l]);
        var inner_l = open_tok.len;
        var inner_r = core.len - close_tok.len;
        if inner_l < inner_r && core[inner_l] == ' ' { inner_l += 1; }
        if inner_r > inner_l && core[inner_r - 1] == ' ' { inner_r -= 1; }
        if inner_l < inner_r { replaced_span.append(core[inner_l..inner_r]); }
        replaced_span.append(span[trimmed_r..]);
    } else {
        replaced_span.append(span[..trimmed_l]);
        replaced_span.append(open_tok);
        if core.len > 0 {
            replaced_span.push(' ');
            replaced_span.append(core);
            replaced_span.push(' ');
        }
        replaced_span.append(close_tok);
        replaced_span.append(span[trimmed_r..]);
    }
    let first_ln = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[sl]);
    let last_ln = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[el]);
    let a0 = clamp_col(sc, first_ln.len);
    let z1 = clamp_col(ec, last_ln.len);
    var rebuilt: u8[>..] = [];
    if a0 > 0 { rebuilt.append(first_ln[..a0]); }
    rebuilt.append(replaced_span[..]);
    if z1 < last_ln.len { rebuilt.append(last_ln[z1..]); }
    replace_line_range_with_undo(b, sl, el, rebuilt[..], b.cursor_line, b.cursor_col);
    return true;
}

fn move_line_vertical(b: TextBuffer&, dir: i64) {
    if !b.load_complete || (dir != -1 && dir != 1) { return; }
    ensure_non_empty(b);
    let li = b.cursor_line;
    let target = li + dir;
    if target < 0 || target >= b.lines.len { return; }
    let first = if li < target { li } else { target };
    var both: u8[>..] = [];
    both.append(line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[first + 1]));
    both.push('\n');
    both.append(line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[first]));
    replace_line_range_with_undo(b, first, first + 1, both[..], target, b.cursor_col);
    clear_selection(b);
}

fn shift_folds(b: TextBuffer&, at_line: i64, delta: i64) {
    if delta == 0 || b.folded_starts.len == 0 {
        b.fold_dirty = true;
        return;
    }
    var kept: i64[..64] = [];
    for i in b.folded_starts.len {
        let s = b.folded_starts[i];
        if delta > 0 {
            let ns = if s >= at_line { s + delta } else { s };
            if ns >= 0 && ns < b.lines.len && kept.len < 64 { kept.push(ns); }
        } else {
            let del_cnt = -delta;
            if s < at_line {
                if kept.len < 64 { kept.push(s); }
            } else if s >= at_line + del_cnt {
                let ns = s + delta;
                if ns >= 0 && ns < b.lines.len && kept.len < 64 { kept.push(ns); }
            }
            // folds starting inside the deleted range are dropped cleanly
        }
    }
    b.folded_starts.clear();
    for i in kept.len { b.folded_starts.push(kept[i]); }
    b.fold_dirty = true;
}

// Multi-line Tab indent / Shift+Tab outdent (1 atomic undo snapshot, preserves selection!)
fn indent_lines(b: TextBuffer&, tab_size: i64, insert_spaces: bool, outdent: bool) -> bool {
    if !b.load_complete { return false; }
    ensure_non_empty(b);
    let ts = if tab_size < 1 { 2 } else if tab_size > 8 { 8 } else { tab_size };
    var sl = b.cursor_line;
    var el = b.cursor_line;
    let had_sel = b.has_sel;
    var a_line = b.sel_anchor_line;
    var a_col = b.sel_anchor_col;
    var c_line = b.cursor_line;
    var c_col = b.cursor_col;
    if had_sel {
        var l0 = a_line;
        var l1 = c_line;
        var c1 = c_col;
        if l0 > l1 {
            l0 = c_line;
            l1 = a_line;
            c1 = a_col;
        }
        sl = l0;
        el = if l1 > l0 && c1 == 0 { l1 - 1 } else { l1 };
    }
    sl = clamp_line(sl, b.lines.len);
    el = clamp_line(el, b.lines.len);
    if el < sl { el = sl; }

    var repl: u8[>..] = [];
    var changed = false;
    var first_delta: i64 = 0;
    var last_delta: i64 = 0;
    for li in sl..(el + 1) {
        if li > sl { repl.push('\n'); }
        let full = line_full_slice(ovf_arena_ref(b.arena_slot), b.lines[li]);
        if !outdent {
            if insert_spaces {
                for _ in ts { repl.push(' '); }
                if li == sl { first_delta = ts; }
                if li == el { last_delta = ts; }
            } else {
                repl.push('\t');
                if li == sl { first_delta = 1; }
                if li == el { last_delta = 1; }
            }
            repl.append(full);
            changed = true;
        } else {
            var rm: i64 = 0;
            if full.len > 0 && full[0] == '\t' {
                rm = 1;
            } else {
                while rm < ts && rm < full.len && full[rm] == ' ' { rm += 1; }
            }
            if rm > 0 { changed = true; }
            if li == sl { first_delta = -rm; }
            if li == el { last_delta = -rm; }
            if rm < full.len { repl.append(full[rm..full.len]); }
        }
    }
    if !changed { return false; }

    let new_c_col = if c_line == sl {
        if c_col + first_delta < 0 { 0 } else { c_col + first_delta }
    } else if c_line == el {
        if c_col + last_delta < 0 { 0 } else { c_col + last_delta }
    } else { c_col };
    let new_a_col = if a_line == sl {
        if a_col + first_delta < 0 { 0 } else { a_col + first_delta }
    } else if a_line == el {
        if a_col + last_delta < 0 { 0 } else { a_col + last_delta }
    } else { a_col };

    replace_line_range_with_undo(b, sl, el, repl[..], c_line, new_c_col);
    b.cursor_line = clamp_line(c_line, b.lines.len);
    b.cursor_col = clamp_col(new_c_col, line_text(b, b.cursor_line).len);
    if had_sel {
        b.has_sel = true;
        b.sel_anchor_line = clamp_line(a_line, b.lines.len);
        b.sel_anchor_col = clamp_col(new_a_col, line_text(b, b.sel_anchor_line).len);
    }
    return true;
}

fn line_indent_cols(s: const u8[:]) -> i64 {
    var col: i64 = 0;
    for i in s.len {
        if s[i] == ' ' { col += 1; }
        else if s[i] == '\t' { col += 4; }
        else { break; }
    }
    return col;
}

// Lexical-aware brace scan (skips strings & line comments) + indentation-based folding (Python/YAML/Markdown)
fn find_fold_end_scan(b: const TextBuffer&, start_line: i64) -> i64 {
    if b.large_file_mode || start_line < 0 || start_line >= b.lines.len { return -1; }
    let raw_first = line_text(b, start_line);
    let first = trim(raw_first);
    if first.len == 0 { return -1; }
    if ends_with(first, "{") {
        var depth: i64 = 0;
        let lim = if start_line + 250 < b.lines.len { start_line + 250 } else { b.lines.len };
        for li in start_line..lim {
            let s = line_text(b, li);
            var in_str = false;
            var ci: i64 = 0;
            while ci < s.len {
                let c = s[ci];
                if !in_str && c == '/' && ci + 1 < s.len && s[ci + 1] == '/' { break; }
                if c == '"' && (ci == 0 || s[ci - 1] != '\\') { in_str = !in_str; }
                else if !in_str {
                    if c == '{' { depth += 1; }
                    else if c == '}' {
                        depth -= 1;
                        if depth == 0 && li > start_line { return li; }
                    }
                }
                ci += 1;
            }
        }
        return -1;
    }
    // Markdown heading fold (`# `, `## `, ...)
    if first[0] == '#' {
        var h_lvl: i64 = 0;
        while h_lvl < first.len && first[h_lvl] == '#' { h_lvl += 1; }
        if h_lvl > 0 && h_lvl < first.len && first[h_lvl] == ' ' {
            let lim = if start_line + 250 < b.lines.len { start_line + 250 } else { b.lines.len };
            var last_in: i64 = -1;
            for li in (start_line + 1)..lim {
                let t = trim(line_text(b, li));
                if t.len > 0 && t[0] == '#' {
                    var nl: i64 = 0;
                    while nl < t.len && t[nl] == '#' { nl += 1; }
                    if nl <= h_lvl && nl < t.len && t[nl] == ' ' { break; }
                }
                if t.len > 0 { last_in = li; }
            }
            if last_in > start_line { return last_in; }
        }
        return -1;
    }
    // Indentation-based folding (Python `def ...:`, YAML `key:`, indented blocks)
    let base_ind = line_indent_cols(raw_first);
    let lim = if start_line + 200 < b.lines.len { start_line + 200 } else { b.lines.len };
    var last_child: i64 = -1;
    var saw_child = false;
    for li in (start_line + 1)..lim {
        let s = line_text(b, li);
        let t = trim(s);
        if t.len == 0 { continue; }
        let ind = line_indent_cols(s);
        if ind > base_ind {
            saw_child = true;
            last_child = li;
        } else {
            break;
        }
    }
    if saw_child && last_child > start_line { return last_child; }
    return -1;
}

fn rebuild_fold_cache(b: TextBuffer&) {
    b.fold_cache_s.clear();
    b.fold_cache_e.clear();
    b.fold_dirty = false;
    if b.large_file_mode { return; }
    let lim = if b.lines.len > 4000 { 4000 } else { b.lines.len };
    for li in lim {
        if b.fold_cache_s.len >= 256 { break; }
        let fe = find_fold_end_scan(b, li);
        if fe > li {
            b.fold_cache_s.push(li);
            b.fold_cache_e.push(fe);
        }
    }
}

fn find_fold_end(b: const TextBuffer&, start_line: i64) -> i64 {
    if !b.fold_dirty {
        for i in b.fold_cache_s.len {
            if b.fold_cache_s[i] == start_line { return b.fold_cache_e[i]; }
            if b.fold_cache_s[i] > start_line { return -1; }
        }
        return -1;
    }
    return find_fold_end_scan(b, start_line);
}

fn is_fold_collapsed(b: const TextBuffer&, start_line: i64) -> bool {
    for i in b.folded_starts.len {
        if b.folded_starts[i] == start_line { return true; }
    }
    return false;
}

fn toggle_fold_at(b: TextBuffer&, start_line: i64) {
    for i in b.folded_starts.len {
        if b.folded_starts[i] == start_line {
            for j in (i + 1)..b.folded_starts.len { b.folded_starts[j - 1] = b.folded_starts[j]; }
            b.folded_starts.resize(b.folded_starts.len - 1);
            return;
        }
    }
    if find_fold_end(b, start_line) > start_line && b.folded_starts.len < 64 {
        b.folded_starts.push(start_line);
    }
}

fn find_enclosing_fold(b: const TextBuffer&, line_idx: i64) -> i64 {
    if line_idx < 0 || line_idx >= b.lines.len { return -1; }
    var best: i64 = -1;
    var li = line_idx;
    while li >= 0 {
        let fe = find_fold_end(b, li);
        if fe >= line_idx && fe > li {
            best = li;
            break;
        }
        li -= 1;
    }
    return best;
}

fn next_fold_line(b: const TextBuffer&, from_line: i64, dir: i64) -> i64 {
    if b.lines.len == 0 || dir == 0 { return -1; }
    if dir > 0 {
        var li = if from_line < -1 { 0 } else { from_line + 1 };
        while li < b.lines.len {
            if find_fold_end(b, li) > li { return li; }
            li += 1;
        }
    } else {
        var li = if from_line > b.lines.len { b.lines.len - 1 } else { from_line - 1 };
        while li >= 0 {
            if find_fold_end(b, li) > li { return li; }
            li -= 1;
        }
    }
    return -1;
}

fn restore_folds(b: TextBuffer&, starts: const i64[:]) {
    rebuild_fold_cache(b);
    b.folded_starts.clear();
    for i in starts.len {
        if b.folded_starts.len >= 64 { break; }
        let s = starts[i];
        if s >= 0 && s < b.lines.len && find_fold_end(b, s) > s && !is_fold_collapsed(b, s) {
            b.folded_starts.push(s);
        }
    }
}

fn is_line_hidden_by_fold(b: const TextBuffer&, line_idx: i64) -> bool {
    for i in b.folded_starts.len {
        let s = b.folded_starts[i];
        if line_idx > s {
            let e = find_fold_end(b, s);
            if e >= line_idx { return true; }
        }
    }
    return false;
}

fn fold_all(b: TextBuffer&) {
    if b.fold_dirty { rebuild_fold_cache(b); }
    b.folded_starts.clear();
    for i in b.fold_cache_s.len {
        if b.folded_starts.len >= 64 { break; }
        b.folded_starts.push(b.fold_cache_s[i]);
    }
}

fn unfold_all(b: TextBuffer&) {
    b.folded_starts.clear();
}

// SMT-verified Word-Wrap visual coordinate clamp
fn clamp_wrap_col(row_offset: i64, vis_col: i64, line_len: i64) -> i64
    requires valid_len: line_len >= 0 && line_len <= 1048576
    requires valid_off: row_offset >= 0 && row_offset <= 1048576
    requires valid_col: vis_col >= 0 && vis_col <= 4096
    ensures bounded: result >= 0 && result <= line_len
{
    let raw = row_offset + vis_col;
    if raw > line_len { return line_len; }
    return raw;
}

fn wrap_visual_pos_to_col(line_len: i64, wrap_cols: i64, vis_row: i64, vis_col: i64) -> i64 {
    if line_len <= 0 { return 0; }
    let ll = if line_len > 1048576 { 1048576 } else { line_len };
    let wc = if wrap_cols < 1 { 1 } else if wrap_cols > 4096 { 4096 } else { wrap_cols };
    let vr = if vis_row < 0 { 0 } else if vis_row > 256 { 256 } else { vis_row };
    let vc = if vis_col < 0 { 0 } else if vis_col > 4096 { 4096 } else { vis_col };
    let off = vr * wc;
    return clamp_wrap_col(if off > 1048576 { 1048576 } else { off }, vc, ll);
}

fn bracket_is_open(ch: u8) -> bool
    ensures exact: result == (ch == '(' || ch == '[' || ch == '{')
{
    return ch == '(' || ch == '[' || ch == '{';
}

fn bracket_matches(open_ch: u8, close_ch: u8) -> bool
    ensures exact: result == ((open_ch == '(' && close_ch == ')') ||
        (open_ch == '[' && close_ch == ']') ||
        (open_ch == '{' && close_ch == '}'))
{
    return (open_ch == '(' && close_ch == ')') ||
        (open_ch == '[' && close_ch == ']') ||
        (open_ch == '{' && close_ch == '}');
}

// Lexical-aware matching bracket finder. It carries quote and block-comment
// state across the bounded scan window and keeps mixed bracket nesting intact.
fn find_matching_bracket(b: const TextBuffer&) -> i64, i64 {
    if b.lines.len == 0 { return -1, -1; }
    let li = clamp_line(b.cursor_line, b.lines.len);
    let ln = line_text(b, li);
    var col = clamp_col(b.cursor_col, ln.len);
    if ln.len == 0 { return -1, -1; }

    // Probe under the caret first, then immediately to its left. This matches
    // the Rust editor's caret behavior when the caret sits after a bracket.
    var probe = if col < ln.len { col } else { ln.len - 1 };
    var target = ln[probe];
    if !bracket_is_open(target) && target != ')' && target != ']' && target != '}' {
        if col > 0 {
            probe = col - 1;
            target = ln[probe];
        }
    }
    col = probe;
    if !bracket_is_open(target) && target != ')' && target != ']' && target != '}' { return -1, -1; }
    let target_is_open = bracket_is_open(target);

    let lo = if li - 200 > 0 { li - 200 } else { 0 };
    let hi = if li + 201 < b.lines.len { li + 201 } else { b.lines.len };
    var stack_kind: u8[>..] = [];
    var stack_line: i64[>..] = [];
    var stack_col: i64[>..] = [];
    var quote: u8 = 0;
    var block_comment = false;
    var target_started = false;

    for r in lo..hi {
        let s = line_text(b, r);
        var ci: i64 = 0;
        while ci < s.len {
            let sc = s[ci];
            if block_comment {
                if sc == '*' && ci + 1 < s.len && s[ci + 1] == '/' {
                    block_comment = false;
                    ci += 2;
                } else {
                    ci += 1;
                }
                continue;
            }
            if quote != 0 {
                if sc == '\\' && ci + 1 < s.len {
                    ci += 2;
                } else {
                    if sc == quote { quote = 0; }
                    ci += 1;
                }
                continue;
            }
            if sc == '/' && ci + 1 < s.len && s[ci + 1] == '/' { break; }
            if sc == '/' && ci + 1 < s.len && s[ci + 1] == '*' {
                block_comment = true;
                ci += 2;
                continue;
            }
            if sc == '\'' || sc == '"' || sc == '`' {
                quote = sc;
                ci += 1;
                continue;
            }

            let at_target = r == li && ci == col;
            if bracket_is_open(sc) {
                if at_target && target_is_open {
                    stack_kind.clear();
                    stack_line.clear();
                    stack_col.clear();
                    target_started = true;
                }
                if stack_kind.len < 512 {
                    stack_kind.push(sc);
                    stack_line.push(r);
                    stack_col.push(ci);
                }
            } else if sc == ')' || sc == ']' || sc == '}' {
                if at_target && !target_is_open {
                    var si = stack_kind.len;
                    while si > 0 {
                        si -= 1;
                        if si < stack_line.len && si < stack_col.len && bracket_matches(stack_kind[si], sc) {
                            return stack_line[si], stack_col[si];
                        }
                    }
                    return -1, -1;
                }
                if stack_kind.len > 0 && bracket_matches(stack_kind[stack_kind.len - 1], sc) {
                    stack_kind.resize(stack_kind.len - 1);
                    stack_line.resize(stack_line.len - 1);
                    stack_col.resize(stack_col.len - 1);
                    if target_started && stack_kind.len == 0 { return r, ci; }
                }
            }
            ci += 1;
        }
    }
    return -1, -1;
}
