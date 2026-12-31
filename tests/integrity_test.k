// Reproduce the editor integrity failures from the KStudio IDE audit.
// Each case gets a fresh controller. Check disk contents independently of UI messages.
import std;
import os;
import json;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.application.app_controller;

var failures: i32 = 0;

fn check(ok: bool, name: const u8[:]) {
    if !ok { failures += 1; }
    write_stdout(str(if ok { "PASS " } else { "FAIL " }, name, "\n"));
}

fn disk_is(path: const u8[:], expected: const u8[:]) -> bool {
    var data: u8[>..] = [];
    return os::read_file(path, data) && data[..] == expected;
}

fn editor_is(st: const app_controller::AppState&, expected: const u8[:]) -> bool {
    var data: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, data);
    return data[..] == expected;
}

fn test_regex_tail(dir: const u8[:]) {
    let path = str(dir, "/sample.k");
    var raw: u8[>..] = [];
    var expected: u8[>..] = [];
    for _ in 256 { raw.push('a'); expected.push('b'); }
    raw.append("TAIL");
    expected.append("TAIL");
    assert(os::write_file_atomic(path, raw[..]));
    var hits: k_tools::SearchHit[>..] = [];
    assert(k_tools::search_workspace_ex(dir, "a", true, false, true, "", "", hits));
    let files, count = k_tools::replace_in_workspace_ex(dir, hits[..], "a", "b", true, false, false, true);
    check(files == 1 && count == 256 && disk_is(path, expected[..]), "01 regex replacement preserves unmatched suffix");
}

fn test_untitled_history() {
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_new_untitled_file(st, 1);
    text_buffer::insert_codepoint(st.editor_buf, 'A');
    app_controller::open_new_untitled_file(st, 2);
    text_buffer::insert_codepoint(st.editor_buf, 'B');
    let first_id = st.open_files[0].document_id;
    let second_id = st.open_files[1].document_id;
    let first_backup = st.open_files[0].backup_key;
    let second_backup = st.open_files[1].backup_key;
    app_controller::select_open_file(st, 0);
    let first_ok = editor_is(st, "A") && text_buffer::undo(st.editor_buf) && editor_is(st, "") &&
                   text_buffer::redo(st.editor_buf) && editor_is(st, "A");
    app_controller::select_open_file(st, 1);
    check(first_ok && first_id > 0 && second_id > 0 && first_id != second_id &&
          first_backup[..] != second_backup[..] && editor_is(st, "B") &&
          text_buffer::undo(st.editor_buf) && editor_is(st, ""),
          "02 untitled tabs keep separate contents and undo histories");
}

fn test_failed_save_as() {
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_new_untitled_file(st, 1);
    text_buffer::insert_codepoint(st.editor_buf, 'A');
    app_controller::open_new_untitled_file(st, 2);
    text_buffer::insert_codepoint(st.editor_buf, 'B');
    app_controller::request_close_open_file(st, 1, 3);
    let prompted = st.dialog_kind == ide_state::DIALOG_CLOSE_DIRTY;
    // In headless mode the native Save As request cannot provide a destination.
    app_controller::execute_confirm_dialog(st, true, 4);
    check(prompted && st.open_files.len == 2 && st.active_file_idx == 1 && editor_is(st, "B") && st.editor_buf.dirty,
          "03 failed Save As leaves the dirty tab intact");
}

fn test_large_file(dir: const u8[:]) {
    let path = str(dir, "/large.k");
    var raw: u8[>..] = [];
    for _ in 300000 { raw.append("x\n"); }
    raw.append("TAIL");
    assert(os::write_file_atomic(path, raw[..]));
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_file_by_full_path(st, path, "large.k");
    text_buffer::insert_codepoint(st.editor_buf, 'A');
    let ok = app_controller::save_active_file(st, 5);
    check(ok && st.editor_buf.lines.len == 300001 && disk_is(path, str("A", raw[..])),
          "04 edit and save a 300001-line file without truncation");
}

fn test_settings(dir: const u8[:]) {
    let path = str(dir, "/.kstudio/settings.json");
    assert(os::make_dir_all(str(dir, "/.kstudio")));
    assert(os::write_file_atomic(path, "{\"editor.fontSize\":19,\"myExtension.extra\":true}"));
    var prefs = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_workspace_settings(dir, prefs));
    prefs.editor_tab_size = 8;
    let saved = kense_storage::save_workspace_settings(dir, prefs);
    var data: u8[>..] = [];
    assert(os::read_file(path, data));
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(data[..], doc, dec);
    let font, has_font = json::as_i64(json::member(root, "editor.fontSize"));
    let extra, has_extra = json::as_bool(json::member(root, "myExtension.extra"));
    var reloaded = kense_storage::DesktopPrefs { .. };
    check(saved && err.len == 0 && has_font && font == 19 && has_extra && extra &&
          kense_storage::load_workspace_settings(dir, reloaded) && reloaded.editor_tab_size == 8,
          "05 workspace preferences preserve existing dotted and extension keys");
}

fn test_open_only(dir: const u8[:]) {
    let opened = str(dir, "/opened.k");
    let closed = str(dir, "/closed.k");
    assert(os::write_file_atomic(opened, "needle"));
    assert(os::write_file_atomic(closed, "needle"));
    var st = app_controller::AppState { headless_mode: true, folder_open: true, .. };
    st.folder_path.append(dir);
    app_controller::open_file_by_full_path(st, opened, "opened.k");
    st.search_query.append("needle");
    st.search_replace.append("changed");
    st.search_only_open_ed = true;
    app_controller::run_ide_search(st);
    let scoped = st.search_hits.len == 1 && st.search_hits[0].file[..] == "opened.k";
    app_controller::run_workspace_replace_all(st, 6);
    check(scoped && disk_is(opened, "changed") && disk_is(closed, "needle"),
          "06 open editors filter limits search and replace");
}

fn test_external_write(dir: const u8[:]) {
    let path = str(dir, "/external.k");
    // Equal-length contents exclude a file-size-only change detector.
    assert(os::write_file_atomic(path, "original_version"));
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_file_by_full_path(st, path, "external.k");
    text_buffer::insert_codepoint(st.editor_buf, 'A');
    st.open_files[0].dirty = true;
    assert(os::write_file_atomic(path, "external_version"));
    let saved = app_controller::save_active_file(st, 7);
    check(!saved && disk_is(path, "external_version") && editor_is(st, "Aoriginal_version") && st.editor_buf.dirty,
          "07 external writes survive conflicting saves while the local edit stays dirty");
}

fn test_failed_write(dir: const u8[:]) {
    let path = str(dir, "/read-only.k");
    assert(os::write_file_atomic(path, "original"));
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_file_by_full_path(st, path, "read-only.k");
    text_buffer::insert_codepoint(st.editor_buf, 'A');
    app_controller::mark_active_editor_dirty(st);
    // The file can become read-only after it was opened. Save must fail closed
    // and leave the in-memory edit available for a later retry.
    assert(chmod(path, 292)); // 0444
    let saved = app_controller::save_active_file(st, 8);
    let retained = editor_is(st, "Aoriginal") && st.editor_buf.dirty && st.open_files[0].dirty;
    assert(chmod(path, 420)); // 0644
    check(!saved && retained && disk_is(path, "original"),
          "08 failed writes preserve the dirty buffer and disk baseline");
}

fn test_grid_save(dir: const u8[:]) {
    let first = str(dir, "/first.k");
    let second = str(dir, "/second.k");
    let third = str(dir, "/third.k");
    let fourth = str(dir, "/fourth.k");
    assert(os::write_file_atomic(first, "first"));
    assert(os::write_file_atomic(second, "second"));
    assert(os::write_file_atomic(third, "third"));
    assert(os::write_file_atomic(fourth, "fourth"));
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_file_by_full_path(st, first, "first.k");
    app_controller::open_file_by_full_path(st, second, "second.k");
    app_controller::open_file_by_full_path(st, third, "third.k");
    app_controller::open_file_by_full_path(st, fourth, "fourth.k");
    app_controller::select_open_file(st, 0);
    app_controller::grid_split_2x2(st, 8);
    app_controller::grid_focus_group(st, 3);
    text_buffer::insert_codepoint(app_controller::active_editor_buf_mut(st), 'Z');
    let saved = app_controller::save_active_file(st, 9);
    check(saved && disk_is(fourth, "Zfourth") && disk_is(first, "first") &&
          disk_is(second, "second") && disk_is(third, "third"),
          "09 save in the fourth editor group changes only its document");
}

fn run_cases() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-integrity-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    test_regex_tail(dir[..]);
    test_untitled_history();
    test_failed_save_as();
    test_large_file(dir[..]);
    test_settings(dir[..]);
    test_open_only(dir[..]);
    test_external_write(dir[..]);
    test_failed_write(dir[..]);
    test_grid_save(dir[..]);
}

fn main() {
    run_cases();
    assert(failures == 0);
}
