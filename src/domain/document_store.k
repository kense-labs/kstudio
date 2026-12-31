// Storage is owned by each AppState. Only IDs and revisions may cross event boundaries.
namespace document_store;

import std;
import src.domain.text_buffer;

struct Snapshot {
    document_id: i64 = 0,
    eol_crlf: bool = false,
    line: i64 = 0,
    col: i64 = 0,
    offset: i64 = 0,
    size: i64 = 0,
    history_size: i64 = 0,
    history_offset: i64 = 0,
    undo_count: i64 = 0,
    redo_count: i64 = 0,
    group_seq: i64 = 1,
    folded: i64[..64] = [],
}

fn next_identity(previous: i64) -> i64
    requires valid: previous >= 0 && previous < 9223372036854775807
    ensures positive: result > 0
    ensures unique: result == previous + 1
{
    return previous + 1;
}

// A response for the old disk contents must fail response_current after a reload.
fn revision_after_read(previous: i64, had_baseline: bool, unchanged: bool) -> i64
    requires valid: previous >= 0 && previous < 9223372036854775807
    ensures invalidate: !had_baseline || unchanged || result == previous + 1
    ensures stable: (had_baseline && !unchanged) || result == previous
    ensures monotone: result >= previous
{
    if had_baseline && !unchanged { return previous + 1; }
    return previous;
}

fn include_merge_side(mode: i32, incoming: bool) -> bool
    ensures current_only: mode != 0 || result == !incoming
    ensures incoming_only: mode != 1 || result == incoming
    ensures both: mode != 2 || result
    ensures invalid: (mode >= 0 && mode <= 2) || !result
{
    return mode == 2 || (mode == 0 && !incoming) || (mode == 1 && incoming);
}

fn focus_target(pane: i32, primary: i64, right: i64, third: i64, fourth: i64) -> i64
    ensures first: pane != 0 || result == primary
    ensures second: pane != 1 || result == right
    ensures bottom_left: pane != 2 || result == third
    ensures bottom_right: pane != 3 || result == fourth
    ensures reject_invalid: (pane >= 0 && pane <= 3) || result == -1
{
    if pane == 0 { return primary; }
    if pane == 1 { return right; }
    if pane == 2 { return third; }
    if pane == 3 { return fourth; }
    return -1;
}

// Before narrowing the grid every detached document must remain restorable.
fn can_hide_pane(dirty: bool, visible_elsewhere: bool, stored: bool) -> bool
    ensures retain_edits: !result || !dirty || visible_elsewhere || stored
    ensures safe: result == (!dirty || visible_elsewhere || stored)
{
    return !dirty || visible_elsewhere || stored;
}

fn can_commit(loaded: bool, writable: bool, known_base: bool, unchanged: bool) -> bool
    ensures complete: !result || loaded
    ensures no_clobber: !result || (known_base && unchanged)
    ensures exact: result == (loaded && writable && known_base && unchanged)
{
    return loaded && writable && known_base && unchanged;
}

// Automatic saves may update an existing named document only after the same
// no-clobber checks used by an explicit Save operation.
fn can_auto_save(dirty: bool, named: bool, loaded: bool, writable: bool, known_base: bool, unchanged: bool) -> bool
    ensures requires_dirty: !result || dirty
    ensures requires_named: !result || named
    ensures no_clobber: !result || (known_base && unchanged)
    ensures exact: result == (dirty && named && loaded && writable && known_base && unchanged)
{
    return dirty && named && loaded && writable && known_base && unchanged;
}

fn auto_save_deadline(edited_ms: i64, delay_ms: i64) -> i64
    requires delay_range: delay_ms >= 100 && delay_ms <= 10000
    ensures unscheduled: edited_ms >= 0 || result == -1
    ensures not_early: edited_ms < 0 || result >= edited_ms
    ensures exact_delay: edited_ms < 0 || edited_ms > 9223372036854775807 - delay_ms || result == edited_ms + delay_ms
    ensures saturated: edited_ms <= 9223372036854775807 - delay_ms || result == 9223372036854775807
{
    if edited_ms < 0 { return -1; }
    if edited_ms > 9223372036854775807 - delay_ms { return 9223372036854775807; }
    return edited_ms + delay_ms;
}

fn auto_save_due(enabled: bool, now_ms: i64, due_ms: i64) -> bool
    requires nonnegative_now: now_ms >= 0
    ensures disabled: enabled || due_ms >= 0 || !result
    ensures pending_before_due: !(enabled && due_ms >= 0 && now_ms < due_ms) || !result
    ensures exact: result == (enabled && due_ms >= 0 && now_ms >= due_ms)
{
    return enabled && due_ms >= 0 && now_ms >= due_ms;
}

fn can_close(dirty: bool, discard: bool, saved: bool) -> bool
    ensures retain_on_failure: !(dirty && !discard && !saved) || !result
    ensures exact: result == (!dirty || discard || saved)
{
    return !dirty || discard || saved;
}

fn response_current(id: i64, revision: i64, expected_id: i64, expected_revision: i64) -> bool
    ensures stale_rejected: !result || (id == expected_id && revision == expected_revision)
    ensures exact: result == (id > 0 && id == expected_id && revision == expected_revision)
{
    return id > 0 && id == expected_id && revision == expected_revision;
}

// The status bar accepts a one-based line, while buffers are zero-based.
fn status_line(requested: i64, count: i64) -> i64
    ensures reject_invalid: (requested > 0 && count > 0) || result == -1
    ensures bounded: result == -1 || (result >= 0 && result < count)
    ensures exact: !(requested > 0 && requested <= count) || result == requested - 1
    ensures clamp_eof: !(count > 0 && requested > count) || result == count - 1
{
    if requested <= 0 || count <= 0 { return -1; }
    if requested > count { return count - 1; }
    return requested - 1;
}

fn after_close(index: i64, removed: i64) -> i64
    requires nonnegative: removed >= 0
    ensures invalidate: index != removed || result == -1
    ensures stable: index >= removed || result == index
    ensures shift: index <= removed || result == index - 1
{
    if index == removed { return -1; }
    if index > removed { return index - 1; }
    return index;
}

fn after_move(index: i64, start: i64, end: i64) -> i64
    requires valid: start >= 0 && end >= 0
    ensures moved: index != start || result == end
    ensures preserved: !((index < start && index < end) || (index > start && index > end)) || result == index
    ensures shifted_left: !(start < index && index <= end) || result == index - 1
    ensures shifted_right: !(end <= index && index < start) || result == index + 1
{
    if index == start { return end; }
    if start < index && index <= end { return index - 1; }
    if end <= index && index < start { return index + 1; }
    return index;
}

fn find_document(docs: const Snapshot[:], id: i64) -> i64 {
    if id <= 0 { return -1; }
    for i in docs.len { if docs[i].document_id == id { return i; } }
    return -1;
}

// Reclaim both byte and history runs together. No raw slices survive a removal.
fn remove(docs: Snapshot[>..]&, data: u8[>..]&, records: text_buffer::UndoSnapshot[>..]&, id: i64) {
    let idx = find_document(docs[..], id);
    if idx < 0 { return; }
    let prev = docs[idx];
    let n = prev.size + prev.history_size;
    let m = prev.undo_count + prev.redo_count;
    if n > 0 {
        data[prev.offset..data.len - n].move_from(data[prev.offset + n..data.len]);
        data.resize(data.len - n);
    }
    if m > 0 {
        records[prev.history_offset..records.len - m].move_from(records[prev.history_offset + m..records.len]);
        records.resize(records.len - m);
    }
    for i in (idx + 1)..docs.len {
        docs[i - 1] = docs[i];
        docs[i - 1].offset -= n;
        docs[i - 1].history_offset -= m;
    }
    docs.resize(docs.len - 1);
}

fn store(docs: Snapshot[>..]&, data: u8[>..]&, records: text_buffer::UndoSnapshot[>..]&,
         id: i64, b: const text_buffer::TextBuffer&) {
    remove(docs, data, records, id);
    var raw: u8[>..] = [];
    text_buffer::serialize_text(b, raw);
    let history = text_buffer::undo_arena_ref(b.arena_slot);
    docs.push(Snapshot {
        document_id: id, eol_crlf: b.eol_crlf, line: b.cursor_line, col: b.cursor_col, offset: data.len, size: raw.len,
        history_offset: records.len, history_size: history.len, undo_count: b.undo_len,
        redo_count: b.redo_len, group_seq: b.undo_group_seq, folded: b.folded_starts, ..
    });
    data.append(raw[..]);
    data.append(history);
    for i in b.undo_len { records.push(b.undo_stack[i]); }
    for i in b.redo_len { records.push(b.redo_stack[i]); }
}

fn restore(doc: const Snapshot&, data: const u8[:], records: const text_buffer::UndoSnapshot[:],
           b: text_buffer::TextBuffer&) {
    let end = doc.offset + doc.size;
    text_buffer::load_text(b, data[doc.offset..end]);
    // A one-line file has no physical separator from which to infer this setting.
    b.eol_crlf = doc.eol_crlf;
    text_buffer::undo_arena_mut(b.arena_slot).append(data[end..end + doc.history_size]);
    b.undo_len = doc.undo_count;
    b.redo_len = doc.redo_count;
    b.undo_group_seq = doc.group_seq;
    b.folded_starts = doc.folded;
    for i in b.undo_len { b.undo_stack[i] = records[doc.history_offset + i]; }
    for i in b.redo_len { b.redo_stack[i] = records[doc.history_offset + b.undo_len + i]; }
    b.cursor_line = text_buffer::clamp_line(doc.line, b.lines.len);
    b.cursor_col = text_buffer::snap_utf8_boundary(text_buffer::line_text(b, b.cursor_line), doc.col);
}

fn ordered_range(previous_end: i64, start: i64, end: i64, size: i64) -> bool
    ensures no_overlap: !result || previous_end <= start
    ensures in_bounds: !result || (start >= 0 && start <= end && end <= size)
    ensures exact: result == (previous_end >= 0 && previous_end <= start && start <= end && end <= size)
{
    return previous_end >= 0 && previous_end <= start && start <= end && end <= size;
}

// stat_kind with follow_links=false returns 0 for absent, 1 for a regular file.
fn can_write_destination(new_file: bool, kind: i32, writable: bool) -> bool
    ensures new_path_absent: !new_file || !result || kind == 0
    ensures writable_regular: new_file || !result || (kind == 1 && writable)
    ensures exact: result == ((new_file && kind == 0) || (!new_file && kind == 1 && writable))
{
    if new_file { return kind == 0; }
    return kind == 1 && writable;
}
