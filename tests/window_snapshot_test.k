import std;
import os;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.window_routing;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.k_tools;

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

fn matrix() {
    assert(window_routing::snapshot_due(-1, 0));
    assert(window_routing::snapshot_due(100, 90));
    assert(!window_routing::snapshot_due(100, 5099));
    assert(window_routing::snapshot_due(100, 5100));
    assert(!window_routing::snapshot_due(9223372036854775806, 9223372036854775807));
    for flags in 16 {
        let scoped = (flags & 1) != 0;
        let tagged = (flags & 2) != 0;
        let same = (flags & 4) != 0;
        let original = (flags & 8) != 0;
        let expected = if tagged { same } else { original && !scoped };
        assert(window_routing::can_restore(scoped, tagged, same, original) == expected);
    }
    for mask in 32 {
        for active in 6 {
            var seen: i64 = 0;
            var picked: i64 = -1;
            var first: i64 = -1;
            for i in 5 {
                if (mask & (1 << i)) == 0 { continue; }
                if first < 0 { first = i; }
                if window_routing::choose_tab(i, active, seen) { picked = i; }
                seen += 1;
            }
            let expected = if (mask & (1 << active)) != 0 { active } else { first };
            assert(picked == expected);
        }
    }
    print("PASS 16 owner cases and 192 tab removals\n");
}

fn instance_matrix() {
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("ks-instance-snapshot-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };
    let root = str(tmp[..], "/same-project");
    assert(os::make_dir_all(root));
    var first = kense_storage::PersistedWorkspace { owner: root, win_x: 10, win_y: 20, win_w: 900, win_h: 600, .. };
    var second = kense_storage::PersistedWorkspace { owner: root, win_x: 110, win_y: 120, win_w: 1100, win_h: 700, .. };
    assert(kense_storage::save_workspace_state_instance(tmp[..], first, "window-a"));
    assert(kense_storage::save_workspace_state_instance(tmp[..], second, "window-b"));
    var restored = kense_storage::PersistedWorkspace { .. };
    assert(kense_storage::restore_window_state_instance(tmp[..], root, true, "window-a", restored));
    assert(restored.win_x == 10 && restored.win_y == 20 && restored.win_w == 900);
    assert(kense_storage::restore_window_state_instance(tmp[..], root, true, "window-b", restored));
    assert(restored.win_x == 110 && restored.win_y == 120 && restored.win_w == 1100);
    assert(kense_storage::restore_window_state_instance(tmp[..], root, true, "window-c", restored));
    assert(restored.win_x == 110 && restored.win_y == 120);
    print("PASS same-project window instances restore independent geometry and latest fallback\n");
}

fn save_project(st: app_controller::AppState&, root: const u8[:], first: bool) {
    assert(os::make_dir_all(root));
    assert(app_controller::open_folder_path(st, root, 1, false));
    app_controller::enter_workspace(st);
    let old = str(root, "/removed.txt");
    let active = str(root, "/keep.txt");
    let last = str(root, "/tail.txt");
    assert(os::write_file_atomic(old, "old"));
    assert(os::write_file_atomic(active, "zero\nabcdefgh\n"));
    assert(os::write_file_atomic(last, "tail"));
    app_controller::open_file_by_full_path(st, old, "removed.txt");
    app_controller::open_file_by_full_path(st, active, "keep.txt");
    app_controller::open_file_by_full_path(st, last, "tail.txt");
    app_controller::open_file_by_full_path(st, active, "keep.txt");
    assert(st.open_files.len == 3 && st.active_file_idx == 1);
    st.open_files[1].pinned = true;
    st.editor_buf.cursor_line = 1;
    st.editor_buf.cursor_col = if first { 3 } else { 7 };
    st.ide_sidebar_w = if first { 261 } else { 317 };
    st.status_bar_visible = first;
    st.native_window = true;
    st.win_init_w = if first { 961 } else { 1120 };
    st.win_init_h = if first { 641 } else { 730 };
    st.win_init_x = if first { 80 } else { 170 };
    st.win_init_y = if first { 100 } else { 146 };
    st.prefs_dirty = true;
    app_controller::flush_prefs_if_dirty(st, false);
    assert(app_controller::write_workspace_state(st));
    assert(os::delete_file(old));
}

fn restore(root: const u8[:], first: bool) {
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, true, true, root);
    assert(st.mode == kense_workspace::MODE_IDE && !st.ide_right_panel);
    assert(st.folder_path[..] == root && st.open_files.len == 2);
    assert(st.active_file_idx == 0 && st.open_files[0].pinned);
    assert(st.open_files[0].full_path[..] == str(root, "/keep.txt"));
    assert(st.open_files[1].full_path[..] == str(root, "/tail.txt"));
    assert(st.editor_buf.cursor_line == 1);
    if first {
        assert(st.editor_buf.cursor_col == 3 && st.ide_sidebar_w == 261 && st.status_bar_visible);
        assert(st.win_init_w == 961 && st.win_init_h == 641 && st.win_init_x == 80 && st.win_init_y == 100);
    } else {
        assert(st.editor_buf.cursor_col == 7 && st.ide_sidebar_w == 317 && !st.status_bar_visible);
        assert(st.win_init_w == 1120 && st.win_init_h == 730 && st.win_init_x == 170 && st.win_init_y == 146);
    }
    app_controller::shutdown_app(st);
    print("PASS independent project geometry, layout, tabs, pin and cursor after removal\n");
}

fn main() {
    let argv = args();
    if argv.len == 3 {
        if argv[1] == "--second" {
            var second = app_controller::AppState { .. };
            app_controller::init_app(second, false, true, false);
            assert(second.open_files.len == 0);
            save_project(second, argv[2], false);
            app_controller::shutdown_app(second);
            print("PASS second process saved while first window was alive\n");
        } else { restore(argv[2], argv[1] == "--restore-first"); }
        return;
    }
    matrix();
    instance_matrix();
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("ks-snapshot-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };
    let a = str(tmp[..], "/one/shared");
    let b = str(tmp[..], "/two/shared");
    var first = app_controller::AppState { .. };
    app_controller::init_app(first, false, true, false);
    save_project(first, a, true);
    run_phase(argv[0], "--second", b);
    let legacy = str(first.data_dir[..], "/workspace_state.json");
    assert(os::delete_file(legacy) && os::make_dir(legacy));
    first.workspace_dirty = true;
    let _ = app_controller::poll_workers(first, 10000);
    assert(first.workspace_dirty && first.snapshot_failed_at == 10000);
    assert(os::delete_dir(legacy));
    let _ = app_controller::poll_workers(first, 14999);
    assert(first.workspace_dirty && !os::file_exists(legacy));
    let _ = app_controller::poll_workers(first, 15000);
    assert(!first.workspace_dirty && os::file_exists(legacy) && first.snapshot_failed_at == -1);
    print("PASS failed snapshot retained, deferred and retried after five seconds\n");
    first.prefs_dirty = true;
    app_controller::shutdown_app(first);
    run_phase(argv[0], "--restore-second", b);
    run_phase(argv[0], "--restore-first", a);
    var path: u8[>..] = [];
    kense_storage::snapshot_dir(first.data_dir[..], b, path);
    let scoped = str(path[..], "/workspace_state.json");
    var bytes: u8[>..] = [];
    assert(os::read_file(str(first.data_dir[..], "/workspace_state.json"), bytes));
    assert(os::write_file_atomic(scoped, bytes[..]));
    var ws = kense_storage::PersistedWorkspace { .. };
    assert(!kense_storage::restore_window_state(first.data_dir[..], b, false, ws));
    assert(os::write_file_atomic(scoped, "{"));
    assert(!kense_storage::restore_window_state(first.data_dir[..], b, false, ws));
    print("PASS swapped owner and invalid snapshot cannot restore other project\n");
}
