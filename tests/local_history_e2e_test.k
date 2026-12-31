import std;
import os;
import kui;
import gfx;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.infrastructure.local_history;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.platform_adapter;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_view;
import kstudio.src.interfaces.context_menu;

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

fn contents(st: const app_controller::AppState&, want: const u8[:]) {
    var text: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, text);
    assert(text[..] == want);
}

fn prepare(root: const u8[:]) {
    let a = str(root, "/a");
    let b = str(root, "/b");
    assert(os::make_dir(a) && os::make_dir(b));
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    app_controller::enter_workspace(st);
    assert(app_controller::open_folder_path(st, a, 0, false));
    assert(app_controller::add_workspace_root(st, b));
    st.editor_format_on_save = false;
    st.timeline_expanded = true;
    let left = str(a, "/note.txt");
    let right = str(b, "/note.txt");
    assert(os::write_file_atomic(left, "中文\r\nfirst\r\n") && os::write_file_atomic(right, "second"));
    app_controller::open_file_by_full_path(st, left, "note.txt");
    text_buffer::insert_codepoint(st.editor_buf, 'A');
    app_controller::mark_active_editor_dirty(st);
    assert(app_controller::save_active_file(st, 1));
    assert(st.local_versions.len == 1);
    assert(app_controller::save_active_file(st, 2) && st.local_versions.len == 1);
    app_controller::open_file_by_full_path(st, right, "note.txt");
    assert(st.local_versions.len == 0);
    text_buffer::insert_codepoint(st.editor_buf, 'B');
    app_controller::mark_active_editor_dirty(st);
    assert(app_controller::save_all_files(st, 3) == 1 && st.local_versions.len == 1);
    var bytes: u8[>..] = [];
    assert(local_history::read_version(st.data_dir[..], right, st.local_versions[0].name[..], bytes) && bytes[..] == "second");
    app_controller::open_file_by_full_path(st, left, "note.txt");
    assert(st.open_files.len == 2 && st.local_versions.len == 1);
    st.prefs_dirty = true;
    app_controller::shutdown_app(st);
    print("PASS two roots, same name, Save, Save All, unchanged save and no Git\n");
}

fn restore(root: const u8[:]) {
    let path = str(root, "/a/note.txt");
    var st = app_controller::AppState { reduced_motion: true, .. };
    app_controller::init_app(st, false, true);
    app_controller::enter_workspace(st);
    st.auto_save = false;
    st.editor_format_on_save = false;
    st.ide_sidebar = true;
    st.ide_nav = kense_workspace::IDE_NAV_EXPLORER;
    assert(st.workspace_roots.len == 2 && st.open_files.len == 2);
    assert(st.open_files[st.active_file_idx].full_path[..] == path);
    contents(st, "A中文\r\nfirst\r\n");
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_hash("kense-ide-timeline"));
    assert(st.timeline_expanded && st.local_versions.len == 1);
    context_menu::execute_action(st, 112, 251);
    assert(!st.timeline_expanded && st.local_versions.len == 0);
    context_menu::execute_action(st, 112, 252);
    assert(st.timeline_expanded && st.local_versions.len == 1);
    let row = kui_ui::eid_hash(st.local_versions[0].name[..]);
    click(ui, st, dl, row);
    assert(st.dialog_kind == ide_state::DIALOG_LOCAL_HISTORY);
    click(ui, st, dl, kui_ui::eid_hash("kstudio-dlg-cancel"));
    assert(st.dialog_kind == ide_state::DIALOG_NONE && !st.editor_buf.dirty);
    click(ui, st, dl, row);
    click(ui, st, dl, kui_ui::eid_hash("kstudio-dlg-ok"));
    assert(st.editor_buf.dirty && st.open_files[st.active_file_idx].dirty);
    contents(st, "中文\r\nfirst\r\n");
    var disk: u8[>..] = [];
    assert(os::read_file(path, disk) && disk[..] == "A中文\r\nfirst\r\n");
    app_controller::request_history_restore(st, 0, 500);
    assert(st.dialog_kind == ide_state::DIALOG_NONE);
    assert(text_buffer::undo(st.editor_buf));
    contents(st, "A中文\r\nfirst\r\n");
    assert(text_buffer::redo(st.editor_buf));
    contents(st, "中文\r\nfirst\r\n");
    app_controller::mark_active_editor_dirty(st);
    assert(app_controller::save_active_file(st, 501));
    assert(st.local_versions.len == 2);
    print("PASS independent restart, timeline clicks, cancel, restore, dirty guard, CRLF, UTF-8, undo and redo\n");
    app_controller::request_history_restore(st, 0, 502);
    assert(st.dialog_kind == ide_state::DIALOG_LOCAL_HISTORY);
    assert(os::write_file_atomic(path, "external"));
    app_controller::execute_confirm_dialog(st, true, 503);
    assert(!st.editor_buf.dirty && st.dialog_kind == ide_state::DIALOG_NONE);
    contents(st, "中文\r\nfirst\r\n");
    assert(!app_controller::save_active_file(st, 504));
    app_controller::refresh_local_history(st);
    assert(st.local_versions.len == 2);
    disk.clear();
    assert(os::read_file(path, disk) && disk[..] == "external");
    let right = str(root, "/b/note.txt");
    app_controller::open_file_by_full_path(st, right, "note.txt");
    let history = str(st.data_dir[..], "/local-history");
    assert(chmod(history, 493));
    text_buffer::insert_codepoint(st.editor_buf, '!');
    app_controller::mark_active_editor_dirty(st);
    let saved = app_controller::save_active_file(st, 505);
    assert(chmod(history, 448));
    assert(saved && !st.editor_buf.dirty && find(st.toast_text[..], "local history unavailable") >= 0);
    disk.clear();
    assert(os::read_file(right, disk) && find(disk[..], "!") >= 0);
    app_controller::shutdown_app(st);
    print("PASS non-private history directory refused, save succeeded with warning\n");
    print("PASS external edits prevent stale restoration and failed saves create no versions\n");
}

fn main() {
    let argv = args();
    if argv.len == 3 {
        if argv[1] == "--record" { prepare(argv[2]); } else { restore(argv[2]); }
        return;
    }
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-local-history-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    run_phase(argv[0], "--record", root[..]);
    run_phase(argv[0], "--restore", root[..]);
}
