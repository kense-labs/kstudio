import std;
import os;
import kui;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.workspace;
import kstudio.src.domain.text_buffer;
import kstudio.src.infrastructure.git_ops;
import kstudio.src.application.app_controller;

fn git(root: const u8[:], action: const u8[:], a: const u8[:], b: const u8[:]) {
    var log: u8[>..] = [];
    var rc: i32 = -1;
    assert(git_ops::run_git(root, action, a, b, "", "", log, rc) && rc == 0);
}

fn test_history(root: const u8[:]) {
    assert(ide_state::history_target(-1, 0, true) == -1);
    assert(ide_state::history_target(0, 1, false) == -1);
    assert(ide_state::history_target(48, 48, false) == -1);
    assert(ide_state::history_target(47, 48, false) == 46);
    assert(ide_state::history_target(46, 48, true) == 47);
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::init_app(st, false, false);
    app_controller::enter_workspace(st);
    let a = str(root, "/a.k");
    let b = str(root, "/b.k");
    assert(os::write_file_atomic(a, "one\ntwo\nthree"));
    assert(os::write_file_atomic(b, "other"));
    app_controller::open_file_by_full_path(st, a, "a.k");
    st.editor_buf.cursor_line = 1;
    app_controller::record_nav_location(st);
    app_controller::record_nav_location(st);
    assert(st.nav_history.len == 2);
    text_buffer::insert_codepoint(st.editor_buf, 'x');
    app_controller::mark_active_editor_dirty(st);
    text_buffer::select_all(st.editor_buf);
    app_controller::open_file_by_full_path(st, b, "b.k");
    assert(st.nav_history.len == 3);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, ctrl: true, .. }, "-");
    app_controller::handle_keyboard(st, ui, 100);
    ui.clear_events();
    assert(st.nav_pos == 1 && st.open_files[st.active_file_idx].full_path[..] == a);
    assert(st.editor_buf.cursor_line == 1 && !st.editor_buf.has_sel && st.editor_buf.cursor_col == 0);
    assert(st.open_files[st.active_file_idx].dirty && text_buffer::line_text(st.editor_buf, 1) == "xtwo");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, ctrl: true, shift: true, .. }, "-");
    app_controller::handle_keyboard(st, ui, 101);
    ui.clear_events();
    assert(st.nav_pos == 2 && st.open_files[st.active_file_idx].full_path[..] == b);
    app_controller::nav_go_back(st);
    st.editor_buf.cursor_line = 2;
    app_controller::record_nav_location(st);
    assert(!app_controller::nav_can_forward(st) && st.nav_history.len == 3);
    for i in 60 {
        st.editor_buf.cursor_line = i % 2;
        app_controller::record_nav_location(st);
    }
    assert(st.nav_history.len == 48 && st.nav_pos == 47);
    var raw: u8[>..] = [];
    assert(os::read_file(a, raw) && raw[..] == "one\ntwo\nthree");
    write_stdout("PASS Ctrl+- and Ctrl+Shift+-, dirty tabs, selection reset, forward branch and 48-entry bound\n");
}

fn added(st: const app_controller::AppState&, needle: const u8[:]) -> bool {
    for i in st.diff_lines.len {
        if st.diff_lines[i].kind == ide_state::DIFF_ADD && find(st.diff_lines[i].text[..], needle) >= 0 { return true; }
    }
    return false;
}

fn test_timeline(root: const u8[:]) {
    assert(!ide_state::commit_diff_ready(false, 1) && !ide_state::commit_diff_ready(true, 0));
    git(root, "init", "-q", "");
    git(root, "config", "user.name", "KStudio Test");
    git(root, "config", "user.email", "kstudio@example.invalid");
    let file = str(root, "/a.k");
    git(root, "add", "a.k", "");
    git(root, "commit", "-m", "first");
    git(root, "add", "b.k", "");
    git(root, "commit", "-m", "unrelated");
    assert(os::write_file_atomic(file, "changed\n"));
    git(root, "add", "a.k", "");
    git(root, "commit", "-m", "second");
    var st = app_controller::AppState { headless_mode: true, folder_open: true, git_is_repo: true, .. };
    st.folder_path.append(root);
    app_controller::open_file_by_full_path(st, file, "a.k");
    app_controller::refresh_active_outline_and_timeline(st);
    assert(st.timeline_commits.len == 2 && st.timeline_commits[0].subject[..] == "second" &&
        st.timeline_commits[1].subject[..] == "first");
    let latest = st.timeline_commits[0].hash;
    let first = st.timeline_commits[1].hash;
    app_controller::open_commit_diff(st, latest[..], "a.k", 1);
    assert(st.diff_mode && st.diff_commit_hash[..] == latest[..] && added(st, "changed"));
    app_controller::open_commit_diff(st, first[..], "a.k", 2);
    assert(st.diff_commit_hash[..] == first[..] && added(st, "three"));
    app_controller::open_commit_diff(st, "invalid-revision", "b.k", 3);
    assert(st.diff_mode && st.diff_commit_hash[..] == first[..] && st.diff_rel_path[..] == "a.k" && added(st, "three"));
    var raw: u8[>..] = [];
    assert(os::read_file(file, raw) && raw[..] == "changed\n");
    write_stdout("PASS real Git file timeline excludes unrelated commits, selects two diffs and preserves view on error\n");
}

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-history-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    test_history(root[..]);
    test_timeline(root[..]);
}
