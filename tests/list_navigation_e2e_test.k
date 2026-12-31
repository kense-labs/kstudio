import std;
import os;
import kui;
import kgpui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_view;

var stamp: i64 = 100;

fn frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    stamp += 40;
    if ui.events.len > 0 { kui_ui::dispatch_events(ui); }
    kense_motion::begin_frame(stamp, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    app_controller::handle_keyboard(st, ui, stamp);
    let root = ide_view::render_ide(ui, st, stamp);
    kui_ui::finish_frame(ui, dl, root.idx);
    ui.clear_events();
}

fn key(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, name: const u8[:], shift: bool = false, meta: bool = false) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, shift: shift, meta: meta, .. }, name);
    frame(ui, st, dl);
}


fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-lists-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let folder = str(dir[..], "/aaa");
    assert(os::make_dir_all(folder));
    assert(os::write_file_atomic(str(folder, "/leaf.k"), "fn leaf() {}\n"));
    for i in 60 {
        var file: u8[..32] = "row_";
        format(file, i);
        file.append(".k");
        assert(os::write_file_atomic(str(dir[..], "/", file[..]), "fn item() {}\n"));
    }
    var content: u8[>..] = [];
    for i in 103 { content.append("// 中文 find_this_token\n"); }
    let target = str(dir[..], "/zz.k");
    assert(os::write_file_atomic(target, content[..]));
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir[..], stamp));
    app_controller::enter_workspace(st);
    st.ide_bottom_panel = false;
    frame(ui, st, dl);
    frame(ui, st, dl);
    key(ui, st, dl, "E", true, true);
    assert(st.active_input == app_controller::INPUT_PRIMARY_LIST && st.list_pos == 0);
    let first = st.list_rows[0];
    assert(st.tree_entries[first].full_path[..] == folder);
    if st.tree_entries[first].expanded { key(ui, st, dl, "Left"); }
    let count = st.list_rows.len;
    key(ui, st, dl, "Right");
    assert(st.tree_entries[first].expanded && st.list_rows.len == count + 1);
    key(ui, st, dl, "Right");
    assert(st.list_pos == 1 && st.tree_entries[st.list_rows[1]].name[..] == "leaf.k");
    key(ui, st, dl, "Left");
    assert(st.list_pos == 0);
    key(ui, st, dl, "Left");
    assert(!st.tree_entries[first].expanded && st.list_rows.len == count);
    key(ui, st, dl, "Down");
    key(ui, st, dl, "Down", true);
    assert(st.list_pos == 2 && st.list_anchor == 1);
    var selected: u8[>..] = [];
    assert(app_controller::selected_list_text(st, selected));
    assert(selected[..] == str(st.tree_entries[st.list_rows[1]].full_path[..], "\n", st.tree_entries[st.list_rows[2]].full_path[..]));
    key(ui, st, dl, "PageDown");
    assert(st.list_pos > 2 && st.explorer_scroll_top > 0);
    key(ui, st, dl, "End");
    assert(st.list_pos == count - 1 && st.explorer_row_ids[st.explorer_row_ids.len - 1] == st.list_rows[st.list_pos]);
    key(ui, st, dl, "Return");
    assert(st.active_file_idx >= 0 && st.open_files[st.active_file_idx].full_path[..] == target);
    assert(st.active_input == app_controller::INPUT_EDITOR && !st.editor_buf.dirty);
    write_stdout("PASS measured Explorer, parent and child, collapse, range, viewport paging and last file Enter\n");
    key(ui, st, dl, "F", true, true);
    assert(st.active_input == app_controller::INPUT_IDE_SEARCH);
    st.search_query.clear();
    st.search_query.append("find_this_token");
    app_controller::run_ide_search(st);
    st.search_list_mode = false;
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(st.search_hits.len == 103 && st.list_rows.len == 80);
    key(ui, st, dl, "Tab");
    assert(st.active_input == app_controller::INPUT_PRIMARY_LIST && st.list_pos == 0);
    key(ui, st, dl, "Down", true);
    assert(st.list_anchor == 0 && st.list_pos == 1);
    assert(app_controller::selected_list_text(st, selected));
    assert(find(selected[..], "zz.k:1: ") >= 0 && find(selected[..], "zz.k:2: ") >= 0);
    key(ui, st, dl, "A", false, true);
    frame(ui, st, dl);
    assert(st.list_anchor == 0 && st.list_pos == 79);
    let full = ui.bounds_of(kui_ui::eid_index(kui_ui::eid_hash("kense-search-list"), 0));
    let tail = ui.bounds_of(kui_ui::eid_index(kui_ui::eid_hash("kense-srch-hit"), 79));
    print("Full page bottom ", tail.origin.y + tail.size.height, " viewport ", full.origin.y + full.size.height, "\n");
    assert(tail.size.height > 0.0 && tail.origin.y >= full.origin.y - 1.0 &&
        tail.origin.y + tail.size.height <= full.origin.y + full.size.height + 1.0);
    key(ui, st, dl, "End");
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(st.search_page == 80 && st.list_rows[st.list_pos] == 102);
    let list = ui.bounds_of(kui_ui::eid_index(kui_ui::eid_hash("kense-search-list"), 80));
    let last = ui.bounds_of(kui_ui::eid_index(kui_ui::eid_hash("kense-srch-hit"), 102));
    print("Last hit bottom ", last.origin.y + last.size.height, " viewport bottom ", list.origin.y + list.size.height, "\n");
    assert(last.size.height > 0.0 && last.origin.y >= list.origin.y - 1.0 &&
        last.origin.y + last.size.height <= list.origin.y + list.size.height + 1.0);
    key(ui, st, dl, "PageUp");
    frame(ui, st, dl);
    assert(st.search_page == 0 && st.list_rows[st.list_pos] == 79);
    key(ui, st, dl, "Down");
    assert(st.search_page == 80 && st.list_rows[st.list_pos] == 80);
    key(ui, st, dl, "Home");
    assert(st.search_page == 0 && st.list_pos == 0);
    st.search_list_mode = true;
    frame(ui, st, dl);
    key(ui, st, dl, "PageDown");
    key(ui, st, dl, "Down");
    assert(st.list_rows[st.list_pos] == 81);
    key(ui, st, dl, "Return");
    assert(st.active_input == app_controller::INPUT_EDITOR && st.editor_buf.cursor_line == 81);
    assert(!st.editor_buf.dirty && st.editor_buf.undo_len == 0);
    key(ui, st, dl, "F", true, true);
    key(ui, st, dl, "Tab");
    key(ui, st, dl, "Escape");
    assert(st.active_input == app_controller::INPUT_IDE_SEARCH);
    st.search_query.clear();
    app_controller::run_ide_search(st);
    key(ui, st, dl, "Tab");
    key(ui, st, dl, "Return");
    assert(st.list_pos == -1 && st.editor_buf.cursor_line == 81 && !st.editor_buf.dirty);
    write_stdout("PASS 103 real search hits, grouped and flat results, viewport reveal, both page boundaries, exact jump, Escape and empty result guard\n");
}
