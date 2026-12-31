import std;
import os;
import kui;
import gfx;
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



fn key(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, name: const u8[:], palette: bool = false) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, shift: palette, meta: palette, .. }, name);
    frame(ui, st, dl);
}

fn command(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, value: const u8[:], mode: i32) {
    key(ui, st, dl, "P", true);
    for i in value.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: value[i], .. }, "");
    }
    frame(ui, st, dl);
    key(ui, st, dl, "Return");
    frame(ui, st, dl);
    assert(st.quick_open_visible && st.qp_mode == mode && st.active_input == app_controller::INPUT_QUICK_SEARCH);
}

fn session(root: const u8[:], previous: bool) {
    var profile: u8[>..] = [];
    assert(env("KSTUDIO_DATA_DIR", profile) && profile.len > 0);
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, headless_mode: true, .. };
    let path = str(root, "/main.k");
    assert(kense_storage::set_workspace_trusted(root, true));
    app_controller::init_app(st, false, false);
    assert(st.data_dir[..] == profile[..]);
    if !st.folder_open { assert(app_controller::open_folder_path(st, root, stamp)); }
    app_controller::enter_workspace(st);
    if st.active_file_idx < 0 { app_controller::open_file_by_full_path(st, path, "main.k"); }
    st.active_input = app_controller::INPUT_EDITOR;
    st.zh = false;
    frame(ui, st, dl);
    frame(ui, st, dl);
    let row = kui_ui::eid_hash("kense-quick-open-row");
    if previous {
        assert(st.window_log.level == ide_state::LOG_WARN && st.window_log.rows == 0);
        command(ui, st, dl, "show logs", ide_state::QP_LOG_SOURCE);
        key(ui, st, dl, "Down");
        key(ui, st, dl, "Return");
        frame(ui, st, dl);
        assert(st.output_channel == ide_state::OUT_CH_PREVIOUS && st.ide_bottom_panel);
        assert(find(st.previous_log[..], "K tool failed") >= 0 && find(st.previous_log[..], "private_name") < 0);
        assert(kui_ui::drawlist_has_text(dl, "Log (Previous)"));
        click(ui, st, dl, kui_ui::eid_hash("kense-ide-out-clr"));
        assert(st.previous_log.len == 0 && st.window_log.rows == 0);
        print("PASS second process restores Warning level, previous real K failure visible, no source content\n");
        return;
    }
    command(ui, st, dl, "set log level", ide_state::QP_LOG_LEVEL);
    key(ui, st, dl, "Escape");
    assert(!st.quick_open_visible && st.window_log.level == ide_state::LOG_INFO);
    command(ui, st, dl, "set log level", ide_state::QP_LOG_LEVEL);
    click(ui, st, dl, kui_ui::eid_index(row, 3));
    assert(!st.quick_open_visible && st.window_log.level == ide_state::LOG_WARN);
    command(ui, st, dl, "show logs", ide_state::QP_LOG_SOURCE);
    click(ui, st, dl, kui_ui::eid_index(row, 0));
    assert(st.output_channel == ide_state::OUT_CH_WINDOW && st.ide_bottom_tab == app_controller::BOTTOM_TAB_OUTPUT);
    assert(kui_ui::drawlist_has_text(dl, "Log (Window)"));
    let lock = kui_ui::eid_hash("kense-ide-out-lock");
    click(ui, st, dl, lock);
    assert(st.output_scroll_lock);
    for _ in 205 { app_controller::log_event(st, ide_state::LOG_WARN, "Recent event"); }
    frame(ui, st, dl);
    assert(st.window_log.rows == 200 && find(st.frozen_log[..], "IDE started") >= 0 && find(st.window_log.text[..], "IDE started") < 0);
    click(ui, st, dl, lock);
    click(ui, st, dl, kui_ui::eid_hash("kense-ide-out-clr"));
    assert(st.window_log.rows == 0 && st.window_log.text.len == 0 && !st.output_scroll_lock);
    app_controller::trigger_k_tool(st, k_tools::KTOOL_CHECK, stamp);
    assert(find(st.k_tool_output[..], "private_name") >= 0);
    assert(find(st.window_log.text[..], "K tool failed") >= 0 && find(st.window_log.text[..], "K tool requested") < 0);
    st.headless_mode = false;
    let closing = gfx::time();
    app_controller::shutdown_app(st);
    print("Window shutdown ms ", (gfx::time() - closing) * 1000.0, "\n");
    print("PASS command palette and mouse, cancel level picker, lock across rotation, clear and log real compiler failure\n");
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
    assert(os::create_temp_dir("ks-relog-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    assert(os::write_file_atomic(str(root[..], "/main.k"), "import std;\nfn main() { print(private_name); }\n"));
    run_phase(argv[0], "--first", root[..]);
    run_phase(argv[0], "--previous", root[..]);
}

