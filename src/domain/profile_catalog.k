namespace profile_catalog;

import std;
import json;

struct Shell {
    name: u8[..48] = "",
    path: u8[..256] = "",
}

struct Export {
    profile: u8[..48] = "",
    key: u8[..64] = "",
    entry: u8[..578] = "",
}

struct Inspection {
    name: u8[..48] = "",
    code: u8[..32] = "",
    level: i32 = 0,
}

struct Name {
    value: u8[..48] = "",
}

struct Catalog {
    shell_count: i64 = 0,
    export_count: i64 = 0,
    name_count: i64 = 0,
    rule_count: i64 = 0,
    shells: Shell[16] = [Shell { .. }; 16],
    names: Name[16] = [Name { .. }; 16],
    rules: Inspection[256] = [Inspection { .. }; 256],
    exports: Export[64] = [Export { .. }; 64],
}

fn depth(lines: i64) -> i64
    ensures depth_range: result >= 1 && result <= 3
    ensures configured_depth: lines < 1 || lines > 3 || result == lines
    ensures default_depth: (lines >= 1 && lines <= 3) || result == 3
{
    return if lines >= 1 && lines <= 3 { lines } else { 3 };
}

fn severity(level: i32, original: i32) -> i32
    ensures explicit_severity: level < 0 || level > 4 || result == level
    ensures inherit_severity: (level >= 0 && level <= 4) || result == original
{
    return if level >= 0 && level <= 4 { level } else { original };
}

fn inspect(catalog: const Catalog&, name: const u8[:], code: const u8[:], original: i32) -> i32 {
    if name.len == 0 { return original; }
    var fallback: i32 = -1;
    for idx in catalog.rule_count {
        let rule = catalog.rules[idx];
        if rule.name[..] != name { continue; }
        if rule.code[..] == code { return severity(rule.level, original); }
        if rule.code[..] == "*" { fallback = rule.level; }
    }
    return severity(fallback, original);
}

fn shell_index(catalog: const Catalog&, name: const u8[:]) -> i64 {
    for i in catalog.shell_count { if catalog.shells[i].name[..] == name { return i; } }
    return -1;
}

fn valid_text(text: const u8[:], limit: i64) -> bool {
    if text.len > limit { return false; }
    for ch in text { if ch == 0 { return false; } }
    return true;
}

fn read_shells(node: json::Node?, catalog: Catalog&) -> bool {
    if !node { return true; }
    match node.val { Obj => {}, _ => { return false; } }
    var item = node.first;
    while item {
        let path, ok = json::as_string(json::member(item, "path"));
        if catalog.shell_count >= 16 || item.key.len == 0 || !valid_text(item.key, 48) ||
           !ok || !valid_text(path, 256) || path.len == 0 || path[0] != '/' || shell_index(catalog, item.key) >= 0 { return false; }
        var shell = Shell { .. };
        shell.name.append(item.key);
        shell.path.append(path);
        catalog.shells[catalog.shell_count] = shell;
        catalog.shell_count += 1;
        let vars = json::member(item, "env");
        if vars {
            match vars.val { Obj => {}, _ => { return false; } }
            var pair = vars.first;
            while pair {
                let value, is_string = json::as_string(pair);
                if !is_string || !valid_text(value, 512) || pair.key.len == 0 || !valid_text(pair.key, 64) ||
                    find(pair.key, "=") >= 0 || catalog.export_count >= catalog.exports.len { return false; }
                var entry = Export { profile: shell.name, .. };
                entry.key.append(pair.key);
                entry.entry.append(pair.key);
                entry.entry.push('=');
                entry.entry.append(value);
                entry.entry.push(0);
                catalog.exports[catalog.export_count] = entry;
        catalog.export_count += 1;
                pair .= pair.next;
            }
        }
        item .= item.next;
    }
    return true;
}

fn read_inspections(node: json::Node?, catalog: Catalog&) -> bool {
    if !node { return true; }
    match node.val { Obj => {}, _ => { return false; } }
    var group = node.first;
    while group {
        match group.val { Obj => {}, _ => { return false; } }
        if group.key.len == 0 || group.key.len > 48 || catalog.name_count >= 16 { return false; }
        var name: u8[..48] = "";
        name.append(group.key);
        catalog.names[catalog.name_count].value = name;
        catalog.name_count += 1;
        var item = group.first;
        while item {
            let value, ok = json::as_string(item);
            if !ok || item.key.len == 0 || item.key.len > 32 || catalog.rule_count >= 256 { return false; }
            var rule = Inspection { name: name, .. };
            rule.code.append(item.key);
            if value == "error" { rule.level = 1; }
            else if value == "warning" { rule.level = 2; }
            else if value == "info" { rule.level = 3; }
            else if value == "hint" { rule.level = 4; }
            else if value != "off" { return false; }
            catalog.rules[catalog.rule_count] = rule;
        catalog.rule_count += 1;
            item .= item.next;
        }
        group .= group.next;
    }
    return true;
}

fn parse(root: json::Node?, catalog: Catalog&, mac: bool) -> bool {
    catalog.shell_count = 0;
    catalog.export_count = 0;
    catalog.rule_count = 0;
    catalog.name_count = 0;
    return read_shells(json::member(root, if mac { "terminal.integrated.profiles.osx" } else { "terminal.integrated.profiles.linux" }), catalog) &&
           read_inspections(json::member(root, "editor.inspectionProfiles"), catalog);
}
