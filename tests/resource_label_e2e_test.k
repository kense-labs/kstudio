import std;
import os;
import kui;
import kgpui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.exthost_bridge;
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
    assert(b.size.width > 0.0 && b.size.height > 0.0);
    let x = b.origin.x + b.size.width * 0.5;
    let y = b.origin.y + b.size.height * 0.5;
    assert(x > 0.0 && x < 1600.0 && y > 0.0 && y < 930.0);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    frame(ui, st, dl);
    frame(ui, st, dl);
}



fn key(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, name: const u8[:], shift: bool = false, meta: bool = false) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, shift: shift, meta: meta, .. }, name);
    frame(ui, st, dl);
}


fn query(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, value: const u8[:]) {
    key(ui, st, dl, "P", false, true);
    assert(st.quick_open_visible);
    for i in value.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: value[i], .. }, "");
    }
    frame(ui, st, dl);
    frame(ui, st, dl);
}

fn session(root: const u8[:], previous: bool) {
    var profile: u8[>..] = [];
    assert(env("KSTUDIO_DATA_DIR", profile) && profile.len > 0);
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, headless_mode: !previous, .. };
    let core = str(root, "/core");
    let file_a = str(root, "/main.k");
    let file_b = str(core, "/main.k");
    let large = str(root, "/large.txt");
    app_controller::init_app(st, false, previous);
    defer { if previous { async_worker::stop(st.workers); } };
    st.zh = false;
    if previous {
        assert(st.folder_open && st.folder_path[..] == root);
        assert(st.workspace_roots.len == 2 && st.workspace_roots[1].label[..] == "Engine");
        assert(st.active_file_idx >= 0 && st.open_files[st.active_file_idx].full_path[..] == large);
        app_controller::skip_splash(st);
        if st.screen == kense_workspace::SCREEN_WELCOME { key(ui, st, dl, "Return"); }
        assert(st.screen == kense_workspace::SCREEN_WORKSPACE);
        st.headless_mode = true;
        frame(ui, st, dl);
        frame(ui, st, dl);
        assert(kui_ui::drawlist_has_text(dl, "Large file"));
        query(ui, st, dl, "edt engine");
        assert(kui_ui::drawlist_has_text(dl, "Engine/main.k"));
        key(ui, st, dl, "Return");
        frame(ui, st, dl);
        assert(st.open_files[st.active_file_idx].full_path[..] == file_b && !kui_ui::drawlist_has_text(dl, "Large file"));
        print("PASS restart restores nested alias, duplicate-tab identity and active large-file status\n");
        return;
    }
    assert(os::make_dir_all(core));
    assert(os::write_file_atomic(file_a, "// label_needle A\n"));
    assert(os::write_file_atomic(file_b, "// label_needle B\n"));
    assert(app_controller::open_folder_path(st, root, stamp));
    app_controller::enter_workspace(st);
    assert(app_controller::add_workspace_root(st, core, "Engine"));
    st.active_workspace_root = 0;
    app_controller::open_file_by_full_path(st, file_b, "main.k");
    app_controller::open_file_by_full_path(st, file_a, "main.k");
    st.active_input = app_controller::INPUT_EDITOR;
    st.ide_bottom_panel = false;
    frame(ui, st, dl);
    frame(ui, st, dl);
    query(ui, st, dl, "main.k");
    assert(st.picker_hits.len == 2 && kui_ui::drawlist_has_text(dl, "Engine/main.k"));
    let target: i64 = if ends_with(st.picker_hits[0].file[..], "core/main.k") { 0 } else { 1 };
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-quick-open-row"), target));
    assert(st.open_files[st.active_file_idx].full_path[..] == file_b);
    query(ui, st, dl, "edt engine");
    assert(kui_ui::drawlist_has_text(dl, "Engine/main.k"));
    key(ui, st, dl, "Escape");
    key(ui, st, dl, "F", true, true);
    assert(st.active_input == app_controller::INPUT_IDE_SEARCH);
    st.search_query.clear();
    st.search_query.append("label_needle");
    app_controller::run_ide_search(st);
    st.search_list_mode = false;
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(st.search_hits.len == 2 && kui_ui::drawlist_has_text(dl, "Engine/main.k"));
    click(ui, st, dl, kui_ui::eid_hash("kense-srch-listmode"));
    assert(st.search_list_mode && kui_ui::drawlist_has_text(dl, "Engine/main.k:1"));
    let hit: i64 = if ends_with(st.search_hits[0].file[..], "core/main.k") { 0 } else { 1 };
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-srch-hit"), hit));
    assert(st.open_files[st.active_file_idx].full_path[..] == file_b);
    print("PASS Cmd+P, editor picker, grouped and flat ripgrep labels, mouse opens correct duplicate main.k\n");
    var bytes: u8[>..] = [];
    for _ in 50000 { bytes.push(10); }
    assert(os::write_file_atomic(large, bytes[..]));
    app_controller::open_file_by_full_path(st, large, "large.txt");
    frame(ui, st, dl);
    assert(st.editor_buf.load_complete && st.editor_buf.large_file_mode && text_buffer::can_save(st.editor_buf));
    assert(kui_ui::drawlist_has_text(dl, "Large file") && ui.bounds_of(kui_ui::eid_hash("kense-st-file-limit")).size.width > 0.0);
    st.zh = true;
    frame(ui, st, dl);
    assert(kui_ui::drawlist_has_text(dl, "大文件"));
    st.zh = false;
    st.headless_mode = false;
    st.prefs_dirty = true;
    app_controller::flush_prefs_if_dirty(st, false);
    app_controller::persist_workspace_state(st);
    st.headless_mode = true;
    for _ in 950000 { bytes.push(10); }
    let partial = str(root, "/partial.txt");
    assert(os::write_file_atomic(partial, bytes[..]));
    app_controller::open_file_by_full_path(st, partial, "partial.txt");
    frame(ui, st, dl);
    assert(!st.editor_buf.load_complete && st.open_files[st.active_file_idx].read_only);
    assert(kui_ui::drawlist_has_text(dl, "Partial file") && !app_controller::save_active_file(st, stamp));
    var disk: u8[>..] = [];
    assert(read_file(partial, disk) && disk[..] == bytes[..]);
    print("PASS 50001 lines show editable large-file status, 1000001 lines show read-only partial load and protect disk\n");
}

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

fn main() {
    let argv = args();
    if argv.len == 3 { session(argv[2], argv[1] == "--previous"); return; }
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-label-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    run_phase(argv[0], "--first", root[..]);
    run_phase(argv[0], "--previous", root[..]);
}

