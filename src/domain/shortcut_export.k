namespace shortcut_export;

import std;

const REJECT: i32 = 0;
const CREATE: i32 = 1;
const ASK: i32 = 2;
const REPLACE: i32 = 3;

fn edit_fits(kept: i64, added: i64) -> bool
    ensures bounded: !result || (kept >= 0 && added >= 0 && kept <= 512 && added <= 512 - kept)
    ensures exact: result == (kept >= 0 && kept <= 512 && added >= 0 && added <= 512 - kept)
{
    if kept < 0 || kept > 512 || added < 0 { return false; }
    return added <= 512 - kept;
}

fn decision(valid: bool, kind: i32, confirmed: bool, unchanged: bool) -> i32
    ensures bounds: result >= REJECT && result <= REPLACE
    ensures create: (result == CREATE) == (valid && kind == 0 && !confirmed)
    ensures ask: (result == ASK) == (valid && kind == 1 && !confirmed)
    ensures replace: (result == REPLACE) == (valid && kind == 1 && confirmed && unchanged)
{
    if !valid { return REJECT; }
    if confirmed { return if kind == 1 && unchanged { REPLACE } else { REJECT }; }
    if kind == 0 { return CREATE; }
    return if kind == 1 { ASK } else { REJECT };
}

fn printable(s: const u8[:]) -> bool {
    for c in s { if c < 32 || c == 127 { return false; } }
    return true;
}

fn valid_path(s: const u8[:]) -> bool {
    if s.len < 2 || s.len > 512 || s[0] != '/' || s[s.len - 1] == '/' { return false; }
    return printable(s) && !ends_with(s, "/.") && !ends_with(s, "/..");
}

// Both endpoints are UTF-8 byte boundaries owned by the path field.
fn edit(path: u8[..512]&, start: i64, stop: i64, inserted: const u8[:]) -> bool {
    if start < 0 || start > stop || stop > path.len || !printable(inserted) { return false; }
    if (start < path.len && (path[start] & 192) == 128) || (stop < path.len && (path[stop] & 192) == 128) { return false; }
    if !edit_fits(path.len - (stop - start), inserted.len) { return false; }
    var next: u8[..512] = "";
    next.append(path[0..start]);
    next.append(inserted);
    next.append(path[stop..]);
    path = next;
    return true;
}

fn page_start(index: i64) -> i64
    requires active: index >= 0
    ensures bounded: result >= 0 && result <= index
    ensures reachable: index - result < 5
    ensures aligned: result % 5 == 0
{
    return index - index % 5;
}

fn parent(path: const u8[:]) -> const u8[:] {
    if path.len == 0 || path[0] != '/' { return ""; }
    var i = path.len;
    while i > 1 && path[i - 1] != '/' { i -= 1; }
    if i <= 1 { return "/"; }
    return path[0..i - 1];
}
