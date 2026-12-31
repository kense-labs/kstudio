// Local HTML/XML linked editing. All offsets are UTF-8 bytes.
namespace linked_editing;

import std;
import src.domain.text_buffer;

struct TagPair {
    opening: i64 = -1,
    closing: i64 = -1,
    width: i64 = 0,
}

fn touches_name(caret: i64, start: i64, end: i64) -> bool
    ensures exact: result == (start >= 0 && start < end && start <= caret && caret <= end)
{
    return start >= 0 && start < end && start <= caret && caret <= end;
}

fn linked_span(left: i64, right: i64, width: i64, length: i64) -> bool
    requires size: length >= 0 && width >= 0
    ensures exact: result == (left >= 0 && left < right && right <= length && width <= length - right && width < right - left)
{
    if left < 0 || right <= left || right > length { return false; }
    return width <= length - right && width < right - left;
}

fn name_byte(c: u8) -> bool {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
        (c >= '0' && c <= '9') || c == '-' || c == '_' || c == ':' || c == '.' || c >= 128;
}

fn tag_end(s: const u8[:], pos: i64) -> i64
    requires position: pos >= 0 && pos <= s.len
    ensures bounded: result == -1 || (result >= pos && result < s.len)
{
    var quote: u8 = 0;
    var i = pos;
    while i < s.len
        invariant pos <= i && i <= s.len
        decreases s.len - i
    {
        let c = s[i];
        if quote != 0 {
            if c == quote { quote = 0; }
        } else if c == 34 || c == 39 { quote = c; }
        else if c == '>' { return i; }
        else if c == '<' { return -1; }
        i += 1;
    }
    return -1;
}

fn void_tag(name: const u8[:]) -> bool {
    return name == "area" || name == "base" || name == "br" || name == "col" ||
        name == "embed" || name == "hr" || name == "img" || name == "input" ||
        name == "link" || name == "meta" || name == "param" || name == "source" ||
        name == "track" || name == "wbr";
}

fn find_pair(s: const u8[:], caret: i64, html: bool) -> TagPair {
    let none = TagPair { .. };
    if caret < 0 || caret > s.len || s.len > 2097152 { return none; }
    var starts: i64[>..] = [];
    var ends: i64[>..] = [];
    var pos: i64 = 0;
    while pos < s.len {
        if s[pos] != '<' { pos += 1; continue; }
        let comment = starts_with(s[pos..], "<!--");
        let cdata = starts_with(s[pos..], "<![CDATA[");
        if comment || cdata {
            pos += if comment { 4 } else { 9 };
            let skip = find(s[pos..], if comment { "-->" } else { "]]>" });
            if skip < 0 { return none; }
            pos += skip + 3;
            continue;
        }
        pos += 1;
        if pos >= s.len { return none; }
        if s[pos] == '!' || s[pos] == '?' {
            let stop = tag_end(s, pos);
            if stop < 0 { return none; }
            pos = stop + 1;
            continue;
        }
        let close = s[pos] == '/';
        if close { pos += 1; }
        let begin = pos;
        while pos < s.len && name_byte(s[pos]) { pos += 1; }
        if pos == begin { continue; }
        let end = pos;
        let name = s[begin..end];
        let stop = tag_end(s, pos);
        if stop < 0 { return none; }
        pos = stop + 1;
        if close {
            if starts.len == 0 || trim(s[end..stop]).len != 0 { return none; }
            let last = starts.len - 1;
            let a = starts[last];
            let b = ends[last];
            if s[a..b] != name { return none; }
            if touches_name(caret, a, b) || touches_name(caret, begin, end) {
                return TagPair { opening: a, closing: begin, width: b - a };
            }
            let _ = starts.pop();
            let _ = ends.pop();
        } else if s[stop - 1] != '/' && !(html && void_tag(name)) {
            if starts.len >= 4096 { return none; }
            starts.push(begin);
            ends.push(end);
            // Do not treat markup-looking strings in raw HTML text as child elements.
            if html && (name == "script" || name == "style" || name == "textarea" || name == "title") {
                let skip = find(s[pos..], str("</", name));
                if skip < 0 { return none; }
                pos += skip;
            }
        }
    }
    return none;
}

struct Session {
    active: bool = false,
    document_id: i64 = 0,
    revision: i64 = 0,
    pane: i32 = 0,
    a_line: i64 = -1,
    a_col: i64 = 0,
    b_line: i64 = -1,
    b_col: i64 = 0,
    width: i64 = 0,
    closing: bool = false,
}

fn inside_edit(start: i64, end: i64, width: i64) -> bool
    ensures exact: result == (start >= 0 && start <= end && end <= width)
{
    return start >= 0 && start <= end && end <= width;
}

fn start(b: text_buffer::TextBuffer&, html: bool, id: i64, revision: i64, pane: i32) -> Session {
    let none = Session { .. };
    if !b.load_complete || b.large_file_mode || b.extra_cursor_len != 0 || id <= 0 ||
        b.cursor_line < 0 || b.cursor_line >= b.lines.len { return none; }
    var raw: u8[>..] = [];
    var caret: i64 = 0;
    for i in b.lines.len {
        let text = text_buffer::line_text(b, i);
        if text.len > 2097152 - raw.len { return none; }
        if i == b.cursor_line { caret = raw.len + b.cursor_col; }
        raw.append(text);
        raw.push('\n');
    }
    let pair = find_pair(raw[..], caret, html);
    if !linked_span(pair.opening, pair.closing, pair.width, raw.len) { return none; }
    var session = Session { active: true, document_id: id, revision: revision, pane: pane,
        closing: caret >= pair.closing, width: pair.width, .. };
    var offset: i64 = 0;
    for i in b.lines.len {
        let next = offset + text_buffer::line_text(b, i).len + 1;
        if pair.opening >= offset && pair.opening < next {
            session.a_line = i;
            session.a_col = pair.opening - offset;
        }
        if pair.closing >= offset && pair.closing < next {
            session.b_line = i;
            session.b_col = pair.closing - offset;
            break;
        }
        offset = next;
    }
    b.has_sel = true;
    b.sel_anchor_line = b.cursor_line;
    b.sel_anchor_col = if session.closing { session.b_col } else { session.a_col };
    b.cursor_col = b.sel_anchor_col + pair.width;
    return session;
}

fn rewrite_line(b: text_buffer::TextBuffer&, row: i64, first: i64, second: i64, width: i64, value: const u8[:], caret: i64) {
    let old = text_buffer::line_text(b, row);
    var out: u8[>..] = [];
    out.append(old[0..first]);
    out.append(value);
    if second >= 0 {
        out.append(old[first + width..second]);
        out.append(value);
        out.append(old[second + width..]);
    } else {
        out.append(old[first + width..]);
    }
    text_buffer::replace_line_range_with_undo(b, row, row, out[..], b.cursor_line, caret);
}

// Erase -1 and +1 remove one Unicode scalar backward and forward respectively.
fn apply(b: text_buffer::TextBuffer&, state: Session&, value: const u8[:], erase: i32) -> bool {
    if !state.active || !b.load_complete || b.extra_cursor_len > 0 || b.active_group_id != 0 { return false; }
    state.active = false;
    let primary = if state.closing { state.b_line } else { state.a_line };
    let base = if state.closing { state.b_col } else { state.a_col };
    if b.cursor_line != primary || (b.has_sel && b.sel_anchor_line != primary) ||
        state.a_line < 0 || state.b_line < state.a_line || state.b_line >= b.lines.len { return false; }
    let left = text_buffer::line_text(b, state.a_line);
    let right = text_buffer::line_text(b, state.b_line);
    if state.a_col + state.width > left.len || state.b_col + state.width > right.len { return false; }
    let name = left[state.a_col..state.a_col + state.width];
    if name != right[state.b_col..state.b_col + state.width] { return false; }
    for c in value { if !name_byte(c) { return false; } }
    let cur = b.cursor_col - base;
    let other = if b.has_sel { b.sel_anchor_col - base } else { cur };
    var lo = if cur < other { cur } else { other };
    var hi = if cur > other { cur } else { other };
    if !inside_edit(lo, hi, state.width) { return false; }
    if lo == hi && erase < 0 {
        if lo == 0 { state.active = true; return true; }
        lo = text_buffer::prev_codepoint_start(name, lo);
    } else if lo == hi && erase > 0 {
        if hi == state.width { state.active = true; return true; }
        hi = text_buffer::next_codepoint_end(name, hi);
    }
    var replacement: u8[>..] = [];
    replacement.append(name[0..lo]);
    replacement.append(value);
    replacement.append(name[hi..]);
    let same = state.a_line == state.b_line;
    let shift = if same { replacement.len - state.width } else { 0 };
    let caret = base + lo + value.len + (if state.closing { shift } else { 0 });
    text_buffer::begin_undo_group(b);
    if same {
        rewrite_line(b, primary, state.a_col, state.b_col, state.width, replacement[..], caret);
    } else {
        let row = if state.closing { state.a_line } else { state.b_line };
        let col = if state.closing { state.a_col } else { state.b_col };
        rewrite_line(b, row, col, -1, state.width, replacement[..], b.cursor_col);
        rewrite_line(b, primary, base, -1, state.width, replacement[..], caret);
    }
    text_buffer::end_undo_group(b);
    text_buffer::clear_selection(b);
    state.b_col += shift;
    state.width = replacement.len;
    state.active = true;
    return true;
}
