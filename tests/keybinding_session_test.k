import std;
import os;
import kui;
import kstudio from "..";
import kstudio.src.domain.preferences;
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.k_tools;

fn press(st: app_controller::AppState&, ui: kui_ui::Ui&, key: const u8[:]) {
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, ctrl: true, alt: true, .. }, key);
    app_controller::handle_keyboard(st, ui, 500);
    ui.clear_events();
}

fn record(st: app_controller::AppState&, ui: kui_ui::Ui&) {
    app_controller::init_app(st, false, false);
    app_controller::enter_workspace(st);
    assert(st.theme_mode == ide_state::THEME_SYSTEM && st.ui_scale_percent == 100 && st.idea_keymap);
    app_controller::sync_system_theme(st, true);
    assert(st.dark);
    app_controller::change_theme(st, ide_state::THEME_LIGHT);
    app_controller::set_ui_scale(st, 120);
    app_controller::set_keymap(st, false);
    st.show_open_editors = !false;
    st.notif_dnd = !false;
    st.sb_show_branch = !true;
    st.sb_show_problems = !true;
    st.sb_show_run = !true;
    st.sb_show_indent = !true;
    st.sb_show_encoding = !true;
    st.sb_show_eol = !true;
    st.sb_show_lang = !true;
    st.auto_save = true;
    st.auto_save_delay_ms = 2000;
    st.hover_delay_ms = 125;
    st.terminal_font_size = 19;
    for id in preferences::COUNT {
        app_controller::change_preference(st, id, !preferences::default_on(id), 100);
    }
    assert(app_controller::write_dirty_preferences(st, false));
    st.kb_recording_id = ide_state::KCMD_TOGGLE_SIDEBAR;
    press(st, ui, "K");
    assert(app_controller::lookup_keybinding(st, ide_state::KCMD_TOGGLE_SIDEBAR, "") == "Ctrl+Alt+K");
    let side = st.ide_sidebar;
    press(st, ui, "k");
    assert(st.ide_sidebar != side);
    st.kb_recording_id = ide_state::KCMD_TOGGLE_PANEL;
    press(st, ui, "k");
    assert(find(st.toast_text[..], "Shortcut conflict warning") >= 0);
    assert(st.keybinding_overrides.len == 1 && !app_controller::is_cmd_overridden(st, ide_state::KCMD_TOGGLE_SIDEBAR));
    assert(app_controller::lookup_keybinding(st, ide_state::KCMD_TOGGLE_PANEL, "") == "Ctrl+Alt+k");
    st.kb_recording_id = ide_state::KCMD_TOGGLE_PANEL;
    press(st, ui, "Escape");
    assert(st.kb_recording_id == -1 && st.keybinding_overrides.len == 1);
    write_stdout("PASS recorder, immediate dispatch, reassignment warning, old command release and Escape\n");
}

fn restart(ui: kui_ui::Ui&) {
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    app_controller::enter_workspace(st);
    assert(st.keybinding_overrides.len == 1);
    app_controller::sync_system_theme(st, true);
    assert(!st.dark && st.theme_mode == ide_state::THEME_LIGHT && st.ui_scale_percent == 120 && !st.idea_keymap);
    assert(st.show_open_editors != false);
    assert(st.notif_dnd != false);
    assert(st.sb_show_branch != true);
    assert(st.sb_show_problems != true);
    assert(st.sb_show_run != true);
    assert(st.sb_show_indent != true);
    assert(st.sb_show_encoding != true);
    assert(st.sb_show_eol != true);
    assert(st.sb_show_lang != true);
    for id in preferences::COUNT {
        assert(app_controller::preference(st, id) != preferences::default_on(id));
    }
    write_stdout("PASS profile switches restored in a second process\n");
    assert(st.hover_delay_ms == 125 && st.terminal_font_size == 19);
    assert(st.auto_save && st.auto_save_delay_ms == 2000);
    write_stdout("PASS fixed light, zoom, keymap and auto save restored in new process\n");
    let side = st.ide_sidebar;
    let panel = st.ide_bottom_panel;
    press(st, ui, "K");
    assert(st.ide_sidebar == side && st.ide_bottom_panel != panel);
    st.dialog_kind = ide_state::DIALOG_CLOSE_DIRTY;
    press(st, ui, "K");
    assert(st.dialog_kind == ide_state::DIALOG_CLOSE_DIRTY && st.ide_bottom_panel != panel);
    st.dialog_kind = ide_state::DIALOG_NONE;
    press(st, ui, "K");
    assert(st.ide_bottom_panel == panel);
    let original = st.data_dir;
    let invalid = str(original[..], "/not-a-directory");
    assert(os::write_file_atomic(invalid, "keep"));
    st.data_dir.clear();
    st.data_dir.append(invalid);
    st.kb_recording_id = ide_state::KCMD_TOGGLE_SIDEBAR;
    press(st, ui, "K");
    assert(st.toast_text[..] == "Could not save shortcut");
    assert(st.keybinding_overrides.len == 1 && st.keybinding_overrides[0].cmd_id == ide_state::KCMD_TOGGLE_PANEL);
    var saved: kense_storage::KeybindingOverride[>..] = [];
    assert(kense_storage::load_keybindings(original[..], saved) && saved.len == 1 && saved[0].cmd_id == ide_state::KCMD_TOGGLE_PANEL);
    write_stdout("PASS fresh IDE state reloads the winner, blocks modal shortcuts and keeps binding on failed save\n");
}

fn main() {
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    let argv = args();
    if argv.len == 2 && argv[1] == "--restart" {
        restart(ui);
        return;
    }
    var st = app_controller::AppState { .. };
    record(st, ui);
    // A second process must load the saved binding without inheriting
    // process-local IDE state. Both runs use the same disposable profile.
    var cmd: u8[>..] = [];
    k_tools::push_arg(cmd, argv[0]);
    k_tools::push_arg(cmd, "--restart");
    cmd.push(0);
    var log: u8[>..] = [];
    var rc: i32 = -1;
    let completed = k_tools::run_capture(cmd[..], ".", 60000, 8192, log, rc);
    write_stdout(log[..]);
    assert(completed && rc == 0 && find(log[..], "PASS fresh IDE state") >= 0);
    app_controller::set_keymap(st, true);
    app_controller::set_keybinding_override(st, ide_state::KCMD_TOGGLE_PANEL, "cmd+b", 700);
    assert(find(st.toast_text[..], "Shortcut conflict warning") >= 0);
    let side = st.ide_sidebar;
    let bottom = st.ide_bottom_panel;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, meta: true, .. }, "B");
    app_controller::handle_keyboard(st, ui, 800);
    ui.clear_events();
    assert(st.ide_sidebar == side && st.ide_bottom_panel != bottom);
    app_controller::set_keybinding_override(st, ide_state::KCMD_TOGGLE_PANEL, "Ctrl+ctrl+B", 810);
    assert(st.toast_text[..] == "Invalid shortcut");
    assert(st.keybinding_overrides.len == 1 && st.keybinding_overrides[0].key_str[..] == "cmd+b");
    write_stdout("PASS default conflict, case-insensitive dispatch and invalid duplicate rejected\n");
    write_stdout("PASS independent IDE process restored the saved override\n");
}
