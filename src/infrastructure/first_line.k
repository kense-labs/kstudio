// Content-based language selection runs on the workbench thread after all
// path selectors. Never read a file from a draw or a context-key evaluation.
namespace first_line;

import std;
import text.unicode;
import src.infrastructure.first_line_builtin;
import src.infrastructure.first_line_rules;

const SCALAR_LIMIT: i64 = 1000;
const BYTE_LIMIT: i64 = 4000;
const CACHE_LIMIT: i64 = 8;

struct Entry {
    source: u8[..BYTE_LIMIT] = "",
    language: u8[..256] = "",
}

var g_cache: Entry[>..] = [];
var g_used: i64 = 0;
var g_next: i64 = 0;

fn clear() {
    first_line_rules::clear();
    g_cache.clear();
    g_used = 0;
    g_next = 0;
}

fn register(pattern: const u8[:], id: const u8[:]) -> bool {
    if !first_line_rules::register(pattern, id) { return false; }
    g_used = 0;
    g_next = 0;
    return true;
}

fn scan_limit(size: i64) -> i64
    ensures probe_bounds: result >= 0 && result <= BYTE_LIMIT
    ensures probe_identity: !(size >= 0 && size <= BYTE_LIMIT) || result == size
    ensures probe_capped: size <= BYTE_LIMIT || result == BYTE_LIMIT
    ensures probe_invalid: size >= 0 || result == 0
{
    if size <= 0 { return 0; }
    if size > BYTE_LIMIT { return BYTE_LIMIT; }
    return size;
}

fn rune_end(pos: i64, width: i64, size: i64) -> i64
    ensures probe_progress: result == -1 || (pos >= 0 && result > pos && result <= size)
    ensures probe_width: result == -1 || (width >= 1 && width <= 4 && result == pos + width)
    ensures probe_complete: !(pos >= 0 && pos < size && width >= 1 && width <= 4 && width <= size - pos) || result == pos + width
{
    if pos < 0 || pos >= size || width < 1 || width > 4 || width > size - pos { return -1; }
    return pos + width;
}

fn prefix(text: const u8[:]) -> const u8[:] {
    // A BOM counts towards the character budget before it is stripped.
    // A snapshot may contain many more lines than the live row.
    var pos: i64 = 0;
    var cp: u32 = 0;
    var width: i64 = 0;
    // One iteration consumes exactly one scalar, independent of UTF-8 width.
    for _ in SCALAR_LIMIT {
        if pos >= text.len { break; }
        if text[pos] == '\r' || text[pos] == '\n' { break; }
        if text[pos] < 128 {
            if text[pos] == 0 { return ""; }
            pos += 1;
        } else {
            if !unicode::decode_rune(text, pos, cp, width) { return ""; }
            pos = rune_end(pos, width, text.len);
            if pos < 0 { return ""; }
        }
    }
    let start: i64 = if pos >= 3 && starts_with(text, "\xef\xbb\xbf") { 3 } else { 0 };
    return text[start..pos];
}

fn next_slot(index: i64) -> i64
    requires probe_row: index >= 0 && index < CACHE_LIMIT
    ensures probe_next: result >= 0 && result < CACHE_LIMIT
    ensures probe_wrap: index != CACHE_LIMIT - 1 || result == 0
    ensures probe_advance: index == CACHE_LIMIT - 1 || result == index + 1
{
    if index == CACHE_LIMIT - 1 { return 0; }
    return index + 1;
}

// Own both the key and result, including misses. Do not retain a reference
// to the editor's overflow arena, a hidden document or an extension manifest.
fn lookup(source: const u8[:]) -> const u8[:] {
    if source.len == 0 { return ""; }
    let line = prefix(source[..scan_limit(source.len)]);
    if line.len == 0 { return ""; }
    for i in g_used {
        if g_cache[i].source[..] == line { return g_cache[i].language[..]; }
    }
    let contributed = first_line_rules::lookup(line);
    let id = if contributed.len > 0 { contributed } else { first_line_builtin::lookup(line) };
    var row = Entry { .. };
    row.source.append(line);
    row.language.append(id);
    let index = g_next;
    if index == g_cache.len { g_cache.push(row); }
    else { g_cache[index] = row; }
    if g_used < CACHE_LIMIT { g_used += 1; }
    g_next = next_slot(index);
    return g_cache[index].language[..];
}
