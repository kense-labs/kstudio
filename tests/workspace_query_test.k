import std;
import os;
import kui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.workspace;
import kstudio.src.domain.text_buffer;
import kstudio.src.infrastructure.git_ops;
import kstudio.src.infrastructure.k_tools;

fn read_text(p: const u8[:]) -> u8[>..] {
    var data: u8[>..] = [];
    assert(os::read_file(p, data));
    return data;
}

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-left-search-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    var log: u8[>..] = [];
    var rc: i32 = -1;
    assert(git_ops::run_git(root[..], "init", "-q", "", "", "", log, rc) && rc == 0);
    assert(git_ops::run_git(root[..], "config", "user.name", "Audit", "", "", log, rc) && rc == 0);
    assert(git_ops::run_git(root[..], "config", "user.email", "audit@example.invalid", "", "", log, rc) && rc == 0);
    let p = str(root[..], "/main.k");
    let q = str(root[..], "/notes.txt");
    assert(os::write_file_atomic(p, "OLD_VALUE"));
    assert(os::write_file_atomic(q, "OLD_VALUE"));
    var st = app_controller::AppState { screen: kense_workspace::SCREEN_WORKSPACE, mode: kense_workspace::MODE_IDE, headless_mode: true, .. };
    assert(app_controller::open_folder_path(st, root[..], 1));
    st.search_query.append("OLD_VALUE");
    st.search_replace.append("NEW_VALUE");
    st.search_details_open = true;
    st.search_replace_open = true;
    st.ide_nav = kense_workspace::IDE_NAV_SEARCH;
    app_controller::run_ide_search(st);
    assert(st.search_hits.len == 2);
    let generation = st.search_generation;
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    st.active_input = app_controller::INPUT_SEARCH_INCLUDE;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: '*', .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: '.', .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: 'k', .. }, "");
    app_controller::handle_keyboard(st, ui, 2);
    ui.clear_events();
    assert(st.search_include[..] == "*.k");
    assert(st.search_generation > generation && st.search_hits.len == 1 && !st.search_pending);
    print("include=", st.search_include[..], " generation=", generation, "->", st.search_generation, " hits=", st.search_hits.len, " pending=", st.search_pending, "\n");
    if k_tools::can_replace_search(st.search_status, st.search_pending, st.search_hits.len) {
        app_controller::open_confirm_dialog(st, ide_state::DIALOG_REPLACE_ALL, -1, st.search_query[..], "Replace", "confirm", 3);
        app_controller::execute_confirm_dialog(st, true, 4);
    }
    let a = read_text(p);
    let b = read_text(q);
    assert(a[..] == "NEW_VALUE" && b[..] == "OLD_VALUE");
    print("replace after typing: main.k=", a[..], " notes.txt=", b[..], "\n");
    assert(os::write_file_atomic(p, "OLD_VALUE"));
    assert(os::write_file_atomic(q, "OLD_VALUE"));
    app_controller::run_ide_search(st);
    print("after refresh with same filter: hits=", st.search_hits.len, "\n");
    assert(st.search_hits.len == 1);

    // A dialog opened for one selection must not accept a new filter, even if
    // this update did not come through the keyboard input path.
    app_controller::open_confirm_dialog(st, ide_state::DIALOG_REPLACE_ALL, -1, st.search_query[..], "Replace", "confirm", 5);
    st.search_exclude.append("main.k");
    assert(!app_controller::search_scope_current(st));
    app_controller::execute_confirm_dialog(st, true, 6);
    let kept = read_text(p);
    assert(kept[..] == "OLD_VALUE");
    app_controller::replace_workspace_hits(st, 0, 7);
    let still = read_text(p);
    assert(still[..] == "OLD_VALUE" && st.search_hits.len == 0);
    st.search_exclude.clear();
    app_controller::run_ide_search(st);
    assert(st.search_hits.len == 1);
    app_controller::open_confirm_dialog(st, ide_state::DIALOG_REPLACE_ALL, -1, st.search_query[..], "Replace", "confirm", 7);
    st.search_replace.push('!');
    app_controller::execute_confirm_dialog(st, true, 7);
    let unchanged_replacement = read_text(p);
    assert(unchanged_replacement[..] == "OLD_VALUE");
    app_controller::open_confirm_dialog(st, ide_state::DIALOG_REPLACE_ALL, -1, st.search_query[..], "Replace", "confirm", 7);
    app_controller::run_ide_search(st);
    app_controller::execute_confirm_dialog(st, true, 7);
    let unchanged_generation = read_text(p);
    assert(unchanged_generation[..] == "OLD_VALUE");
    write_stdout("PASS typing, confirmation and single-hit replacement check the current scope\n");

    let re = str(root[..], "/pattern.txt");
    assert(os::write_file_atomic(re, "user_123 user_456"));
    var hits: k_tools::SearchHit[>..] = [];
    let query = "user_([0-9]+)";
    assert(k_tools::search_workspace_ex(root[..], query, true, false, true, "*.txt", "", hits));
    assert(hits.len == 2);
    let no_files, no_matches = k_tools::replace_confirmed_hits(root[..], hits[..], query, "id_$2", true, false, false, true);
    let untouched = read_text(re);
    assert(no_files == -3 && no_matches == 0 && untouched[..] == "user_123 user_456");
    let files, count = k_tools::replace_confirmed_hits(root[..], hits[..], query, "id_$1", true, false, false, true);
    let dest = read_text(re);
    assert(files == 1 && count == 2 && dest[..] == "id_123 id_456");
    print("regex files=", files, " count=", count, " output=", dest[..], "\n");

    let all = "(id)_([0-9]+)";
    assert(k_tools::search_workspace_ex(root[..], all, true, false, true, "*.txt", "", hits));
    let nfiles, nrepl = k_tools::replace_confirmed_hits(root[..], hits[..], all, "$2-$1-$$-$0-$&", true, false, false, true);
    let expanded = read_text(re);
    assert(nfiles == 1 && nrepl == 2 && expanded[..] == "123-id-$-id_123-id_123 456-id-$-id_456-id_456");
    write_stdout("PASS ordered captures, escaped dollars and full matches in regex replacements\n");

    let ignored = str(root[..], "/generated.txt");
    assert(os::write_file_atomic(str(root[..], "/.gitignore"), "generated.txt\ncache/\n"));
    assert(os::make_dir_all(str(root[..], "/cache")));
    assert(os::write_file_atomic(str(root[..], "/cache/nested.k"), "SKIP_THIS"));
    assert(os::write_file_atomic(ignored, "SKIP_THIS"));
    assert(k_tools::search_workspace_ex(root[..], "SKIP_THIS", true, false, false, "", "", hits));
    assert(hits.len == 0);
    print("ignored file rg hits=", hits.len, "\n");
    assert(k_tools::search_workspace_pure_k(root[..], "SKIP_THIS", true, false, hits));
    assert(hits.len == 0);
    print("ignored file fallback hits=", hits.len, "\n");

    app_controller::open_file_by_full_path(st, p, "main.k");
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 0;
    text_buffer::insert_codepoint(st.editor_buf, 'X');
    app_controller::mark_active_editor_dirty(st);
    st.search_only_open_ed = true;
    st.search_include.clear();
    st.search_query.clear();
    st.search_query.append("XOLD_VALUE");
    app_controller::run_ide_search(st);
    assert(st.search_hits.len == 1 && st.search_hits[0].preview_only);
    app_controller::run_workspace_replace_all(st, 8);
    let unchanged = read_text(p);
    assert(unchanged[..] == "OLD_VALUE");
    print("open editors: text=", st.editor_buf.lines[0].text[..], " dirty=", st.editor_buf.dirty, " hits=", st.search_hits.len, "\n");
    var over: u8[>..] = [];
    for _ in 32769 { over.append("OLD_VALUE\n"); }
    assert(os::write_file_atomic(q, over[..]));
    st.search_query.clear();
    st.search_query.append("OLD_VALUE");
    app_controller::run_ide_search(st);
    assert(st.search_hits.len == 1 && st.search_status == k_tools::SEARCH_OK);
    print("open editors: open tabs=", st.open_files.len, " hits=", st.search_hits.len, " limit=", st.search_status == k_tools::SEARCH_LIMIT, "\n");

    app_controller::open_new_untitled_file(st, 9);
    text_buffer::paste_text(st.editor_buf, "line one\nXOLD_VALUE");
    app_controller::mark_active_editor_dirty(st);
    st.search_query.clear();
    st.search_query.append("XOLD_VALUE");
    app_controller::run_ide_search(st);
    assert(st.search_hits.len == 2 && st.search_hits[1].document_id == st.open_files[st.active_file_idx].document_id);
    let target = st.search_hits[1];
    app_controller::select_open_file(st, 0);
    app_controller::open_search_result(st, target);
    assert(st.open_files[st.active_file_idx].document_id == target.document_id && st.editor_buf.cursor_line == 1);
    assert(st.editor_buf.lines[1].text[..] == "XOLD_VALUE" && st.editor_buf.dirty);
    write_stdout("PASS dirty and untitled search, navigation, scope isolation and disk guard\n");

    assert(git_ops::run_git(root[..], "add", "main.k", "", "", "", log, rc) && rc == 0);
    assert(st.git_is_repo);
    st.ide_nav = kense_workspace::IDE_NAV_SCM;
    st.active_input = app_controller::INPUT_SCM_COMMIT;
    for _ in 140 { st.scm_commit_msg.push('a'); }
    st.scm_commit_msg.append(" END");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, meta: true, .. }, "Return");
    app_controller::handle_keyboard(st, ui, 5);
    ui.clear_events();
    assert(git_ops::run_git(root[..], "log", "-1", "--format=%s", "", "", log, rc));
    assert(rc == 0 && trim(log[..]).len == 144 && find(log[..], " END") == 140 && st.scm_commit_msg.len == 0);
    print("git commit rc=", rc, " input=144 actual=", trim(log[..]).len, " suffix=", find(log[..], " END"), " draft=", st.scm_commit_msg.len, "\n");
    st.scm_commit_msg.clear();
    st.scm_commit_msg.append("must survive failed commit");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, meta: true, .. }, "Return");
    app_controller::handle_keyboard(st, ui, 6);
    ui.clear_events();
    assert(st.scm_commit_msg[..] == "must survive failed commit");
    st.scm_commit_msg.append("界");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Backspace");
    app_controller::handle_keyboard(st, ui, 7);
    ui.clear_events();
    assert(st.scm_commit_msg[..] == "must survive failed commit");
    print("git failed commit remaining draft bytes=", st.scm_commit_msg.len, "\n");
}

