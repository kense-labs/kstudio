import std;
import os;
import ffi;
import gfx;
import kui;
import kgpui;
import kgpui.macos;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.menu_policy;
import kstudio.src.domain.text_buffer;
import kstudio.src.application.app_controller;
import kstudio.src.infrastructure.platform_adapter;
import kstudio.src.interfaces.desktop_menu;

fn matrix() {
    for i in 27 {
        let action = i - 1;
        let id = menu_policy::command(action);
        if action < 1 || action > 16 { assert(id == -1); }
        else { assert(id == action - 1); }
    }
    assert(menu_policy::command(9223372036854775807) == -1);
    for i in 18 {
        let id = (i - 1) as! i32;
        for bits in 16 {
            let ready = (bits & 1) != 0;
            let doc = (bits & 2) != 0;
            let edit = (bits & 4) != 0;
            let back = (bits & 8) != 0;
            var accept = ready && id >= 0 && id < ide_state::KCMD_COUNT;
            if id == ide_state::KCMD_NAV_BACK { accept = accept && back; }
            if id == ide_state::KCMD_UNDO || id == ide_state::KCMD_MOVE_LINE_UP ||
               id == ide_state::KCMD_TOGGLE_COMMENT || id == ide_state::KCMD_SAVE_FILE { accept = accept && edit && doc; }
            if id == ide_state::KCMD_FIND_EDITOR || id == ide_state::KCMD_GOTO_DEFINITION ||
               id == ide_state::KCMD_SPLIT_EDITOR { accept = accept && doc; }
            assert(menu_policy::available(id, ready, doc, edit, back) == accept);
        }
    }
    print("PASS 288 command contexts and action bounds\n");
}

fn index_of(bar: kgpui::MenuBar&, action: i64) -> i64 {
    var result_idx: i64 = -1;
    for i in bar.items.len {
        if bar.items[i].action == action {
            assert(result_idx == -1);
            result_idx = i;
        }
    }
    assert(result_idx >= 0);
    return result_idx;
}

fn run(st: app_controller::AppState&, ui: kui_ui::Ui&, path: const u8[:]) {
    assert(gfx::open("KStudio menu", 960, 640, gfx::WINDOW_HIDDEN | gfx::WINDOW_RESIZABLE));
    defer gfx::close();
    let window = platform_adapter::install_window_chrome(false);
    assert(window != 0 && gfx::frame());
    let app = macos::get(macos::cls("NSApplication"), "sharedApplication");
    let old = macos::get(app, "mainMenu");
    var host = macos::MenuHost { .. };
    var session = desktop_menu::Session { .. };
    var bar = kgpui::MenuBar { .. };
    desktop_menu::build(bar, st);
    assert(bar.valid_menu());
    for i in 25 { let _ = index_of(bar, i + 1); }
    let save = index_of(bar, ide_state::KCMD_SAVE_FILE + 1);
    let side = index_of(bar, ide_state::KCMD_TOGGLE_SIDEBAR + 1);
    let panel = index_of(bar, ide_state::KCMD_TOGGLE_PANEL + 1);
    let palette = index_of(bar, ide_state::KCMD_CMD_PALETTE + 1);
    let quit = index_of(bar, desktop_menu::MENU_QUIT);
    assert(bar.menu_action(save) == 0);
    assert(!desktop_menu::poll(session, host, st, ui, window, 1));
    assert(host.main != 0 && macos::get(app, "mainMenu") == host.main);
    let definition = index_of(bar, ide_state::KCMD_GOTO_DEFINITION + 1);
    assert(find(ffi::cstr(macos::get(macos::get(host.items[definition].item, "title"), "UTF8String")), "Cmd+B") >= 0);
    assert(find(ffi::cstr(macos::get(macos::get(host.items[palette].item, "title"), "UTF8String")), "Shift+Cmd+A") >= 0);
    let system = platform_adapter::system_dark(false);
    app_controller::sync_system_theme(st, system);
    assert(st.theme_mode == ide_state::THEME_SYSTEM && st.dark == system);
    app_controller::sync_system_theme(st, false);
    assert(!host.perform(save));
    let initial = host.generation;
    assert(!desktop_menu::poll(session, host, st, ui, window, 2));
    assert(host.generation == initial);
    assert(os::write_file_atomic(path, "original"));
    app_controller::open_file_by_full_path(st, path, "note.txt");
    assert(st.active_file_idx >= 0);
    assert(!desktop_menu::poll(session, host, st, ui, window, 3));
    assert(host.generation != initial);
    text_buffer::insert_codepoint(st.editor_buf, '!');
    app_controller::mark_active_editor_dirty(st);
    assert(host.perform(save));
    assert(desktop_menu::poll(session, host, st, ui, window, 4));
    var disk: u8[>..] = [];
    assert(!st.editor_buf.dirty && os::read_file(path, disk) && disk[..] == "!original");
    let before = st.ide_sidebar;
    assert(host.perform(side));
    assert(desktop_menu::poll(session, host, st, ui, window, 5));
    assert(st.ide_sidebar != before);
    assert((macos::get(host.items[side].item, "state") == 1) == st.ide_sidebar);
    assert(!desktop_menu::poll(session, host, st, ui, window, 6));
    print("PASS native menu install, disabled save, file write, check mark and stable generation\n");
    app_controller::set_keybinding_override(st, ide_state::KCMD_TOGGLE_PANEL, "Cmd+B", 8);
    assert(!desktop_menu::poll(session, host, st, ui, window, 9));
    let side_title = ffi::cstr(macos::get(macos::get(host.items[side].item, "title"), "UTF8String"));
    let panel_title = ffi::cstr(macos::get(macos::get(host.items[panel].item, "title"), "UTF8String"));
    assert(find(side_title, "Cmd+B") < 0 && find(panel_title, "Cmd+B") >= 0);
    let previous = st.ide_bottom_panel;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, meta: true, .. }, "B");
    app_controller::handle_keyboard(st, ui, 10);
    ui.clear_events();
    assert(previous != st.ide_bottom_panel);
    assert(!desktop_menu::poll(session, host, st, ui, window, 11));
    assert(host.perform(panel) && desktop_menu::poll(session, host, st, ui, window, 12));
    assert(st.ide_bottom_panel == previous);
    st.zh = true;
    assert(!desktop_menu::poll(session, host, st, ui, window, 13));
    assert(find(ffi::cstr(macos::get(macos::get(host.items[side].item, "title"), "UTF8String")), "主侧栏") >= 0);
    assert(host.perform(palette));
    assert(desktop_menu::poll(session, host, st, ui, window, 14));
    assert(st.quick_open_visible && !host.perform(panel));
    app_controller::cancel_quick_pick(st);
    assert(!desktop_menu::poll(session, host, st, ui, window, 15));
    assert(host.perform(panel));
    st.dialog_kind = ide_state::DIALOG_CLOSE_DIRTY;
    assert(!desktop_menu::poll(session, host, st, ui, window, 16));
    assert(st.ide_bottom_panel == previous && !host.perform(quit));
    st.dialog_kind = ide_state::DIALOG_NONE;
    assert(!desktop_menu::poll(session, host, st, ui, window, 17));
    text_buffer::insert_codepoint(st.editor_buf, '?');
    app_controller::mark_active_editor_dirty(st);
    assert(host.perform(quit));
    assert(desktop_menu::poll(session, host, st, ui, window, 18));
    assert(st.pending_quit && !st.quit_confirmed && st.editor_buf.dirty);
    app_controller::close_confirm_dialog(st);
    assert(!st.quit_confirmed);
    assert(!desktop_menu::poll(session, host, st, ui, window, 19));
    assert(host.perform(panel));
    desktop_menu::release(session, host);
    assert(host.main == 0 && macos::get(app, "mainMenu") == old);
    assert(!host.perform(panel));
    print("PASS shortcut reassignment, locale, modal guard, dirty quit, cancel and host release\n");
}

fn next_window() {
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    defer app_controller::shutdown_app(st);
    app_controller::enter_workspace(st);
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    assert(gfx::open("Second menu", 940, 660, gfx::WINDOW_HIDDEN | gfx::WINDOW_RESIZABLE));
    defer gfx::close();
    let window = platform_adapter::install_window_chrome(false);
    assert(window != 0 && gfx::frame());
    var session = desktop_menu::Session { .. };
    var host = macos::MenuHost { .. };
    defer desktop_menu::release(session, host);
    var bar = kgpui::MenuBar { .. };
    desktop_menu::build(bar, st);
    let panel = index_of(bar, ide_state::KCMD_TOGGLE_PANEL + 1);
    let before = st.ide_bottom_panel;
    assert(!desktop_menu::poll(session, host, st, ui, window, 20));
    assert(!desktop_menu::poll(session, host, st, ui, window, 21));
    assert(st.ide_bottom_panel == before);
    assert(find(ffi::cstr(macos::get(macos::get(host.items[panel].item, "title"), "UTF8String")), "Cmd+B") >= 0);
    assert(host.perform(panel));
    assert(desktop_menu::poll(session, host, st, ui, window, 22));
    assert(st.ide_bottom_panel != before);
    let close = index_of(bar, desktop_menu::MENU_CLOSE_WINDOW);
    assert(host.perform(close));
    assert(desktop_menu::poll(session, host, st, ui, window, 23));
    assert(st.quit_confirmed);
    print("PASS second native window reloads bindings, drops stale action and closes cleanly\n");
}

fn main() {
    matrix();
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-menu-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    app_controller::enter_workspace(st);
    assert(app_controller::open_folder_path(st, root[..], 0, false));
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    run(st, ui, str(root[..], "/note.txt"));
    app_controller::shutdown_app(st);
    next_window();
}
