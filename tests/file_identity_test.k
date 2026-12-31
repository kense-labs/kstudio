// Replacements happen between user-visible actions on private temporary files.
import std;
import os;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.dap_client;
import kstudio.src.infrastructure.local_fs;
import kstudio.src.interfaces.context_menu;

fn disk_is(path: const u8[:], value: const u8[:]) -> bool {
    var raw: u8[>..] = [];
    return os::read_file(path, raw) && raw[..] == value;
}

fn test_replaced_target(tmp: const u8[:]) {
    var st = app_controller::AppState { headless_mode: true, zh: false, .. };
    let root = str(tmp, "/replace");
    let file = str(root, "/sample.txt");
    let target = str(root, "/renamed.txt");
    assert(os::make_dir_all(root) && os::write_file_atomic(file, "same"));
    assert(app_controller::open_folder_path(st, root, 1) && st.tree_entries.len == 1);
    app_controller::open_context_menu(st, ide_state::CTX_EXPLORER, 10.0, 10.0, 0, 2);
    context_menu::execute_action(st, 7, 3);
    assert(st.dialog_kind == ide_state::DIALOG_DELETE_FILE);
    assert(os::rename_file(file, str(tmp, "/first")) && os::write_file_atomic(file, "same"));
    app_controller::refresh_explorer(st);
    app_controller::execute_confirm_dialog(st, true, 4);
    assert(st.explorer_trashed_path.len == 0 && disk_is(file, "same"));
    app_controller::confirm_explorer_delete(st, 0, 5);
    assert(st.explorer_delete_idx == 0);
    assert(os::rename_file(file, str(tmp, "/second")) && os::write_file_atomic(file, "same"));
    app_controller::confirm_explorer_delete(st, 0, 6);
    assert(st.explorer_delete_idx == -1 && st.explorer_trashed_path.len == 0 && disk_is(file, "same"));
    app_controller::begin_explorer_rename(st, 0, 7);
    st.explorer_rename_buf.clear();
    st.explorer_rename_buf.append("renamed.txt");
    assert(os::rename_file(file, str(tmp, "/third")) && os::write_file_atomic(file, "same"));
    app_controller::commit_explorer_rename(st, 8);
    assert(!os::file_exists(target) && disk_is(file, "same"));
    app_controller::open_context_menu(st, ide_state::CTX_EXPLORER, 10.0, 10.0, 0, 9);
    assert(os::write_file_atomic(file, "changed"));
    context_menu::execute_action(st, 4, 10);
    assert(!os::file_exists(str(root, "/sample_copy.txt")) && disk_is(file, "changed"));
    assert(!local_fs::identity_matches(0, 0, true, true, true));
    assert(!local_fs::identity_matches(52, 52, true, false, false));
    assert(!local_fs::identity_matches(52, 52, false, true, true));
    write_stdout("PASS both Trash paths, rename and stale menu reject same-path replacement including identical bytes\n");
}

fn test_create(tmp: const u8[:]) {
    var st = app_controller::AppState { headless_mode: true, .. };
    let root = str(tmp, "/create");
    let parent = str(root, "/parent");
    assert(os::make_dir_all(parent));
    assert(app_controller::open_folder_path(st, root, 1) && st.tree_entries.len == 1);
    app_controller::begin_explorer_create(st, 0, 1, 2);
    st.explorer_new_name.append("new.k");
    assert(os::rename_file(parent, str(tmp, "/old")) && os::make_dir_all(parent));
    app_controller::create_explorer_item(st, 3);
    assert(!os::file_exists(str(parent, "/new.k")));
    app_controller::begin_explorer_create(st, 0, 1, 4);
    st.explorer_new_name.append("ok.k");
    assert(os::write_file_atomic(str(parent, "/sibling"), "other"));
    app_controller::create_explorer_item(st, 5);
    assert(disk_is(str(parent, "/ok.k"), ""));
    app_controller::begin_root_create(st, 2, 6);
    st.explorer_new_name.append("new");
    assert(os::rename_file(root, str(tmp, "/previous")) && os::make_dir_all(root));
    app_controller::create_explorer_item(st, 7);
    assert(!os::is_dir(str(root, "/new")));
    write_stdout("PASS creation binds to its parent and root without rejecting unrelated sibling additions\n");
}

fn test_duplicate(tmp: const u8[:]) {
    let root = str(tmp, "/copy");
    let one = str(root, "/file.txt");
    let two = str(root, "/cli.sh");
    let sub = str(root, "/sub");
    assert(os::make_dir_all(sub));
    assert(os::write_file_atomic(one, "private") && os::write_file_atomic(two, "echo ok"));
    assert(chmod(one, 384) && chmod(two, 493));
    var copied: u8[>..] = [];
    assert(local_fs::duplicate_workspace_entry(one, copied));
    assert(disk_is(copied[..], "private") && (stat_mode(copied[..], false) & 4095) == 384);
    assert(local_fs::duplicate_workspace_entry(two, copied));
    assert(disk_is(copied[..], "echo ok") && (stat_mode(copied[..], false) & 4095) == 493);
    assert(!local_fs::duplicate_workspace_entry(sub, copied));
    assert(!local_fs::copied_mode_matches(384, 420) && !local_fs::copied_mode_matches(4095, 4095));
    var st = app_controller::AppState { headless_mode: true, .. };
    assert(app_controller::open_folder_path(st, root, 1) && st.tree_entries[0].is_dir);
    app_controller::open_context_menu(st, ide_state::CTX_EXPLORER, 10.0, 10.0, 0, 2);
    var items: context_menu::CtxItem[>..] = [];
    context_menu::build_items(st, items);
    assert(items.len > 0);
    for i in items.len { assert(items[i].id != 4); }
    write_stdout("PASS private and executable duplicates preserve 0600 and 0755, directory menu omits file-only duplicate\n");
}

fn test_breakpoints(tmp: const u8[:]) {
    let a = str(tmp, "/a");
    let b = str(tmp, "/b");
    let source = str(a, "/src");
    let item = str(source, "/probe.k");
    let other = str(b, "/src/probe.k");
    let moved = str(a, "/lib/probe.k");
    assert(os::make_dir_all(source) && os::make_dir_all(str(b, "/src")));
    assert(os::write_file_atomic(item, "first\nsecond\n") && os::write_file_atomic(other, "other\nthird\n"));
    var st = app_controller::AppState { headless_mode: true, zh: false, .. };
    assert(app_controller::open_folder_path(st, a, 1) && st.tree_entries.len == 1);
    app_controller::open_file_by_full_path(st, item, "probe.k");
    app_controller::toggle_breakpoint(st, "src/probe.k", 2);
    app_controller::toggle_breakpoint(st, "src-other/keep.k", 1);
    app_controller::fill_dap_bps_tx(st);
    var previous: dap_client::DapBreakpointReq[>..] = [];
    previous.append(async_worker::g_dap_bps_tx[..]);
    app_controller::begin_explorer_rename(st, 0, 2);
    st.explorer_rename_buf.clear();
    st.explorer_rename_buf.append("lib");
    app_controller::commit_explorer_rename(st, 3);
    assert(st.active_file_idx >= 0 && st.open_files[st.active_file_idx].full_path[..] == moved);
    assert(app_controller::has_breakpoint_at(st, "lib/probe.k", 2));
    assert(!app_controller::has_breakpoint_at(st, "src/probe.k", 2));
    assert(app_controller::has_breakpoint_at(st, "src-other/keep.k", 1));
    app_controller::fill_dap_bps_tx(st);
    assert(async_worker::g_dap_bps_tx.len == 2 && async_worker::g_dap_bps_tx[0].path[..] == moved);
    var paths: u8[..256][>..] = [];
    async_worker::changed_breakpoint_paths(previous[..], async_worker::g_dap_bps_tx[..], paths);
    async_worker::changed_breakpoint_paths(async_worker::g_dap_bps_tx[..], previous[..], paths);
    assert(paths.len == 2 && paths[0][..] == item && paths[1][..] == moved);
    assert(app_controller::open_folder_path(st, b, 4));
    app_controller::fill_dap_bps_tx(st);
    assert(st.breakpoints.len == 0 && async_worker::g_dap_bps_tx.len == 0);
    app_controller::toggle_breakpoint(st, "src/probe.k", 1);
    assert(app_controller::open_folder_path(st, a, 5) && st.breakpoints.len == 2);
    assert(app_controller::has_breakpoint_at(st, "lib/probe.k", 2));
    assert(app_controller::open_folder_path(st, b, 6) && st.breakpoints.len == 1);
    assert(app_controller::has_breakpoint_at(st, "src/probe.k", 1));
    assert(app_controller::breakpoint_path_fits(10, 256) && !app_controller::breakpoint_path_fits(10, 257));
    write_stdout("PASS breakpoints follow directory rename, preserve unrelated paths and stay scoped over A-B-A-B switches\n");
}

fn main() {
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-file-identity-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };
    test_replaced_target(tmp[..]);
    test_create(tmp[..]);
    test_duplicate(tmp[..]);
    test_breakpoints(tmp[..]);
}
