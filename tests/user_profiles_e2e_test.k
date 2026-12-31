import std;
import os;
import kui;
import gfx;
import time;
import kgpui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.open_vsx;
import kstudio.src.infrastructure.user_profiles;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.exthost_bridge;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_view;

var stamp: i64 = 100;

fn frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    stamp += 40;
    if ui.events.len > 0 { kui_ui::dispatch_events(ui); }
    kense_motion::begin_frame(stamp, true);
    ui.begin_frame(1600.0, 930.0, 1.0);
    app_controller::handle_keyboard(st, ui, stamp);
    let root = ide_view::render_ide(ui, st, stamp);
    kui_ui::finish_frame(ui, dl, root.idx);
    ui.clear_events();
}


fn click(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, id: u64) {
    let b = ui.bounds_of(id);
    assert(b.size.width > 0.0 && b.size.height > 0.0);
    let x = b.origin.x + b.size.width * 0.5;
    let y = b.origin.y + b.size.height * 0.5;
    assert(x > 0.0 && x < 1600.0 && y > 0.0 && y < 930.0);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    frame(ui, st, dl);
    frame(ui, st, dl);
}



fn key(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, name: const u8[:], palette: bool = false) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, shift: palette, meta: palette, .. }, name);
    frame(ui, st, dl);
}

fn rendered(dl: const kui_ui::DrawList&, label: const u8[:]) -> bool {
    for cmd in dl.texts { if dl.text_slice(cmd) == label { return true; } }
    return false;
}

fn type_text(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, value: const u8[:]) {
    for i in value.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: value[i], .. }, "");
    }
    frame(ui, st, dl);
}

fn picker(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    key(ui, st, dl, "P", true);
    type_text(ui, st, dl, "switch profile");
    key(ui, st, dl, "Return");
    frame(ui, st, dl);
    assert(st.quick_open_visible && st.qp_mode == ide_state::QP_PROFILES);
}

fn settle(st: app_controller::AppState&) {
    for _ in 1000 {
        let _ = app_controller::poll_workers(st, stamp);
        if !st.ws_git_busy && !st.k_tool_running { return; }
        stdio_proc::sleep_ms(10);
    }
    assert(false);
}

fn choose(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, name: const u8[:]) {
    picker(ui, st, dl);
    type_text(ui, st, dl, name);
    key(ui, st, dl, "Return");
    frame(ui, st, dl);
    assert(st.qp_mode == ide_state::QP_PROFILE_SWITCH && st.profile_target.name[..] == name);
    key(ui, st, dl, "Return");
}

fn session(root: const u8[:], phase: const u8[:]) {
    var base: u8[>..] = [];
    assert(env("KSTUDIO_DATA_DIR", base) && base.len > 0);
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    stamp += (gfx::time() * 1000.0) as! i64;
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, auto_update_disabled: true, .. };
    app_controller::init_app(st, false, true);
    defer {
        let start = time::monotonic_ns();
        app_controller::shutdown_app(st);
        assert(!st.workers.started);
        print("Session shutdown ms ", (time::monotonic_ns() - start) / 1000000);
    };
    app_controller::enter_workspace(st);
    assert(!st.ide_right_panel && st.mode == kense_workspace::MODE_IDE && st.workers.started);
    let main_path = str(root, "/main.k");
    if phase == "create" {
        assert(st.data_dir[..] == base[..] && st.profile.id.len == 0);
        assert(kense_storage::set_workspace_trusted(root, true));
        assert(app_controller::open_folder_path(st, root, stamp));
        app_controller::open_file_by_full_path(st, main_path, "main.k");
        st.active_input = app_controller::INPUT_EDITOR;
        app_controller::set_keybinding_override(st, 10, "Ctrl+Alt+K", stamp);
        st.editor_font_size = 18;
        st.prefs_dirty = true;
        frame(ui, st, dl);
        frame(ui, st, dl);
        click(ui, st, dl, kui_ui::eid_hash("kense-ide-manage"));
        click(ui, st, dl, kui_ui::eid_hash("kstudio-manage-profiles"));
        assert(st.manage_menu_open && !st.quick_open_visible && rendered(dl, "Create Profile..."));
        click(ui, st, dl, kui_ui::eid_hash("kstudio-choice-1"));
        assert(st.qp_mode == ide_state::QP_PROFILE_CREATE);
        type_text(ui, st, dl, "Focus");
        key(ui, st, dl, "Return");
        frame(ui, st, dl);
        assert(st.qp_mode == ide_state::QP_PROFILE_SWITCH && rendered(dl, "Focus"));
        key(ui, st, dl, "Escape");
        assert(!st.profile_switch);
        st.active_input = app_controller::INPUT_EDITOR;
        type_text(ui, st, dl, "x");
        assert(app_controller::file_dirty(st, st.active_file_idx));
        choose(ui, st, dl, "Focus");
        assert(find(st.toast_text[..], "Save unsaved") >= 0);
        assert(!st.profile_switch && app_controller::file_dirty(st, st.active_file_idx));
        assert(app_controller::save_active_file(st, stamp));
        settle(st);
        st.test_running = true;
        choose(ui, st, dl, "Focus");
        assert(!st.profile_switch);
        assert(find(st.toast_text[..], "Stop running") >= 0);
        st.test_running = false;
        app_controller::flush_prefs_if_dirty(st, false);
        let original_dir = st.data_dir;
        let invalid = str(base[..], "/file-not-dir");
        assert(os::write_file_atomic(invalid, "unchanged"));
        st.data_dir.clear();
        st.data_dir.append(invalid);
        choose(ui, st, dl, "Focus");
        assert(!st.profile_switch && find(st.toast_text[..], "Cannot save the current workspace") >= 0);
        assert(!os::file_exists(str(base[..], "/profiles/current")));
        st.data_dir = original_dir;
        picker(ui, st, dl);
        type_text(ui, st, dl, "Focus");
        key(ui, st, dl, "Return");
        let slot = st.profile_target.id;
        var renamed = user_profiles::Profile { .. };
        assert(user_profiles::write_name(base[..], slot[..], "Other", renamed));
        key(ui, st, dl, "Return");
        assert(!st.profile_switch && find(st.toast_text[..], "Profile changed") >= 0);
        assert(user_profiles::write_name(base[..], slot[..], "Focus", renamed));
        print("PASS workspace write failure and stale rename preserve current profile");
        choose(ui, st, dl, "Focus");
        if !st.profile_switch { print("switch failure ", st.toast_text[..], " terminals ", st.term_sessions.len, " git ", st.ws_git_busy); }
        assert(st.profile_switch && kense_storage::is_workspace_trusted(root));
        print("PASS manage menu, create, cancel, dirty editor and task guards, save and switch");
        return;
    }
    if phase == "fresh" {
        assert(st.profile.name[..] == "Focus" && st.data_dir[..] != base[..]);
        assert(!st.folder_open && !st.workspace_trusted && !kense_storage::is_workspace_trusted(root));
        assert(st.keybinding_overrides.len == 0 && st.editor_font_size != 18);
        var ext: u8[>..] = [];
        open_vsx::extensions_root_dir(ext);
        assert(ext[..] == str(st.data_dir[..], "/extensions"));
        assert(app_controller::open_folder_path(st, root, stamp));
        assert(!st.workspace_trusted);
        app_controller::set_keybinding_override(st, 11, "Ctrl+Alt+J", stamp);
        st.editor_font_size = 16;
        st.prefs_dirty = true;
        frame(ui, st, dl);
        frame(ui, st, dl);
        picker(ui, st, dl);
        type_text(ui, st, dl, "rename");
        key(ui, st, dl, "Return");
        assert(st.qp_mode == ide_state::QP_PROFILE_RENAME);
        let original = st.profile.id;
        type_text(ui, st, dl, "Writing");
        key(ui, st, dl, "Return");
        frame(ui, st, dl);
        assert(st.profile.id[..] == original[..] && st.profile.name[..] == "Writing" && rendered(dl, "Writing"));
        key(ui, st, dl, "Escape");
        print("PASS same-process reload after worker shutdown isolates files, shortcuts, extensions and trust, rename keeps ID");
        return;
    }
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(st.folder_open && st.folder_path[..] == root && st.active_file_idx >= 0);
    if phase == "restart" {
        assert(st.profile.name[..] == "Writing" && !st.workspace_trusted && st.editor_font_size == 16);
        assert(st.keybinding_overrides.len == 1 && st.keybinding_overrides[0].cmd_id == 11);
        settle(st);
        choose(ui, st, dl, "Default");
        assert(st.profile_switch);
        print("PASS independent restart restores named profile workspace, preferences and shortcuts");
        return;
    }
    assert(st.profile.id.len == 0 && st.data_dir[..] == base[..] && st.workspace_trusted && st.editor_font_size == 18);
    assert(st.keybinding_overrides.len == 1 && st.keybinding_overrides[0].cmd_id == 10);
    print("PASS original default profile restored with independent preferences, trust and shortcut");
}

fn run_phase(exe: const u8[:], phase: const u8[:], root: const u8[:]) {
    var cmd: u8[>..] = [];
    k_tools::push_arg(cmd, exe);
    k_tools::push_arg(cmd, phase);
    k_tools::push_arg(cmd, root);
    cmd.push(0);
    var out: u8[>..] = [];
    var rc: i32 = -1;
    let ok = k_tools::run_capture(cmd[..], ".", 60000, 8192, out, rc);
    write_stdout(out[..]);
    assert(ok && rc == 0 && find(out[..], "PASS") >= 0);
}

fn main() {
    let argv = args();
    if argv.len == 3 {
        session(argv[2], argv[1]);
        if argv[1] == "create" { session(argv[2], "fresh"); }
        return;
    }
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-profile-workspace-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    assert(os::write_file_atomic(str(root[..], "/main.k"), "fn main() {}\n"));
    run_phase(argv[0], "create", root[..]);
    run_phase(argv[0], "restart", root[..]);
    run_phase(argv[0], "default", root[..]);
}
