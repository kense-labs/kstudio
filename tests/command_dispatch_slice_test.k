// Focused P3 command dispatch acceptance for the pure-K IDE command registry.
import std;
import os;
import kui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.workspace;
import kstudio.src.domain.text_buffer;

fn disk_is(path: const u8[:], expected: const u8[:]) -> bool {
    var data: u8[>..] = [];
    return os::read_file(path, data) && data[..] == expected;
}

fn main() {
    assert(!ide_state::is_valid_kcmd(-1));
    assert(ide_state::is_valid_kcmd(ide_state::KCMD_QUICK_OPEN));
    assert(ide_state::is_valid_kcmd(ide_state::KCMD_TOGGLE_THEME));
    assert(!ide_state::is_valid_kcmd(ide_state::KCMD_COUNT));

    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-command-dispatch-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let path = str(root[..], "/main.k");
    assert(os::write_file_atomic(path, "let value = 1;\n"));

    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    app_controller::enter_workspace(st);
    assert(app_controller::open_folder_path(st, root[..], 1));
    app_controller::open_file_by_full_path(st, path, "main.k");
    st.active_input = app_controller::INPUT_EDITOR;

    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_QUICK_OPEN, 2));
    assert(st.quick_open_visible && st.qp_mode == ide_state::QP_FILES && st.active_input == app_controller::INPUT_QUICK_SEARCH);
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_CMD_PALETTE, 3));
    assert(st.quick_open_visible && st.quick_search[..] == ">" && st.qp_mode == ide_state::QP_FILES);
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_FIND_EDITOR, 4));
    assert(st.find_open && st.active_input == app_controller::INPUT_EDITOR_FIND && !st.quick_open_visible);
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_FIND_WORKSPACE, 5));
    assert(st.ide_nav == kense_workspace::IDE_NAV_SEARCH && st.ide_sidebar && st.active_input == app_controller::INPUT_IDE_SEARCH);

    st.active_input = app_controller::INPUT_EDITOR;
    st.find_open = false;
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 0;
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_TOGGLE_COMMENT, 6));
    assert(st.editor_buf.lines[0].text[..] == "// let value = 1;");
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_UNDO, 7));
    assert(st.editor_buf.lines[0].text[..] == "let value = 1;");
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_TOGGLE_COMMENT, 8));
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_SAVE_FILE, 9));
    assert(disk_is(path, "// let value = 1;\n"));

    let sidebar_before = st.ide_sidebar;
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_TOGGLE_SIDEBAR, 10));
    assert(st.ide_sidebar != sidebar_before);
    let panel_before = st.ide_bottom_panel;
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_TOGGLE_PANEL, 11));
    assert(st.ide_bottom_panel != panel_before);
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_SPLIT_EDITOR, 12));
    assert(st.split_editor && st.grid_group_count == 2);
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_SPLIT_EDITOR, 13));
    assert(!st.split_editor && st.grid_group_count == 1);
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_OPEN_SETTINGS, 14));
    assert(st.settings_mode != ide_state::SETTINGS_CLOSED && st.active_input == app_controller::INPUT_SETTINGS_SEARCH);
    write_stdout("PASS command registry dispatches IDE actions with bounded state transitions\n");
}
