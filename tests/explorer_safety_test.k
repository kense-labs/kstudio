// All operations target disposable files and use the same native move as Explorer.
import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.local_fs;
import kstudio.src.infrastructure.storage;
import kstudio.src.application.app_controller;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.ide_state;
import kstudio.src.interfaces.context_menu;

fn disk_is(path: const u8[:], expected: const u8[:]) -> bool {
    var contents: u8[>..] = [];
    return os::read_file(path, contents) && contents[..] == expected;
}

fn test_workspace_selection(root: const u8[:]) {
    var full: u8[>..] = [];
    assert(local_fs::workspace_selection(root, "", false, full) && full[..] == root);
    assert(!local_fs::workspace_selection(root, "", true, full) && full.len == 0);
    assert(!local_fs::workspace_selection(root, "../escape.k", true, full));
    assert(!local_fs::workspace_selection(root, "/tmp/absolute.k", true, full));
    assert(!local_fs::workspace_selection(root, "missing/new.k", true, full));
    assert(!os::is_dir(str(root, "/missing")));
    assert(os::make_dir(str(root, "/project")));
    assert(local_fs::workspace_selection(root, "project", false, full));
    assert(!local_fs::workspace_selection(root, "project/../bad", true, full));
    assert(!local_fs::workspace_selection(root, "project//bad", true, full));
    assert(local_fs::workspace_selection(root, "project/文档.k", true, full));
    assert(full[..] == str(root, "/project/文档.k"));
    assert(os::write_file_atomic(full[..], "original"));
    assert(!local_fs::workspace_selection(root, "project/文档.k", true, full) && full.len == 0);
    assert(local_fs::workspace_selection(root, "project/文档.k", false, full) && disk_is(full[..], "original"));
    assert(local_fs::accepts_workspace_selection(1, false, 512));
    assert(!local_fs::accepts_workspace_selection(1, false, 513));
    assert(!local_fs::accepts_workspace_selection(2, false, 257));
    assert(!local_fs::accepts_workspace_selection(3, false, 12));
    assert(ide_state::can_name_document(20, 20, true));
    assert(!ide_state::can_name_document(20, 21, true));
    assert(!ide_state::can_name_document(20, 20, false));
    assert(!ide_state::can_name_document(0, 0, true));
}

fn test_naming_document(root: const u8[:]) {
    let base = str(root, "/picker");
    assert(os::make_dir_all(base));
    var st = app_controller::AppState { headless_mode: true, .. };
    assert(app_controller::open_folder_path(st, base, 1));
    app_controller::open_new_untitled_file(st, 2);
    let idx = st.active_file_idx;
    let id = st.open_files[idx].document_id;
    text_buffer::insert_codepoint(st.editor_buf, 'K');
    app_controller::mark_active_editor_dirty(st);
    app_controller::open_quick_pick(st, ide_state::QP_SAVE_PATH, "notes.k");
    st.picker_document_id = id;
    st.picker_path_overflow = true;
    let dest = str(base, "/notes.k");
    assert(!app_controller::confirm_workspace_path(st, 3) && !os::file_exists(dest));
    assert(st.quick_open_visible && st.editor_buf.dirty);
    st.picker_path_overflow = false;
    assert(os::write_file_atomic(dest, "keep"));
    assert(!app_controller::confirm_workspace_path(st, 4) && disk_is(dest, "keep"));
    assert(st.quick_open_visible && st.editor_buf.dirty);
    st.quick_search.clear();
    st.quick_search.append("文档.k");
    let target = str(base, "/文档.k");
    assert(app_controller::confirm_workspace_path(st, 5));
    assert(!st.quick_open_visible && st.active_input == app_controller::INPUT_EDITOR);
    assert(st.open_files[idx].document_id == id && st.open_files[idx].full_path[..] == target);
    assert(!st.editor_buf.dirty && disk_is(target, "K"));
    app_controller::open_quick_pick(st, ide_state::QP_SAVE_PATH, "stale.k");
    st.picker_document_id = id;
    assert(!app_controller::confirm_workspace_path(st, 6));
    assert(!st.quick_open_visible && !os::file_exists(str(base, "/stale.k")));
    assert(disk_is(target, "K") && disk_is(dest, "keep"));
    write_stdout("PASS naming an untitled document enforces identity and preserves existing files\n");
}

fn test_collision(root: const u8[:]) {
    var path: u8[>..] = [];
    let a = str(root, "/source.k");
    let b = str(root, "/taken.k");
    assert(os::write_file_atomic(a, "keep source"));
    assert(os::write_file_atomic(b, "keep target"));
    assert(!local_fs::publish_staged_file(a, b));
    assert(disk_is(a, "keep source") && disk_is(b, "keep target"));
    let published = str(root, "/published.k");
    assert(local_fs::publish_staged_file(a, published));
    assert(disk_is(published, "keep source"));
    assert(os::delete_file(published) && disk_is(a, "keep source"));
    assert(!local_fs::rename_workspace_entry(a, "taken.k", path) && path.len == 0);
    assert(disk_is(a, "keep source") && disk_is(b, "keep target"));
    assert(!local_fs::rename_workspace_entry(a, "../escape.k", path));
    assert(!local_fs::create_workspace_file(root, "taken.k", path));
    assert(!local_fs::create_workspace_file(root, "..\\other.k", path));
    assert(!local_fs::create_workspace_file(root, "C:/drive.k", path));
    assert(local_fs::creation_path_fits(510, 1, 1));
    assert(!local_fs::creation_path_fits(511, 1, 1));
    assert(local_fs::creation_path_fits(511, 1, 0));
    assert(disk_is(b, "keep target"));
    assert(local_fs::duplicate_workspace_entry(a, path));
    let copy_path = str(root, "/source_copy.k");
    assert(path[..] == copy_path && disk_is(copy_path, "keep source"));
    assert(os::write_file_atomic(copy_path, "keep previous duplicate"));
    assert(!local_fs::duplicate_workspace_entry(a, path));
    assert(disk_is(copy_path, "keep previous duplicate"));
    assert(local_fs::create_workspace_dir(root, "old"));
    assert(local_fs::create_workspace_dir(root, "existing"));
    assert(!local_fs::rename_workspace_entry(str(root, "/old"), "existing", path));
    assert(os::is_dir(str(root, "/old")) && os::is_dir(str(root, "/existing")));
    assert(local_fs::create_workspace_file(root, "a/b/new.k", path));
    assert(path[..] == str(root, "/a/b/new.k") && disk_is(path[..], ""));
    assert(symlink(str(root, "/existing"), str(root, "/alias")));
    assert(!local_fs::create_workspace_file(root, "alias/no.k", path));
    assert(!os::file_exists(str(root, "/existing/no.k")));
    assert(local_fs::rename_workspace_entry(a, "renamed.k", path));
    assert(!os::file_exists(a) && disk_is(path[..], "keep source"));
    assert(local_fs::relocated_path_fits(20, 32, 500));
    assert(!local_fs::relocated_path_fits(20, 33, 500));
    write_stdout("PASS native exclusive rename, create and duplicate preserve existing files and folders\n");
}

fn find_entry(st: const app_controller::AppState&, path: const u8[:]) -> i64 {
    for i in st.tree_entries.len {
        if st.tree_entries[i].full_path[..] == path { return i; }
    }
    return -1;
}

fn rename_path(st: app_controller::AppState&, path: const u8[:], name: const u8[:]) {
    let idx = find_entry(st, path);
    assert(idx >= 0);
    app_controller::begin_explorer_rename(st, idx, 5);
    assert(st.explorer_rename_idx == idx);
    st.explorer_rename_buf.clear();
    st.explorer_rename_buf.append(name);
    app_controller::commit_explorer_rename(st, 6);
}

fn edit(st: app_controller::AppState&) {
    text_buffer::insert_codepoint(st.editor_buf, '!');
    app_controller::mark_active_editor_dirty(st);
}

fn assert_editor(st: const app_controller::AppState&, value: const u8[:]) {
    var content: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, content);
    assert(content[..] == value);
}

fn test_dirty_tabs(dir: const u8[:]) {
    let root = str(dir, "/editors");
    let profile = str(dir, "/recovery");
    let old = str(root, "/src");
    let draft = str(old, "/nested/draft.txt");
    let current = str(old, "/active.txt");
    let sibling = str(root, "/src-old/keep.txt");
    let dest = str(root, "/moved");
    let moved_draft = str(dest, "/nested/draft.txt");
    let moved_active = str(dest, "/active.txt");
    assert(os::make_dir_all(str(old, "/nested")) && os::make_dir_all(str(root, "/src-old")));
    assert(os::write_file_atomic(draft, "draft") && os::write_file_atomic(current, "active"));
    assert(os::write_file_atomic(sibling, "unrelated"));
    var st = app_controller::AppState { headless_mode: true, .. };
    st.data_dir.append(profile);
    assert(app_controller::open_folder_path(st, root, 1));
    app_controller::open_file_by_full_path(st, sibling, "keep.txt");
    let untouched_idx = st.active_file_idx;
    app_controller::open_file_by_full_path(st, draft, "draft.txt");
    let draft_idx = st.active_file_idx;
    edit(st);
    let draft_id = st.open_files[draft_idx].document_id;
    let digest = st.open_files[draft_idx].disk_digest;
    assert(kense_storage::save_hot_backup(profile, draft, "!draft", digest[..]));
    app_controller::open_file_by_full_path(st, current, "active.txt");
    let active_idx = st.active_file_idx;
    edit(st);
    let active_id = st.open_files[active_idx].document_id;
    let revision = st.open_files[active_idx].revision;
    rename_path(st, old, "src-old");
    assert(st.open_files[active_idx].full_path[..] == current && disk_is(current, "active"));
    rename_path(st, old, "moved");
    assert(!os::is_dir(old) && disk_is(moved_draft, "draft") && disk_is(moved_active, "active"));
    assert(st.open_files[draft_idx].document_id == draft_id && st.open_files[draft_idx].full_path[..] == moved_draft);
    assert(st.open_files[draft_idx].disk_digest == digest && st.open_files[draft_idx].name[..] == "draft.txt");
    assert(st.open_files[active_idx].document_id == active_id && st.open_files[active_idx].full_path[..] == moved_active);
    assert(st.open_files[active_idx].revision != revision && st.open_files[active_idx].name[..] == "active.txt");
    assert(st.open_files[untouched_idx].full_path[..] == sibling && disk_is(sibling, "unrelated"));
    assert(app_controller::file_dirty(st, draft_idx) && app_controller::file_dirty(st, active_idx));
    assert_editor(st, "!active");
    var paths: u8[..512][>..] = [];
    var arena: u8[>..] = [];
    var offsets: i64[>..] = [];
    var sizes: i64[>..] = [];
    var digests: u8[..64][>..] = [];
    assert(kense_storage::list_hot_backups_with_digest(profile, paths, arena, offsets, sizes, digests) == 2);
    for i in paths.len {
        assert(paths[i][..] == moved_draft || paths[i][..] == moved_active);
        if paths[i][..] == moved_draft {
            assert(arena[offsets[i]..offsets[i]+sizes[i]] == "!draft" && digests[i] == digest);
        }
    }
    assert(app_controller::save_active_file(st, 7) && disk_is(moved_active, "!active"));
    app_controller::select_open_file(st, draft_idx);
    assert_editor(st, "!draft");
    assert(app_controller::save_active_file(st, 8) && disk_is(moved_draft, "!draft"));
    assert(!os::is_dir(old));
    let parent = find_entry(st, dest);
    assert(parent >= 0 && local_fs::expand_dir_children(st.tree_entries, parent));
    rename_path(st, moved_active, "renamed.txt");
    assert(st.open_files[active_idx].name[..] == "renamed.txt");
    assert(st.open_files[active_idx].full_path[..] == str(dest, "/renamed.txt"));
    assert(disk_is(str(dest, "/renamed.txt"), "!active"));
    write_stdout("PASS directory and file moves preserve dirty active and inactive tabs, recovery keys, sibling paths and save destinations\n");
}

fn test_stale_selection(dir: const u8[:]) {
    let root = str(dir, "/changed");
    let source = str(root, "/old.txt");
    let target = str(root, "/new.txt");
    assert(os::make_dir_all(root) && os::write_file_atomic(source, "first"));
    assert(os::write_file_atomic(target, "second"));
    var st = app_controller::AppState { headless_mode: true, .. };
    assert(app_controller::open_folder_path(st, root, 1));
    app_controller::open_file_by_full_path(st, target, "new.txt");
    edit(st);
    assert(os::delete_file(target));
    // A missing destination can still be occupied by a modified editor.
    rename_path(st, source, "new.txt");
    assert(!os::file_exists(target) && disk_is(source, "first"));
    assert_editor(st, "!second");

    let other = str(root, "/earlier.txt");
    let idx = find_entry(st, source);
    app_controller::open_context_menu(st, ide_state::CTX_EXPLORER, 10.0, 10.0, idx, 2);
    assert(os::write_file_atomic(other, "original"));
    assert(os::write_file_atomic(str(root, "/earlier2.txt"), "reordered"));
    app_controller::refresh_explorer(st);
    assert(st.tree_entries[idx].full_path[..] != source);
    context_menu::execute_action(st, 3, 3);
    assert(st.explorer_rename_idx == -1 && disk_is(source, "first") && disk_is(other, "original"));
    write_stdout("PASS rename rejects a deleted but dirty destination and a reordered context-menu selection\n");
}

fn test_long_parent(dir: const u8[:]) {
    let root = str(dir, "/deep");
    var a: u8[>..] = []; a.resize(135, 'a');
    var b: u8[>..] = []; b.resize(135, 'b');
    let top = str(root, "/t");
    let mid = str(top, "/", a[..]);
    let parent = str(mid, "/", b[..]);
    assert(parent.len > 256 && parent.len < 490 && os::make_dir_all(parent));
    var st = app_controller::AppState { headless_mode: true, .. };
    assert(app_controller::open_folder_path(st, root, 1));
    assert(local_fs::expand_dir_children(st.tree_entries, find_entry(st, top)));
    assert(local_fs::expand_dir_children(st.tree_entries, find_entry(st, mid)));
    let idx = find_entry(st, parent);
    assert(idx >= 0);
    app_controller::open_context_menu(st, ide_state::CTX_EXPLORER, 10.0, 10.0, idx, 2);
    context_menu::execute_action(st, 1, 3);
    assert(st.explorer_new_mode == 1 && st.explorer_new_parent[..] == parent);
    st.explorer_new_name.append("child.txt");
    app_controller::create_explorer_item(st, 4);
    let created = str(parent, "/child.txt");
    assert(disk_is(created, "") && !os::file_exists(str(root, "/child.txt")));
    assert(st.open_files[st.active_file_idx].full_path[..] == created);
    var selected: u8[..512] = "";
    assert(local_fs::selected_parent(root, created, false, selected) && selected[..] == parent);
    var leaf: u8[>..] = [];
    leaf.resize(509 - parent.len, 's');
    let deep_file = str(parent, "/", leaf[..]);
    assert(deep_file.len == 510 && os::write_file_atomic(deep_file, "deep"));
    app_controller::open_file_by_full_path(st, deep_file, leaf[..]);
    edit(st);
    rename_path(st, top, "longer");
    assert(st.open_files[st.active_file_idx].full_path[..] == deep_file && disk_is(deep_file, "deep"));
    assert_editor(st, "!deep");
    var impossible: u8[>..] = [];
    impossible.resize(512 - parent.len, 'v');
    var out: u8[>..] = [];
    assert(!local_fs::create_workspace_file(parent, impossible[..], out));
    assert(!os::file_exists(str(parent, "/", impossible[..])));
    assert(!local_fs::create_workspace_dir(parent, impossible[..]));
    assert(!local_fs::selected_parent(root, "", true, selected) && selected.len == 0);
    let missing = str(root, "/vanished");
    assert(os::make_dir_all(missing));
    app_controller::refresh_explorer(st);
    app_controller::begin_explorer_create(st, find_entry(st, missing), 2, 7);
    assert(st.explorer_new_mode == 2 && os::delete_dir(missing));
    st.explorer_new_name.append("wrong");
    app_controller::create_explorer_item(st, 8);
    assert(!os::is_dir(str(root, "/wrong")));
    write_stdout("PASS long context-menu parent, vanished parent and over-limit descendants never redirect writes\n");
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-explorer-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    test_collision(dir[..]);
    test_workspace_selection(dir[..]);
    test_naming_document(dir[..]);
    test_dirty_tabs(dir[..]);
    test_stale_selection(dir[..]);
    test_long_parent(dir[..]);
}
