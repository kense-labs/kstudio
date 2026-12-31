// KStudio Domain Layer: Pure-K LSP / JSON-RPC Framing, State Machine & UTF-16 Position Mapping.
// Zero I/O, standalone formally verified by `k verify --solver builtin --stats`.

namespace lsp_protocol;

import std;

// LSP Client Lifecycle States
const LSP_STOPPED:       i32 = 0;
const LSP_STARTING:      i32 = 1;
const LSP_INITIALIZING:  i32 = 2;
const LSP_READY:         i32 = 3;
const LSP_SHUTTING_DOWN: i32 = 4;

// LSP Lifecycle Events
const LSPEV_START:         i32 = 1;
const LSPEV_SPAWNED:       i32 = 2;
const LSPEV_INIT_OK:       i32 = 3;
const LSPEV_SHUTDOWN:      i32 = 4;
const LSPEV_EXITED:        i32 = 5;

// Hard safety cap for a single LSP/DAP Content-Length frame (16 MiB)
const MAX_FRAME_BYTES: i64 = 16777216;
const MAX_LSP_LINE:    i64 = 1000000;
const MAX_LSP_COL:     i64 = 100000;

fn clamp_lsp_state(s: i32) -> i32
    ensures valid: result >= LSP_STOPPED && result <= LSP_SHUTTING_DOWN
{
    if s < LSP_STOPPED { return LSP_STOPPED; }
    if s > LSP_SHUTTING_DOWN { return LSP_SHUTTING_DOWN; }
    return s;
}

fn transition_lsp_state(cur: i32, ev: i32) -> i32
    requires valid_cur: cur >= LSP_STOPPED && cur <= LSP_SHUTTING_DOWN
    requires valid_ev: ev >= LSPEV_START && ev <= LSPEV_EXITED
    ensures valid_out: result >= LSP_STOPPED && result <= LSP_SHUTTING_DOWN
    ensures exit_stops: !(ev == LSPEV_EXITED) || result == LSP_STOPPED
    ensures start_from_stopped: !(cur == LSP_STOPPED && ev == LSPEV_START) || result == LSP_STARTING
    ensures ready_from_init: !(cur == LSP_INITIALIZING && ev == LSPEV_INIT_OK) || result == LSP_READY
    ensures no_skip_to_ready: !(cur == LSP_STOPPED && ev == LSPEV_INIT_OK) || result == LSP_STOPPED
{
    if ev == LSPEV_EXITED { return LSP_STOPPED; }
    if cur == LSP_STOPPED {
        if ev == LSPEV_START { return LSP_STARTING; }
        return LSP_STOPPED;
    }
    if cur == LSP_STARTING {
        if ev == LSPEV_SPAWNED { return LSP_INITIALIZING; }
        if ev == LSPEV_SHUTDOWN { return LSP_SHUTTING_DOWN; }
        return LSP_STARTING;
    }
    if cur == LSP_INITIALIZING {
        if ev == LSPEV_INIT_OK { return LSP_READY; }
        if ev == LSPEV_SHUTDOWN { return LSP_SHUTTING_DOWN; }
        return LSP_INITIALIZING;
    }
    if cur == LSP_READY {
        if ev == LSPEV_SHUTDOWN { return LSP_SHUTTING_DOWN; }
        return LSP_READY;
    }
    return LSP_SHUTTING_DOWN;
}

fn validate_content_length(cl: i64) -> i64
    requires bounded_in: cl >= -1000000 && cl <= 100000000
    ensures valid_or_reject: result == -1 || (result >= 0 && result <= MAX_FRAME_BYTES)
    ensures rejects_neg: !(cl < 0) || result == -1
    ensures rejects_huge: !(cl > MAX_FRAME_BYTES) || result == -1
{
    if cl < 0 || cl > MAX_FRAME_BYTES { return -1; }
    return cl;
}

// Returns total frame bytes (header + 4 + content_len) when buffer holds a complete frame, else 0.
fn frame_complete_len(buf_len: i64, header_end: i64, content_len: i64) -> i64
    requires valid: buf_len >= 0 && buf_len <= 33554432 && header_end >= 0 && header_end <= buf_len && content_len >= 0 && content_len <= MAX_FRAME_BYTES
    ensures non_neg: result >= 0 && result <= buf_len
    ensures complete_exact: !(result > 0) || result == header_end + 4 + content_len
    ensures incomplete_zero: !(header_end + 4 + content_len > buf_len) || result == 0
{
    let total = header_end + 4 + content_len;
    if total > buf_len { return 0; }
    return total;
}

// UTF-8 leading byte -> byte length (1..4)
fn utf8_lead_bytes(b: u8) -> i64
    ensures range: result >= 1 && result <= 4
    ensures ascii: !(b < 128) || result == 1
    ensures four_byte: !(b >= 240) || result == 4
{
    if b < 0x80 { return 1; }
    if b < 0xE0 { return 2; }
    if b < 0xF0 { return 3; }
    return 4;
}

// UTF-8 leading byte -> UTF-16 code units (1 for BMP, 2 for supplementary plane / Emoji >= 0xF0)
fn utf8_lead_utf16_units(b: u8) -> i64
    ensures range: result == 1 || result == 2
    ensures surrogate: (b >= 240) == (result == 2)
{
    if b >= 0xF0 { return 2; }
    return 1;
}

fn clamp_lsp_line(line: i64, total_lines: i64) -> i64
    requires valid: total_lines >= 1 && total_lines <= MAX_LSP_LINE && line >= -1000 && line <= MAX_LSP_LINE
    ensures bounded: result >= 0 && result < total_lines
{
    if line < 0 { return 0; }
    if line >= total_lines { return total_lines - 1; }
    return line;
}

fn clamp_lsp_col(col: i64, line_len: i64) -> i64
    requires valid: line_len >= 0 && line_len <= MAX_LSP_COL && col >= -1000 && col <= MAX_LSP_COL
    ensures bounded: result >= 0 && result <= line_len
{
    if col < 0 { return 0; }
    if col > line_len { return line_len; }
    return col;
}

// Reverse-application ordering for WorkspaceEdit text edits:
// Returns true if edit A starts strictly AFTER edit B (so applying A first preserves B's offsets).
fn edit_comes_after(a_line: i64, a_col: i64, b_line: i64, b_col: i64) -> bool
    requires valid: a_line >= 0 && b_line >= 0 && a_col >= 0 && b_col >= 0
    ensures irreflexive: !(a_line == b_line && a_col == b_col) || !result
    ensures line_dominates: !(a_line > b_line) || result
{
    if a_line > b_line { return true; }
    if a_line == b_line && a_col > b_col { return true; }
    return false;
}

// Convert UTF-8 byte offset within `line` to LSP UTF-16 code unit offset.
fn utf8_col_to_utf16(line: const u8[:], byte_col: i64) -> i64 {
    let lim = if byte_col < 0 { 0 } else if byte_col > line.len { line.len } else { byte_col };
    var i: i64 = 0;
    var u16_col: i64 = 0;
    while i < lim {
        let step = utf8_lead_bytes(line[i]);
        u16_col += utf8_lead_utf16_units(line[i]);
        i += step;
    }
    return u16_col;
}

// Convert LSP UTF-16 code unit offset within `line` to clamped UTF-8 byte offset.
fn utf16_col_to_utf8(line: const u8[:], utf16_col: i64) -> i64 {
    if utf16_col <= 0 || line.len == 0 { return 0; }
    var i: i64 = 0;
    var u16_pos: i64 = 0;
    while i < line.len && u16_pos < utf16_col {
        let step = utf8_lead_bytes(line[i]);
        let units = utf8_lead_utf16_units(line[i]);
        if u16_pos + units > utf16_col { break; }
        u16_pos += units;
        i += step;
    }
    if i > line.len { return line.len; }
    return i;
}

// Compute exponential backoff restart delay in milliseconds (capped at 16s).
fn restart_backoff_ms(attempt: i32) -> i64
    requires valid: attempt >= 0 && attempt <= 10
    ensures bounded: result >= 500 && result <= 16000
{
    if attempt <= 0 { return 500; }
    if attempt == 1 { return 1000; }
    if attempt == 2 { return 2000; }
    if attempt == 3 { return 4000; }
    if attempt == 4 { return 8000; }
    return 16000;
}

// Each editor feature owns its own outstanding request. Cursor-independent
// hints survive caret motion but never a document or revision change.
struct EditorRequest {
    seq: i64 = 0,
    document_id: i64 = 0,
    revision: i64 = 0,
    line: i64 = 0,
    col: i64 = 0,
}

fn editor_reply_matches(expected: i64, received: i64, same_document: bool, at_cursor: bool, same_position: bool) -> bool
    ensures live: !result || (received > 0 && expected == received && same_document)
    ensures anchored: !result || !at_cursor || same_position
    ensures complete: expected <= 0 || expected != received || !same_document || (at_cursor && !same_position) || result
{
    return expected > 0 && received == expected && same_document && (!at_cursor || same_position);
}

fn valid_hint_position(line: i64, lines: i64, col: i64, roundtrip: i64) -> bool
    ensures valid_row: !result || (line >= 0 && line < lines)
    ensures valid_column: !result || (col >= 0 && col == roundtrip)
    ensures accept: line < 0 || line >= lines || col < 0 || col != roundtrip || result
{
    return line >= 0 && line < lines && col >= 0 && col == roundtrip;
}

fn parameter_number(index: i64) -> i64
    requires protocol_integer: index >= -2147483648 && index <= 2147483647
    ensures absent: index >= 0 || result == 0
    ensures one_based: index < 0 || result == index + 1
    ensures bounded: result >= 0 && result <= 2147483648
{
    if index < 0 { return 0; }
    return index + 1;
}

// LSP positions are unsigned 31-bit values. The UI uses one-based i64 lines.
fn reference_line_fits(line: i64) -> bool
    ensures exact: result == (line >= 0 && line <= 2147483647)
{
    return line >= 0 && line <= 2147483647;
}

// Zero denotes an unavailable coordinate, including malformed provider data.
fn hint_coordinate(position: i64) -> i64
    ensures unavailable: (result == 0) == (position < 0 || position > 2147483647)
    ensures human_readable: position < 0 || position > 2147483647 || result == position + 1
    ensures bounded: result >= 0 && result <= 2147483648
{
    if position < 0 || position > 2147483647 { return 0; }
    return position + 1;
}

// A reply must describe a complete, nonempty slice, never a partial edit.
fn action_span_valid(start: i64, count: i64, available: i64) -> bool
    requires size: available >= 0
    requires offset: start >= -2147483648 && start <= 2147483647
    requires length: count >= -2147483648 && count <= 2147483647
    ensures exact: result == (start >= 0 && count > 0 && start + count <= available)
{
    return start >= 0 && count > 0 && start + count <= available;
}

// LSP ranges are zero-based and exclude the end position.
fn link_range_contains(first: i64, left: i64, last: i64, right: i64, row: i64, col: i64) -> bool
    ensures ordered: !result || (first >= 0 && left >= 0 && right >= 0 && first <= row && row <= last && col >= 0)
    ensures start: !result || row != first || col >= left
    ensures end_exclusive: !result || row != last || col < right
    ensures exact: result == (first >= 0 && left >= 0 && right >= 0 && col >= 0 && first <= row && row <= last && (row > first || col >= left) && (row < last || col < right))
{
    return first >= 0 && left >= 0 && right >= 0 && col >= 0 && first <= row && row <= last &&
        (row > first || col >= left) && (row < last || col < right);
}

// Measure from the first frame that observed this request. Never subtract
// from an unchecked timestamp, including on a restarted frame clock.
fn inline_progress_due(seq: i64, current: bool, since: i64, now: i64) -> bool
    ensures active: !result || (current && seq > 0)
    ensures elapsed: !result || (since >= 0 && now >= 200 && since <= now - 200)
    ensures exact: result == (seq > 0 && current && since >= 0 && now >= 200 && since <= now - 200)
{
    if seq <= 0 || !current || since < 0 || now < 200 { return false; }
    return since <= now - 200;
}
