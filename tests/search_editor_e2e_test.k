import std;
import os;
import kui;
import gfx;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.platform_adapter;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_view;

var stamp: i64 = 100;

fn frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    stamp += 40;
    if ui.events.len > 0 { kui_ui::dispatch_events(ui); }
    kense_motion::begin_frame(stamp, true);
    ui.begin_frame(1600.0, 930.0, 1.0);
    app_controller::handle_keyboard(st, ui, stamp);
    let root = ide_view::render_ide(ui, st, stamp);
    kui_ui::finish_frame(ui, dl, root.idx);
    ui.clear_events();
}


fn click(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, id: u64) {
    let b = ui.bounds_of(id);
    if b.size.width <= 0.0 { print("missing widget ", id, " ", st.toast_text[..], "\n"); }
    assert(b.size.width > 0.0 && b.size.height > 0.0);
    let x = b.origin.x + b.size.width * 0.5;
    let y = b.origin.y + b.size.height * 0.5;
    assert(x > 0.0 && x < 1600.0 && y > 0.0 && y < 930.0);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    frame(ui, st, dl);
    frame(ui, st, dl);
}



fn disk_is(path: const u8[:], expected: const u8[:]) -> bool {
    var data: u8[>..] = [];
    return os::read_file(path, data) && data[..] == expected;
}
fn editor_is(st: const app_controller::AppState&, expected: const u8[:]) -> bool {
    var actual: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, actual);
    return actual[..] == expected;
}
fn type_text(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, value: const u8[:]) {
    for i in value.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: value[i], .. }, "");
    }
    frame(ui, st, dl);
    frame(ui, st, dl);
}

fn key(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, name: const u8[:], undo: bool = false, redo: bool = false) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, meta: undo || redo, shift: redo, .. }, name);
    frame(ui, st, dl);
    frame(ui, st, dl);
}

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-editor-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let a = str(root[..], "/main.k");
    let b = str(root[..], "/second.k");
    assert(os::write_file_atomic(a, "needle-1") && os::write_file_atomic(b, "needle-2"));
    var st = app_controller::AppState { reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    app_controller::enter_workspace(st);
    st.zh = false;
    assert(app_controller::open_folder_path(st, root[..], 0, false));
    app_controller::open_file_by_full_path(st, a, "main.k");
    app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_SEARCH, false);
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_hash("ks-open-search-editor"));
    assert(st.search_editor_open && kui_ui::drawlist_has_text(dl, "Search Editor"));
    click(ui, st, dl, kui_ui::eid_hash("ks-search-query"));
    type_text(ui, st, dl, "needle");
    key(ui, st, dl, "Return");
    assert(st.search_hits.len == 2 && editor_is(st, "needle-1"));
    key(ui, st, dl, "Tab");
    assert(st.active_input == app_controller::INPUT_IDE_REPLACE);
    type_text(ui, st, dl, "done");
    st.open_files[0].read_only = true;
    key(ui, st, dl, "Return");
    assert(!app_controller::review_current(st) && st.active_input == app_controller::INPUT_IDE_REPLACE);
    st.open_files[0].read_only = false;
    key(ui, st, dl, "Return");
    assert(app_controller::review_current(st) && st.review_files.len == 2);
    assert(kui_ui::drawlist_has_text(dl, "Replace Preview") && kui_ui::drawlist_has_text(dl, "−  needle") && kui_ui::drawlist_has_text(dl, "+  done"));
    assert(disk_is(a, "needle-1") && disk_is(b, "needle-2"));
    type_text(ui, st, dl, "X");
    assert(st.review_files.len == 0 && !app_controller::apply_search_changes(st, stamp));
    click(ui, st, dl, kui_ui::eid_hash("ks-search-preview"));
    key(ui, st, dl, "Escape");
    assert(st.search_editor_open && st.review_files.len == 0 && disk_is(a, "needle-1"));
    click(ui, st, dl, kui_ui::eid_hash("ks-search-preview"));
    click(ui, st, dl, kui_ui::eid_hash("ks-search-apply"));
    assert(st.search_editor_open && st.batch_files.len == 2 && st.search_hits.len == 0);
    assert(disk_is(a, "doneX-1") && disk_is(b, "doneX-2") && editor_is(st, "doneX-1"));
    click(ui, st, dl, kui_ui::eid_hash("ks-search-replay"));
    assert(st.batch_undone && disk_is(a, "needle-1") && disk_is(b, "needle-2") && editor_is(st, "needle-1"));
    click(ui, st, dl, kui_ui::eid_hash("ks-search-preview"));
    assert(os::write_file_atomic(b, "extern-2"));
    click(ui, st, dl, kui_ui::eid_hash("ks-search-apply"));
    assert(st.batch_undone && st.batch_files.len == 2 && disk_is(a, "needle-1") && disk_is(b, "extern-2"));
    assert(os::write_file_atomic(b, "needle-2"));
    key(ui, st, dl, "z", false, true);
    assert(!st.batch_undone && disk_is(a, "doneX-1") && disk_is(b, "doneX-2"));
    key(ui, st, dl, "z", true);
    assert(st.batch_undone && editor_is(st, "needle-1") && disk_is(b, "needle-2"));
    var lines: u8[>..] = [];
    for i in 35 { lines.append("needle\n"); }
    assert(os::write_file_atomic(b, lines[..]));
    click(ui, st, dl, kui_ui::eid_hash("ks-search-refresh"));
    assert(st.search_hits.len == 36);
    click(ui, st, dl, kui_ui::eid_hash("ks-search-next"));
    assert(st.review_first == 32);
    let base = kui_ui::eid_index(kui_ui::eid_hash("ks-search-row"), st.search_generation);
    click(ui, st, dl, kui_ui::eid_index(base, 32));
    assert(!st.search_editor_open && editor_is(st, lines[..]));
    print("PASS Search Editor and multi-file preview, stale inputs, external conflict, disk apply, undo/redo, paging and navigation\n");
}
