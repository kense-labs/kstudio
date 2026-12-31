namespace json_schema;

import std;
import src.domain.profile_catalog;
import src.domain.editor_policy;
import src.domain.preferences;
import json;

struct SchemaResult {
    ok: bool = false,
    errors: i64 = 0,
    unknown: i64 = 0,
}

fn canonical_key(key: const u8[:]) -> const u8[:] {
    if key == "editor_font_size" { return "editor.fontSize"; }
    if key == "editor_tab_size" { return "editor.tabSize"; }
    if key == "editor_word_wrap" { return "editor.wordWrap"; }
    if key == "editor_line_numbers" { return "editor.lineNumbers"; }
    if key == "editor_format_on_save" { return "editor.formatOnSave"; }
    if key == "editor_minimap" { return "editor.minimap.enabled"; }
    if key == "auto_save" { return "files.autoSave"; }
    if key == "auto_save_delay_ms" { return "files.autoSaveDelay"; }
    if key == "breadcrumbs_enabled" { return "breadcrumbs.enabled"; }
    if key == "terminal_shell" { return "terminal.integrated.shell"; }
    if key == "settings_use_modal" { return "workbench.editor.useModal"; }
    if key == "sidebar_hover_peek" { return "workbench.sideBar.hoverPeek"; }
    if key == "reduced_motion" { return "workbench.reduceMotion"; }
    if key == "auto_check_updates" { return "update.autoCheck"; }
    if key == "show_welcome_startup" { return "workbench.startupEditor"; }
    if key == "layout_density" { return "window.density.layout"; }
    if key == "terminal.integrated.shell.osx" { return "terminal.integrated.shell"; }
    return key;
}

fn boolean_setting(key: const u8[:]) -> bool {
    return preferences::lookup(key) >= 0 || key == "explorer.showOpenEditors" ||
           key == "notifications.doNotDisturb" ||
           key == "workbench.statusBar.branch" ||
           key == "workbench.statusBar.problems" ||
           key == "workbench.statusBar.run" ||
           key == "workbench.statusBar.indentation" ||
           key == "workbench.statusBar.encoding" ||
           key == "workbench.statusBar.eol" ||
           key == "workbench.statusBar.language" ||
           key == "editor.minimap.enabled" ||
           key == "editor.formatOnSave" ||
           key == "breadcrumbs.enabled" ||
           key == "workbench.editor.useModal" ||
           key == "workbench.sideBar.hoverPeek" ||
           key == "workbench.reduceMotion" ||
           key == "update.autoCheck" ||
           key == "workbench.startupEditor";
}

fn known_setting(name: const u8[:]) -> bool {
    let key = canonical_key(name);
    return key == "editor.stickyScroll.maxLineCount" || key == "terminal.integrated.defaultProfile" ||
        key == "editor.inspectionProfile" || boolean_setting(key) || key == "editor.hover.delay" || key == "terminal.integrated.fontSize" || key == "editor.fontSize" || key == "editor.tabSize" ||
        key == "window.density.layout" || key == "editor.lineNumbers" || key == "editor.wordWrap" ||
        key == "window.zoomPercent" || key == "workbench.keymap" || key == "files.autoSaveDelay" ||
        key == "terminal.integrated.shell" || key == "files.autoSave" || key == "workbench.colorTheme" ||
        key == "workbench.iconTheme";
}

fn valid_value(key: const u8[:], node: json::Node?) -> bool {
    let _, flag = json::as_bool(node);
    if boolean_setting(key) { return flag; }
    let number, integer = json::as_i64(node);
    if key == "editor.stickyScroll.maxLineCount" { return integer && number >= 1 && number <= 3; }
    if key == "editor.hover.delay" { return integer && preferences::hover_delay(number) == number; }
    if key == "terminal.integrated.fontSize" { return integer && preferences::terminal_size(number) == number; }
    if key == "editor.fontSize" { return integer && number >= 11 && number <= 22; }
    if key == "editor.tabSize" { return integer && (number == 2 || number == 4 || number == 8); }
    if key == "window.zoomPercent" { return integer && number >= 80 && number <= 150; }
    if key == "files.autoSaveDelay" { return integer && number >= 100 && number <= 10000; }
    if key == "window.density.layout" { return integer && (number == 0 || number == 1); }
    let value, string = json::as_string(node);
    if key == "terminal.integrated.defaultProfile" || key == "editor.inspectionProfile" {
        return string && profile_catalog::valid_text(value, 48);
    }
    if key == "editor.lineNumbers" { return (integer && number >= 0 && number <= 2) || value == "on" || value == "off" || value == "relative"; }
    if key == "editor.wordWrap" { return flag || value == "on" || value == "off" || value == "bounded" || value == "wordWrapColumn"; }
    if key == "files.autoSave" { return flag || value == "afterDelay" || value == "off"; }
    if key == "workbench.keymap" { return value == "idea" || value == "vscode"; }
    if key == "workbench.colorTheme" { return value == "system" || value == "light" || value == "dark"; }
    if key == "terminal.integrated.shell" { return string && value.len > 0 && value.len <= 64; }
    if key == "workbench.iconTheme" && node {
        match node.val { Null => { return true; }, _ => {} }
    }
    return string;
}

fn validate_settings_json(raw: const u8[:], out: SchemaResult&, desktop: bool = false) -> bool
    requires bounded: raw.len <= 1048576
{
    out = SchemaResult { .. };
    var arena: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(raw, arena, dec);
    if err.len > 0 || !root { out.errors = 1; return false; }
    match root.val { Obj => {}, _ => { out.errors = 1; return false; } }
    if desktop {
        let version, ok = json::as_i64(json::member(root, "version"));
        if !ok || version != 1 { out.errors += 1; }
    }
    if desktop {
        var catalog = profile_catalog::Catalog { .. };
        if !profile_catalog::parse(root, catalog, true) || !profile_catalog::parse(root, catalog, false) { out.errors += 1; }
    }
    var languages = editor_policy::Languages { .. };
    if !editor_policy::read_rules(root, languages) { out.errors += 1; }
    var item = root.first;
    while item {
        let key = item.key;
        if key.len > 2 && key[0] == '[' && key[key.len - 1] == ']' {
            var child = item.first;
            while child {
                if known_setting(child.key) && !valid_value(child.key, child) { out.errors += 1; }
                child .= child.next;
            }
            item .= item.next;
            continue;
        }
        if key.len == 0 || !known_setting(key) { out.unknown += 1; item .= item.next; continue; }
        let value .= item;
        if !valid_value(canonical_key(key), value) { out.errors += 1; }
        item .= item.next;
    }
    out.ok = out.errors == 0;
    return out.ok;
}
