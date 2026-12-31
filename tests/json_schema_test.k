import std;
import kstudio from "..";
import kstudio.src.domain.json_schema;
import kstudio.src.domain.preferences;
import kstudio.src.infrastructure.storage;
import os;
import time;
import kstudio.src.infrastructure.stdio_proc;

fn main() {
    assert(json_schema::known_setting("editor.fontSize"));
    assert(!json_schema::known_setting("editor.unknown"));
    assert(json_schema::known_setting("window.zoomPercent") && json_schema::known_setting("workbench.keymap"));
    var r = json_schema::SchemaResult { .. };
    for id in preferences::COUNT {
        let name = preferences::key(id);
        assert(json_schema::validate_settings_json(str("{\"", name, "\":false}"), r) && r.unknown == 0);
        assert(!json_schema::validate_settings_json(str("{\"", name, "\":1}"), r) && r.errors == 1);
    }
    assert(json_schema::validate_settings_json("{\"editor.hover.delay\":0,\"terminal.integrated.fontSize\":24}", r));
    assert(!json_schema::validate_settings_json("{\"editor.hover.delay\":5001,\"terminal.integrated.fontSize\":9}", r) && r.errors == 2);
    assert(json_schema::validate_settings_json("{\"editor.fontSize\":14,\"editor.tabSize\":4,\"terminal_shell\":\"/bin/zsh\"}", r));
    assert(r.ok && r.errors == 0 && r.unknown == 0);
    assert(!json_schema::validate_settings_json("{\"editor.fontSize\":\"large\"}", r) && r.errors == 1);
    assert(json_schema::validate_settings_json("{\"future.setting\":true}", r) && r.unknown == 1);
    assert(!json_schema::validate_settings_json("[]", r) && r.errors == 1);
    let raw = "{\"version\":1,\"editor.fontSize\":18,\"editor.tabSize\":8,\"editor.lineNumbers\":\"relative\",\"editor.wordWrap\":\"on\",\"editor.formatOnSave\":true,\"editor.minimap.enabled\":false,\"files.autoSave\":\"afterDelay\",\"files.autoSaveDelay\":500,\"breadcrumbs.enabled\":false,\"terminal.integrated.shell\":\"/bin/bash\",\"window.density.layout\":1,\"workbench.editor.useModal\":false,\"workbench.sideBar.hoverPeek\":false,\"workbench.reduceMotion\":true,\"update.autoCheck\":false,\"workbench.startupEditor\":false,\"workbench.iconTheme\":null,\"extension.extra\":[1e+030,true]}";
    assert(json_schema::validate_settings_json(raw, r, true) && r.unknown == 2);
    for invalid in ["{\"window.zoomPercent\":79}", "{\"editor.tabSize\":3}", "{\"workbench.keymap\":\"missing\"}",
        "{\"files.autoSaveDelay\":99}", "{\"editor.lineNumbers\":\"bad\"}", "{\"editor_word_wrap\":1}",
        "{\"editor.formatOnSave\":\"true\"}", "{\"workbench.colorTheme\":\"gray\"}", "{\"files.autoSave\":\"sometimes\"}"] {
        assert(!json_schema::validate_settings_json(invalid, r) && r.errors == 1);
    }
    var home: u8[>..] = [];
    assert(os::create_temp_dir("ks-schema-", home));
    defer { let _ = os::remove_dir_all(home[..]); };
    let path = str(home[..], "/desktop.json");
    assert(os::write_file_atomic(path, raw));
    var p = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_prefs(home[..], p));
    assert(p.editor_font_size == 18 && p.editor_tab_size == 8 && p.editor_line_numbers == 2);
    assert(p.editor_word_wrap && p.editor_format_on_save && !p.editor_minimap && !p.breadcrumbs_enabled);
    assert(p.auto_save && p.auto_save_delay_ms == 500 && p.terminal_shell[..] == "/bin/bash");
    assert(p.layout_density == 1 && !p.settings_use_modal && !p.sidebar_hover_peek && p.reduced_motion);
    assert(!p.auto_check_updates && !p.show_welcome_startup && !p.file_icons_enabled);
    assert(kense_storage::save_prefs(home[..], p));
    var saved: u8[>..] = [];
    assert(os::read_file(path, saved) && find(saved[..], "\"extension.extra\":[1e+030,true]") >= 0);
    assert(json_schema::validate_settings_json(saved[..], r, true));
    assert(kense_storage::save_workspace_settings(home[..], p));
    let project = str(home[..], "/.kstudio/settings.json");
    let personal_time = stat_mtime(path, false);
    let project_time = stat_mtime(project, false);
    assert(personal_time > 0 && project_time > 0);
    stdio_proc::sleep_ms(1100);
    let start_ns = time::monotonic_ns();
    for _ in 100 {
        assert(kense_storage::save_prefs(home[..], p));
        assert(kense_storage::save_workspace_settings(home[..], p));
    }
    let elapsed_us = (time::monotonic_ns() - start_ns) / 1000;
    assert(stat_mtime(path, false) == personal_time && stat_mtime(project, false) == project_time);
    write_stdout(str("PASS 100 unchanged profile and workspace save pairs without writes in ", elapsed_us, " us\n"));
    var again: u8[>..] = [];
    assert(os::read_file(path, again) && again[..] == saved[..]);
    print("PASS dotted keys, value validation, unknown fields and stable saves\n");
    print("PASS settings schema object, core types, unknown keys and malformed root rejection\n");
}
