import std;
import os;
import ffi;
import kui;
import gfx;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.window_lifecycle;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.platform_adapter;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_view;

extern fn push_event(ptr: u64) -> bool = "SDL_PushEvent";
extern fn set_size(window: u64, width: i32, height: i32) -> bool = "SDL_SetWindowSize";
extern fn sync_window(window: u64) -> bool = "SDL_SyncWindow";

fn post(kind: i32) {
    var event: u8[128] = [0; 128];
    let addr = ffi::slice_ptr(event[..]);
    ffi::store_i32(addr, kind);
    let _ = push_event(addr);
}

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

fn matrix() {
    for i in 8 {
        assert(window_lifecycle::can_request_close((i & 1) != 0, (i & 2) != 0, (i & 4) != 0) == (i == 0));
    }
    assert(window_lifecycle::close_event(256) && window_lifecycle::close_event(528));
    assert(!window_lifecycle::close_event(527) && !window_lifecycle::close_event(529));
    assert(window_lifecycle::normal_bounds(800, 560, false) && window_lifecycle::normal_bounds(4096, 2560, false));
    assert(!window_lifecycle::normal_bounds(1280, 820, true));
    assert(!window_lifecycle::normal_bounds(799, 560, false) && !window_lifecycle::normal_bounds(800, 2561, false));
    assert(window_lifecycle::reachable(-1280, 32, 960, -1440, 32, 1440, 868));
    assert(!window_lifecycle::reachable(-1280, 32, 960, 0, 32, 1440, 868));
    assert(window_lifecycle::reachable(-864, 32, 960, 0, 32, 1440, 868));
    assert(!window_lifecycle::reachable(-865, 32, 960, 0, 32, 1440, 868));
    assert(!window_lifecycle::reachable(12, 31, 960, 0, 32, 1440, 868));
    assert(!window_lifecycle::reachable(12, 861, 960, 0, 32, 1440, 868));
}

fn native_session(st: app_controller::AppState&, previous: bool) {
    assert(gfx::open("KStudio lifecycle", 900, 620, gfx::WINDOW_HIDDEN | gfx::WINDOW_RESIZABLE));
    defer gfx::close();
    let slot = platform_adapter::begin_window_events();
    assert(slot != 0);
    defer app_controller::finish_native_window(st, slot);
    if platform_adapter::supports_native_chrome() {
        assert(platform_adapter::install_window_chrome(previous) != 0);
    }
    platform_adapter::set_resize_cursor(platform_adapter::CURSOR_EW);
    assert(gfx::frame());
    let win = platform_adapter::primary_sdl_window();
    assert(win != 0);
    assert(!platform_adapter::restore_window_pos(-9999, -9999, 960));
    let x = if previous { st.win_init_x } else { 120 };
    let y = if previous { st.win_init_y } else { 100 };
    assert(platform_adapter::restore_window_pos(x, y, 960));
    assert(set_size(win, 960, 640));
    let _ = sync_window(win);
    assert(gfx::frame());
    app_controller::capture_window_bounds(st);
    assert(st.win_init_w == 960 && st.win_init_h == 640);
    assert(st.win_init_x == x && st.win_init_y == y);
    st.win_lw = 960.0;
    st.win_lh = 640.0;
    assert(!platform_adapter::take_window_close(slot));
    if previous {
        post(256);
        assert(gfx::frame() && platform_adapter::take_window_close(slot));
        app_controller::request_window_close(st, 120);
        assert(st.quit_confirmed && st.dialog_kind == ide_state::DIALOG_NONE);
        print("PASS native window restored with saved position and size, clean quit accepted\n");
        return;
    }
    text_buffer::insert_codepoint(st.editor_buf, '!');
    app_controller::mark_active_editor_dirty(st);
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    for i in 3 {
        post(528);
        post(256);
        assert(gfx::frame());
        assert(platform_adapter::take_window_close(slot));
        assert(!platform_adapter::take_window_close(slot));
        app_controller::request_window_close(st, 200 + i);
        assert(st.pending_quit && !st.quit_confirmed && st.dialog_kind == ide_state::DIALOG_CLOSE_DIRTY);
        assert(st.close_targets.len == 1);
        let revision = st.close_revisions[0];
        if i == 1 {
            text_buffer::insert_codepoint(st.editor_buf, '?');
            app_controller::mark_active_editor_dirty(st);
        }
        app_controller::request_window_close(st, 230 + i);
        assert(st.close_revisions[0] == revision);
        frame(ui, st, dl);
        frame(ui, st, dl);
        let button = if i == 0 { "kstudio-dlg-cancel" } else { "kstudio-dlg-ok" };
        click(ui, st, dl, kui_ui::eid_hash(button));
        if i < 2 { assert(!st.quit_confirmed && st.editor_buf.dirty); }
        else { assert(st.quit_confirmed && !st.editor_buf.dirty); }
    }
    app_controller::capture_window_bounds(st);
    print("PASS SDL close and quit coalesced, KUI cancel, stale decision rejected, save before quit\n");
}

fn session(root: const u8[:], previous: bool) {
    var st = app_controller::AppState { reduced_motion: true, .. };
    app_controller::init_app(st, false, true);
    let path = str(root, "/main.k");
    if !previous {
        assert(os::write_file_atomic(path, "original"));
        assert(app_controller::open_folder_path(st, root, 1));
    } else {
        assert(st.folder_open && st.open_files.len == 1 && st.open_files[0].full_path[..] == path);
        assert(st.win_init_x == 120 && st.win_init_y == 100 && st.win_init_w == 960 && st.win_init_h == 640);
        assert(!st.ide_right_panel && st.mode == kense_workspace::MODE_IDE);
    }
    app_controller::enter_workspace(st);
    native_session(st, previous);
    app_controller::shutdown_app(st);
    assert(!st.workers.started);
    var disk: u8[>..] = [];
    assert(os::read_file(path, disk) && disk[..] == "!?original");
    var prefs = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_prefs(st.data_dir[..], prefs));
    assert(prefs.win_x == 120 && prefs.win_y == 100 && prefs.win_w == 960 && prefs.win_h == 640);
    print("PASS window closed before shutdown, saved file and desktop state intact, workers stopped\n");
}

fn reload_and_discard(root: const u8[:]) {
    var st = app_controller::AppState { reduced_motion: true, .. };
    app_controller::init_app(st, false, true);
    app_controller::enter_workspace(st);
    assert(st.open_files.len == 1 && !st.editor_buf.dirty);
    assert(gfx::open("KStudio reload", 960, 640, gfx::WINDOW_HIDDEN | gfx::WINDOW_RESIZABLE));
    let slot = platform_adapter::begin_window_events();
    assert(slot != 0);
    if platform_adapter::supports_native_chrome() { assert(platform_adapter::install_window_chrome(true) != 0); }
    assert(platform_adapter::restore_window_pos(st.win_init_x, st.win_init_y, st.win_init_w));
    let _ = sync_window(platform_adapter::primary_sdl_window());
    platform_adapter::set_resize_cursor(platform_adapter::CURSOR_NS);
    assert(gfx::frame() && !platform_adapter::take_window_close(slot));
    text_buffer::insert_codepoint(st.editor_buf, 'x');
    app_controller::mark_active_editor_dirty(st);
    app_controller::flush_hot_backups(st);
    post(528);
    assert(gfx::frame() && platform_adapter::take_window_close(slot));
    app_controller::request_window_close(st, 600);
    assert(!st.quit_confirmed && st.pending_quit);
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_hash("kstudio-dlg-alt"));
    assert(st.quit_confirmed && !st.editor_buf.dirty);
    app_controller::finish_native_window(st, slot);
    assert(st.native_window && st.win_init_w == 960 && st.win_init_h == 640);
    assert(st.win_init_x == 120 && st.win_init_y == 100);
    gfx::close();
    app_controller::shutdown_app(st);
    var disk: u8[>..] = [];
    assert(os::read_file(str(root, "/main.k"), disk) && disk[..] == "!?original");
    print("PASS same-process SDL window recreated, discard preserves disk, close callback works after reload\n");
}

fn main() {
    let argv = args();
    if argv.len == 3 {
        session(argv[2], argv[1] == "--previous");
        if argv[1] == "--first" { reload_and_discard(argv[2]); }
        return;
    }
    matrix();
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-lifecycle-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    run_phase(argv[0], "--first", root[..]);
    run_phase(argv[0], "--previous", root[..]);
}

