// Material and installed themes share KStudio's file_icons.rs selector order.
// Material IDs live in the executable. Custom IDs last until the next theme load.
namespace file_icons;

import std;
import json;
import src.domain.ide_state;
import src.infrastructure.file_languages;

let RULES: const u8[:] = embed_file("../../assets/material-icons/rules.tsv");
// A parent-qualified key may contain two 255-byte names and a slash.
const KEY_LIMIT: i64 = 512;
const MAX_DEFINITIONS: i64 = 8192;
const MAX_CUSTOM_RULES: i64 = 32768;
const MAX_CUSTOM_BYTES: i64 = 8388608;

struct Candidate {
    id: const u8[:],
    score: i64,
}

fn prefer_rule(best: i64, score: i64, present: bool) -> bool
    ensures missing: present || !result
    ensures weaker: score >= best || !result
    ensures later: !(present && score >= best) || result
{
    return present && score >= best;
}

fn rule_score(weight: i64, parent: bool, light: bool) -> i64
    requires selector: weight >= 2 && weight <= KEY_LIMIT + 5
    ensures bounded: weight <= result && result <= weight + 2
    ensures base: parent || light || result == weight
    ensures qualified: parent == light || result == weight + 1
    ensures both: !(parent && light) || result == weight + 2
{
    var score = weight;
    if parent { score += 1; }
    if light { score += 1; }
    return score;
}

// The generator sorts by UTF-8 section TAB key. Include the terminating TAB
// in the comparison to distinguish e.g. "ts" and "tsx". Both bounds are row
// boundaries, so each step discards the entire row containing the midpoint.
fn find_rule(query: const u8[:]) -> const u8[:] {
    var lo: i64 = 0;
    var hi = RULES.len;
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        var start = mid;
        while start > lo && RULES[start - 1] != '\n' { start -= 1; }
        var i: i64 = 0;
        while i < query.len && i < hi - start && RULES[start + i] == query[i] { i += 1; }
        if i == query.len {
            var end = start + i;
            while end < hi && RULES[end] != '\n' { end += 1; }
            return RULES[start + i..end];
        }
        if i < hi - start && RULES[start + i] > query[i] {
            hi = start;
        } else {
            lo = mid;
            while lo < hi && RULES[lo] != '\n' { lo += 1; }
            if lo < hi { lo += 1; }
        }
    }
    return "";
}

// The two indexes own their text in one buffer. A definition's target is
// its original ordinal (including skipped entries); a rule points directly
// to its sorted definition. No JSON nodes or parser-owned slices survive.
struct CustomEntry {
    start: i64,
    stop: i64,
    target: i64,
}

root struct CustomTable {
    text: u8[>..] = [],
    definitions: CustomEntry[>..] = [],
    rules: CustomEntry[>..] = [],
}

var g_custom = CustomTable { .. };

fn reset_table(table: CustomTable&) {
    table.definitions.clear();
    table.rules.clear();
    table.text.clear();
}

fn clear_custom_rules() {
    reset_table(g_custom);
}

fn valid_rule_lengths(key_len: i64, id_len: i64) -> bool
    ensures key_bounds: !result || (key_len >= 1 && key_len <= KEY_LIMIT)
    ensures id_bounds: !result || (id_len >= 1 && id_len <= 256)
    ensures complete: !(key_len >= 1 && key_len <= KEY_LIMIT && id_len >= 1 && id_len <= 256) || result
{
    return key_len > 0 && key_len <= KEY_LIMIT && id_len > 0 && id_len <= 256;
}

fn custom_capacity(used: i64, added: i64) -> bool
    ensures inside: !result || (used >= 0 && added > 0 && used + added <= MAX_CUSTOM_BYTES)
    ensures fits: !(used >= 0 && used <= MAX_CUSTOM_BYTES && added > 0 && added <= MAX_CUSTOM_BYTES - used) || result
{
    return used >= 0 && used <= MAX_CUSTOM_BYTES && added > 0 && added <= MAX_CUSTOM_BYTES - used;
}

fn entry_text(text: const u8[:], entry: CustomEntry) -> const u8[:] {
    return text[entry.start..entry.stop];
}

// For duplicate keys the last declaration wins, including names that differ
// only by case. Stable order plus upper_bound keeps the hot path logarithmic.
fn sort_index(text: const u8[:], entries: CustomEntry[:]) {
    stable_sort(entries) { a, b => compare(entry_text(text, a), entry_text(text, b)) < 0 };
}

fn find_entry(text: const u8[:], entries: const CustomEntry[:], query: const u8[:]) -> i64 {
    var lo: i64 = 0;
    var hi = entries.len;
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        if compare(entry_text(text, entries[mid]), query) <= 0 { lo = mid + 1; }
        else { hi = mid; }
    }
    if lo == 0 || entry_text(text, entries[lo - 1]) != query { return -1; }
    return lo - 1;
}

fn custom_definition_index(id: const u8[:]) -> i64 {
    let idx = find_entry(g_custom.text[..], g_custom.definitions[..], id);
    if idx < 0 { return -1; }
    return g_custom.definitions[idx].target;
}

fn object_count(node: json::Node?) -> i64 {
    if !node { return -1; }
    match node.val {
        Obj obj => { return obj.count; },
        _ => { return -1; },
    }
}

fn build_query(query: u8[..576]&, section: const u8[:], key: const u8[:], parent: const u8[:], light: bool) -> bool {
    query.clear();
    if key.len == 0 || key.len > KEY_LIMIT || parent.len > KEY_LIMIT || section.len > 32 { return false; }
    if parent.len > 0 && parent.len + 1 + key.len > KEY_LIMIT { return false; }
    if light { query.append("light."); }
    query.append(section);
    query.push('\t');
    if parent.len > 0 { query.append(parent); query.push('/'); }
    query.append(key);
    query.push('\t');
    return true;
}

fn add_custom_rule(table: CustomTable&, section: const u8[:], key: const u8[:], value: json::Node?, light: bool) -> bool {
    let id, ok = json::as_string(value);
    if !ok || !valid_rule_lengths(key.len, id.len) { return true; }
    let idx = find_entry(table.text[..], table.definitions[..], id);
    if idx < 0 { return true; }
    var query: u8[..576] = [];
    if !build_query(query, section, key, "", light) { return false; }
    // The bundled table and the IDE language IDs use lowercase keys.
    to_lower(query[query.len - 1 - key.len..query.len - 1]);
    let start = table.text.len;
    if !custom_capacity(start, query.len) { return false; }
    table.text.append(query[..]);
    table.rules.push(CustomEntry { start: start, stop: table.text.len, target: idx });
    return true;
}

fn add_custom_layer(table: CustomTable&, node: json::Node?, light: bool, seen: i64&) -> bool {
    if object_count(node) < 0 { return true; }
    let defaults = ["file", "folder", "folderExpanded", "rootFolder", "rootFolderExpanded"];
    for section in defaults {
        let value = json::member(node, section);
        if value {
            seen += 1;
            if seen > MAX_CUSTOM_RULES || !add_custom_rule(table, section, "*", value, light) { return false; }
        }
    }
    let maps = ["languageIds", "fileExtensions", "fileNames", "folderNames", "folderNamesExpanded",
                "rootFolderNames", "rootFolderNamesExpanded"];
    for section in maps {
        let mapping = json::member(node, section);
        if !mapping { continue; }
        let count = object_count(mapping);
        if count < 0 { continue; }
        if count > MAX_CUSTOM_RULES - seen { return false; }
        seen += count;
        var item = mapping.first;
        while item {
            if !add_custom_rule(table, section, item.key, item, light) { return false; }
            item .= item.next;
        }
    }
    return true;
}

fn read_custom_rules(root: json::Node?, table: CustomTable&) -> bool {
    let defs = json::member(root, "iconDefinitions");
    if !defs { return false; }
    let count = object_count(defs);
    if count < 1 || count > MAX_DEFINITIONS { return false; }
    var item = defs.first;
    var ordinal: i64 = 0;
    while item {
        if item.key.len > 0 && item.key.len <= 256 && object_count(item) >= 0 {
            let start = table.text.len;
            if !custom_capacity(start, item.key.len) { return false; }
            table.text.append(item.key);
            table.definitions.push(CustomEntry { start: start, stop: table.text.len, target: ordinal });
        }
        ordinal += 1;
        item .= item.next;
    }
    if table.definitions.len == 0 { return false; }
    sort_index(table.text[..], table.definitions[..]);
    var seen: i64 = 0;
    if !add_custom_layer(table, root, false, seen) || !add_custom_layer(table, json::member(root, "light"), true, seen) { return false; }
    if table.rules.len == 0 { return false; }
    sort_index(table.text[..], table.rules[..]);
    return true;
}

// Parsing, sorting and resolving definition ordinals operate on the caller's
// table. A worker can reuse it without retaining any part of a failed parse.
fn parse_custom_rules(root: json::Node?, table: CustomTable&) -> bool {
    reset_table(table);
    if read_custom_rules(root, table) { return true; }
    reset_table(table);
    return false;
}

fn load_custom_rules(root: json::Node?) -> bool {
    return parse_custom_rules(root, g_custom);
}

fn valid_custom_entry(start: i64, stop: i64, size: i64, target: i64, limit: i64) -> bool
    ensures text_span: !result || (0 <= start && start < stop && stop <= size)
    ensures target_index: !result || (0 <= target && target < limit)
    ensures valid_entry: !(0 <= start && start < stop && stop <= size && 0 <= target && target < limit) || result
{
    return 0 <= start && start < stop && stop <= size && 0 <= target && target < limit;
}

// The worker has already sorted both indexes. Validate offsets before taking
// ownership of an independent copy of the channel payload on the UI thread.
fn install_custom_rules(text: const u8[:], definitions: const CustomEntry[:], rules: const CustomEntry[:],
                        asset_count: i64) -> bool {
    clear_custom_rules();
    if asset_count < 1 || asset_count > MAX_DEFINITIONS || definitions.len == 0 || definitions.len > asset_count ||
       text.len == 0 || text.len > MAX_CUSTOM_BYTES || rules.len == 0 || rules.len > MAX_CUSTOM_RULES { return false; }
    for d in definitions {
        // Ordinals include skipped invalid definitions.
        if !valid_custom_entry(d.start, d.stop, text.len, d.target, asset_count) { return false; }
    }
    for r in rules {
        if !valid_custom_entry(r.start, r.stop, text.len, r.target, definitions.len) { return false; }
    }
    g_custom.text.append(text);
    g_custom.definitions.append(definitions);
    g_custom.rules.append(rules);
    return true;
}

fn lookup(section: const u8[:], key: const u8[:], parent: const u8[:], light: bool, custom: bool) -> const u8[:] {
    var query: u8[..576] = [];
    if !build_query(query, section, key, parent, light) { return ""; }
    if !custom { return find_rule(query[..]); }
    let idx = find_entry(g_custom.text[..], g_custom.rules[..], query[..]);
    if idx < 0 { return ""; }
    return entry_text(g_custom.text[..], g_custom.definitions[g_custom.rules[idx].target]);
}

// Keep the entire parent or none of it. For long basenames the trailing
// bytes are still useful for compound extensions, never for exact names.
struct PathParts {
    name: u8[..512],
    parent: u8[..512],
    complete: bool,
}

fn separator(c: u8) -> bool { return c == '/' || c == '\\'; }

fn split_path(path: const u8[:]) -> PathParts {
    var parts = PathParts { .. };
    var end = path.len;
    while end > 0 && separator(path[end - 1]) { end -= 1; }
    var start = end;
    while start > 0 && !separator(path[start - 1]) { start -= 1; }
    parts.complete = end - start <= KEY_LIMIT;
    let offset = if parts.complete { start } else { end - KEY_LIMIT };
    parts.name.append(path[offset..end]);
    to_lower(parts.name[..]);
    end = start;
    while end > 0 && separator(path[end - 1]) { end -= 1; }
    start = end;
    while start > 0 && !separator(path[start - 1]) { start -= 1; }
    if end - start <= KEY_LIMIT {
        parts.parent.append(path[start..end]);
        to_lower(parts.parent[..]);
    }
    return parts;
}

fn consider(best: Candidate&, id: const u8[:], score: i64) {
    if prefer_rule(best.score, score, id.len > 0) {
        best.id = id;
        best.score = score;
    }
}

fn named(best: Candidate&, section: const u8[:], key: const u8[:], parent: const u8[:], light: bool, weight: i64, custom: bool) {
    let score = rule_score(weight, false, light);
    if score >= best.score { consider(best, lookup(section, key, "", light, custom), score); }
    if parent.len > 0 && score + 1 >= best.score {
        consider(best, lookup(section, key, parent, light, custom), rule_score(weight, true, light));
    }
}

// A leading dot counts (.gitignore). Zero means no dot, never the whole
// basename as an extension. A trailing dot yields an empty suffix.
fn suffix_start(name: const u8[:]) -> i64
    ensures suffix_bounds: result >= 0 && result <= name.len
    ensures empty_name: name.len != 0 || result == 0
{
    var i = name.len;
    while i > 0
        invariant 0 <= i && i <= name.len
        decreases i
    {
        if name[i - 1] == '.' { break; }
        i -= 1;
    }
    return i;
}

// File themes can name languages without a dedicated editor lexer. Keep
// these IDs independent of the installed theme and its icon definitions.
// Names and suffixes follow the desktop language extension manifests.
fn extra_language(name: const u8[:]) -> const u8[:] {
    if name == "commit_editmsg" || name == "merge_msg" { return "git-commit"; }
    if name == ".vscodeignore" || name == ".npmignore" { return "ignore"; }
    if name == "gemfile" || name == "rakefile" || name == "podfile" || name == "vagrantfile" ||
       name == "brewfile" || name == "guardfile" || name == "fastfile" { return "ruby"; }
    if name == "sconstruct" || name == "sconscript" { return "python"; }
    if name == "ocamlmakefile" { return "makefile"; }
    if name == "jakefile" { return "javascript"; }
    if name == "gitconfig" { return "properties"; }
    if name == "composer.lock" || name == ".watchmanconfig" { return "json"; }
    if name == "bun.lock" { return "jsonc"; }
    if name == "mix.lock" { return "elixir"; }
    if name == ".envrc" || name == "pkgbuild" || name == "apkbuild" { return "shellscript"; }
    if starts_with(name, "jenkinsfile") { return "groovy"; }
    let at = suffix_start(name);
    if at == 0 || at == name.len { return "plaintext"; }
    let ext = name[at..];
    if ext == "gitignore" || ext == "gitignore_global" || ext == "git-blame-ignore-revs" { return "ignore"; }
    if ext == "cfg" || ext == "conf" || ext == "properties" || ext == "editorconfig" || ext == "repo" { return "properties"; }
    if ext == "jsonl" || ext == "ndjson" { return "jsonl"; }
    if ext == "jsonld" || ext == "geojson" || ext == "webmanifest" || ext == "tsbuildinfo" { return "json"; }
    if ext == "code-workspace" || ext == "swcrc" || ext == "hintrc" { return "jsonc"; }
    if ext == "mk" || ext == "mak" { return "makefile"; }
    if ext == "containerfile" { return "dockerfile"; }
    if ext == "swift" { return "swift"; }
    if ext == "cs" || ext == "csx" || ext == "cake" { return "csharp"; }
    if ext == "fs" || ext == "fsx" || ext == "fsi" || ext == "fsscript" { return "fsharp"; }
    if ext == "cshtml" || ext == "razor" { return "razor"; }
    if ext == "mm" { return "objective-cpp"; }
    if ext == "cu" || ext == "cuh" { return "cuda-cpp"; }
    if ext == "cxx" || ext == "c++" || ext == "hh" || ext == "hxx" || ext == "ino" || ext == "inl" { return "cpp"; }
    if ext == "dart" { return "dart"; }
    if ext == "groovy" || ext == "gvy" || ext == "jenkinsfile" { return "groovy"; }
    if ext == "clj" || ext == "cljs" || ext == "cljc" || ext == "cljx" || ext == "clojure" { return "clojure"; }
    if ext == "php" || ext == "php4" || ext == "php5" || ext == "phtml" { return "php"; }
    if ext == "rb" || ext == "rbx" || ext == "rbi" || ext == "rake" || ext == "gemspec" || ext == "podspec" { return "ruby"; }
    if ext == "pl" || ext == "pm" || ext == "pod" || ext == "psgi" { return "perl"; }
    if ext == "pyi" || ext == "pyw" || ext == "ipy" || ext == "gyp" || ext == "gypi" { return "python"; }
    if ext == "lua" { return "lua"; }
    if ext == "jl" { return "julia"; }
    if ext == "r" || ext == "rprofile" || ext == "rhistory" { return "r"; }
    if ext == "bat" || ext == "cmd" { return "bat"; }
    if ext == "ps1" || ext == "psm1" || ext == "psd1" || ext == "pssc" || ext == "psrc" { return "powershell"; }
    if ext == "fish" || ext == "ksh" || ext == "csh" || ext == "bashrc" || ext == "zshrc" ||
       ext == "profile" || ext == "bash_profile" || ext == "zprofile" || ext == "zshenv" { return "shellscript"; }
    if ext == "coffee" || ext == "iced" { return "coffeescript"; }
    if ext == "es6" || ext == "pac" { return "javascript"; }
    if ext == "less" { return "less"; }
    if ext == "pug" || ext == "jade" { return "jade"; }
    if ext == "hbs" || ext == "handlebars" || ext == "hjs" { return "handlebars"; }
    if ext == "xhtml" || ext == "shtml" || ext == "jsp" || ext == "asp" { return "html"; }
    if ext == "xaml" || ext == "csproj" || ext == "fsproj" || ext == "xsd" || ext == "xib" ||
       ext == "storyboard" || ext == "wsdl" || ext == "rss" { return "xml"; }
    if ext == "tex" || ext == "ltx" || ext == "ctx" { return "latex"; }
    if ext == "sty" || ext == "bbx" || ext == "cbx" { return "tex"; }
    if ext == "code-search" { return "search-result"; }
    return "plaintext";
}

// Language associations are less specific than extensions. In particular,
// KStudio identifies both .k and .kcl as K but Material calls the ID "klang".
fn language(name: const u8[:]) -> const u8[:] {
    // The editor shares lexers between related languages. Themes distinguish
    // those IDs even when they have no explicit extension association.
    if name == "makefile" || name == "gnumakefile" { return "makefile"; }
    if name == "dockerfile" || name == "containerfile" || starts_with(name, "dockerfile.") ||
       starts_with(name, "containerfile.") { return "dockerfile"; }
    if (starts_with(name, "docker-compose.") || starts_with(name, "compose.")) &&
       (ends_with(name, ".yaml") || ends_with(name, ".yml")) { return "dockercompose"; }
    if ends_with(name, ".js") || ends_with(name, ".mjs") || ends_with(name, ".cjs") { return "javascript"; }
    if ends_with(name, ".tsx") { return "typescriptreact"; }
    if ends_with(name, ".jsx") { return "javascriptreact"; }
    if ends_with(name, ".mts") || ends_with(name, ".cts") { return "typescript"; }
    if ends_with(name, ".cpp") || ends_with(name, ".cc") || ends_with(name, ".hpp") { return "cpp"; }
    if ends_with(name, ".m") { return "objective-c"; }
    if ends_with(name, ".kt") { return "kotlin"; }
    if ends_with(name, ".mxml") { return "mxml"; }
    if ends_with(name, ".p6") || ends_with(name, ".pm6") || ends_with(name, ".pl6") { return "perl6"; }
    if ends_with(name, ".xml") || ends_with(name, ".svg") { return "xml"; }
    if ends_with(name, ".scss") { return "scss"; }
    let id = ide_state::detect_lang_id(name);
    if id == ide_state::LANG_K { return "klang"; }
    if id == ide_state::LANG_RUST { return "rust"; }
    if id == ide_state::LANG_TS { return "typescript"; }
    if id == ide_state::LANG_PYTHON { return "python"; }
    if id == ide_state::LANG_JSON {
        if ends_with(name, ".jsonc") { return "jsonc"; }
        return "json";
    }
    if id == ide_state::LANG_MARKDOWN { return "markdown"; }
    if id == ide_state::LANG_SHELL { return "shellscript"; }
    if id == ide_state::LANG_GO { return "go"; }
    if id == ide_state::LANG_C { return "c"; }
    if id == ide_state::LANG_JAVA { return "java"; }
    if id == ide_state::LANG_HTML { return "html"; }
    if id == ide_state::LANG_CSS { return "css"; }
    if id == ide_state::LANG_SQL { return "sql"; }
    if id == ide_state::LANG_YAML { return "yaml"; }
    if id == ide_state::LANG_TOML { return "toml"; }
    if id == ide_state::LANG_DOCKERFILE { return "dockerfile"; }
    if id == ide_state::LANG_DIFF { return "diff"; }
    return extra_language(name);
}

fn count_dots(name: const u8[:]) -> i64
    ensures bounded: result >= 0 && result <= name.len
{
    var i: i64 = 0;
    var dots: i64 = 0;
    while i < name.len
        invariant 0 <= dots && dots <= i && i <= name.len
        decreases name.len - i
    {
        if name[i] == '.' { dots += 1; }
        i += 1;
    }
    return dots;
}

fn file_id(path: const u8[:], light: bool) -> const u8[:] {
    return resolve_file(path, light, false);
}

fn custom_file_id(path: const u8[:], light: bool) -> const u8[:] {
    return resolve_file(path, light, true);
}

fn resolve_file(path: const u8[:], light: bool, custom: bool) -> const u8[:] {
    let parts = split_path(path);
    let name = parts.name[..];
    // A language selects a candidate, not the final artwork. Keep the
    // theme's stronger extension and filename selectors in the same pass.
    let assigned = file_languages::lookup(path);
    var normalized: u8[..256] = "";
    if assigned.len > 0 {
        normalized.append(assigned);
        to_lower(normalized[..]);
    }
    let lang = if normalized.len > 0 { normalized[..] } else { language(name) };
    let dots = count_dots(name);
    var best = Candidate { id: "", score: 0 };
    for layer in 2 {
        let overlay = layer == 1;
        if overlay && !light { break; }
        consider(best, lookup("file", "*", "", overlay, custom), rule_score(2, false, overlay));
        var lang_icon = lookup("languageIds", lang, "", overlay, custom);
        if lang == "jsonc" && lang_icon.len == 0 { lang_icon = lookup("languageIds", "json", "", overlay, custom); }
        consider(best, lang_icon, rule_score(3, false, overlay));
        var remaining = dots;
        for i in name.len {
            if name[i] != '.' { continue; }
            remaining -= 1;
            named(best, "fileExtensions", name[i + 1..name.len], parts.parent[..], overlay, 4 + remaining, custom);
        }
        if parts.complete { named(best, "fileNames", name, parts.parent[..], overlay, 5 + dots, custom); }
    }
    return best.id;
}

fn folder_id(path: const u8[:], expanded: bool, light: bool, root: bool = false) -> const u8[:] {
    return resolve_folder(path, expanded, light, root, false);
}

fn custom_folder_id(path: const u8[:], expanded: bool, light: bool, root: bool = false) -> const u8[:] {
    return resolve_folder(path, expanded, light, root, true);
}

fn resolve_folder(path: const u8[:], expanded: bool, light: bool, root: bool, custom: bool) -> const u8[:] {
    let parts = split_path(path);
    var best = Candidate { id: "", score: 0 };
    for layer in 2 {
        let overlay = layer == 1;
        if overlay && !light { break; }
        for state in 2 {
            let opened = state == 1;
            if opened && !expanded { break; }
            let weight: i64 = if opened { 6 } else { 2 };
            var fallback: const u8[:] = "";
            if root { fallback = lookup(if opened { "rootFolderExpanded" } else { "rootFolder" }, "*", "", overlay, custom); }
            if fallback.len == 0 { fallback = lookup(if opened { "folderExpanded" } else { "folder" }, "*", "", overlay, custom); }
            consider(best, fallback, rule_score(weight, false, overlay));
            if !parts.complete { continue; }
            if root {
                named(best, if opened { "rootFolderNamesExpanded" } else { "rootFolderNames" }, parts.name[..], "", overlay, weight + 1, custom);
            } else {
                named(best, if opened { "folderNamesExpanded" } else { "folderNames" }, parts.name[..], parts.parent[..], overlay, weight + 1, custom);
            }
        }
    }
    return best.id;
}
