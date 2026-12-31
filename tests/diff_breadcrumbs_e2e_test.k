import std;
import os;
import kui;
import kgpui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.git_ops;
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

fn fixture(data: u8[>..]&, changed: bool) {
    for i in 8 {
        data.append("fn section_");
        format(data, i);
        data.append("() {\n    // 非 ASCII\n    // input\n");
        data.append(if changed { "    print(2);\n" } else { "    print(1);\n" });
        data.append("    // output\n    // end\n}\n\n\n");
    }
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-crumb-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let path = str(dir[..], "/main.k");
    var log: u8[>..] = [];
    var rc: i32 = -1;
    assert(git_ops::git_init(dir[..], log));
    assert(git_ops::run_git(dir[..], "config", "user.name", "KStudio Test", "", "", log, rc) && rc == 0);
    assert(git_ops::run_git(dir[..], "config", "user.email", "test@example.invalid", "", "", log, rc) && rc == 0);
    var data: u8[>..] = [];
    fixture(data, false);
    assert(os::write_file_atomic(path, data[..]));
    assert(git_ops::git_stage_all(dir[..], log) && git_ops::git_commit(dir[..], "fixture", log));
    data.clear();
    fixture(data, true);
    assert(os::write_file_atomic(path, data[..]));
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, headless_mode: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir[..], 1));
    app_controller::enter_workspace(st);
    app_controller::open_diff_for_file(st, "main.k", false, stamp);
    assert(st.diff_mode && st.diff_lines.len >= 72 && st.diff_lines[0].patch_ready);
    st.ide_bottom_panel = false;
    st.ide_sidebar = false;
    st.diff_side_by_side = false;
    st.editor_buf.cursor_line = 2;
    st.editor_buf.cursor_col = 4;
    let history = st.editor_buf.undo_len;
    let digest = st.diff_lines[0].source_digest;
    frame(ui, st, dl);
    frame(ui, st, dl);
    let toggle = kui_ui::eid_hash("kense-diff-hide-unc");
    click(ui, st, dl, toggle);
    assert(st.diff_hide_unchanged && kui_ui::drawlist_has_text(dl, "section_0"));
    assert(kui_ui::drawlist_has_text(dl, "section_1"));
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-diff-symbol"), 1));
    assert(st.diff_scroll_line == 1 && st.diff_lines[1].context_expanded);
    assert(!st.diff_lines[10].context_expanded && kui_ui::drawlist_has_text(dl, "section_1"));
    st.diff_scroll_line = 11;
    frame(ui, st, dl);
    assert(kui_ui::drawlist_has_text(dl, "section_1"));
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-diff-reg"), 10));
    assert(st.diff_lines[10].context_expanded && !st.diff_lines[19].context_expanded);
    st.diff_scroll_line = 0;
    click(ui, st, dl, kui_ui::eid_hash("kense-ed-diff-sbs"));
    assert(st.diff_side_by_side && st.diff_lines[1].context_expanded && st.diff_lines[10].context_expanded);
    click(ui, st, dl, toggle);
    assert(!st.diff_hide_unchanged && !st.diff_lines[1].context_expanded);
    st.zh = true;
    click(ui, st, dl, toggle);
    assert(kui_ui::drawlist_has_text(dl, "section_0") && kui_ui::drawlist_has_text(dl, "3 行未更改代码  ·  1–3"));
    assert(st.editor_buf.cursor_line == 2 && st.editor_buf.cursor_col == 4);
    assert(!st.editor_buf.dirty && st.editor_buf.undo_len == history);
    assert(st.diff_lines[0].source_digest[..] == digest[..]);
    assert(git_ops::git_apply_hunk(dir[..], "main.k", st.diff_lines[..], 0, false, false, log));
    var staged: ide_state::DiffLine[>..] = [];
    assert(git_ops::git_diff_file(dir[..], "main.k", true, staged));
    assert(staged.len == 9 && staged[0].new_line == 1);
    var disk: u8[>..] = [];
    assert(os::read_file(path, disk) && disk[..] == data[..]);
    write_stdout("PASS real Git, 8 hunks, Chinese labels, symbol jump, scroll identity, both layouts, caret, undo, exact first hunk staged and unchanged disk\n");
}
