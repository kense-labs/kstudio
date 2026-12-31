// Only the UI thread installs and reads the application language catalog.
// No extension entry point or workspace code is invoked.
namespace language_packs;

import std;
import os;
import json;
import src.domain.display_language;
import src.infrastructure.icon_assets;
import src.infrastructure.local_fs;

struct Pack {
    code: u8[..32] = "",
    name: u8[..96] = "",
    file: u8[..1536] = "",
}
struct Label {
    ordinal: i64 = 0,
    key: u8[..256] = "",
    value: u8[..512] = "",
}

var g_packs: Pack[>..] = [];
var g_labels: Label[>..] = [];
var g_selected: i64 = -2;

fn reset() {
    g_selected = -2;
    g_labels.clear();
    g_packs.clear();
}

fn index(code: const u8[:]) -> i64 {
    for i in g_packs.len { if g_packs[i].code[..] == code { return i; } }
    return -2;
}

fn register(root: const u8[:], contrib: json::Node?) {
    let locales = json::member(contrib, "localizations");
    if !locales || root.len == 0 || root.len > 256 || stat_kind(root, false) != 2 { return; }
    var canonical: u8[>..] = [];
    if !realpath(root, canonical) || canonical.len > 510 { return; }
    match locales.val { Arr => {}, _ => { return; }, }
    var loc = locales.first;
    while loc && g_packs.len < display_language::MAX_PACKS {
        let id, ok = json::as_string(json::member(loc, "languageId"));
        let native, _ = json::as_string(json::member(loc, "localizedLanguageName"));
        let english, _ = json::as_string(json::member(loc, "languageName"));
        let files = json::member(loc, "translations");
        var pack = Pack { .. };
        if ok && files && display_language::locale_id(id, pack.code) &&
           pack.code[..] != "en" && pack.code[..] != "zh-cn" && index(pack.code[..]) < 0 {
            let label = if native.len > 0 { native } else { english };
            if label.len <= 96 && display_language::safe_label(label) { pack.name.append(label); }
            else { pack.name.append(pack.code[..]); }
            var file = files.first;
            var selected: u8[>..] = [];
            while file {
                let target, _ = json::as_string(json::member(file, "id"));
                let path, _ = json::as_string(json::member(file, "path"));
                if target == "kstudio" || (target == "vscode" && selected.len == 0) {
                    var normalized: u8[>..] = [];
                    if icon_assets::asset_path(path, normalized) {
                        selected.clear();
                        selected.append(normalized[..]);
                        if target == "kstudio" { break; }
                    }
                }
                file .= file.next;
            }
            if selected.len > 0 {
                pack.file.append(canonical[..]);
                pack.file.push('/');
                pack.file.append(selected[..]);
                g_packs.push(pack);
            }
        }
        loc .= loc.next;
    }
}

fn sort_packs() {
    sort(g_packs[..]) { a, b => local_fs::ci_cmp_slice(a.code[..], b.code[..]) < 0 };
}

// Standard workbench IDs and KStudio string keys both address the same UI.
fn source_key(key: const u8[:]) -> const u8[:] {
    if key == "workbench.view.explorer" || key == "explore" { return "Explorer"; }
    if key == "workbench.view.search" { return "Search"; }
    if key == "workbench.view.scm" || key == "sourceControl" { return "Source Control"; }
    if key == "workbench.view.debug" || key == "runAndDebug" { return "Run and Debug"; }
    if key == "workbench.view.extensions" { return "Extensions"; }
    if key == "workbench.view.testing" { return "Testing"; }
    if key == "workbench.panel.markers" { return "Problems"; }
    if key == "workbench.panel.output" { return "Output"; }
    if key == "workbench.panel.repl" || key == "debugConsole" { return "Debug Console"; }
    if key == "workbench.panel.terminal" { return "Terminal"; }
    return key;
}

fn add_label(node: json::Node&) {
    let value, ok = json::as_string(node);
    let key = source_key(node.key);
    if !ok || !display_language::label_fits(g_labels.len, key.len, value.len) ||
       !display_language::safe_label(key) || !display_language::safe_label(value) { return; }
    var item = Label { ordinal: g_labels.len, .. };
    item.key.append(key);
    item.value.append(value);
    g_labels.push(item);
}

fn load(file: const u8[:]) -> bool {
    // A component may have been replaced since discovery.
    for i in file.len {
        if i > 0 && file[i] == '/' && stat_kind(file[..i], false) != 2 { return false; }
    }
    if stat_kind(file, false) != 1 { return false; }
    let size = stat_size(file, false);
    var bytes: u8[>..] = [];
    if !display_language::can_read(size) || !os::read_file(file, bytes) || bytes.len != size { return false; }
    let first: i64 = if starts_with(bytes[..], "\xef\xbb\xbf") { 3 } else { 0 };
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let doc, err = json::parse(bytes[first..], nodes, dec);
    if !doc || err.len != 0 { return false; }
    let contents = json::member(doc, "contents");
    var messages .= doc; if contents { messages .= contents; }
    match messages.val { Obj => {}, _ => { return false; }, }
    var node = messages.first;
    while node && g_labels.len < display_language::MAX_LABELS {
        if node.first {
            var entry = node.first;
            while entry && g_labels.len < display_language::MAX_LABELS {
                add_label(entry);
                entry .= entry.next;
            }
        } else { add_label(node); }
        node .= node.next;
    }
    sort(g_labels[..]) { a, b => label_before(a, b) };
    return g_labels.len > 0;
}

fn select(code: const u8[:]) -> bool {
    g_selected = -2;
    g_labels.clear();
    if code.len == 0 { return true; }
    let i = index(code);
    if i < 0 || !load(g_packs[i].file[..]) { return false; }
    g_selected = i;
    return true;
}

fn label_before(a: const Label&, b: const Label&) -> bool {
    let cmp = local_fs::ci_cmp_slice(a.key[..], b.key[..]);
    return cmp < 0 || (cmp == 0 && a.ordinal < b.ordinal);
}

fn translate(source: const u8[:]) -> const u8[:] {
    if g_selected < 0 || source.len == 0 { return source; }
    var lo: i64 = 0;
    var hi = g_labels.len;
    while lo < hi {
        let mid = display_language::midpoint(lo, hi);
        let cmp = local_fs::ci_cmp_slice(g_labels[mid].key[..], source);
        if cmp < 0 { lo = mid + 1; } else { hi = mid; }
    }
    if lo < g_labels.len && local_fs::ci_cmp_slice(g_labels[lo].key[..], source) == 0 {
        return g_labels[lo].value[..];
    }
    return source;
}
