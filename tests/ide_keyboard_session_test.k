import std;
import os;
import kgpui;
import kui;
import kstudio from "..";
import kstudio.src.domain.preferences;
import kstudio.src.domain.workspace;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.application.app_controller;
import kstudio.src.interfaces.theme;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_view;
import kstudio.src.interfaces.context_menu;

import kstudio.src.infrastructure.ext_declarative;
import kstudio.src.infrastructure.platform_adapter;

fn render_frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, now_ms: i64) {
    kense_motion::begin_frame(now_ms, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let root = ide_view::render_ide(ui, st, now_ms);
    kui_ui::finish_frame(ui, dl, root.idx);
}



fn key(ui: kui_ui::Ui&, st: app_controller::AppState&, name: const u8[:], shift: bool = false, meta: bool = false) {
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, shift: shift, meta: meta, .. }, name);
    app_controller::handle_keyboard(st, ui, 100);
    ui.clear_events();
}

fn type_ascii(ui: kui_ui::Ui&, st: app_controller::AppState&, value: const u8[:]) {
    for i in value.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: value[i], .. }, "");
    }
    app_controller::handle_keyboard(st, ui, 101);
    ui.clear_events();
}

fn test_stops(ui: kui_ui::Ui&, st: app_controller::AppState&, dir: const u8[:]) {
    let file = str(dir, "/templates.json");
    assert(os::write_file_atomic(file, "{\"demo\":{\"prefix\":\"demo\",\"body\":[\"f(${1:名字}, ${12|yes,no|})\", \"\\t$0tail\"]}}"));
    ext_declarative::load_snippets_file(file, "wrong", ide_state::LANG_PYTHON);
    assert(!app_controller::try_expand_snippet_at_cursor(st));
    ext_declarative::load_snippets_file(file, "right", ide_state::LANG_K);
    key(ui, st, "Tab");
    let b .= st.editor_buf;
    assert(b.lines[0].text[..] == "f(名字, yes)" && b.has_sel && b.sel_anchor_col == 2 && b.cursor_col == 8);
    key(ui, st, "Tab");
    assert(b.has_sel && b.sel_anchor_col == 10 && b.cursor_col == 13);
    key(ui, st, "Tab", true);
    assert(b.sel_anchor_col == 2 && b.cursor_col == 8);
    type_ascii(ui, st, "x");
    assert(b.lines[0].text[..] == "f(x, yes)");
    key(ui, st, "Tab");
    assert(b.has_sel && b.sel_anchor_col == 5 && b.cursor_col == 8);
    key(ui, st, "Tab");
    assert(!b.has_sel && b.cursor_line == 1 && b.cursor_col == 1 && st.snippet_stops.len == 0);
    assert(app_controller::save_active_file(st, 105));
    var raw: u8[>..] = [];
    assert(os::read_file(str(dir, "/main.k"), raw) && raw[..] == "f(x, yes)\n\ttail");
    key(ui, st, "Z", false, true);
    key(ui, st, "Z", false, true);
    assert(b.lines.len == 1 && b.lines[0].text[..] == "demo");
    key(ui, st, "Z", true, true);
    assert(b.lines[0].text[..] == "f(名字, yes)");
    let other = str(dir, "/other.k");
    assert(os::write_file_atomic(other, "demo"));
    app_controller::open_file_by_full_path(st, other, "other.k");
    text_buffer::move_line_edge(b, true, false);
    key(ui, st, "Tab");
    assert(st.snippet_stops.len == 3);
    app_controller::select_open_file(st, 0);
    assert(st.snippet_stops.len == 0 && b.lines[0].text[..] == "f(名字, yes)");
    write_stdout("PASS snippet language, UTF-8 field edit, Tab, Shift+Tab, final position, save, undo/redo and tab isolation\n");
}

fn test_picker(ui: kui_ui::Ui&, st: app_controller::AppState&) {
    var dl = kui_ui::DrawList { .. };
    let minimap = st.editor_minimap;
    let wrap = st.editor_word_wrap;
    key(ui, st, "P", true, true);
    assert(st.quick_open_visible && st.quick_search[..] == ">");
    type_ascii(ui, st, "view: toggle");
    render_frame(ui, st, dl, 110);
    assert(kui_ui::drawlist_has_text(dl, "View: Toggle Minimap"));
    key(ui, st, "Down");
    key(ui, st, "Down");
    key(ui, st, "Down");
    key(ui, st, "Up");
    assert(st.palette_sel == 2);
    type_ascii(ui, st, " m");
    assert(st.palette_sel == 0);
    key(ui, st, "Return");
    render_frame(ui, st, dl, 120);
    assert(!st.quick_open_visible && st.editor_minimap != minimap && st.editor_word_wrap == wrap);
    key(ui, st, "P", true, true);
    type_ascii(ui, st, "view: toggle word wrap");
    key(ui, st, "Return");
    key(ui, st, "Escape");
    render_frame(ui, st, dl, 130);
    assert(!st.quick_open_visible && !st.qp_confirm_req && st.editor_word_wrap == wrap && st.active_input == app_controller::INPUT_EDITOR);
    key(ui, st, "P", false, true);
    type_ascii(ui, st, ":2");
    key(ui, st, "Return");
    assert(st.editor_buf.cursor_line == 1 && !st.quick_open_visible);
    st.outline_symbols.clear();
    var sym = ide_state::OutlineSymbol { line: 0, kind: ide_state::SYM_FN, .. };
    sym.name.append("function_one");
    st.outline_symbols.push(sym);
    key(ui, st, "P", false, true);
    type_ascii(ui, st, "@one");
    key(ui, st, "Return");
    render_frame(ui, st, dl, 140);
    assert(st.editor_buf.cursor_line == 0 && !st.quick_open_visible);
    write_stdout("PASS keyboard palette filters, selects, executes, cancels pending Return and navigates lines and symbols\n");
}

fn test_view_actions(ui: kui_ui::Ui&, st: app_controller::AppState&) {
    var dl = kui_ui::DrawList { .. };
    context_menu::execute_action(st, 21, 151);
    assert(st.ide_sidebar && st.ide_nav == kense_workspace::IDE_NAV_SEARCH && st.active_input == app_controller::INPUT_IDE_SEARCH);
    context_menu::execute_action(st, 20, 152);
    assert(st.ide_nav == kense_workspace::IDE_NAV_EXPLORER && st.active_input == app_controller::INPUT_EDITOR);
    st.active_input = app_controller::INPUT_TERMINAL;
    context_menu::execute_action(st, 30, 153);
    assert(!st.ide_sidebar && st.active_input == app_controller::INPUT_TERMINAL);
    st.active_input = app_controller::INPUT_EDITOR;
    key(ui, st, "P", false, true);
    type_ascii(ui, st, "view testing");
    key(ui, st, "Return");
    render_frame(ui, st, dl, 160);
    assert(st.ide_sidebar && st.ide_nav == kense_workspace::IDE_NAV_TESTING && !st.quick_open_visible);
    key(ui, st, "P", false, true);
    type_ascii(ui, st, "view output");
    key(ui, st, "Return");
    render_frame(ui, st, dl, 170);
    assert(st.ide_bottom_panel && st.ide_bottom_tab == app_controller::BOTTOM_TAB_OUTPUT);
    assert(st.ide_sidebar && st.ide_nav == kense_workspace::IDE_NAV_TESTING);
    app_controller::open_quick_pick(st, ide_state::QP_CUSTOMIZE_LAYOUT, "save editing");
    key(ui, st, "Return");
    render_frame(ui, st, dl, 180);
    assert(st.named_layouts.len == 1 && !st.quick_open_visible);
    st.ide_sidebar = false;
    app_controller::open_quick_pick(st, ide_state::QP_CUSTOMIZE_LAYOUT, "editing");
    key(ui, st, "Return");
    render_frame(ui, st, dl, 190);
    assert(st.ide_sidebar && !st.ide_right_panel && !st.quick_open_visible);
    write_stdout("PASS context actions, primary and bottom view picker, named layout save and apply\n");
}

fn test_command_bindings(ui: kui_ui::Ui&, st: app_controller::AppState&) {
    var dl = kui_ui::DrawList { .. };
    let initial = st.dark;
    app_controller::set_keybinding_override(st, ide_state::KCMD_TOGGLE_THEME, "Shift+Cmd+Y", 200);
    key(ui, st, "T", true, true);
    assert(st.dark == initial);
    key(ui, st, "P", true, true);
    type_ascii(ui, st, "toggle light");
    render_frame(ui, st, dl, 210);
    assert(kui_ui::drawlist_has_text(dl, "Preferences: Toggle Light / Dark Theme"));
    assert(kui_ui::drawlist_has_text(dl, "Y"));
    key(ui, st, "Return");
    render_frame(ui, st, dl, 220);
    assert(st.dark != initial && !st.quick_open_visible);
    key(ui, st, "Y", true, true);
    assert(st.dark == initial);
    key(ui, st, "P", true, true);
    type_ascii(ui, st, "run k check");
    render_frame(ui, st, dl, 230);
    assert(kui_ui::drawlist_has_text(dl, "K: Run k check on Active File") && !kui_ui::drawlist_has_text(dl, "F5"));
    key(ui, st, "Escape");
    var empty = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(empty, false, false);
    app_controller::enter_workspace(empty);
    key(ui, empty, "P", true, true);
    type_ascii(ui, empty, "save active file");
    key(ui, empty, "Return");
    render_frame(ui, empty, dl, 240);
    assert(empty.quick_open_visible && !empty.qp_confirm_req && !kui_ui::drawlist_has_text(dl, "File: Save Active File"));
    key(ui, empty, "Escape");
    assert(!empty.quick_open_visible);
    write_stdout("PASS command filtering, disabled file context, live keycap, override suppression and command dispatch\n");
}

fn chord(ui: kui_ui::Ui&, st: app_controller::AppState&, name: const u8[:], shift: bool = false,
         alt: bool = false, primary: bool = true) {
    let mac = platform_adapter::is_macos();
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, shift: shift, ctrl: primary && !mac,
        alt: alt, meta: primary && mac, .. }, name);
    app_controller::handle_keyboard(st, ui, 400);
    ui.clear_events();
}

fn test_idea(ui: kui_ui::Ui&, dir: const u8[:]) {
    let mac = platform_adapter::is_macos();
    let path = str(dir, "/navigation.k");
    assert(os::write_file_atomic(path, "fn target() {}\nfn invoke() { target(); }"));
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(st.idea_keymap);
    assert(app_controller::open_folder_path(st, dir, 10, false));
    app_controller::enter_workspace(st);
    app_controller::open_file_by_full_path(st, path, "navigation.k");
    st.active_input = app_controller::INPUT_EDITOR;
    chord(ui, st, "A", true);
    assert(st.quick_open_visible && st.quick_search[..] == ">");
    key(ui, st, "Escape");
    chord(ui, st, if mac { "O" } else { "N" }, true);
    assert(st.quick_open_visible && st.quick_search.len == 0);
    key(ui, st, "Escape");
    for i in 2 {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, shift: true, .. }, "Left Shift");
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyUp, .. }, "Left Shift");
        app_controller::handle_keyboard(st, ui, 500 + i * 180);
        ui.clear_events();
        assert(st.quick_open_visible == (i == 1));
    }
    key(ui, st, "Escape");
    chord(ui, st, "R");
    assert(st.find_open && st.find_replace_open);
    key(ui, st, "Escape");
    let side = st.ide_sidebar;
    st.editor_buf.cursor_line = 1;
    st.editor_buf.cursor_col = 16;
    chord(ui, st, "B");
    assert(st.editor_buf.cursor_line == 0 && st.ide_sidebar == side);
    chord(ui, st, "Down", true, true, false);
    assert(st.editor_buf.cursor_line == 1 && st.editor_buf.lines[1].text[..] == "fn target() {}");
    chord(ui, st, "Up", true, true, false);
    assert(st.editor_buf.cursor_line == 0 && st.editor_buf.lines[0].text[..] == "fn target() {}");
    chord(ui, st, "D");
    assert(st.editor_buf.lines.len == 3 && st.editor_buf.lines[1].text[..] == "fn target() {}");
    chord(ui, st, if mac { "Backspace" } else { "Y" });
    assert(st.editor_buf.lines.len == 2 && st.editor_buf.lines[1].text[..] == "fn invoke() { target(); }");
    chord(ui, st, "1", false, !mac, mac);
    assert(st.ide_sidebar != side);
    app_controller::set_keymap(st, false);
    chord(ui, st, "B");
    assert(st.ide_sidebar == side);
    app_controller::set_keymap(st, true);
    app_controller::set_keybinding_override(st, ide_state::KCMD_CMD_PALETTE, if mac { "Cmd+Alt+M" } else { "Ctrl+Alt+M" }, 900);
    chord(ui, st, "A", true);
    assert(!st.quick_open_visible && !st.editor_buf.has_sel);
    chord(ui, st, "M", false, true);
    assert(st.quick_open_visible && st.quick_search[..] == ">");
    key(ui, st, "Escape");
    st.active_input = app_controller::INPUT_EDITOR;
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 0;
    key(ui, st, "Return");
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 0;
    app_controller::change_preference(st, preferences::BRACKET_PAIRS, false, 902);
    type_ascii(ui, st, "(");
    assert(st.editor_buf.lines[0].text[..] == "(");
    type_ascii(ui, st, "\"");
    assert(st.editor_buf.lines[0].text[..] == "(\"\"");
    app_controller::change_preference(st, preferences::DELETE_PAIRS, false, 903);
    key(ui, st, "Backspace");
    assert(st.editor_buf.lines[0].text[..] == "(\"");
    app_controller::change_preference(st, preferences::INSERT_SPACES, false, 904);
    app_controller::change_preference(st, preferences::SKIP_CLOSING, false, 905);
    app_controller::change_preference(st, preferences::QUOTE_PAIRS, false, 906);
    type_ascii(ui, st, "\"");
    assert(st.editor_buf.lines[0].text[..] == "(\"\"");
    key(ui, st, "End");
    type_ascii(ui, st, "{");
    key(ui, st, "Return");
    assert(st.editor_buf.lines[1].text[..] == "\t");
    key(ui, st, "Tab");
    assert(st.editor_buf.lines[1].text[..] == "\t\t");
    app_controller::change_preference(st, preferences::AUTO_INDENT, false, 907);
    key(ui, st, "Return");
    assert(st.editor_buf.lines[2].text.len == 0);
    let lang = app_controller::document_language(st, st.active_file_idx, false);
    assert(lang == "k");
    st.applied_editor.languages.count = 1;
    st.applied_editor.languages.rules[0].language.append("k");
    st.applied_editor.languages.rules[0].tab_size = 2;
    st.applied_editor.languages.rules[0].insert_spaces = 1;
    st.applied_editor.languages.rules[0].bracket_pairs = 1;
    key(ui, st, "Tab");
    type_ascii(ui, st, "(");
    assert(st.editor_buf.lines[2].text[..] == "  ()" && !st.insert_spaces && !st.bracket_pairs);
    write_stdout("PASS document language overrides indentation and pairs without changing the base profile\n");
    write_stdout("PASS keyboard dispatch respects pair, delete, overtype, hard tab and indentation preferences\n");
    write_stdout("PASS IDEA file, actions, double Shift, replace, definition, move, duplicate, delete, preset and custom binding\n");
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-keyboard-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    assert(os::write_file_atomic(str(dir[..], "/main.k"), "demo"));
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir[..], 1));
    app_controller::enter_workspace(st);
    st.active_input = app_controller::INPUT_EDITOR;
    text_buffer::move_line_edge(st.editor_buf, true, false);
    test_stops(ui, st, dir[..]);
    test_picker(ui, st);
    test_view_actions(ui, st);
    test_command_bindings(ui, st);
    test_idea(ui, dir[..]);
}
