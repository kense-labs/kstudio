import std;
import os;
import kstudio from "..";
import kstudio.src.domain.json_schema;
import kstudio.src.domain.editor_policy;
import kstudio.src.domain.profile_catalog;
import kstudio.src.domain.preferences;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.terminal_pty;
import kstudio.src.infrastructure.stdio_proc;

fn main() {
    var buf = text_buffer::TextBuffer { .. };
    text_buffer::load_text(buf, "  ");
    buf.cursor_col = 2;
    text_buffer::paste_indented(buf, "    a\n      b\n\n    c");
    assert(buf.lines.len == 4 && text_buffer::line_text(buf, 0) == "  a");
    assert(text_buffer::line_text(buf, 1) == "    b" && text_buffer::line_text(buf, 2) == "");
    assert(text_buffer::line_text(buf, 3) == "  c");
    text_buffer::undo(buf);
    assert(buf.lines.len == 1 && text_buffer::line_text(buf, 0) == "  ");
    write_stdout("PASS multi-line paste indentation, blank lines and single undo\n");
    var folder: u8[>..] = [];
    assert(os::create_temp_dir("ks-language-", folder));
    defer { let _ = os::remove_dir_all(folder[..]); };
    let raw = "{\"version\":1,\"[k][python]\":{\"editor.insertSpaces\":false,\"editor.tabSize\":8},\"[k]\":{\"editor.autoClosingBrackets\":false},\"terminal.integrated.defaultProfile\":\"Clean\",\"terminal.integrated.profiles.osx\":{\"Clean\":{\"path\":\"/bin/sh\",\"env\":{\"KS_LOCAL\":\"alpha beta\",\"TERM\":\"test-term\"}}},\"editor.inspectionProfiles\":{\"Quiet\":{\"*\":\"info\",\"unused\":\"off\",\"missing\":\"error\"}},\"editor.inspectionProfile\":\"Quiet\",\"editor.stickyScroll.maxLineCount\":2}";
    var result = json_schema::SchemaResult { .. };
    assert(json_schema::validate_settings_json(raw, result, true));
    assert(!json_schema::validate_settings_json("{\"[k]\":{\"editor.tabSize\":7}}", result));
    assert(!json_schema::validate_settings_json("{\"version\":1,\"editor.inspectionProfiles\":{\"test\":{\"*\":\"bogus\"}}}", result, true));
    assert(!json_schema::validate_settings_json("{\"version\":1,\"terminal.integrated.profiles.osx\":{\"test\":{\"path\":\"relative\"}}}", result, true));
    let desktop = str(folder[..], "/desktop.json");
    assert(os::write_file_atomic(desktop, raw));
    var p = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_prefs(folder[..], p));
    assert(p.sticky_lines == 2 && p.inspection_profile[..] == "Quiet" && p.terminal_profile[..] == "Clean");
    assert(p.languages.count == 2 && p.languages.rules[0].tab_size == 8);
    var wp = p;
    assert(os::make_dir_all(str(folder[..], "/.kstudio")));
    assert(os::write_file_atomic(str(folder[..], "/.kstudio/settings.json"), "{\"[k]\":{\"editor.tabSize\":2,\"editor.insertSpaces\":true}}"));
    assert(kense_storage::load_workspace_settings(folder[..], wp));
    assert(wp.languages.rules[0].tab_size == 2 && wp.languages.rules[0].insert_spaces == 1 && wp.languages.rules[0].bracket_pairs == 0);
    assert(wp.languages.rules[1].tab_size == 8 && wp.languages.rules[1].insert_spaces == 0);
    assert(p.languages.rules[0].tab_size == 8 && editor_policy::find_rule(wp.languages, "go") == -1);
    assert(kense_storage::save_prefs(folder[..], p));
    var catalog = profile_catalog::Catalog { .. };
    assert(kense_storage::load_catalog(folder[..], catalog, true));
    assert(catalog.shell_count == 1 && catalog.export_count == 2);
    assert(profile_catalog::inspect(catalog, "Quiet", "unused", 1) == 0);
    assert(profile_catalog::inspect(catalog, "Quiet", "missing", 2) == 1);
    assert(profile_catalog::inspect(catalog, "Quiet", "other", 2) == 3);
    assert(profile_catalog::inspect(catalog, "", "missing", 2) == 2);
    write_stdout("PASS mixed languages, workspace precedence, catalog validation and inspection rules\n");
    var term = terminal_pty::TermSession { .. };
    assert(terminal_pty::spawn_shell(term, 79, catalog.shells[0].path[..], folder[..], 80, 12,
        "printf '%s/%s' \"$KS_LOCAL\" \"$TERM\"", p.terminal_profile[..], catalog.exports[0..catalog.export_count]));
    defer terminal_pty::close_session(term);
    for _ in 200 {
        let _ = terminal_pty::poll_read(term);
        if !term.alive { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(!term.alive && term.last_exit_code == 0);
    assert(find(terminal_pty::get_line(term, 0).text[..], "alpha beta/test-term") >= 0);
    write_stdout("PASS PTY profile passes literal environment values and overrides TERM\n");
    for i in preferences::COUNT { p.switches[i] = !preferences::default_on(i); }
    p.sticky_lines = 1;
    p.hover_delay_ms = 1000;
    p.terminal_font_size = 18;
    p.ui_scale_percent = 125;
    p.idea_keymap = false;
    p.theme_mode = ide_state::THEME_DARK;
    p.editor_font_size = 19;
    p.editor_tab_size = 8;
    p.editor_minimap = false;
    p.editor_word_wrap = true;
    p.editor_format_on_save = true;
    assert(kense_storage::export_portable(folder[..], p));
    var snapshot: u8[>..] = [];
    let target = str(folder[..], "/kstudio-settings.json");
    assert(os::read_file(target, snapshot));
    assert(find(snapshot[..], "alpha beta") < 0 && find(snapshot[..], "/bin/sh") < 0 && find(snapshot[..], "Clean") < 0);
    assert(find(snapshot[..], "terminal.integrated.defaultProfile") < 0 && find(snapshot[..], "editor.inspectionProfile") < 0);
    var other = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::import_portable(folder[..], other));
    for i in preferences::COUNT { assert(other.switches[i] == !preferences::default_on(i)); }
    assert(other.sticky_lines == 1 && other.hover_delay_ms == 1000 && other.terminal_font_size == 18);
    assert(other.ui_scale_percent == 125 && !other.idea_keymap && other.theme_mode == ide_state::THEME_DARK);
    assert(other.editor_font_size == 19 && other.editor_tab_size == 8 && !other.editor_minimap);
    assert(other.editor_word_wrap && other.editor_format_on_save);
    assert(other.terminal_profile.len == 0 && other.inspection_profile.len == 0 && other.languages.count == 0);
    // Legacy 52-key snapshot (41 baseline switches + 11 explicit keys) imports cleanly, defaulting the 4 newer switches.
    var legacy: u8[>..] = [];
    legacy.append("{\"version\":1");
    for i in 41 {
        legacy.append(",\"");
        legacy.append(preferences::key(i));
        legacy.append(if !preferences::default_on(i) { "\":true" } else { "\":false" });
    }
    legacy.append(",\"editor.stickyScroll.maxLineCount\":2,\"editor.hover.delay\":500,\"terminal.integrated.fontSize\":14,\"window.zoomPercent\":110,\"workbench.keymap\":\"vscode\",\"workbench.colorTheme\":\"light\",\"editor.fontSize\":16,\"editor.tabSize\":2,\"editor.minimap.enabled\":false,\"editor.wordWrap\":true,\"editor.formatOnSave\":true}\n");
    assert(os::write_file_atomic(target, legacy[..]));
    var legacy_out = kense_storage::DesktopPrefs { .. };
    legacy_out.switches[preferences::REINDENT_PASTE] = true;
    legacy_out.switches[preferences::COMMIT_HASHES] = false;
    assert(kense_storage::import_portable(folder[..], legacy_out));
    assert(legacy_out.editor_tab_size == 2 && legacy_out.ui_scale_percent == 110 && legacy_out.sticky_lines == 2);
    assert(legacy_out.switches[preferences::REINDENT_PASTE] == preferences::default_on(preferences::REINDENT_PASTE));
    assert(legacy_out.switches[preferences::COMMIT_HASHES] == preferences::default_on(preferences::COMMIT_HASHES));
    // Reject partial, syntactically corrupt, non-object, schema-invalid and oversized snapshots without mutating target prefs.
    let bad_inputs = [
        "{\"version\":1,\"editor.tabSize\":4}",
        "{\"version\":1,\"editor.tabSize\":",
        "[1,2,3]",
        "{\"version\":1,\"editor.tabSize\":7}"
    ];
    for bad in bad_inputs {
        assert(os::write_file_atomic(target, bad));
        assert(!kense_storage::import_portable(folder[..], other));
        assert(other.editor_tab_size == 8 && other.ui_scale_percent == 125 && other.sticky_lines == 1);
        assert(other.switches[preferences::AUTO_INDENT] == !preferences::default_on(preferences::AUTO_INDENT));
    }
    var oversized: u8[>..] = [];
    oversized.append("{\"version\":1,\"pad\":\"");
    oversized.resize(66000, 'a');
    oversized.append("\"}");
    assert(os::write_file_atomic(target, oversized[..]));
    assert(!kense_storage::import_portable(folder[..], other) && other.editor_tab_size == 8);
    assert(!kense_storage::export_portable(folder[..], p));
    let empty_dir = str(folder[..], "/empty-sync");
    assert(os::make_dir_all(empty_dir));
    assert(!kense_storage::import_portable(empty_dir, other) && other.editor_tab_size == 8);
    write_stdout("PASS all 56 portable preferences round-trip, exclude machine-local data and reject corrupt/partial/oversized input\n");
}
