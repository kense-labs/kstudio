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


fn type_ascii(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, value: const u8[:]) {
    for i in value.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: value[i], .. }, "");
    }
    frame(ui, st, dl);
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-linked-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let file = str(dir[..], "/index.html");
    let src = "<script>\nfunction render() {\n    return '<box>';\n}\n</script>\n<box title='中文'>\n    <box>内容</box>\n</box>\n";
    assert(os::write_file_atomic(file, src));
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, headless_mode: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir[..], 1));
    app_controller::enter_workspace(st);
    app_controller::open_file_by_full_path(st, file, "index.html");
    st.active_input = app_controller::INPUT_EDITOR;
    st.ide_bottom_panel = false;
    text_buffer::toggle_fold_at(st.editor_buf, 1);
    assert(text_buffer::is_fold_collapsed(st.editor_buf, 1));
    st.editor_buf.cursor_line = 5;
    st.editor_buf.cursor_col = 2;
    frame(ui, st, dl);
    frame(ui, st, dl);
    key(ui, st, dl, "P", true, true);
    type_ascii(ui, st, dl, "start linked editing");
    assert(kui_ui::drawlist_has_text(dl, "Start Linked Editing"));
    key(ui, st, dl, "Return");
    frame(ui, st, dl);
    assert(st.linked_names.active && !st.quick_open_visible && st.active_input == app_controller::INPUT_EDITOR);
    assert(st.editor_buf.has_sel && st.editor_buf.cursor_col == 4 && st.linked_names.b_line == 7);
    assert(ui.bounds_of(kui_ui::eid_hash("kense-linked-peer")).size.width > 0.0);
    type_ascii(ui, st, dl, "p");
    assert(text_buffer::line_text(st.editor_buf, 5) == "<p title='中文'>");
    assert(text_buffer::line_text(st.editor_buf, 6) == "    <box>内容</box>");
    assert(text_buffer::line_text(st.editor_buf, 7) == "</p>");
    assert(st.editor_buf.cursor_line == 5 && st.editor_buf.cursor_col == 2);
    key(ui, st, dl, "Z", false, true);
    assert(!st.linked_names.active && text_buffer::line_text(st.editor_buf, 5) == "<box title='中文'>");
    assert(text_buffer::line_text(st.editor_buf, 7) == "</box>" && st.editor_buf.cursor_line == 5);
    assert(text_buffer::is_fold_collapsed(st.editor_buf, 1));
    write_stdout("PASS command palette, paired highlight, nested HTML with folded script, Chinese attributes, keyboard input and grouped undo\n");
    st.editor_buf.cursor_line = 7;
    st.editor_buf.cursor_col = 4;
    app_controller::start_linked_names(st, stamp);
    assert(st.linked_names.closing && st.linked_names.active);
    type_ascii(ui, st, dl, "mainx");
    key(ui, st, dl, "Backspace");
    assert(text_buffer::line_text(st.editor_buf, 5) == "<main title='中文'>");
    assert(text_buffer::line_text(st.editor_buf, 7) == "</main>" && st.editor_buf.cursor_col == 6);
    key(ui, st, dl, "Escape");
    assert(!st.linked_names.active && !st.ide_bottom_panel);
    assert(app_controller::save_active_file(st, stamp));
    var disk: u8[>..] = [];
    assert(os::read_file(file, disk));
    assert(disk[..] == "<script>\nfunction render() {\n    return '<box>';\n}\n</script>\n<main title='中文'>\n    <box>内容</box>\n</main>\n");
    app_controller::start_linked_names(st, stamp);
    assert(st.linked_names.active);
    st.open_files[st.active_file_idx].revision += 1;
    assert(!app_controller::edit_linked_names(st, "lost", 0) && !st.linked_names.active);
    assert(text_buffer::line_text(st.editor_buf, 7) == "</main>");
    st.open_files[st.active_file_idx].read_only = true;
    assert(!app_controller::can_link_names(st));
    write_stdout("PASS reverse editing, repeat input, Backspace, Escape, saved disk contents, stale revision and read-only guards\n");
}
