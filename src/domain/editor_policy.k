namespace editor_policy;

import std;
import json;

// A missing flag inherits the current base setting, including unsaved UI changes.
struct Rule {
    language: u8[..48] = "",
    tab_size: i64 = 0,
    insert_spaces: i32 = -1,
    auto_indent: i32 = -1,
    bracket_pairs: i32 = -1,
    quote_pairs: i32 = -1,
    skip_closing: i32 = -1,
    delete_pairs: i32 = -1,
    expand_snippets: i32 = -1,
    trigger_suggest: i32 = -1,
    parameter_hints: i32 = -1,
    editor_format_on_save: i32 = -1,
    editor_minimap: i32 = -1,
}

struct Languages {
    rules: Rule[24] = [Rule { .. }; 24],
    count: i64 = 0,
}

fn resolve(flag: i32, base: bool) -> bool
    ensures inherit_flag: flag >= 0 || result == base
    ensures explicit_flag: flag < 0 || result == (flag == 1)
{
    return if flag < 0 { base } else { flag == 1 };
}

fn width(local: i64, base: i64) -> i64
    requires base_width: base == 2 || base == 4 || base == 8
    ensures permitted_width: result == 2 || result == 4 || result == 8
    ensures override_width: (local != 2 && local != 4 && local != 8) || result == local
    ensures inherit_width: local == 2 || local == 4 || local == 8 || result == base
{
    return if local == 2 || local == 4 || local == 8 { local } else { base };
}

fn find_rule(set: const Languages&, language: const u8[:]) -> i64 {
    for i in set.count {
        if set.rules[i].language[..] == language { return i; }
    }
    return -1;
}

fn flag(node: json::Node?, name: const u8[:], fallback: i32) -> i32 {
    let value, ok = json::as_bool(json::member(node, name));
    if !ok { return fallback; }
    return if value { 1 } else { 0 };
}

fn merge(set: Languages&, language: const u8[:], node: json::Node?) -> bool {
    if language.len == 0 || language.len > 48 { return false; }
    var i = find_rule(set, language);
    if i < 0 {
        if set.count >= set.rules.len { return false; }
        i = set.count;
        set.count += 1;
        set.rules[i].language.append(language);
    }
    let r .= set.rules[i];
    let tab, ok = json::as_i64(json::member(node, "editor.tabSize"));
    if ok && (tab == 2 || tab == 4 || tab == 8) { r.tab_size = tab; }
    r.insert_spaces = flag(node, "editor.insertSpaces", r.insert_spaces);
    r.auto_indent = flag(node, "editor.autoIndent", r.auto_indent);
    r.bracket_pairs = flag(node, "editor.autoClosingBrackets", r.bracket_pairs);
    r.quote_pairs = flag(node, "editor.autoClosingQuotes", r.quote_pairs);
    r.skip_closing = flag(node, "editor.autoClosingOvertype", r.skip_closing);
    r.delete_pairs = flag(node, "editor.autoClosingDelete", r.delete_pairs);
    r.expand_snippets = flag(node, "editor.tabCompletion", r.expand_snippets);
    r.trigger_suggest = flag(node, "editor.suggestOnTriggerCharacters", r.trigger_suggest);
    r.parameter_hints = flag(node, "editor.parameterHints.enabled", r.parameter_hints);
    r.editor_format_on_save = flag(node, "editor.formatOnSave", r.editor_format_on_save);
    r.editor_minimap = flag(node, "editor.minimap.enabled", r.editor_minimap);
    return true;
}

fn read_rules(root: json::Node?, set: Languages&) -> bool {
    if !root { return false; }
    var item = root.first;
    while item {
        let name = item.key;
        if name.len >= 3 && name[0] == '[' && name[name.len - 1] == ']' {
            match item.val { Obj => {}, _ => { return false; } }
            var begin: i64 = 1;
            while begin < name.len {
                var end = begin;
                while end < name.len && name[end] != ']' { end += 1; }
                if end >= name.len || !merge(set, name[begin..end], item) { return false; }
                if end + 1 < name.len && name[end + 1] != '[' { return false; }
                begin = end + 2;
            }
        }
        item .= item.next;
    }
    return true;
}
