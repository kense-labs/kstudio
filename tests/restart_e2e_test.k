import std;
import os;
import kui;
import gfx;
import kstudio from "..";
import kstudio.src.domain.release_info;
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.window_lifecycle;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.platform_adapter;
import kstudio.src.infrastructure.stdio_proc;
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



fn replacement(root: const u8[:]) {
    let ready = str(root, "/started");
    let ack = str(root, "/parent-returned");
    assert(os::write_file_atomic(ready, "ready"));
    for _ in 400 {
        if os::file_exists(ack) { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(os::file_exists(ack));
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, true);
    assert(st.mode == kense_workspace::MODE_IDE && !st.ide_right_panel);
    assert(st.folder_path[..] == root && st.open_files.len == 1);
    assert(st.open_files[0].full_path[..] == str(root, "/source.txt"));
    assert(st.editor_buf.cursor_line == 1 && st.editor_buf.cursor_col == 3);
    assert(st.ide_sidebar_w == 277 && !st.status_bar_visible);
    app_controller::shutdown_app(st);
    assert(os::write_file_atomic(str(root, "/restored"), "ok"));
}

fn main() {
    var child_root: u8[>..] = [];
    if env("KSTUDIO_TEST_REPLACEMENT", child_root) && child_root.len > 0 {
        replacement(child_root[..]);
        return;
    }
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-restart-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    var st = app_controller::AppState { reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    st.auto_update_disabled = false;
    st.auto_check_updates = false;
    st.zh = false;
    let file = str(root[..], "/source.txt");
    assert(os::write_file_atomic(file, "first\nsecond\n"));
    assert(app_controller::open_folder_path(st, root[..], 0));
    app_controller::enter_workspace(st);
    let argv = args();
    var exe: u8[>..] = [];
    assert(realpath(argv[0], exe));
    assert(setenv("KSTUDIO_INSTALL_TARGET", exe[..]));
    assert(setenv("KSTUDIO_TEST_REPLACEMENT", root[..]));
    st.update_installed.append(exe[..]);
    st.update_state = release_info::UPD_READY_RESTART;
    st.update_popover_open = true;
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    let button = kui_ui::eid_hash("kense-upd-restart");
    assert(!app_controller::advance_restart(st, false, false, 10000));
    st.test_running = true;
    assert(!app_controller::relaunch_after_update(st, stamp) && !st.restart_pending);
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(kui_ui::drawlist_has_text(dl, "Restart When Idle"));
    click(ui, st, dl, button);
    assert(st.restart_pending && !st.quit_confirmed && !ui.quit_requested);
    assert(kui_ui::drawlist_has_text(dl, "Cancel Restart"));
    click(ui, st, dl, button);
    assert(!st.restart_pending && st.restart_child < 0);
    click(ui, st, dl, button);
    assert(st.restart_pending);
    st.update_seq += 1;
    assert(!app_controller::advance_restart(st, false, false, 1000) && !st.restart_pending);
    click(ui, st, dl, button);
    st.editor_buf.dirty = true;
    assert(!app_controller::advance_restart(st, false, false, 1001));
    assert(!st.restart_pending && st.editor_buf.dirty && st.restart_child < 0);
    st.editor_buf.dirty = false;
    st.test_running = false;
    st.restart_idle_offered = false;
    st.dialog_kind = ide_state::DIALOG_CLOSE_DIRTY;
    assert(!app_controller::relaunch_after_update(st, 1002) && !st.restart_pending);
    st.dialog_kind = ide_state::DIALOG_NONE;
    st.update_installed.clear();
    st.update_installed.append(str(root[..], "/missing"));
    assert(!app_controller::relaunch_after_update(st, 1100));
    assert(!st.quit_confirmed && st.restart_child < 0);
    st.update_installed.clear();
    st.update_installed.append(exe[..]);
    let data = st.data_dir;
    st.data_dir.clear();
    st.data_dir.append(file);
    assert(!app_controller::relaunch_after_update(st, 1110) && st.prefs_dirty && !st.quit_confirmed);
    st.data_dir = data;
    let ws = str(data[..], "/workspace_state.json");
    assert(os::delete_file(ws) && os::make_dir(ws));
    assert(!app_controller::relaunch_after_update(st, 1120) && st.workspace_dirty && !st.quit_confirmed);
    assert(os::delete_dir(ws));
    assert(!os::file_exists(str(root[..], "/started")));
    print("PASS KUI opt-in, cancel, stale update, dirty and modal guards, launch and persistence failures\n");
    assert(app_controller::open_new_terminal(st, 1200));
    assert(st.term_sessions.len == 1 && st.term_sessions[0].alive);
    st.update_popover_open = true;
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, button);
    assert(st.restart_pending && !st.quit_confirmed);
    assert(!app_controller::advance_restart(st, false, false, 11000));
    app_controller::close_terminal_at(st, 0);
    assert(!app_controller::advance_restart(st, false, false, 12000));
    assert(!app_controller::advance_restart(st, false, true, 16999));
    assert(!app_controller::advance_restart(st, false, false, 17000));
    assert(!app_controller::advance_restart(st, false, false, 21999));
    assert(st.restart_pending && st.restart_child < 0);
    st.ide_sidebar_w = 277;
    st.status_bar_visible = false;
    st.editor_buf.cursor_line = 1;
    st.editor_buf.cursor_col = 3;
    st.workspace_prefs_dirty = true;
    assert(app_controller::advance_restart(st, false, false, 22000));
    assert(!st.restart_pending && st.quit_confirmed && st.restart_child >= 0);
    assert(!app_controller::relaunch_after_update(st, 23000));
    let id = st.restart_child as! u64;
    app_controller::shutdown_app(st);
    assert(os::write_file_atomic(str(root[..], "/parent-returned"), "done"));
    let rc = wait(id);
    child_close(id);
    assert(rc == 0 && os::file_exists(str(root[..], "/restored")));
    print("PASS live PTY deferral, input resets timer, nonblocking replacement, workspace and caret restored in child\n");
}
