import std;
import os;
import kgpui;
import kui;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.lsp_protocol;
import kstudio.src.infrastructure.storage;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_sidebar;
import kstudio.src.application.app_controller;

fn check_regex_captures_and_history(dir: const u8[:]) {
    var b = text_buffer::TextBuffer { .. };
    text_buffer::load_text(b, "foo=12 bar=345\nbaz=9");
    let cnt = text_buffer::replace_all_in_buffer_ex(b, "([a-z]+)=([0-9]+)", "$2:$1($$/$0)", true, false, true, false, false);
    assert(cnt == 3);
    assert(text_buffer::line_text(b, 0) == "12:foo($/foo=12) 345:bar($/bar=345)");
    assert(text_buffer::line_text(b, 1) == "9:baz($/baz=9)");
    assert(text_buffer::undo(b));
    assert(text_buffer::line_text(b, 0) == "foo=12 bar=345" && text_buffer::line_text(b, 1) == "baz=9");
    // Unclosed group fails closed cleanly without mutating buffer.
    assert(text_buffer::replace_all_in_buffer_ex(b, "([a-z]+", "x", true, false, true, false, false) == 0);

    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir, 100));
    app_controller::enter_workspace(st);
    let fp = str(dir, "/regex.k");
    assert(os::write_file_atomic(fp, "alpha=1\nbeta=2\n"));
    app_controller::open_file_by_full_path(st, fp, "regex.k");
    app_controller::open_editor_find(st, true);
    st.find_regex = true;
    st.find_query.clear();
    st.find_query.append("([a-z]+)=([0-9]+)");
    st.find_replace.clear();
    st.find_replace.append("$2->$1");
    app_controller::refresh_editor_find(st);
    app_controller::editor_replace_one(st);
    assert(text_buffer::line_text(st.editor_buf, 0) == "1->alpha");
    assert(st.find_history.len == 1 && st.replace_history.len == 1);

    // Record second query and verify Up/Down navigation in find history.
    st.find_query.clear();
    st.find_query.append("beta");
    app_controller::editor_find_step(st, 1);
    assert(st.find_history.len == 2);
    st.active_input = app_controller::INPUT_EDITOR_FIND;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Up");
    app_controller::handle_keyboard(st, ui, 120);
    ui.clear_events();
    assert(st.find_query[..] == "beta");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Up");
    app_controller::handle_keyboard(st, ui, 130);
    ui.clear_events();
    assert(st.find_query[..] == "([a-z]+)=([0-9]+)");
    write_stdout("PASS P1.1 regex capture replacement ($0/$1..$9/$$) and editor find/replace history\n");
}

fn check_language_comments(dir: const u8[:]) {
    assert(ide_state::line_comment_prefix(ide_state::LANG_K) == "//");
    assert(ide_state::line_comment_prefix(ide_state::LANG_PYTHON) == "#");
    assert(ide_state::line_comment_prefix(ide_state::LANG_SQL) == "--");
    assert(ide_state::line_comment_prefix(ide_state::LANG_CLOJURE) == ";");
    assert(ide_state::line_comment_prefix(ide_state::LANG_HTML) == "");
    assert(ide_state::block_comment_open(ide_state::LANG_HTML) == "<!--");
    assert(ide_state::block_comment_close(ide_state::LANG_HTML) == "-->");

    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir, 200));
    app_controller::enter_workspace(st);

    let html_p = str(dir, "/index.html");
    assert(os::write_file_atomic(html_p, "<div>hello</div>\n"));
    app_controller::open_file_by_full_path(st, html_p, "index.html");
    app_controller::toggle_editor_comment(st, false);
    assert(text_buffer::line_text(st.editor_buf, 0) == "<!-- <div>hello</div> -->");
    app_controller::toggle_editor_comment(st, false);
    assert(text_buffer::line_text(st.editor_buf, 0) == "<div>hello</div>");

    let sql_p = str(dir, "/query.sql");
    assert(os::write_file_atomic(sql_p, "SELECT 1;\n"));
    app_controller::open_file_by_full_path(st, sql_p, "query.sql");
    app_controller::toggle_editor_comment(st, false);
    assert(text_buffer::line_text(st.editor_buf, 0) == "-- SELECT 1;");
    app_controller::toggle_editor_comment(st, false);
    assert(text_buffer::line_text(st.editor_buf, 0) == "SELECT 1;");
    app_controller::toggle_editor_comment(st, true);
    assert(text_buffer::line_text(st.editor_buf, 0) == "/* SELECT 1; */");
    assert(text_buffer::undo(st.editor_buf) && text_buffer::line_text(st.editor_buf, 0) == "SELECT 1;");
    write_stdout("PASS P1.2 per-language line comments, HTML/CSS block fallback and single-undo block comments\n");
}

fn check_folding_and_view_state(dir: const u8[:]) {
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir, 300));
    app_controller::enter_workspace(st);

    let fp = str(dir, "/folded.k");
    assert(os::write_file_atomic(fp, "fn a() {\n    let x = 1;\n    let y = 2;\n}\nfn b() {\n    let z = 3;\n}\n"));
    app_controller::open_file_by_full_path(st, fp, "folded.k");
    assert(text_buffer::find_enclosing_fold(st.editor_buf, 2) == 0);
    assert(text_buffer::next_fold_line(st.editor_buf, 0, 1) == 4);
    assert(text_buffer::next_fold_line(st.editor_buf, 4, -1) == 0);

    st.editor_buf.cursor_line = 2;
    assert(app_controller::fold_at_cursor(st, true));
    assert(text_buffer::is_fold_collapsed(st.editor_buf, 0) && st.editor_buf.cursor_line == 0);
    assert(app_controller::jump_fold_boundary(st, 1) && st.editor_buf.cursor_line == 4);
    st.editor_buf.cursor_line = 5;
    st.editor_buf.cursor_col = 4;
    st.editor_scroll_line = 1;

    // Close and reopen file -> cursor, scroll and collapsed folds must restore!
    let before_close = st.open_files.len;
    app_controller::close_open_file(st, st.active_file_idx);
    assert(st.open_files.len == before_close - 1);
    app_controller::open_file_by_full_path(st, fp, "folded.k");
    assert(st.editor_buf.cursor_line == 5 && st.editor_buf.cursor_col == 4);
    assert(text_buffer::is_fold_collapsed(st.editor_buf, 0));
    text_buffer::fold_all(st.editor_buf);
    assert(text_buffer::is_fold_collapsed(st.editor_buf, 0) && text_buffer::is_fold_collapsed(st.editor_buf, 4));
    text_buffer::unfold_all(st.editor_buf);
    assert(!text_buffer::is_fold_collapsed(st.editor_buf, 0) && !text_buffer::is_fold_collapsed(st.editor_buf, 4));
    // Verify workspace_state.json round-trips editor_view_states (cursor, scroll & folds) across restart.
    var pws = kense_storage::PersistedWorkspace { .. };
    for vi in st.editor_view_states.len { pws.view_states.push(st.editor_view_states[vi]); }
    assert(kense_storage::save_workspace_state(dir, pws));
    var reloaded = kense_storage::PersistedWorkspace { .. };
    assert(kense_storage::load_workspace_state(dir, reloaded) && reloaded.view_states.len >= 1);
    assert(reloaded.view_states[0].cursor_line == 5 && reloaded.view_states[0].cursor_col == 4 && reloaded.view_states[0].fold_count == 1 && reloaded.view_states[0].folded_starts[0] == 0);
    write_stdout("PASS P1.3 code folding navigation and editor view state persistence across close/reopen & restart\n");
}

fn check_multicursor_clipboard_and_history(dir: const u8[:]) {
    var b = text_buffer::TextBuffer { .. };
    text_buffer::load_text(b, "alpha\nbeta\ngamma");
    b.cursor_line = 0; b.cursor_col = 5; b.has_sel = true; b.sel_anchor_line = 0; b.sel_anchor_col = 0;
    b.extra_cursor_len = 2;
    b.extra_cursors[0] = text_buffer::ExtraCursor { line: 1, col: 4, anchor_line: 1, anchor_col: 0, has_sel: true };
    b.extra_cursors[1] = text_buffer::ExtraCursor { line: 2, col: 5, anchor_line: 2, anchor_col: 0, has_sel: true };

    var copied: u8[>..] = [];
    text_buffer::copy_selection(b, copied);
    assert(copied[..] == "alpha\nbeta\ngamma");

    // Distributed paste: 3 lines -> 3 cursors in 1 atomic undo group!
    text_buffer::paste_text(b, "one\ntwo\nthree");
    assert(text_buffer::line_text(b, 0) == "one" && text_buffer::line_text(b, 1) == "two" && text_buffer::line_text(b, 2) == "three");
    assert(text_buffer::undo(b));
    assert(text_buffer::line_text(b, 0) == "alpha" && text_buffer::line_text(b, 1) == "beta" && text_buffer::line_text(b, 2) == "gamma");

    // Non-matching line count pastes full text at every cursor.
    b.cursor_line = 0; b.cursor_col = 5; b.has_sel = false;
    b.extra_cursors[0].line = 1; b.extra_cursors[0].col = 4; b.extra_cursors[0].has_sel = false;
    b.extra_cursors[1].line = 2; b.extra_cursors[1].col = 5; b.extra_cursors[1].has_sel = false;
    text_buffer::paste_text(b, "!");
    assert(text_buffer::line_text(b, 0) == "alpha!" && text_buffer::line_text(b, 1) == "beta!" && text_buffer::line_text(b, 2) == "gamma!");

    // Multi-cursor cut removes all 3 selections in 1 undo group and captures all 3 lines.
    b.cursor_line = 0; b.cursor_col = 6; b.has_sel = true; b.sel_anchor_line = 0; b.sel_anchor_col = 5;
    b.extra_cursors[0] = text_buffer::ExtraCursor { line: 1, col: 5, anchor_line: 1, anchor_col: 4, has_sel: true };
    b.extra_cursors[1] = text_buffer::ExtraCursor { line: 2, col: 6, anchor_line: 2, anchor_col: 5, has_sel: true };
    var cut_out: u8[>..] = [];
    assert(text_buffer::cut_selection_or_line(b, cut_out) && cut_out[..] == "!\n!\n!");
    assert(text_buffer::line_text(b, 0) == "alpha" && text_buffer::line_text(b, 1) == "beta" && text_buffer::line_text(b, 2) == "gamma");
    assert(text_buffer::undo(b));
    assert(text_buffer::line_text(b, 0) == "alpha!" && text_buffer::line_text(b, 1) == "beta!" && text_buffer::line_text(b, 2) == "gamma!");

    // Clipboard history ring dedups, caps at 16 and pastes by index.
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir, 400));
    app_controller::enter_workspace(st);
    let fp = str(dir, "/clip.txt");
    assert(os::write_file_atomic(fp, ""));
    app_controller::open_file_by_full_path(st, fp, "clip.txt");
    app_controller::record_clipboard_history(st, "first");
    app_controller::record_clipboard_history(st, "first");
    assert(st.clipboard_history.len == 1);
    app_controller::record_clipboard_history(st, "second");
    assert(st.clipboard_history.len == 2 && st.clipboard_history[0][..] == "second" && st.clipboard_history[1][..] == "first");
    assert(app_controller::paste_clipboard_history(st, 1));
    assert(text_buffer::line_text(st.editor_buf, 0) == "first");
    write_stdout("PASS P1.4 multi-cursor copy/distributed paste (1 undo) and bounded clipboard history ring\n");
}

fn check_lsp_outline_and_hover_guard(dir: const u8[:]) {
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir, 500));
    app_controller::enter_workspace(st);
    let fp = str(dir, "/sym.k");
    assert(os::write_file_atomic(fp, "fn zebra() {}\nstruct Alpha {}\nfn beta() {}\n"));
    app_controller::open_file_by_full_path(st, fp, "sym.k");

    st.outline_symbols.clear();
    var s0 = ide_state::OutlineSymbol { kind: 12, line: 0, .. }; s0.name.append("zebra");
    var s1 = ide_state::OutlineSymbol { kind: 5, line: 1, .. }; s1.name.append("Alpha");
    var s2 = ide_state::OutlineSymbol { kind: 12, line: 2, .. }; s2.name.append("beta");
    st.outline_symbols.push(s0);
    st.outline_symbols.push(s1);
    st.outline_symbols.push(s2);

    app_controller::sort_outline_symbols(st, ide_state::OUTLINE_SORT_NAME);
    assert(st.outline_symbols[0].name[..] == "Alpha" && st.outline_symbols[1].name[..] == "beta" && st.outline_symbols[2].name[..] == "zebra");
    app_controller::sort_outline_symbols(st, ide_state::OUTLINE_SORT_KIND);
    assert(st.outline_symbols[0].name[..] == "Alpha" && st.outline_symbols[1].name[..] == "zebra" && st.outline_symbols[2].name[..] == "beta");
    app_controller::sort_outline_symbols(st, ide_state::OUTLINE_SORT_POSITION);
    assert(st.outline_symbols[0].line == 0 && st.outline_symbols[1].line == 1 && st.outline_symbols[2].line == 2);

    // Click the real Outline sort button in ide_sidebar UI and verify Pos -> Name -> Kind cycling.
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    st.ide_sidebar = true;
    st.outline_expanded = true;
    kense_motion::begin_frame(1000, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r0 = ide_sidebar::render_primary_sidebar(ui, st, 1000, 256.0, false);
    kui_ui::finish_frame(ui, dl, r0.idx);
    ui.clear_events();
    let sb = ui.bounds_of(kui_ui::eid_hash("kense-exp-out-sort"));
    assert(sb.size.width > 0.0 && sb.size.height > 0.0);
    let sx = sb.origin.x + sb.size.width * 0.5;
    let sy = sb.origin.y + sb.size.height * 0.5;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: sx, y: sy, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: sx, y: sy, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let r1 = ide_sidebar::render_primary_sidebar(ui, st, 1016, 256.0, false);
    kui_ui::finish_frame(ui, dl, r1.idx);
    ui.clear_events();
    assert(st.outline_sort_mode == ide_state::OUTLINE_SORT_NAME && st.outline_symbols[0].name[..] == "Alpha");

    // Hover stale-reply guard rejects wrong seq and post-edit revisions.
    app_controller::set_workspace_trust(st, true, 500);
    st.lsp_bound_lang = ide_state::LANG_K;
    st.lsp_bound_path.clear();
    st.lsp_bound_path.append(st.open_files[st.active_file_idx].full_path[..]);
    st.lsp_bound_id.clear();
    st.lsp_bound_id.append("k");
    let _ = app_controller::ensure_document_id(st, st.active_file_idx);
    st.hover_request = app_controller::capture_editor_request(st, 7);
    assert(app_controller::editor_request_current(st, st.hover_request, 7, false));
    assert(!app_controller::editor_request_current(st, st.hover_request, 6, false));
    text_buffer::paste_text(st.editor_buf, " ");
    app_controller::mark_active_editor_dirty(st);
    assert(!app_controller::editor_request_current(st, st.hover_request, 7, false));
    write_stdout("PASS P1.5 LSP outline sorting (position/name/kind) and hover stale-reply guard\n");
}

fn check_stress_cleanup(dir: const u8[:]) {
    var st = app_controller::AppState { zh: false, headless_mode: false, auto_check_updates: false, auto_update_disabled: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir, 600));
    app_controller::enter_workspace(st);
    st.terminal_shell.clear();
    st.terminal_shell.append("/bin/sh");

    // Repeated open/edit/close cycles must leave zero leaked tabs or snapshots.
    while st.open_files.len > 0 { app_controller::close_open_file(st, st.open_files.len - 1); }
    for i in 20 {
        let fp = str(dir, "/stress-", str(i), ".txt");
        assert(os::write_file_atomic(fp, "line0\nline1\n"));
        app_controller::open_file_by_full_path(st, fp, str("stress-", str(i), ".txt"));
        text_buffer::paste_text(st.editor_buf, "edit");
        app_controller::close_open_file(st, st.active_file_idx);
    }
    assert(st.open_files.len == 0 && st.snapshots.len == 0 && st.editor_view_states.len <= 64);

    // Sequential open/close of 8 real PTYs (> 6-slot cap) must reclaim every PTY slot cleanly.
    for _ in 8 {
        assert(app_controller::open_new_terminal(st, 700));
        assert(st.term_sessions.len == 1);
        app_controller::close_terminal_at(st, 0);
        assert(st.term_sessions.len == 0);
    }
    write_stdout("PASS P3 repeated tab/snapshot cleanup and 8-cycle PTY slot reclamation\n");
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-hardening-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    check_regex_captures_and_history(dir[..]);
    check_language_comments(dir[..]);
    check_folding_and_view_state(dir[..]);
    check_multicursor_clipboard_and_history(dir[..]);
    check_lsp_outline_and_hover_guard(dir[..]);
    check_stress_cleanup(dir[..]);
}
