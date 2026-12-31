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

fn mouse(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, kind: kui_ui::UiEventKind, x: f32, y: f32) {
    ui.push_event_key(kui_ui::UiEvent { kind: kind, x: x, y: y, button: 2, clicks: 1, .. }, "");
    frame(ui, st, dl);
}

fn check_scroll(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    let bounds = ui.bounds_of(kui_ui::eid_hash("kense-ed-code-vp"));
    assert(bounds.size.width > 200.0 && bounds.size.height > 200.0);
    let cx = bounds.origin.x + 120.0;
    let cy = bounds.origin.y + 110.0;
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseDown, 3.0, 3.0);
    assert(!st.middle_scroll_active);
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseDown, cx, cy);
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseUp, cx, cy);
    assert(st.middle_scroll_active);
    let start = st.editor_scroll_line;
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseMove, cx, cy + 7.0);
    assert(st.editor_scroll_line == start);
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseMove, cx, cy + 92.0);
    assert(st.editor_scroll_line == start + 3);
    frame(ui, st, dl);
    assert(st.editor_scroll_line == start + 6);
    key(ui, st, dl, "Escape");
    assert(!st.middle_scroll_active && st.editor_scroll_line == start + 6);
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseDown, cx, cy);
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseMove, cx, cy - 90.0);
    assert(st.editor_scroll_line == start + 3);
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseUp, cx, cy - 90.0);
    assert(!st.middle_scroll_active);
    frame(ui, st, dl);
    assert(st.editor_scroll_line == start + 3);
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseDown, cx, cy);
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseMove, cx + 90.0, cy - 180.0);
    assert(st.editor_scroll_line == 0 && st.editor_scroll_x == 0.0);
    let edge_time = st.editor_last_scroll_ms;
    frame(ui, st, dl);
    assert(st.editor_last_scroll_ms == edge_time && st.editor_scroll_line == 0);
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseUp, cx + 90.0, cy - 180.0);
    assert(st.editor_buf.cursor_line == 3 && st.editor_buf.cursor_col == 4 && !st.editor_buf.dirty);
    assert(text_buffer::is_fold_collapsed(st.editor_buf, 0));
    app_controller::open_quick_pick(st, ide_state::QP_FILES, ">");
    mouse(ui, st, dl, kui_ui::UiEventKind.MouseDown, cx, cy);
    assert(!st.middle_scroll_active);
    key(ui, st, dl, "Escape");
    write_stdout("PASS measured viewport, dead zone, latched ticks, directional drag, Escape, modal guard, caret and folds\n");
}

fn check_focus(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    st.editor_scroll_line = 0;
    st.active_input = app_controller::INPUT_EDITOR;
    key(ui, st, dl, "P", true, true);
    let query = "tab key moves focus";
    for i in query.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: query[i], .. }, "");
    }
    frame(ui, st, dl);
    assert(kui_ui::drawlist_has_text(dl, "Toggle Tab Key Moves Focus"));
    key(ui, st, dl, "Return");
    frame(ui, st, dl);
    assert(st.tab_focus_mode && !st.quick_open_visible && kui_ui::drawlist_has_text(dl, "Tab Moves Focus"));
    key(ui, st, dl, "Tab");
    let first = ui.focused_eid;
    assert(first != 0 && ui.focus_visible && st.active_input == app_controller::INPUT_WORKBENCH);
    key(ui, st, dl, "Tab");
    assert(ui.focused_eid != 0 && ui.focused_eid != first);
    key(ui, st, dl, "Tab", true);
    assert(ui.focused_eid == first && !st.editor_buf.dirty);
    let sidebar = kui_ui::eid_hash("kense-ide-sb-toggle");
    for _ in 24 {
        if ui.is_focused(sidebar) { break; }
        key(ui, st, dl, "Tab");
    }
    assert(ui.is_focused(sidebar));
    let shown = st.ide_sidebar;
    key(ui, st, dl, "Return");
    assert(st.ide_sidebar != shown && !st.editor_buf.dirty);
    key(ui, st, dl, "Escape");
    assert(st.active_input == app_controller::INPUT_EDITOR && st.editor_buf.cursor_line == 3 && st.editor_buf.cursor_col == 4);
    let flag = ui.bounds_of(kui_ui::eid_hash("kense-tab-focus-mode"));
    assert(flag.size.width > 1.0 && flag.size.height > 1.0);
    let x = flag.origin.x + flag.size.width * 0.5;
    let y = flag.origin.y + flag.size.height * 0.5;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(!st.tab_focus_mode && !kui_ui::drawlist_has_text(dl, "Tab Moves Focus"));
    key(ui, st, dl, "Tab");
    assert(st.editor_buf.dirty && st.editor_buf.cursor_col == 8);
    key(ui, st, dl, "Z", false, true);
    assert(st.editor_buf.cursor_col == 4 && text_buffer::line_text(st.editor_buf, 3) == "    // 编辑器");
    assert(text_buffer::is_fold_collapsed(st.editor_buf, 0));
    write_stdout("PASS palette, Tab, Shift+Tab, title bar activation, Escape, status click, restored indentation and one undo\n");
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-navigation-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let path = str(dir[..], "/main.k");
    var contents: u8[>..] = [];
    contents.append("fn first() {\n    // 中文\n}\n    // 编辑器\n");
    for _ in 140 { contents.append("// another row\n"); }
    assert(os::write_file_atomic(path, contents[..]));
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, headless_mode: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir[..], 1));
    app_controller::enter_workspace(st);
    app_controller::open_file_by_full_path(st, path, "main.k");
    st.active_input = app_controller::INPUT_EDITOR;
    st.editor_buf.cursor_line = 3;
    st.editor_buf.cursor_col = 4;
    st.editor_tab_size = 4;
    st.ide_bottom_panel = false;
    text_buffer::toggle_fold_at(st.editor_buf, 0);
    assert(text_buffer::is_fold_collapsed(st.editor_buf, 0));
    frame(ui, st, dl);
    frame(ui, st, dl);
    check_scroll(ui, st, dl);
    check_focus(ui, st, dl);
    var disk: u8[>..] = [];
    assert(os::read_file(path, disk) && disk[..] == contents[..]);
}

