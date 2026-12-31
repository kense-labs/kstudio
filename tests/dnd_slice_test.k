// Focused P3 drag-and-drop acceptance for the pure-K IDE file opener.
import std;
import os;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.workspace;
import kstudio.src.domain.ide_state;

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-dnd-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let file = str(root[..], "/dropped.k");
    let folder = str(root[..], "/nested");
    assert(os::write_file_atomic(file, "fn dropped() {}\n"));
    assert(os::make_dir_all(folder));
    assert(os::write_file_atomic(str(folder[..], "/inside.k"), "let inside = 1;\n"));

    var st = app_controller::AppState { mode: kense_workspace::MODE_AGENTS, headless_mode: true, .. };
    app_controller::init_app(st, false, false);
    st.zh = true;
    st.screen = kense_workspace::SCREEN_WELCOME;
    app_controller::handle_dropped_file(st, str(root[..], "/absent.k"), 0);
    assert(st.screen == kense_workspace::SCREEN_WELCOME && !st.entered_workspace);
    var long_msg: u8[>..] = [];
    long_msg.resize(159, 'x');
    long_msg.append("界");
    app_controller::push_notification(st, ide_state::NOTIF_ERROR, long_msg[..], long_msg[128..], 2, 0);
    let last = st.notif_toasts[st.notif_toasts.len - 1];
    assert(last.message.len == 159 && last.action_label.len == 31);
    assert(st.toast_text[..] == long_msg[..159] && st.notif_history[st.notif_history.len - 1].message[..] == long_msg[..159]);
    st.mode = kense_workspace::MODE_AGENTS;
    app_controller::handle_dropped_file(st, file[..], 1);
    assert(st.screen == kense_workspace::SCREEN_WORKSPACE && st.entered_workspace &&
           st.mode == kense_workspace::MODE_IDE && st.active_file_idx >= 0 &&
           st.open_files[st.active_file_idx].full_path[..] == file[..] &&
           st.active_input == app_controller::INPUT_EDITOR);
    assert(st.notif_toasts.len > 0 && st.notif_toasts[st.notif_toasts.len - 1].message[..] == "已通过拖放打开文件");

    let doc_id = st.open_files[st.active_file_idx].document_id;
    app_controller::handle_dropped_file(st, file[..], 2);
    assert(st.open_files.len == 1 && st.open_files[st.active_file_idx].document_id == doc_id);
    st.dialog_kind = ide_state::DIALOG_CLOSE_DIRTY;
    app_controller::handle_dropped_file(st, folder[..], 2);
    assert(!st.folder_open && st.dialog_kind == ide_state::DIALOG_CLOSE_DIRTY);
    st.dialog_kind = ide_state::DIALOG_NONE;
    app_controller::handle_dropped_file(st, folder[..], 2);
    assert(st.folder_open && st.folder_path[..] == folder[..] && st.mode == kense_workspace::MODE_IDE);
    let before_folder = st.folder_path;
    app_controller::handle_dropped_file(st, "", 3);
    assert(st.folder_path[..] == before_folder[..]);
    app_controller::handle_dropped_file(st, str(root[..], "/missing.k"), 4);
    assert(st.folder_path[..] == before_folder[..]);
    write_stdout("PASS dropped files open in the IDE, folders switch workspaces and invalid paths are ignored\n");
}
