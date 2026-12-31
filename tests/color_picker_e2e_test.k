import std;
import os;
import kui;
import gfx;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.workspace;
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
    let b = ui.bounds_of(id); assert(b.size.width > 0.0 && b.size.height > 0.0);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: b.origin.x + b.size.width * 0.5, y: b.origin.y + b.size.height * 0.5, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: b.origin.x + b.size.width * 0.5, y: b.origin.y + b.size.height * 0.5, button: 1, clicks: 1, .. }, "");
    frame(ui, st, dl); frame(ui, st, dl);
}
fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-color-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let file = str(root[..], "/main.k");
    assert(os::write_file_atomic(file, "let color = #12aBc3\n"));
    var st = app_controller::AppState { reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    app_controller::enter_workspace(st);
    assert(app_controller::open_folder_path(st, root[..], 0, false));
    app_controller::open_file_by_full_path(st, file, "main.k");
    st.active_input = app_controller::INPUT_EDITOR;
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 16;
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    frame(ui, st, dl); frame(ui, st, dl);
    let swatch = kui_ui::eid_index(kui_ui::eid_hash("kense-color-swatch"), 0);
    click(ui, st, dl, swatch);
    assert(st.color_picker_open);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Escape");
    frame(ui, st, dl);
    assert(!st.color_picker_open);
    print("PASS color swatch hit testing, preview card and Escape dismissal\n");
}
