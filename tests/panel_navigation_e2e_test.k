import std;
import os;
import kgpui;
import kui;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.application.app_controller;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_panel;

var now_ms: i64 = 1000;

fn frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    now_ms += 16;
    kense_motion::begin_frame(now_ms, true);
    ui.begin_frame(1280.0, 400.0, 1.0);
    let root = ide_panel::render_bottom_panel(ui, st, now_ms, 400.0, 400.0, false);
    kui_ui::finish_frame(ui, dl, root.idx);
    ui.clear_events();
}

fn click(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, id: u64) {
    let b = ui.bounds_of(id);
    assert(b.size.width > 0.0 && b.size.height > 0.0);
    let x = b.origin.x + b.size.width * 0.5;
    let y = b.origin.y + b.size.height * 0.5;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    frame(ui, st, dl);
    frame(ui, st, dl);
}

fn test_problems(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, dir: const u8[:]) {
    let file = str(dir, "/bad.k");
    assert(os::write_file_atomic(file, "fn main() {\n    let bad = missing_name;\n}\n"));
    app_controller::open_file_by_full_path(st, file, "bad.k");
    st.output_channel = ide_state::OUT_CH_GIT;
    st.output_scroll_lock = true;
    st.output_locked_len = 1;
    app_controller::trigger_k_tool(st, k_tools::KTOOL_CHECK, now_ms);
    assert(st.output_channel == ide_state::OUT_CH_K_TOOL && !st.output_scroll_lock);
    assert(st.diagnostics.len > 0 && st.diagnostics[0].line == 2 && st.diagnostics[0].severity == 2);
    assert(find(st.k_tool_output[..], "missing_name") >= 0);
    write_stdout("PASS live k check produced compiler output and an error on line 2\n");
    let other = str(dir, "/other.k");
    assert(os::write_file_atomic(other, "safe"));
    app_controller::open_file_by_full_path(st, other, "other.k");
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_PROBLEMS;
    st.problems_table_mode = false;
    st.problems_show_errors = true;
    frame(ui, st, dl);
    frame(ui, st, dl);
    let row = kui_ui::eid_index(kui_ui::eid_hash("kense-ide-prob-row"), 0);
    click(ui, st, dl, row);
    assert(st.open_files[st.active_file_idx].full_path[..] == file);
    let b .= st.editor_buf;
    assert(b.cursor_line == 1 && b.has_sel && b.sel_anchor_line == 1);
    assert(text_buffer::line_text(b, 1)[b.sel_anchor_col..b.cursor_col] == "missing_name");
    write_stdout("PASS problem tree selected the compiler range in a different tab\n");
    text_buffer::insert_codepoint(b, 'x');
    app_controller::mark_active_editor_dirty(st);
    click(ui, st, dl, kui_ui::eid_hash("kense-ide-prob-tbl"));
    assert(st.problems_table_mode);
    click(ui, st, dl, row);
    assert(!b.has_sel && b.cursor_line == 1 && b.cursor_col == 0 && st.open_files[st.active_file_idx].dirty);
    assert(find(text_buffer::line_text(b, 1), "missing_name") < 0);
    write_stdout("PASS table navigation preserved a dirty edit and discarded the stale range\n");
}

fn test_output(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    click(ui, st, dl, kui_ui::eid_hash("kense-ide-bot-out"));
    assert(st.ide_bottom_tab == app_controller::BOTTOM_TAB_OUTPUT);
    let tool_len = st.k_tool_output.len;
    let channel = kui_ui::eid_hash("kense-ide-out-ch");
    let lock = kui_ui::eid_hash("kense-ide-out-lock");
    st.git_output_log.clear();
    st.git_output_log.append("first line\n");
    st.update_error.clear();
    st.update_error.append("更新失败");
    click(ui, st, dl, channel);
    assert(st.output_channel == ide_state::OUT_CH_GIT && kui_ui::drawlist_has_text(dl, "first line"));
    click(ui, st, dl, lock);
    st.git_output_log.append("second line\n");
    frame(ui, st, dl);
    assert(st.output_scroll_lock && !kui_ui::drawlist_has_text(dl, "second line"));
    click(ui, st, dl, channel);
    assert(st.output_channel == ide_state::OUT_CH_UPDATER && !st.output_scroll_lock && st.output_locked_len == 0);
    assert(kui_ui::drawlist_has_text(dl, "更新失败"));
    click(ui, st, dl, channel);
    assert(st.output_channel == ide_state::OUT_CH_K_TOOL && st.k_tool_output.len == tool_len);
    click(ui, st, dl, channel);
    click(ui, st, dl, kui_ui::eid_hash("kense-ide-out-filt"));
    assert(st.active_input == app_controller::INPUT_OUTPUT_FILTER);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: 'S', .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: 'E', .. }, "");
    app_controller::handle_keyboard(st, ui, now_ms);
    ui.clear_events();
    frame(ui, st, dl);
    assert(!kui_ui::drawlist_has_text(dl, "first line") && kui_ui::drawlist_has_text(dl, "second line"));
    click(ui, st, dl, lock);
    click(ui, st, dl, kui_ui::eid_hash("kense-ide-out-clr"));
    assert(st.git_output_log.len == 0 && st.update_error.len > 0 && st.k_tool_output.len == tool_len);
    assert(!st.output_scroll_lock && st.output_locked_len == 0);
    write_stdout("PASS measured clicks cycle tool, Git and updater, filter mixed case, freeze and clear one channel\n");
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-panel-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, zh: false, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir[..], now_ms));
    app_controller::enter_workspace(st);
    app_controller::set_workspace_trust(st, true, now_ms);
    test_problems(ui, st, dl, dir[..]);
    test_output(ui, st, dl);
}
