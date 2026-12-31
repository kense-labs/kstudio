// Shared by editor gestures, CLI arguments and the output and terminal panes.
namespace resource_opener;

import std;
import text.unicode;

const MAX_URI: i64 = 2048;
const MAX_LOCAL: i64 = 512;

fn target_fits(length: i64, capacity: i64) -> bool
    ensures exact: result == (length > 0 && length <= capacity && capacity <= MAX_URI)
{
    return length > 0 && length <= capacity && capacity <= MAX_URI;
}

struct LaunchTarget {
    path: u8[..512] = "",
    line: i64 = 0,
    col: i64 = 0,
}

root struct LaunchPlan {
    folders: LaunchTarget[>..] = [],
    files: LaunchTarget[>..] = [],
    rejected: bool = false,
}

// Skip only leading current-directory components. Preserve parent components
// because resolving ".." before traversing a symlink changes the target.
fn relative_start(path: const u8[:]) -> i64
    requires local: path.len >= 1 && path.len <= MAX_LOCAL
    ensures bounded: 0 <= result && result <= path.len
{
    var i: i64 = 0;
    while i + 1 < path.len && path[i] == '.' && path[i + 1] == '/'
        invariant 0 <= i && i <= path.len
        decreases path.len - i
    {
        i += 2;
    }
    return i;
}

fn folder_end(path: const u8[:]) -> i64
    requires nonempty: path.len > 0
    ensures bounded: result >= 1 && result <= path.len
{
    var i = path.len;
    while i > 1 && path[i - 1] == '/'
        invariant 1 <= i && i <= path.len
        decreases i
    {
        i -= 1;
    }
    return i;
}

fn launch_target_valid(length: i64, directory: bool, regular: bool, line: i64) -> bool
    ensures bounded: !result || (length > 0 && length <= MAX_LOCAL)
    ensures folder: !directory || result == (length > 0 && length <= 256 && line == 0)
    ensures file: directory || result == (regular && length > 0 && length <= MAX_LOCAL && line >= 0)
{
    if directory { return length > 0 && length <= 256 && line == 0; }
    return regular && line >= 0 && length > 0 && length <= MAX_LOCAL;
}

fn choose_launch_folder(has_folder: bool, matches: bool, explicit: bool) -> bool
    ensures empty_window: has_folder || result
    ensures reuse: !has_folder || !matches || !result
    ensures change: !has_folder || result == (explicit && !matches)
{
    return !has_folder || (explicit && !matches);
}

fn at_link(start: i64, end: i64, cursor: i64) -> bool
    ensures exact: result == (start >= 0 && cursor >= start && cursor < end)
{
    return start >= 0 && start <= cursor && cursor < end;
}

fn hex_digit(c: i64) -> i64
    requires byte_range: c >= 0 && c <= 255
    ensures bounded: result >= -1 && result <= 15
    ensures decimal: c < 48 || c > 57 || result == c - 48
    ensures upper: c < 65 || c > 70 || result == c - 55
    ensures lower: c < 97 || c > 102 || result == c - 87
    ensures invalid: (c >= 48 && c <= 57) || (c >= 65 && c <= 70) || (c >= 97 && c <= 102) || result == -1
{
    if c < 48 { return -1; }
    if c <= 57 { return c - 48; }
    if c < 65 { return -1; }
    if c <= 70 { return c - 55; }
    if c < 97 { return -1; }
    if c <= 102 { return c - 87; }
    return -1;
}

fn position(text: const u8[:]) -> i64 {
    if text.len == 0 || text.len > 9 { return -1; }
    var pos: i64 = 0;
    for i in text.len {
        if text[i] < '0' || text[i] > '9' { return -1; }
        pos = pos * 10 + text[i] - 48;
    }
    return pos;
}

fn parse_fragment(fragment: const u8[:], line: i64&, col: i64&) -> bool {
    let start: i64 = if starts_with(fragment, "L") { 1 } else { 0 };
    var end = start;
    while end < fragment.len && fragment[end] >= '0' && fragment[end] <= '9' { end += 1; }
    let row = position(fragment[start..end]);
    if row <= 0 { return false; }
    var column: i64 = 1;
    if end < fragment.len {
        if fragment[end] != ',' && fragment[end] != ':' && fragment[end] != 'C' { return false; }
        column = position(fragment[end + 1..]);
        if column <= 0 { return false; }
    }
    line = row;
    col = column;
    return true;
}

// Reject foreign authorities and malformed escapes; never open a prefix.
fn decode_file_uri(uri: const u8[:], path: u8[>..]&, line: i64&, col: i64&) -> bool {
    path.clear();
    line = 0;
    col = 0;
    if !target_fits(uri.len, MAX_URI) || !unicode::valid_utf8(uri) { return false; }
    var i: i64 = 0;
    if starts_with(uri, "file:///") { i = 7; }
    else if starts_with(uri, "file://localhost/") { i = 16; }
    else { return false; }
    if starts_with(uri[i..], "//") { return false; }
    var decoded: u8[>..] = [];
    while i < uri.len {
        var c = uri[i];
        if c == '#' {
            if !parse_fragment(uri[i + 1..], line, col) { return false; }
            break;
        }
        if c == '?' || c == ' ' { return false; }
        if c == '%' {
            if i + 2 >= uri.len { return false; }
            let hi = hex_digit(uri[i + 1]);
            let lo = hex_digit(uri[i + 2]);
            if hi < 0 || lo < 0 { return false; }
            c = (hi * 16 + lo) as! u8;
            if c == '/' { return false; }
            i += 2;
        }
        if c < 32 || c == 127 || c == '\\' || decoded.len >= MAX_LOCAL { return false; }
        decoded.push(c);
        i += 1;
    }
    if !unicode::valid_utf8(decoded[..]) { return false; }
    path.append(decoded[..]);
    return true;
}

fn web_uri(uri: const u8[:]) -> bool {
    if !target_fits(uri.len, MAX_URI) || !unicode::valid_utf8(uri) { return false; }
    let start: i64 = if starts_with(uri, "https://") { 8 } else if starts_with(uri, "http://") { 7 } else { 0 };
    if start == 0 || start >= uri.len { return false; }
    var end = start;
    while end < uri.len && uri[end] != '/' && uri[end] != '?' && uri[end] != '#' { end += 1; }
    if end <= start || uri[start] == ':' || uri[start] == '.' { return false; }
    for i in start..uri.len {
        let c = uri[i];
        if c <= 32 || c == 127 || c == '\\' || c == '<' || c == '>' || c == '"' { return false; }
        if i < end && c == '@' { return false; }
        if c == '%' && (i + 2 >= uri.len || hex_digit(uri[i+1]) < 0 || hex_digit(uri[i+2]) < 0) { return false; }
    }
    return true;
}

fn delimiter(c: u8) -> bool {
    return c <= 32 || c == '"' || c == '\'' || c == '<' || c == '>' || c == 96;
}

// Negative cursor selects the first link in a terminal/output row.
fn link_at(text: const u8[:], cursor: i64, allow_file: bool, out: u8[>..]&) -> bool {
    out.clear();
    var i: i64 = 0;
    while i < text.len {
        if i > 0 && !delimiter(text[i-1]) && text[i-1] != '(' && text[i-1] != '[' && text[i-1] != '=' {
            i += 1;
            continue;
        }
        let file = allow_file && starts_with(text[i..], "file://");
        if !file && !starts_with(text[i..], "http://") && !starts_with(text[i..], "https://") {
            i += 1;
            continue;
        }
        var end = i;
        var depth: i64 = 0;
        var brackets: i64 = 0;
        while end < text.len && !delimiter(text[end]) {
            let c = text[end];
            if c == '(' { depth += 1; }
            if c == '[' { brackets += 1; }
            if c == ')' { if depth == 0 { break; } depth -= 1; }
            if c == ']' { if brackets == 0 { break; } brackets -= 1; }
            end += 1;
        }
        let next = end;
        while end > i && (text[end-1] == '.' || text[end-1] == ',' || text[end-1] == ';' || text[end-1] == '!' || text[end-1] == '?' || text[end-1] == ':') { end -= 1; }
        if (cursor < 0 || at_link(i, end, cursor)) && target_fits(end - i, MAX_URI) &&
           (file || web_uri(text[i..end])) {
            out.append(text[i..end]);
            return true;
        }
        i = next;
    }
    return false;
}
