// Real controller transitions with isolated workspaces, disk files and recovery data.
import std;
import os;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.document_store;
import kstudio.src.infrastructure.lsp_client;
import kstudio.src.infrastructure.local_fs;

fn disk_is(path: const u8[:], expected: const u8[:]) -> bool {
    var data: u8[>..] = [];
    return os::read_file(path, data) && data[..] == expected;
}

fn editor_is(st: const app_controller::AppState&, expected: const u8[:]) -> bool {
    var actual: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, actual);
    return actual[..] == expected;
}

fn test_auto_save_guard() {
    assert(document_store::can_auto_save(true, true, true, true, true, true));
    assert(!document_store::can_auto_save(false, true, true, true, true, true));
    assert(!document_store::can_auto_save(true, false, true, true, true, true));
    assert(!document_store::can_auto_save(true, true, true, true, true, false));
    assert(!document_store::can_auto_save(true, true, true, false, true, true));
}

fn test_auto_save_timer() {
    assert(!document_store::auto_save_due(false, 2000, 1000));
    assert(!document_store::auto_save_due(true, 999, 1000));
    assert(document_store::auto_save_due(true, 1000, 1000));
    assert(document_store::auto_save_due(true, 2000, 1000));
    assert(!document_store::auto_save_due(true, 2000, -1));
}

fn insert_mark(st: app_controller::AppState&) {
    text_buffer::insert_codepoint(st.editor_buf, '!');
    app_controller::mark_active_editor_dirty(st);
}

fn test_close_set(dir: const u8[:]) {
    let folder = str(dir, "/current");
    let next = str(dir, "/next");
    assert(os::make_dir_all(folder) && os::make_dir_all(next));
    let kept = str(folder, "/main.k");
    let failed = str(folder, "/pending.k");
    let dest = str(next, "/main.k");
    assert(os::write_file_atomic(kept, "keep"));
    assert(os::write_file_atomic(dest, "next"));
    var st = app_controller::AppState { headless_mode: true, .. };
    assert(app_controller::open_folder_path(st, folder, 1));
    assert(st.open_files.len == 1 && editor_is(st, "keep"));
    assert(os::write_file_atomic(failed, "baseline"));
    app_controller::open_file_by_full_path(st, failed, "pending.k");
    insert_mark(st);
    app_controller::open_new_untitled_file(st, 2);
    insert_mark(st);
    assert(os::write_file_atomic(failed, "external"));

    app_controller::close_all_files(st);
    assert(st.dialog_kind == ide_state::DIALOG_CLOSE_DIRTY && st.close_targets.len == 3);
    app_controller::execute_confirm_dialog(st, true, 3);
    assert(st.open_files.len == 3 && app_controller::file_dirty(st, 1) && app_controller::file_dirty(st, 2));
    assert(disk_is(failed, "external") && disk_is(kept, "keep"));
    assert(st.close_targets.len == 0 && st.dialog_kind == ide_state::DIALOG_NONE);
    app_controller::select_open_file(st, 1);
    assert(editor_is(st, "!baseline"));
    app_controller::request_close_set(st, -1, false, "", true, 4);
    app_controller::execute_confirm_dialog(st, true, 5);
    assert(!st.quit_confirmed && !st.pending_quit && st.open_files.len == 3);
    write_stdout("PASS close all and quit retain all tabs on save failure\n");

    assert(!app_controller::open_folder_path(st, next, 6));
    assert(st.pending_folder[..] == next && st.dialog_kind == ide_state::DIALOG_CLOSE_DIRTY);
    app_controller::close_confirm_dialog(st);
    assert(st.dialog_kind == ide_state::DIALOG_NONE && st.pending_folder.len == 0 && st.close_targets.len == 0);
    assert(st.folder_path[..] == folder && st.open_files.len == 3 && editor_is(st, "!baseline"));
    assert(!app_controller::open_folder_path(st, next, 7));
    app_controller::execute_confirm_dialog(st, true, 8);
    assert(st.pending_folder.len == 0 && st.folder_path[..] == folder && st.open_files.len == 3);
    assert(editor_is(st, "!baseline") && disk_is(failed, "external") && disk_is(dest, "next"));
    write_stdout("PASS workspace switch is cancelled cleanly and blocked on a disk conflict\n");

    app_controller::close_open_files_to_right(st, 0);
    assert(st.close_targets.len == 2);
    insert_mark(st);
    app_controller::execute_confirm_dialog(st, false, 9);
    assert(st.open_files.len == 3 && editor_is(st, "!!baseline"));
    app_controller::toggle_pin_open_file(st, 0);
    app_controller::close_other_open_files(st, 1);
    assert(st.close_targets.len == 1);
    app_controller::execute_confirm_dialog(st, false, 10);
    assert(st.open_files.len == 2 && st.open_files[0].pinned && editor_is(st, "!!baseline"));
    assert(!app_controller::open_folder_path(st, next, 11));
    app_controller::execute_confirm_dialog(st, false, 12);
    assert(st.folder_path[..] == next && st.open_files.len == 1 && editor_is(st, "next"));
    assert(disk_is(failed, "external") && disk_is(kept, "keep"));
    write_stdout("PASS stale discard is refused, pinned tabs survive close others and confirmed discard switches folders\n");
}

fn test_response_identity(dir: const u8[:]) {
    let path = str(dir, "/request.k");
    assert(os::write_file_atomic(path, "request"));
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_file_by_full_path(st, path, "request.k");
    app_controller::bind_edit_request(st, 42, false, true);
    assert(app_controller::current_edit_request(st, 42, false));
    assert(!app_controller::current_edit_request(st, 41, false));
    assert(!app_controller::current_edit_request(st, 42, true));
    app_controller::open_new_untitled_file(st, 1);
    assert(!app_controller::current_edit_request(st, 42, false));
    app_controller::select_open_file(st, 0);
    insert_mark(st);
    assert(!app_controller::current_edit_request(st, 42, false));
    app_controller::bind_edit_request(st, 43, true, true);
    assert(app_controller::current_edit_request(st, 43, true));
    st.active_editor_pane = 1;
    assert(!app_controller::current_edit_request(st, 43, true));
    st.active_editor_pane = 0;
    st.folder_open = true;
    st.workspace_trusted = false;
    assert(!app_controller::current_edit_request(st, 43, true));
    st.workspace_trusted = true;
    assert(app_controller::current_edit_request(st, 43, true));
    app_controller::finish_edit_request(st, false, 2);
    assert(!app_controller::current_edit_request(st, 43, true) && !st.save_after_format);
    assert(editor_is(st, "!request") && st.editor_buf.dirty && disk_is(path, "request"));
    app_controller::bind_edit_request(st, 44, false, false);
    app_controller::request_close_open_file(st, 0, 3);
    app_controller::execute_confirm_dialog(st, false, 4);
    app_controller::open_file_by_full_path(st, path, "request.k");
    assert(!app_controller::current_edit_request(st, 44, false));
    assert(editor_is(st, "request") && disk_is(path, "request"));
    app_controller::bind_edit_request(st, 45, true, true);
    app_controller::load_active_file_into_editor(st);
    assert(app_controller::current_edit_request(st, 45, true));
    assert(os::write_file_atomic(path, "changed"));
    app_controller::load_active_file_into_editor(st);
    assert(!app_controller::accept_edit_response(st, 45, true, 5));
    assert(!st.save_after_format && st.edit_request_id == 0);
    assert(editor_is(st, "changed") && !st.editor_buf.dirty && disk_is(path, "changed"));
    write_stdout("PASS response identity includes channel, sequence, revision, pane, trust, reload and document lifetime\n");
}

fn test_merge_mode(dir: const u8[:], mode: i32) {
    let path = str(dir, "/merge.k");
    var wide: u8[>..] = [];
    for _ in 220 { wide.append("界"); }
    let prefix = str("top\r\n", wide[..], " before\r\n");
    let current = str(wide[..], " current\r\n");
    let incoming = str(wide[..], " incoming\r\n");
    let suffix = str(wide[..], " after", if mode == 1 { "\r\n" } else { "" });
    let original = str(prefix, "<<<<<<< HEAD\r\n", current, "||||||| base\r\nancestor\r\n=======\r\n",
                       incoming, ">>>>>>> feature\r\n", suffix);
    let expected = str("!", prefix, if mode == 1 { "" } else { current },
                       if mode == 0 { "" } else { incoming }, suffix);
    assert(os::write_file_atomic(path, original));
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_file_by_full_path(st, path, "merge.k");
    assert(editor_is(st, original) && st.editor_buf.eol_crlf);
    insert_mark(st);
    assert(st.editor_buf.undo_len == 1);
    assert(!app_controller::resolve_merge_conflict_at(st, 2, -1, 1));
    st.open_files[st.active_file_idx].read_only = true;
    assert(!app_controller::resolve_merge_conflict_at(st, 2, mode, 1));
    st.open_files[st.active_file_idx].read_only = false;
    assert(editor_is(st, str("!", original)) && st.editor_buf.undo_len == 1);
    assert(app_controller::resolve_merge_conflict_at(st, 2, mode, 2));
    assert(st.editor_buf.undo_len == 2 && st.editor_buf.eol_crlf);
    assert(editor_is(st, expected) && st.editor_buf.dirty && disk_is(path, original));
    assert(app_controller::save_active_file(st, 3) && disk_is(path, expected));
    assert(text_buffer::undo(st.editor_buf) && editor_is(st, str("!", original)));
    assert(text_buffer::undo(st.editor_buf) && editor_is(st, original));
    assert(text_buffer::redo(st.editor_buf) && editor_is(st, str("!", original)));
    assert(text_buffer::redo(st.editor_buf) && editor_is(st, expected));
}

fn test_merge_edges() {
    var st = app_controller::AppState { headless_mode: true, .. };
    let last = "before\n<<<<<<< HEAD\nours\n=======\ntheirs\n>>>>>>> feature";
    text_buffer::load_text(st.editor_buf, last);
    assert(app_controller::resolve_merge_conflict_at(st, 1, 2, 1));
    assert(editor_is(st, "before\nours\ntheirs"));
    assert(text_buffer::undo(st.editor_buf) && editor_is(st, last));
    let deletion = "before\n<<<<<<< HEAD\n=======\ntheirs\n>>>>>>> feature";
    text_buffer::load_text(st.editor_buf, deletion);
    assert(app_controller::resolve_merge_conflict_at(st, 1, 0, 2));
    assert(editor_is(st, "before"));
    assert(text_buffer::undo(st.editor_buf) && editor_is(st, deletion));
    text_buffer::load_text(st.editor_buf, str(deletion, "\nafter\n"));
    assert(app_controller::resolve_merge_conflict_at(st, 1, 0, 3));
    assert(editor_is(st, "before\nafter\n"));
    let nested = "<<<<<<< HEAD\nunfinished\n<<<<<<< other\nours\n=======\ntheirs\n>>>>>>> feature";
    text_buffer::load_text(st.editor_buf, nested);
    assert(!app_controller::resolve_merge_conflict_at(st, 0, 0, 4));
    assert(editor_is(st, nested) && !st.editor_buf.dirty && st.editor_buf.undo_len == 0);
    write_stdout("PASS merge modes preserve complete long lines, CRLF, history, deletions and EOF\n");
}

fn test_status_panes(dir: const u8[:]) {
    let left = str(dir, "/status-left.k");
    let right = str(dir, "/status-right.k");
    let lf = "first\n界😀abc\nlast";
    let crlf = "first\r\n界😀abc\r\nlast";
    assert(os::write_file_atomic(left, "left") && os::write_file_atomic(right, lf));
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_file_by_full_path(st, left, "status-left.k");
    app_controller::open_file_by_full_path(st, right, "status-right.k");
    app_controller::select_open_file(st, 0);
    app_controller::toggle_split_editor(st);
    app_controller::grid_focus_group(st, 1);
    assert(st.split_file_idx == 1 && app_controller::focused_file(st) == 1);
    assert(!app_controller::goto_focused_line(st, 0, true));
    assert(app_controller::goto_focused_line(st, 99, true) && st.split_buf.cursor_line == 2);
    assert(app_controller::goto_focused_line(st, 2, true) && st.split_buf.cursor_line == 1);
    st.split_buf.cursor_col = 7;
    let line, col = app_controller::status_position(st);
    assert(line == 2 && col == 3 && st.editor_buf.cursor_line == 0 && st.editor_buf.cursor_col == 0);
    let revision = st.open_files[1].revision;
    st.lex_states_dirty = false;
    assert(app_controller::set_focused_language(st, ide_state::LANG_PYTHON));
    assert(!app_controller::set_focused_language(st, -1));
    assert(app_controller::effective_lang_id(st, 1) == ide_state::LANG_PYTHON);
    assert(st.open_files[0].lang_override == -1 && !st.lex_states_dirty && !st.open_files[1].dirty);
    assert(!app_controller::set_focused_eol(st, false));
    st.open_files[1].read_only = true;
    assert(!app_controller::set_focused_eol(st, true));
    st.open_files[1].read_only = false;
    assert(st.open_files[1].revision == revision && !st.split_buf.dirty && st.split_buf.undo_len == 0);
    assert(app_controller::set_focused_eol(st, true));
    assert(!app_controller::set_focused_eol(st, true));
    assert(st.open_files[1].revision == revision + 1 && st.split_buf.undo_len == 1 && st.open_files[1].dirty);
    assert(!st.open_files[0].dirty && !st.editor_buf.eol_crlf && !st.editor_buf.dirty);
    assert(app_controller::save_active_file(st, 1));
    assert(disk_is(left, "left") && disk_is(right, crlf) && !st.split_buf.dirty);

    // Selecting the saved secondary file as the primary tab must keep its
    // history, including when the save removed its previous snapshot.
    app_controller::select_open_file(st, 1);
    assert(st.active_editor_pane == 0 && st.split_file_idx == 1 && editor_is(st, crlf));
    assert(st.editor_buf.undo_len == 1 && st.split_buf.undo_len == 1);
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 1;
    app_controller::grid_focus_group(st, 1);
    assert(text_buffer::undo(st.split_buf));
    app_controller::mark_active_editor_dirty(st);
    assert(!st.split_buf.eol_crlf && !st.editor_buf.eol_crlf && editor_is(st, lf));
    assert(st.editor_buf.cursor_line == 0 && st.editor_buf.cursor_col == 1);
    assert(st.split_buf.cursor_line == 1 && st.split_buf.cursor_col == 7);
    assert(st.editor_buf.redo_len == 1 && st.split_buf.redo_len == 1);
    assert(app_controller::save_active_file(st, 2) && disk_is(right, lf));
    app_controller::toggle_split_editor(st);
    app_controller::select_open_file(st, 0);
    app_controller::select_open_file(st, 1);
    assert(st.editor_buf.redo_len == 1 && text_buffer::redo(st.editor_buf));
    app_controller::mark_active_editor_dirty(st);
    assert(editor_is(st, crlf) && app_controller::effective_lang_id(st, 1) == ide_state::LANG_PYTHON);
    assert(app_controller::save_active_file(st, 3) && disk_is(right, crlf));
    app_controller::select_open_file(st, 0);
    insert_mark(st);
    assert(app_controller::set_focused_eol(st, true));
    app_controller::select_open_file(st, 1);
    app_controller::select_open_file(st, 0);
    // Single-line content carries no separator, so its EOL choice must be stored explicitly.
    assert(st.editor_buf.eol_crlf && st.editor_buf.undo_len == 2 && editor_is(st, "!left"));
    assert(text_buffer::undo(st.editor_buf) && !st.editor_buf.eol_crlf && editor_is(st, "!left"));
    assert(text_buffer::undo(st.editor_buf) && editor_is(st, "left"));
    write_stdout("PASS status commands target the focused pane and preserve EOL undo/redo across save, split and tab changes\n");
}

fn test_lsp_edits(dir: const u8[:]) {
    let path = str(dir, "/edit.k");
    let original = "A😀BC\nnext";
    assert(os::write_file_atomic(path, original));
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_file_by_full_path(st, path, "edit.k");
    var edits: lsp_client::LspTextEdit[>..] = [];
    let second = lsp_client::LspTextEdit { start_line: 1, end_line: 1, end_u16: 4, new_text: "下一行", .. };
    let emoji = lsp_client::LspTextEdit { start_u16: 1, end_u16: 3, new_text: "🙂", .. };
    edits.push(second);
    edits.push(emoji);
    // Every refusal must also leave the valid edit in the same batch unapplied.
    edits[1].end_u16 = 2;
    assert(app_controller::apply_lsp_text_edits(st, edits, 1) == 0);
    edits[1].end_u16 = 6;
    assert(app_controller::apply_lsp_text_edits(st, edits, 2) == 0);
    edits[1].end_line = 2;
    assert(app_controller::apply_lsp_text_edits(st, edits, 3) == 0);
    edits[1] = emoji;
    edits[1].end_u16 = 0;
    assert(app_controller::apply_lsp_text_edits(st, edits, 4) == 0);
    edits[1] = emoji;
    edits[1].start_u16 = -1;
    assert(app_controller::apply_lsp_text_edits(st, edits, 5) == 0);
    edits[1] = emoji;
    edits[1].path.append(str(dir, "/other.k"));
    assert(app_controller::apply_lsp_text_edits(st, edits, 6) == 0);
    edits[1] = emoji;
    edits[0] = lsp_client::LspTextEdit { start_u16: 0, end_u16: 4, new_text: "overlap", .. };
    assert(app_controller::apply_lsp_text_edits(st, edits, 7) == 0);
    edits[0] = second;
    st.open_files[0].read_only = true;
    assert(app_controller::apply_lsp_text_edits(st, edits, 8) == 0);
    st.open_files[0].read_only = false;
    assert(!st.editor_buf.dirty && st.editor_buf.undo_len == 0 && editor_is(st, original));
    assert(disk_is(path, original));
    write_stdout("PASS invalid UTF-16, foreign, read-only and overlapping edits reject the entire batch\n");

    assert(app_controller::apply_lsp_text_edits(st, edits, 9) == 2);
    assert(editor_is(st, "A🙂BC\n下一行") && st.editor_buf.dirty && disk_is(path, original));
    assert(text_buffer::undo(st.editor_buf) && editor_is(st, original));
    assert(!text_buffer::undo(st.editor_buf));
    assert(text_buffer::redo(st.editor_buf) && editor_is(st, "A🙂BC\n下一行"));
    write_stdout("PASS valid out-of-order UTF-16 edits form a single undo and redo step\n");
}

fn test_recovery(dir: const u8[:]) {
    let data = str(dir, "/profile");
    let file = str(dir, "/backup.k");
    assert(os::make_dir_all(data));
    assert(os::write_file_atomic(file, "original"));
    var first = app_controller::AppState { .. };
    first.data_dir.append(data);
    app_controller::open_file_by_full_path(first, file, "backup.k");
    insert_mark(first);
    app_controller::flush_hot_backups(first);
    assert(disk_is(file, "original"));
    // Simulate a different writer while the application is closed.
    assert(os::write_file_atomic(file, "external"));
    var restored = app_controller::AppState { .. };
    restored.data_dir.append(data);
    assert(app_controller::restore_hot_backups(restored) == 1);
    assert(editor_is(restored, "!original") && app_controller::file_dirty(restored, 0));
    assert(!app_controller::save_active_file(restored, 1));
    assert(disk_is(file, "external") && editor_is(restored, "!original") && restored.editor_buf.dirty);
    var retry = app_controller::AppState { .. };
    retry.data_dir.append(data);
    assert(app_controller::restore_hot_backups(retry) == 1 && editor_is(retry, "!original"));
    assert(os::write_file_atomic(file, "original"));
    assert(app_controller::save_active_file(retry, 2) && disk_is(file, "!original"));
    var clean = app_controller::AppState { .. };
    clean.data_dir.append(data);
    assert(app_controller::restore_hot_backups(clean) == 0);
    write_stdout("PASS recovery retains the original disk baseline and only removes the backup after a successful save\n");
}

fn test_read_only_disk(dir: const u8[:]) {
    let file = str(dir, "/permissions.k");
    assert(os::write_file_atomic(file, "original"));
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_file_by_full_path(st, file, "permissions.k");
    insert_mark(st);
    // Permissions can change after opening. The containing directory is still writable.
    assert(chmod(file, 292)); // 0444
    assert(!app_controller::save_active_file(st, 1));
    assert(app_controller::save_all_files(st, 2) == 0);
    app_controller::request_close_open_file(st, 0, 3);
    assert(st.dialog_kind == ide_state::DIALOG_CLOSE_DIRTY);
    app_controller::execute_confirm_dialog(st, true, 4);
    assert(st.open_files.len == 1 && app_controller::file_dirty(st, 0) && editor_is(st, "!original"));
    assert(disk_is(file, "original") && (stat_mode(file, false) & 146) == 0);
    assert(chmod(file, 420)); // 0644
    assert(app_controller::save_active_file(st, 5) && disk_is(file, "!original"));
    insert_mark(st);
    st.open_files[st.active_file_idx].read_only = true;
    assert(!app_controller::save_active_file(st, 6));
    assert(st.toast_text[..] == "只读或不完整的文档，无法覆盖原文件");
    assert(editor_is(st, "!!original") && st.editor_buf.dirty && disk_is(file, "!original"));
    write_stdout("PASS read-only disk blocks Save, Save All and Save and Close without losing local edits\n");
}

fn tree_index(st: const app_controller::AppState&, path: const u8[:]) -> i64 {
    for i in st.tree_entries.len {
        if st.tree_entries[i].full_path[..] == path { return i; }
    }
    return -1;
}

fn test_delete_guard(dir: const u8[:]) {
    let root = str(dir, "/delete");
    let folder = str(root, "/nested");
    let file = str(folder, "/draft.k");
    let kept = str(root, "/main.k");
    assert(os::make_dir_all(folder));
    assert(os::write_file_atomic(kept, "main") && os::write_file_atomic(file, "draft"));
    var st = app_controller::AppState { headless_mode: true, .. };
    assert(app_controller::open_folder_path(st, root, 1));
    let parent_idx = tree_index(st, folder);
    assert(parent_idx >= 0);
    if tree_index(st, file) < 0 { app_controller::open_file_from_entry(st, parent_idx); }
    let idx = tree_index(st, file);
    assert(idx >= 0);
    app_controller::open_file_from_entry(st, idx);
    assert(st.open_files.len == 2 && editor_is(st, "draft"));
    app_controller::confirm_explorer_delete(st, idx, 2);
    assert(st.explorer_delete_idx == idx && disk_is(file, "draft"));
    insert_mark(st);
    app_controller::confirm_explorer_delete(st, idx, 3);
    assert(st.explorer_delete_idx == -1 && disk_is(file, "draft") && editor_is(st, "!draft"));
    app_controller::select_open_file(st, 0);
    app_controller::open_confirm_dialog(st, ide_state::DIALOG_DELETE_FILE, parent_idx, folder, "Delete", "Delete folder", 4);
    app_controller::execute_confirm_dialog(st, true, 5);
    assert(st.open_files.len == 2 && app_controller::file_dirty(st, 1) && disk_is(file, "draft"));
    app_controller::select_open_file(st, 1);
    assert(editor_is(st, "!draft") && app_controller::save_active_file(st, 6));
    app_controller::confirm_explorer_delete(st, idx, 7);
    app_controller::confirm_explorer_delete(st, idx, 8);
    assert(!os::file_exists(file) && st.open_files.len == 1 && disk_is(kept, "main"));
    // Restore this fixture only, using the URL reported by NSFileManager.
    assert(local_fs::move_exclusive(st.explorer_trashed_path[..], file));
    assert(disk_is(file, "!draft"));
    write_stdout("PASS delete rechecks dirty files and nested inactive tabs, then allows confirmed clean deletion\n");
}

fn test_workspace_replace_history(dir: const u8[:]) {
    let root = str(dir, "/replace");
    let other = str(dir, "/replace-other");
    let first = str(root, "/main.k");
    let second = str(root, "/second.k");
    let other_first = str(other, "/main.k");
    let other_second = str(other, "/second.k");
    assert(os::make_dir_all(root) && os::make_dir_all(other));
    assert(os::write_file_atomic(first, "needle-1") && os::write_file_atomic(second, "needle-2"));
    var st = app_controller::AppState { headless_mode: true, .. };
    assert(app_controller::open_folder_path(st, root, 1));
    assert(st.open_files.len == 1 && editor_is(st, "needle-1"));
    st.search_query.append("needle");
    st.search_replace.append("updated");
    app_controller::run_ide_search(st);
    assert(st.search_hits.len == 2);
    app_controller::run_workspace_replace_all(st, 2);
    assert(disk_is(first, "updated-1") && disk_is(second, "updated-2") && editor_is(st, "updated-1"));
    assert(app_controller::replay_workspace_replace(st, 3));
    assert(disk_is(first, "needle-1") && disk_is(second, "needle-2") && editor_is(st, "needle-1"));
    assert(app_controller::replay_workspace_replace(st, 4));
    assert(disk_is(first, "updated-1") && disk_is(second, "updated-2") && editor_is(st, "updated-1"));

    // An equal-size external write in the closed file must block both files.
    assert(os::write_file_atomic(second, "outside-2"));
    assert(!app_controller::replay_workspace_replace(st, 5));
    assert(disk_is(first, "updated-1") && disk_is(second, "outside-2") && editor_is(st, "updated-1"));
    assert(os::write_file_atomic(second, "updated-2"));
    assert(app_controller::replay_workspace_replace(st, 6));
    assert(disk_is(first, "needle-1") && disk_is(second, "needle-2") && editor_is(st, "needle-1"));

    // A dirty inactive tab must block redo without consuming the operation.
    app_controller::open_file_by_full_path(st, second, "second.k");
    insert_mark(st);
    app_controller::select_open_file(st, 0);
    assert(app_controller::file_dirty(st, 1) && !app_controller::replay_workspace_replace(st, 7));
    assert(disk_is(first, "needle-1") && disk_is(second, "needle-2") && editor_is(st, "needle-1"));
    app_controller::select_open_file(st, 1);
    assert(editor_is(st, "!needle-2"));
    app_controller::request_close_open_file(st, 1, 8);
    app_controller::execute_confirm_dialog(st, false, 9);
    assert(st.open_files.len == 1 && app_controller::replay_workspace_replace(st, 10));
    assert(disk_is(first, "updated-1") && disk_is(second, "updated-2") && editor_is(st, "updated-1"));

    // Identical paths and content in the new folder must never admit the old undo.
    assert(os::write_file_atomic(other_first, "updated-1") && os::write_file_atomic(other_second, "updated-2"));
    assert(app_controller::open_folder_path(st, other, 11));
    assert(!app_controller::replay_workspace_replace(st, 12));
    assert(disk_is(first, "updated-1") && disk_is(second, "updated-2"));
    assert(disk_is(other_first, "updated-1") && disk_is(other_second, "updated-2") && editor_is(st, "updated-1"));
    write_stdout("PASS two-file workspace undo and redo reject external writes, dirty tabs and folder changes\n");
}

fn main() {
    test_auto_save_guard();
    test_auto_save_timer();
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-docs-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    test_close_set(dir[..]);
    test_response_identity(dir[..]);
    test_merge_mode(dir[..], 0);
    test_merge_mode(dir[..], 1);
    test_merge_mode(dir[..], 2);
    test_merge_edges();
    test_status_panes(dir[..]);
    test_lsp_edits(dir[..]);
    test_recovery(dir[..]);
    test_read_only_disk(dir[..]);
    test_delete_guard(dir[..]);
    test_workspace_replace_history(dir[..]);
}
