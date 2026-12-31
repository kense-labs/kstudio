// File language associations in user settings and extension manifests.
// Evaluate every alternative together in a single row of prefix states.
// A state per pattern scalar bounds work even for repeated stars and braces.
namespace language_glob;

import std;
import text.unicode;

const PATTERN_LIMIT: i64 = 512;
const TARGET_LIMIT: i64 = 4096;

fn fits(pattern: i64, target: i64) -> bool
    ensures glob_pattern: !result || (pattern > 0 && pattern <= PATTERN_LIMIT)
    ensures glob_target: !result || (target > 0 && target <= TARGET_LIMIT)
    ensures glob_accepts: !(pattern > 0 && pattern <= PATTERN_LIMIT && target > 0 && target <= TARGET_LIMIT) || result
{
    return pattern > 0 && pattern <= PATTERN_LIMIT && target > 0 && target <= TARGET_LIMIT;
}

fn fold(cp: u32) -> u32 {
    if cp == '\\' { return '/'; }
    if cp >= 'A' && cp <= 'Z' { return cp + 32; }
    return cp;
}

fn star(left: bool, above: bool, slash: bool, across: bool) -> bool
    ensures star_empty: !left || result
    ensures star_separator: !(slash && !across) || result == left
    ensures star_step: !(above && (!slash || across)) || result
    ensures star_reachable: !result || left || above
{
    return left || (above && (across || !slash));
}

// A **/ token has a second, partial state. It can exit at its start (no
// directories) or just after a separator, never inside an unfinished name.
fn directory(left: bool, partial: bool, slash: bool) -> bool
    ensures dir_empty: !left || result
    ensures dir_boundary: !(result && !left) || (slash && partial)
    ensures dir_complete: !(partial && slash) || result
{
    return left || (partial && slash);
}

// -1 denotes a general expression. Plain names and patterns with one
// leading '*' use a suffix comparison without building the dynamic row.
fn literal_start(pattern: const u8[:]) -> i64
    requires glob_nonempty: pattern.len > 0 && pattern.len <= PATTERN_LIMIT
    ensures literal_offset: result >= -1 && result <= 1 && result <= pattern.len
{
    let start: i64 = if pattern[0] == '*' { 1 } else { 0 };
    for i in start..pattern.len {
        let c = pattern[i];
        if c == '*' || c == '?' || c == '[' || c == ']' || c == '{' || c == '}' { return -1; }
    }
    return start;
}

fn literal(pattern: const u8[:], target: const u8[:], start: i64, any_parent: bool) -> bool {
    let length = pattern.len - start;
    if length > target.len || (!any_parent && start == 0 && length != target.len) { return false; }
    let base = target.len - length;
    for i in length {
        if fold(pattern[start + i]) != fold(target[base + i]) { return false; }
    }
    // **/name must begin at a component boundary. For **/*.ext the
    // leading star also absorbs the prefix of the last component.
    if any_parent { return start == 1 || base == 0 || fold(target[base - 1]) == '/'; }
    var i: i64 = 0;
    while i < base
        invariant 0 <= i && i <= base
        decreases base - i
    {
        if fold(target[i]) == '/' { return false; }
        i += 1;
    }
    return true;
}

// Return the closing bracket and whether this scalar belongs to the class.
// The first ']' can be selected literally by []]. Malformed ranges reject
// the whole expression, even if they appear in an unselected alternative.
fn character_class(p: const u32[:], begin: i64, cp: u32) -> i64, bool {
    var i = begin + 1;
    let invert = i < p.len && (p[i] == '!' || p[i] == '^');
    if invert { i += 1; }
    let first = i;
    var found = false;
    while i < p.len {
        let lo = p[i];
        if lo == ']' && i > first { return i, cp != '/' && found != invert; }
        if lo == '/' { return -1, false; }
        if i + 2 < p.len && p[i + 1] == '-' && p[i + 2] != ']' {
            let hi = p[i + 2];
            if hi == '/' || lo > hi { return -1, false; }
            if lo <= cp && cp <= hi { found = true; }
            i += 3;
        } else {
            if cp == lo { found = true; }
            i += 1;
        }
    }
    return -1, false;
}

fn decode_pattern(pattern: const u8[:], out: u32[..PATTERN_LIMIT]&) -> bool {
    out.clear();
    if pattern.len == 0 || pattern.len > PATTERN_LIMIT { return false; }
    var pos: i64 = 0;
    var cp: u32 = 0;
    var width: i64 = 0;
    for offset in pattern.len {
        if offset < pos { continue; }
        if !unicode::decode_rune(pattern, pos, cp, width) || cp == 0 || width < 1 || width > pattern.len - pos { return false; }
        out.push(fold(cp));
        pos += width;
    }
    // Brace groups may be adjacent but not nested. Delimiters inside
    // classes are ordinary characters. Reject missing or empty choices.
    var choice: i64 = -1;
    var i: i64 = 0;
    while i < out.len {
        let c = out[i];
        if c == '[' {
            let end, _ = character_class(out[..], i, 0);
            if end < 0 { return false; }
            i = end;
        } else if c == ']' { return false; }
        else if c == '{' {
            if choice >= 0 { return false; }
            choice = i;
        } else if c == '}' || (c == ',' && choice >= 0) {
            if choice < 0 || i == choice + 1 { return false; }
            choice = if c == '}' { -1 } else { i };
        }
        i += 1;
    }
    return choice < 0;
}

fn valid_pattern(pattern: const u8[:]) -> bool {
    var decoded: u32[..PATTERN_LIMIT] = [];
    return decode_pattern(pattern, decoded);
}

// A row describes which pattern prefixes match the text seen so far.
// Entry zero is set only on the empty row. Save the previous row's diagonal
// before overwriting each column. Braces remember the common prefix and
// union their alternatives without expanding their Cartesian product.
fn advance(p: const u32[:], cp: u32, row: bool[513]&) -> bool {
    let slash = cp == '/';
    var diagonal = row[0];
    row[0] = cp == 0;
    var branch = false;
    var start = false;
    var complete = false;
    var i: i64 = 0;
    while i < p.len {
        let c = p[i];
        let left = row[i];
        var next = false;
        if c == '*' {
            let boundary = i == 0 || p[i - 1] == '/' || p[i - 1] == '{' || (branch && p[i - 1] == ',');
            let across = boundary && i + 1 < p.len && p[i + 1] == '*' &&
                         (i + 2 == p.len || p[i + 2] == '/' || p[i + 2] == '}' || (branch && p[i + 2] == ','));
            let above = row[i + 1];
            next = star(left, above, slash, across);
            if across {
                row[i + 1] = next;
                i += 1;
                if i + 1 < p.len && p[i + 1] == '/' {
                    i += 1;
                    next = directory(left, above, slash);
                }
            }
        } else if c == '[' {
            let end, selected = character_class(p, i, cp);
            if end < 0 { return false; }
            i = end;
            next = diagonal && selected;
        } else if c == '{' {
            branch = true;
            complete = false;
            start = left;
            next = left;
        } else if c == ',' && branch {
            complete = complete || left;
            next = start;
        } else if c == '}' {
            branch = false;
            next = left || complete;
        } else {
            next = diagonal && (if c == '?' { !slash } else { c == cp });
        }
        diagonal = row[i + 1];
        row[i + 1] = next;
        i += 1;
    }
    return row[p.len];
}

fn matches(pattern: const u8[:], target: const u8[:]) -> bool {
    if !fits(pattern.len, target.len) { return false; }
    let any_parent = pattern.len > 3 && pattern[0] == '*' && pattern[1] == '*' && fold(pattern[2]) == '/';
    let tail = if any_parent { pattern[3..] } else { pattern };
    let start = literal_start(tail);
    if start >= 0 {
        return literal(tail, target, start, any_parent) && find(target, "\x00") < 0 &&
               unicode::valid_utf8(pattern) && unicode::valid_utf8(target);
    }
    var p: u32[..PATTERN_LIMIT] = [];
    if !decode_pattern(pattern, p) { return false; }
    var row: bool[513] = [false; 513];
    let _ = advance(p[..], 0, row);
    var pos: i64 = 0;
    var cp: u32 = 0;
    var width: i64 = 0;
    var hit = false;
    for offset in target.len {
        if offset < pos { continue; }
        if !unicode::decode_rune(target, pos, cp, width) || cp == 0 || width < 1 || width > target.len - pos { return false; }
        hit = advance(p[..], fold(cp), row);
        pos += width;
    }
    return hit || (p.len >= 3 && p[p.len - 3] == '/' && p[p.len - 2] == '*' && p[p.len - 1] == '*' && row[p.len - 3]);
}

