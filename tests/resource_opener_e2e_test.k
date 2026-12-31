import std;
import os;
import kui;
import kgpui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.resource_opener;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.domain.lsp_protocol;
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



fn follow(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, meta: bool) {
    let b = ui.bounds_of(kui_ui::eid_index(kui_ui::eid_hash("kense-ide-line"), 0));
    assert(b.size.width > 180.0 && b.size.height > 0.0);
    let x = b.origin.x + 115.0;
    let y = b.origin.y + b.size.height * 0.5;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, meta: meta, ctrl: !meta, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, meta: meta, ctrl: !meta, clicks: 1, .. }, "");
    frame(ui, st, dl);
    frame(ui, st, dl);
}

fn check_target(st: app_controller::AppState&, path: const u8[:]) {
    assert(st.active_file_idx >= 0 && st.open_files[st.active_file_idx].full_path[..] == path);
    assert(st.editor_buf.cursor_line == 1 && st.editor_buf.cursor_col == 7);
}

fn session(root: const u8[:], previous: bool) {
    var profile: u8[>..] = [];
    assert(env("KSTUDIO_DATA_DIR", profile) && profile.len > 0);
    let source = str(root, "/main.k");
    let folder = str(root, "/second");
    let target = str(folder, "/例 test.txt");
    let uri = str("file://", folder, "/%E4%BE%8B%20test.txt#L2,4");
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, headless_mode: !previous, .. };
    if previous {
        app_controller::init_app(st, false, true);
        defer async_worker::stop(st.workers);
        assert(st.folder_open && st.folder_path[..] == root);
        check_target(st, target);
        assert(st.workspace_roots.len == 2 && !st.ide_right_panel);
        print("PASS next process restores file URI target, UTF-8 caret, both roots and pure IDE\n");
        return;
    }
    assert(os::make_dir_all(folder));
    assert(os::write_file_atomic(source, str("// ", uri, "\nfn main() {}\n")));
    assert(os::write_file_atomic(target, "first\n中😀value\n"));
    assert(os::write_file_atomic(str(root, "/ref.k"), "first\nsecond\n"));
    assert(kense_storage::set_workspace_trusted(root, true));
    app_controller::init_app(st, false, false);
    st.zh = false;
    st.auto_check_updates = false;
    assert(app_controller::open_cli_target(st, source, stamp));
    assert(app_controller::add_workspace_root(st, folder, "Second"));
    st.active_workspace_root = 0;
    st.ide_bottom_panel = false;
    async_worker::start(st.workers);
    defer async_worker::stop(st.workers);
    st.headless_mode = false;
    app_controller::send_lsp_did_open_active(st);
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, stamp);
        if st.lsp_state == lsp_protocol::LSP_READY { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(st.lsp_state == lsp_protocol::LSP_READY);
    frame(ui, st, dl);
    frame(ui, st, dl);
    follow(ui, st, dl, true);
    check_target(st, target);
    assert(st.folder_path[..] == root);
    key(ui, st, dl, "P", false, true);
    assert(st.quick_open_visible);
    key(ui, st, dl, "Escape");
    click(ui, st, dl, kui_ui::eid_hash("kense-ide-nav-back"));
    assert(st.open_files[st.active_file_idx].full_path[..] == source);
    assert(st.editor_buf.cursor_col > 3);
    click(ui, st, dl, kui_ui::eid_hash("kense-ide-nav-fwd"));
    check_target(st, target);
    click(ui, st, dl, kui_ui::eid_hash("kense-ide-nav-back"));
    st.editor_buf.cursor_line = 1;
    st.editor_buf.cursor_col = 0;
    text_buffer::insert_codepoint(st.editor_buf, ' ');
    app_controller::mark_active_editor_dirty(st);
    frame(ui, st, dl);
    follow(ui, st, dl, false);
    check_target(st, target);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, ctrl: true, .. }, "-");
    frame(ui, st, dl);
    assert(st.editor_buf.dirty && text_buffer::line_text(st.editor_buf, 1) == " fn main() {}");
    print("PASS real K LSP, Cmd/Ctrl-click opens nested URI, Back and Forward preserve exact caret and dirty source\n");
    st.ide_bottom_panel = true;
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_OUTPUT;
    st.k_tool_output.clear();
    st.k_tool_output.append("ref.k:2:4 message\n");
    st.k_tool_output.append(uri);
    frame(ui, st, dl);
    frame(ui, st, dl);
    let output = kui_ui::eid_hash("kense-out-line");
    click(ui, st, dl, kui_ui::eid_index(output, 0));
    assert(st.open_files[st.active_file_idx].name[..] == "ref.k" && st.editor_buf.cursor_line == 1 && st.editor_buf.cursor_col == 3);
    click(ui, st, dl, kui_ui::eid_index(output, 1));
    check_target(st, target);
    let before = st.open_files.len;
    assert(!app_controller::open_resource_link(st, "file://remote/root.k", 0, 0, stamp));
    assert(!app_controller::open_resource_link(st, "file:///no-such-ks-resource-000", 0, 0, stamp));
    assert(st.toast_text[..] == "Could not open link target" && st.open_files.len == before);
    st.headless_mode = true;
    assert(!app_controller::open_resource_link(st, "https://example.invalid", 0, 0, stamp));
    assert(st.toast_text[..] == "Could not open link in browser");
    check_target(st, target);
    assert(app_controller::open_cli_target(st, uri, stamp));
    check_target(st, target);
    assert(st.open_files.len == before);
    st.headless_mode = false;
    st.prefs_dirty = true;
    app_controller::flush_prefs_if_dirty(st, false);
    app_controller::persist_workspace_state(st);
    print("PASS output file:line:column, encoded file URI, failed opens preserve tabs, launch reuses target\n");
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

fn launch_batch(root: const u8[:]) {
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::init_app(st, false, false);
    let folder = str(root, "/second");
    let target = str(folder, "/例 test.txt");
    let uri = str("file://", folder, "/%E4%BE%8B%20test.txt#L2,4");
    let reference = str(root, "/ref.k");
    var plan = resource_opener::LaunchPlan { .. };
    app_controller::collect_launch_target(plan, reference);
    app_controller::collect_launch_target(plan, str(root, "/"));
    app_controller::collect_launch_target(plan, folder);
    app_controller::collect_launch_target(plan, root);
    app_controller::collect_launch_target(plan, target);
    app_controller::collect_launch_target(plan, uri);
    assert(!plan.rejected && plan.files.len == 3 && plan.folders.len == 3);
    assert(app_controller::open_launch_plan(st, plan, stamp));
    assert(st.folder_path[..] == root && st.active_workspace_root == 0 && st.workspace_roots.len == 2);
    assert(st.workspace_roots[1].path[..] == folder && !st.workspace_roots[1].trusted);
    assert(st.open_files.len == 2 && st.open_files[0].full_path[..] == reference);
    check_target(st, target);
    assert(app_controller::open_cli_target(st, root, stamp));
    assert(st.open_files.len == 2);
    check_target(st, target);
    var mixed = resource_opener::LaunchPlan { .. };
    app_controller::collect_launch_target(mixed, str(root, "/missing.txt"));
    app_controller::collect_launch_target(mixed, str(folder, ":2"));
    app_controller::collect_launch_target(mixed, str(reference, ":2:3"));
    assert(mixed.rejected && mixed.folders.len == 0 && mixed.files.len == 1);
    assert(!app_controller::open_launch_plan(st, mixed, stamp));
    assert(st.open_files.len == 2 && st.active_file_idx == 0);
    assert(st.editor_buf.cursor_line == 1 && st.editor_buf.cursor_col == 2);
    assert(!app_controller::open_cli_target(st, "file://remote/path", stamp));
    assert(st.open_files.len == 2 && st.active_file_idx == 0);
    var replacing = resource_opener::LaunchPlan { .. };
    app_controller::collect_launch_target(replacing, folder);
    st.test_running = true;
    assert(!app_controller::accept_window_launch(st, replacing, stamp));
    st.test_running = false;
    st.editor_buf.dirty = true;
    assert(!app_controller::accept_window_launch(st, replacing, stamp));
    assert(st.folder_path[..] == root && st.open_files.len == 2 && st.editor_buf.dirty);
    assert(st.dialog_kind == ide_state::DIALOG_NONE);
    var same = resource_opener::LaunchPlan { .. };
    app_controller::collect_launch_target(same, target);
    assert(app_controller::accept_window_launch(st, same, stamp));
    assert(st.active_file_idx == 1 && app_controller::file_dirty(st, 0));
    st.dialog_kind = ide_state::DIALOG_CLOSE_DIRTY;
    assert(!app_controller::accept_window_launch(st, same, stamp));
    print("PASS window reuse protects busy tasks, dirty buffers and modal state\n");
    print("PASS mixed launch order, two roots, duplicate URI caret, invalid directory suffix and same-folder tab retention\n");
}

fn main() {
    let argv = args();
    if argv.len == 3 && argv[1] == "--batch" { launch_batch(argv[2]); return; }
    if argv.len == 3 { session(argv[2], argv[1] == "--previous"); return; }
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-opener-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    run_phase(argv[0], "--first", root[..]);
    run_phase(argv[0], "--previous", root[..]);
    run_phase(argv[0], "--batch", root[..]);
}

