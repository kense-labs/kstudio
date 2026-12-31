import std;
import os;
import kui;
import gfx;
import kstudio from "..";
import kstudio.src.interfaces.ide_view;
import kstudio.src.interfaces.motion;
import kstudio.src.domain.workspace;
import kstudio.src.domain.ide_state;
import kstudio.src.application.app_controller;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.async_worker;

fn drag(st: app_controller::AppState&, ui: kui_ui::Ui&, x: f32, y: f32, dest_x: f32, dest_y: f32, target: i32) {
    assert(app_controller::hit_test_splitter(st, x, y, 1280.0, 800.0) == target);
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseMove, x: dest_x, y: dest_y, button: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: dest_x, y: dest_y, button: 1, .. }, "");
    assert(app_controller::handle_panel_resizing(st, ui, 1280.0, 800.0));
    assert(st.resize_target == app_controller::RESIZE_NONE && st.prefs_dirty);
    ui.clear_events();
}

fn prepare(root: const u8[:]) {
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    let a = str(root, "/first");
    let b = str(root, "/second");
    assert(os::make_dir_all(a) && os::make_dir_all(b));
    assert(os::write_file_atomic(str(a, "/main.k"), "first"));
    assert(os::write_file_atomic(str(b, "/main.k"), "second"));
    assert(app_controller::open_folder_path(st, a, 10));
    app_controller::enter_workspace(st);
    assert(app_controller::open_folder_path(st, b, 20));
    assert(st.open_files.len == 1 && st.open_files[0].full_path[..] == str(b, "/main.k"));
    let extra = str(b, "/extra.k");
    assert(os::write_file_atomic(extra, "zero\nsecond line\n"));
    app_controller::open_file_by_full_path(st, extra, "extra.k");
    st.open_files[0].pinned = true;
    st.editor_buf.cursor_line = 1;
    st.editor_buf.cursor_col = 4;
    st.layout_density = ide_state::DENSITY_COMFORTABLE;
    st.ide_sidebar_w = 256;
    st.ide_bottom_h = 200;
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_OUTPUT;
    st.ide_bottom_panel = true;
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_FIND_WORKSPACE, 30));
    assert(st.ide_nav == kense_workspace::IDE_NAV_SEARCH && st.ide_sidebar);
    st.dialog_kind = ide_state::DIALOG_CLOSE_DIRTY;
    assert(app_controller::hit_test_splitter(st, 307.0, 100.0, 1280.0, 800.0) == app_controller::RESIZE_NONE);
    st.dialog_kind = ide_state::DIALOG_NONE;
    st.headless_mode = true;
    let started = gfx::time();
    drag(st, ui, 307.0, 100.0, 360.0, 100.0, app_controller::RESIZE_IDE_SIDEBAR);
    assert(st.ide_sidebar_w == 312);
    drag(st, ui, 700.0, 569.0, 700.0, 512.0, app_controller::RESIZE_IDE_BOTTOM);
    assert(st.ide_bottom_h == 260);
    print("Splitter event handling (ms): ", (gfx::time() - started) * 1000.0, "\n");
    st.headless_mode = false;
    st.win_lw = 1280.0;
    st.win_lh = 800.0;
    st.editor_tab_size = 8;
    st.prefs_dirty = true;
    app_controller::flush_prefs_if_dirty(st, false);
    app_controller::persist_workspace_state(st);
    var pws = kense_storage::PersistedWorkspace { .. };
    assert(kense_storage::load_workspace_state(st.data_dir[..], pws));
    assert(pws.ide_sidebar_w == 312 && pws.ide_bottom_h == 260 && pws.tabs.len == 2);
    // Simulate an old workspace with the removed secondary panel enabled.
    pws.ide_right_panel = true;
    assert(kense_storage::save_workspace_state(st.data_dir[..], pws));
    write_stdout("PASS project switch, search view, modal guard, sidebar and bottom drags and two persisted tabs\n");
}

var frame_ms: i64 = 100;

fn render_chrome(st: app_controller::AppState&, ui: kui_ui::Ui&, dl: kui_ui::DrawList&) {
    frame_ms += 40;
    if ui.events.len > 0 { kui_ui::dispatch_events(ui); }
    kense_motion::begin_frame(frame_ms, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    app_controller::handle_keyboard(st, ui, frame_ms);
    let root = ide_view::render_ide(ui, st, frame_ms);
    kui_ui::finish_frame(ui, dl, root.idx);
    ui.clear_events();
}

fn click_chrome(st: app_controller::AppState&, ui: kui_ui::Ui&, dl: kui_ui::DrawList&, id: const u8[:]) {
    click_element(st, ui, dl, kui_ui::eid_hash(id));
}

fn click_element(st: app_controller::AppState&, ui: kui_ui::Ui&, dl: kui_ui::DrawList&, id: u64) {
    let b = ui.bounds_of(id);
    assert(b.size.width > 1.0 && b.size.height > 1.0);
    let x = b.origin.x + b.size.width * 0.5;
    let y = b.origin.y + b.size.height * 0.5;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, button: 1, x: x, y: y, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, button: 1, x: x, y: y, clicks: 1, .. }, "");
    render_chrome(st, ui, dl);
    render_chrome(st, ui, dl);
}

fn check_chrome(st: app_controller::AppState&, ui: kui_ui::Ui&) {
    var dl = kui_ui::DrawList { .. };
    st.reduced_motion = true;
    render_chrome(st, ui, dl);
    render_chrome(st, ui, dl);
    assert(kui_ui::drawlist_has_text(dl, "Ln 2, Col 5"));
    assert(kui_ui::drawlist_has_text(dl, "Spaces: 8"));
    let sb = ui.bounds_of(kui_ui::eid_hash("kense-ide-sb-toggle"));
    let custom = ui.bounds_of(kui_ui::eid_hash("kense-ide-cust-layout"));
    let panel = ui.bounds_of(kui_ui::eid_hash("kense-ide-toggle-bot"));
    assert(sb.size.width > 0.0 && sb.origin.x < 640.0 && custom.origin.x > 640.0 && panel.origin.x > custom.origin.x);
    click_chrome(st, ui, dl, "kense-ide-toggle-bot");
    assert(!st.ide_bottom_panel);
    click_chrome(st, ui, dl, "kense-ide-toggle-bot");
    assert(st.ide_bottom_panel && st.ide_bottom_h == 260 && st.ide_bottom_tab == app_controller::BOTTOM_TAB_OUTPUT);
    click_chrome(st, ui, dl, "kense-ide-cust-layout");
    assert(st.quick_open_visible && st.qp_mode == ide_state::QP_CUSTOMIZE_LAYOUT);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Escape");
    render_chrome(st, ui, dl);
    assert(!st.quick_open_visible);
    click_chrome(st, ui, dl, "kense-ide-st-tab");
    assert(st.quick_open_visible && st.qp_mode == ide_state::QP_INDENT);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Return");
    render_chrome(st, ui, dl);
    render_chrome(st, ui, dl);
    assert(!st.quick_open_visible && st.editor_tab_size == 2 && kui_ui::drawlist_has_text(dl, "Spaces: 2"));
    assert(!st.editor_buf.dirty && !st.ide_right_panel);
    app_controller::flush_prefs_if_dirty(st, false);
    write_stdout("PASS restored title controls, panel dimensions, layout picker, caret label and interactive indentation\n");
}

fn restore(root: const u8[:]) {
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, true);
    defer async_worker::stop(st.workers);
    assert(st.folder_open && st.folder_path[..] == str(root, "/second"));
    assert(st.win_init_w == 1280 && st.win_init_h == 800 && st.editor_tab_size == 8);
    assert(st.mode == kense_workspace::MODE_IDE && !st.ide_right_panel);
    assert(st.ide_nav == kense_workspace::IDE_NAV_SEARCH && st.ide_sidebar && st.ide_sidebar_w == 312);
    assert(st.ide_bottom_panel && st.ide_bottom_tab == app_controller::BOTTOM_TAB_OUTPUT && st.ide_bottom_h == 260);
    assert(st.open_files.len == 2 && st.active_file_idx == 1 && st.open_files[0].pinned);
    assert(st.open_files[1].full_path[..] == str(root, "/second/extra.k"));
    assert(st.editor_buf.cursor_line == 1 && st.editor_buf.cursor_col == 4);
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    app_controller::skip_splash(st);
    if st.screen == kense_workspace::SCREEN_WELCOME { app_controller::enter_workspace(st); }
    assert(st.screen == kense_workspace::SCREEN_WORKSPACE);
    check_chrome(st, ui);
    var dl = kui_ui::DrawList { .. };
    assert(st.status_bar_visible && !st.sidebar_on_right);
    click_chrome(st, ui, dl, "kense-ide-cust-layout");
    let rows = kui_ui::eid_hash("kense-quick-open-row");
    click_element(st, ui, dl, kui_ui::eid_index(rows, 2));
    assert(st.quick_open_visible && !st.status_bar_visible && st.status_picker == 0);
    assert(!kui_ui::drawlist_has_text(dl, "Ln 2, Col 5"));
    let panel = kui_ui::eid_hash("kense-ide-bottom-panel");
    let centered = ui.bounds_of(panel);
    assert(centered.size.width > 800.0 && centered.size.width < 960.0);
    click_element(st, ui, dl, kui_ui::eid_index(rows, 4));
    let left = ui.bounds_of(panel);
    assert(st.panel_align == ide_state::PANEL_ALIGN_LEFT);
    assert(left.origin.x < centered.origin.x - 300.0 && left.size.width > centered.size.width + 300.0);
    assert(left.size.height == centered.size.height && left.size.height == 260.0);
    click_element(st, ui, dl, kui_ui::eid_index(rows, 3));
    assert(ui.bounds_of(panel).size.width == centered.size.width);
    click_element(st, ui, dl, kui_ui::eid_index(rows, 4));
    assert(st.panel_align == ide_state::PANEL_ALIGN_RIGHT && ui.bounds_of(panel).size.width == left.size.width);
    assert(st.sidebar_on_right && !st.ide_right_panel && st.workspace_dirty);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Escape");
    render_chrome(st, ui, dl);
    assert(!st.quick_open_visible);
    assert(app_controller::hit_test_splitter(st, 363.0, 100.0, 1280.0, 800.0) == app_controller::RESIZE_NONE);
    st.headless_mode = true;
    drag(st, ui, 917.0, 100.0, 896.0, 100.0, app_controller::RESIZE_IDE_SIDEBAR);
    assert(app_controller::hit_test_splitter(st, 893.0, 700.0, 1280.0, 800.0) == app_controller::RESIZE_NONE);
    drag(st, ui, 1100.0, 537.0, 1100.0, 520.0, app_controller::RESIZE_IDE_BOTTOM);
    assert(app_controller::create_named_layout(st, "right-panel"));
    click_chrome(st, ui, dl, "kense-ide-cust-layout");
    click_element(st, ui, dl, kui_ui::eid_index(rows, 4));
    click_element(st, ui, dl, kui_ui::eid_index(rows, 5));
    assert(st.panel_align == ide_state::PANEL_ALIGN_JUSTIFY && st.layout_density == ide_state::DENSITY_COMPACT);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Escape");
    render_chrome(st, ui, dl);
    assert(app_controller::hit_test_splitter(st, 1100.0, 519.0, 1280.0, 800.0) == app_controller::RESIZE_IDE_BOTTOM);
    write_stdout("PASS measured alignment changes on both sides and full-width compact splitter\n");
    st.headless_mode = false;
    assert(st.ide_sidebar_w == 336 && st.ide_bottom_h == 280);
    write_stdout("PASS title layout picker, status bar hide and mirrored splitter drags\n");
    app_controller::activate_primary_view(st, kense_workspace::IDE_NAV_TESTING, false);
    assert(st.ide_sidebar && st.ide_nav == kense_workspace::IDE_NAV_TESTING);
    assert(app_controller::dispatch_named_command(st, ui, ide_state::KCMD_TOGGLE_SIDEBAR, 50));
    assert(!st.ide_sidebar);
    st.sidebar_peek = true;
    st.preview_nav = kense_workspace::IDE_NAV_SEARCH;
    assert(app_controller::displayed_primary_view(st) == kense_workspace::IDE_NAV_SEARCH);
    app_controller::persist_workspace_state(st);
    write_stdout("PASS fresh process restored project, window dimensions, user preference, tabs, cursor and IDE-only layout\n");
}

fn restore_hidden() {
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, true);
    defer async_worker::stop(st.workers);
    assert(st.editor_tab_size == 2);
    assert(!st.ide_sidebar && !st.sidebar_peek && !st.ide_right_panel);
    assert(st.ide_nav == kense_workspace::IDE_NAV_TESTING);
    assert(app_controller::displayed_primary_view(st) == kense_workspace::IDE_NAV_TESTING);
    assert(st.sidebar_on_right && !st.status_bar_visible);
    assert(st.panel_align == ide_state::PANEL_ALIGN_JUSTIFY && st.layout_density == ide_state::DENSITY_COMPACT);
    assert(st.ide_sidebar_w == 336 && st.ide_bottom_h == 280);
    assert(st.ide_bottom_panel && st.ide_bottom_tab == app_controller::BOTTOM_TAB_OUTPUT);
    app_controller::activate_primary_view(st, st.ide_nav, true);
    assert(st.ide_sidebar && st.ide_nav == kense_workspace::IDE_NAV_TESTING);
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    app_controller::skip_splash(st);
    app_controller::enter_workspace(st);
    st.reduced_motion = true;
    render_chrome(st, ui, dl);
    render_chrome(st, ui, dl);
    assert(!kui_ui::drawlist_has_text(dl, "Ln 2, Col 5"));
    click_chrome(st, ui, dl, "kense-ide-cust-layout");
    click_element(st, ui, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-quick-open-row"), 7));
    assert(!st.sidebar_on_right && st.status_bar_visible && !st.ide_right_panel);
    assert(kui_ui::drawlist_has_text(dl, "Ln 2, Col 5"));
    assert(st.panel_align == ide_state::PANEL_ALIGN_CENTER);
    assert(app_controller::apply_named_layout(st, "right-panel"));
    assert(st.panel_align == ide_state::PANEL_ALIGN_RIGHT && st.sidebar_on_right && !st.status_bar_visible);
    assert(st.layout_density == ide_state::DENSITY_COMFORTABLE && !st.ide_right_panel);
    render_chrome(st, ui, dl);
    render_chrome(st, ui, dl);
    let restored = ui.bounds_of(kui_ui::eid_hash("kense-ide-bottom-panel"));
    assert(restored.size.width > 1200.0 && restored.size.height == 280.0);
    click_chrome(st, ui, dl, "kense-ide-bot-max");
    let large = ui.bounds_of(kui_ui::eid_hash("kense-ide-bottom-panel"));
    assert(st.ide_bottom_maximized && large.size.height > 680.0 && large.size.width == restored.size.width);
    assert(app_controller::hit_test_splitter(st, 893.0, 100.0, 1280.0, 800.0) == app_controller::RESIZE_NONE);
    assert(app_controller::hit_test_splitter(st, 1100.0, 517.0, 1280.0, 800.0) == app_controller::RESIZE_NONE);
    click_chrome(st, ui, dl, "kense-ide-bot-max");
    assert(!st.ide_bottom_maximized && ui.bounds_of(kui_ui::eid_hash("kense-ide-bottom-panel")).size.height == 280.0);
    assert(app_controller::hit_test_splitter(st, 893.0, 100.0, 1280.0, 800.0) == app_controller::RESIZE_IDE_SIDEBAR);
    write_stdout("PASS maximize hides both splitters and restore reactivates the sidebar edge\n");
    write_stdout("PASS named layout reapplied after restart with right alignment and hidden status bar\n");
    write_stdout("PASS restored right primary sidebar, hidden status bar and layout reset\n");
    write_stdout("PASS hidden testing view restored without transient search preview, output dimensions preserved\n");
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
    if argv.len == 3 && argv[1] == "--prepare" { prepare(argv[2]); return; }
    if argv.len == 3 && argv[1] == "--restore" { restore(argv[2]); return; }
    if argv.len == 3 && argv[1] == "--hidden" { restore_hidden(); return; }
    assert(argv.len == 1);
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-reopen-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    run_phase(argv[0], "--prepare", root[..]);
    run_phase(argv[0], "--restore", root[..]);
    run_phase(argv[0], "--hidden", root[..]);
}
