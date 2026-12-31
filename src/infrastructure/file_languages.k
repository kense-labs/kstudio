// Owned path associations shared by the file icon selector and the editor.
// Only the workbench thread mutates or queries this table. Theme parsing
// on the image worker does not access it.
namespace file_languages;

import std;
import json;
import src.infrastructure.language_glob;

const MAX_LANGUAGE_RULES: i64 = 4096;
const MAX_SETTINGS_RULES: i64 = 512;
const LANGUAGE_CACHE_ROWS: i64 = 128;
const SUFFIX_RULE: i64 = 1;
const PATTERN_RULE: i64 = 2;
const NAME_RULE: i64 = 3;

struct Rule {
    kind: i64 = 0,
    key: u8[..512] = "",
    language: u8[..256] = "",
    full: bool = false,
}

struct Match {
    configured: bool = false,
    index: i64 = -1,
}

struct Cached {
    hit: Match,
    path: u8[..4096] = "",
}

var g_configured: Rule[>..] = [];
var g_registered: Rule[>..] = [];
var g_folder: u8[..4096] = "";
var g_cache: Cached[>..] = [];
var g_used: i64 = 0;
var g_cursor: i64 = 0;

fn invalidate() {
    // Keep allocated rows, but make every old index unreachable immediately.
    g_used = 0;
    g_cursor = 0;
}

fn clear_extensions() {
    g_registered.clear();
    invalidate();
}

fn begin_settings(folder: const u8[:]) {
    g_configured.clear();
    g_folder.clear();
    if folder.len <= 4096 { g_folder.append(folder); }
    invalidate();
}

fn rule_fits(key: i64, id: i64, used: i64, limit: i64) -> bool
    ensures association_sizes: !result || (key > 0 && key <= 512 && id > 0 && id <= 256)
    ensures association_room: !result || (used >= 0 && used + 1 <= limit && limit <= MAX_LANGUAGE_RULES)
    ensures association_admitted: !(key >= 1 && key <= 512 && id >= 1 && id <= 256 &&
                                  used >= 0 && used < limit && limit <= MAX_LANGUAGE_RULES) || result
{
    return key > 0 && key <= 512 && id > 0 && id <= 256 && used >= 0 && used < limit && limit <= MAX_LANGUAGE_RULES;
}

fn valid_text(text: const u8[:]) -> bool {
    if text.len == 0 { return false; }
    for c in text {
        if c < 32 || c == 127 { return false; }
    }
    return true;
}

fn add_rule(rules: Rule[>..]&, limit: i64, kind: i64, key: const u8[:], id: const u8[:]) -> bool {
    if !rule_fits(key.len, id.len, rules.len, limit) || !valid_text(key) || !valid_text(id) { return false; }
    if kind == PATTERN_RULE {
        if !language_glob::valid_pattern(key) { return false; }
    } else if (kind != NAME_RULE && kind != SUFFIX_RULE) || find(key, "/") >= 0 || find(key, "\\") >= 0 {
        return false;
    }
    var rule = Rule { kind: kind, full: find(key, "/") >= 0 || find(key, "\\") >= 0, .. };
    rule.key.append(key);
    if kind != PATTERN_RULE { to_lower(rule.key[..]); }
    rule.language.append(id);
    rules.push(rule);
    invalidate();
    return true;
}

fn configure(pattern: const u8[:], id: const u8[:]) -> bool {
    return add_rule(g_configured, MAX_SETTINGS_RULES, PATTERN_RULE, pattern, id);
}

fn register_keys(node: json::Node?, field: const u8[:], kind: i64, id: const u8[:]) {
    let list = json::member(node, field);
    if !list { return; }
    match list.val { Arr => {}, _ => { return; }, }
    var item = list.first;
    while item && g_registered.len < MAX_LANGUAGE_RULES {
        let key, ok = json::as_string(item);
        if ok { let _ = add_rule(g_registered, MAX_LANGUAGE_RULES, kind, key, id); }
        item .= item.next;
    }
}

fn register(node: json::Node?, id: const u8[:]) {
    if id.len > 256 || !valid_text(id) { return; }
    register_keys(node, "extensions", SUFFIX_RULE, id);
    register_keys(node, "filenamePatterns", PATTERN_RULE, id);
    register_keys(node, "filenames", NAME_RULE, id);
}

// A configured tie keeps the first key in precedence order. An extension
// tie uses the latest registration. Length matters only within a kind.
fn outranks(kind: i64, size: i64, best_kind: i64, best_size: i64, later_wins: bool) -> bool
    ensures association_priority: kind <= best_kind || result
    ensures reject_weaker_kind: kind >= best_kind || !result
    ensures longer_association: kind != best_kind || size <= best_size || result
    ensures reject_shorter_key: kind != best_kind || size >= best_size || !result
    ensures association_tie: kind != best_kind || size != best_size || result == later_wins
{
    if kind != best_kind { return kind > best_kind; }
    if size != best_size { return size > best_size; }
    return later_wins;
}

fn select_rule(rules: const Rule[>..]&, path: const u8[:], name: const u8[:], later_wins: bool) -> i64 {
    var best: i64 = -1;
    var kind: i64 = 0;
    var size: i64 = 0;
    for i in rules.len {
        let key = rules[i].key[..];
        let candidate = rules[i].kind;
        if !outranks(candidate, key.len, kind, size, later_wins) { continue; }
        let found = if candidate == NAME_RULE { name == key }
                    else if candidate == SUFFIX_RULE { ends_with(name, key) }
                    else { language_glob::matches(key, if rules[i].full { path } else { name }) };
        if found {
            best = i;
            kind = candidate;
            size = key.len;
        }
    }
    return best;
}

fn rooted_fits(folder: i64, extra: i64, path: i64) -> bool
    ensures rooted_length: !result || (folder >= 0 && path > 0 && folder + extra + path <= 4096)
    ensures rooted_separator: !result || (extra == 0 || extra == 1)
    ensures rooted_accept: !(folder >= 0 && folder <= 4096 && extra >= 0 && extra <= 1 &&
                            path > 0 && path <= 4096 - folder - extra) || result
{
    return folder >= 0 && folder <= 4096 && extra >= 0 && extra <= 1 && path > 0 && path <= 4096 - folder - extra;
}

fn resolve(path: const u8[:]) -> Match {
    var full: u8[..4096] = "";
    if path.len == 0 || path.len > 4096 { return Match { .. }; }
    if g_folder.len > 0 && path[0] != '/' && path[0] != '\\' && !(path.len > 1 && path[1] == ':') {
        let slash = !ends_with(g_folder[..], "/") && !ends_with(g_folder[..], "\\");
        if !rooted_fits(g_folder.len, if slash { 1 } else { 0 }, path.len) { return Match { .. }; }
        full.append(g_folder[..]);
        if slash { full.push('/'); }
    }
    full.append(path);
    to_lower(full[..]);
    var start: i64 = 0;
    for i in full.len {
        if full[i] == '\\' { full[i] = '/'; }
        if full[i] == '/' { start = i + 1; }
    }
    if start == full.len { return Match { .. }; }
    let name = full[start..];
    let index = select_rule(g_configured, full[..], name, false);
    if index >= 0 { return Match { configured: true, index: index }; }
    return Match { index: select_rule(g_registered, full[..], name, true), .. };
}

fn advance_cache(cursor: i64) -> i64
    requires cache_cursor: cursor >= 0 && cursor < LANGUAGE_CACHE_ROWS
    ensures valid_cache_row: result >= 0 && result < LANGUAGE_CACHE_ROWS
    ensures cache_wrap: cursor != LANGUAGE_CACHE_ROWS - 1 || result == 0
    ensures cache_step: cursor == LANGUAGE_CACHE_ROWS - 1 || result == cursor + 1
{
    if cursor == LANGUAGE_CACHE_ROWS - 1 { return 0; }
    return cursor + 1;
}

// Cache misses as well as hits. The key owns the full input, including
// directories. Never use a hash or a truncated name as an identity.
fn lookup(path: const u8[:]) -> const u8[:] {
    if (g_configured.len == 0 && g_registered.len == 0) || path.len == 0 || path.len > 4096 { return ""; }
    var hit = Match { .. };
    var found = false;
    for i in g_used {
        if g_cache[i].path[..] == path {
            hit = g_cache[i].hit;
            found = true;
            break;
        }
    }
    if !found {
        hit = resolve(path);
        var entry = Cached { hit: hit, .. };
        entry.path.append(path);
        if g_cursor == g_cache.len { g_cache.push(entry); }
        else { g_cache[g_cursor] = entry; }
        if g_used < LANGUAGE_CACHE_ROWS { g_used += 1; }
        g_cursor = advance_cache(g_cursor);
    }
    if hit.index < 0 { return ""; }
    if hit.configured { return g_configured[hit.index].language[..]; }
    return g_registered[hit.index].language[..];
}
