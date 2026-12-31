// Only operate on private fixtures and the exact URL returned for each move.
// Never enumerate the Trash, infer the destination name or replace a target.
import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.platform_adapter;
import kstudio.src.infrastructure.local_fs;
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.interfaces.context_menu;

fn entry_index(st: const app_controller::AppState&, path: const u8[:]) -> i64 {
    for i in st.tree_entries.len {
        if st.tree_entries[i].full_path[..] == path { return i; }
    }
    return -1;
}

fn restore_fixture(st: app_controller::AppState&, expected: const u8[:]) {
    let missing = stat_kind(expected, false) == 0;
    assert(st.explorer_trashed_path.len > 0);
    if !local_fs::move_exclusive(st.explorer_trashed_path[..], expected) {
        print("Could not restore private fixture ", st.explorer_trashed_path[..], "\n");
        assert(false);
    }
    st.explorer_trashed_path.clear();
    assert(missing);
}

fn show_trash_dialog(st: app_controller::AppState&, idx: i64) {
    assert(idx >= 0);
    app_controller::open_context_menu(st, ide_state::CTX_EXPLORER, 10.0, 10.0, idx, 4);
    context_menu::execute_action(st, 7, 5);
    assert(st.dialog_kind == ide_state::DIALOG_DELETE_FILE && find(st.dialog_title[..], "Trash") >= 0);
    assert(find(st.dialog_msg[..], "Finder") >= 0);
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-trash-test-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let file = str(dir[..], "/kstudio-probe-", getpid(), "-受控.txt");
    let folder = str(dir[..], "/kstudio-dir-", getpid());
    let child = str(folder, "/nested.txt");
    assert(os::make_dir_all(folder));
    assert(os::write_file_atomic(child, "child") && os::write_file_atomic(file, "private probe"));
    var st = app_controller::AppState { headless_mode: true, zh: false, .. };
    assert(app_controller::open_folder_path(st, dir[..], 1));
    let idx = entry_index(st, file);
    assert(idx >= 0);
    app_controller::open_file_from_entry(st, idx);
    app_controller::confirm_explorer_delete(st, idx, 2);
    assert(st.explorer_delete_idx == idx && os::file_exists(file));
    assert(find(st.toast_text[..], "Trash") >= 0 && find(st.toast_text[..], "Finder") >= 0);
    app_controller::confirm_explorer_delete(st, idx, 3);
    restore_fixture(st, file);
    var bytes: u8[>..] = [];
    assert(os::read_file(file, bytes) && bytes[..] == "private probe");
    assert(st.open_files.len == 0 && find(st.toast_text[..], "Put Back") >= 0);
    write_stdout("PASS inline confirmation, system Trash and exact URL restore of a private file\n");

    app_controller::refresh_explorer(st);
    let parent = entry_index(st, folder);
    assert(parent >= 0);
    app_controller::open_file_by_full_path(st, child, "nested.txt");
    show_trash_dialog(st, parent);
    app_controller::close_confirm_dialog(st);
    assert(os::file_exists(child) && st.open_files.len == 1);
    show_trash_dialog(st, parent);
    app_controller::execute_confirm_dialog(st, true, 6);
    restore_fixture(st, folder);
    bytes.clear();
    assert(os::read_file(child, bytes) && bytes[..] == "child" && st.open_files.len == 0);
    write_stdout("PASS context menu cancellation, nonempty folder move and native receipt restore\n");

    app_controller::refresh_explorer(st);
    let before = entry_index(st, file);
    show_trash_dialog(st, before);
    // Replace only our private fixture between prompting and confirming.
    assert(os::delete_file(file) && os::make_dir_all(file));
    let replacement = str(file, "/keep");
    assert(os::write_file_atomic(replacement, "keep"));
    app_controller::execute_confirm_dialog(st, true, 7);
    assert(os::file_exists(replacement) && st.explorer_trashed_path.len == 0);
    var receipt: u8[>..] = [];
    assert(!platform_adapter::move_to_trash(str(dir[..], "/does-not-exist"), receipt) && receipt.len == 0);
    assert(!app_controller::can_trash_entry(true, true, true, true, 2));
    assert(!app_controller::can_trash_entry(false, true, false, true, 2));
    assert(!app_controller::can_trash_entry(true, false, false, false, 1));
    write_stdout("PASS changed file type and failed native move preserve files without permanent deletion\n");
}
