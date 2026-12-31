// Real documents and the same buffer/controller actions used by the IDE.
import std;
import os;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.document_store;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.syntax_lexer;
import kstudio.src.infrastructure.ext_declarative;

fn assert_disk(file: const u8[:], expected: const u8[:]) {
    var raw: u8[>..] = [];
    assert(os::read_file(file, raw) && raw[..] == expected);
}

fn assert_text(b: const text_buffer::TextBuffer&, expected: const u8[:]) {
    var raw: u8[>..] = [];
    text_buffer::serialize_text(b, raw);
    assert(raw[..] == expected);
}

fn test_hidden_panes(dir: const u8[:], down: bool) {
    var st = app_controller::AppState { headless_mode: true, .. };
    for i in 4 {
        let name = str("pane", i, ".txt");
        let file = str(dir, "/", name);
        assert(os::write_file_atomic(file, "original"));
        app_controller::open_file_by_full_path(st, file, name);
    }
    app_controller::select_open_file(st, 0);
    app_controller::grid_split_2x2(st, 1);
    for i in 2..4 {
        app_controller::grid_focus_group(st, i as! i32);
        assert(app_controller::focused_file(st) == i);
        text_buffer::insert_codepoint(app_controller::active_editor_buf_mut(st), if i == 2 { '?' } else { '!' });
        app_controller::mark_active_editor_dirty(st);
    }
    assert(!document_store::can_hide_pane(true, false, false));
    if down { app_controller::grid_split_down(st, 2); }
    else { app_controller::grid_split_right(st, 2); }
    assert(st.grid_group_count == 2 && st.grid_file_idx3 == -1 && st.grid_file_idx4 == -1);
    var out: u8[>..] = [];
    assert(app_controller::document_content(st, 3, out) && out[..] == "!original");
    assert(app_controller::file_dirty(st, 2) && app_controller::file_dirty(st, 3));
    assert(app_controller::save_all_files(st, 3) == 2);
    assert_disk(str(dir, "/pane0.txt"), "original");
    assert_disk(str(dir, "/pane1.txt"), "original");
    assert_disk(str(dir, "/pane2.txt"), "?original");
    assert_disk(str(dir, "/pane3.txt"), "!original");
    app_controller::select_open_file(st, 3);
    assert_text(st.editor_buf, "!original");
    assert(!st.editor_buf.dirty && text_buffer::undo(st.editor_buf));
    assert_text(st.editor_buf, "original");
    assert(text_buffer::redo(st.editor_buf));
    assert_text(st.editor_buf, "!original");
}

fn test_overflow(dir: const u8[:]) {
    let path = str(dir, "/long.txt");
    var base: u8[>..] = [];
    for _ in 512 { base.push('x'); }
    assert(os::write_file_atomic(path, base[..]));
    var st = app_controller::AppState { headless_mode: true, .. };
    app_controller::open_file_by_full_path(st, path, "long.txt");
    let b .= st.editor_buf;
    text_buffer::move_line_edge(b, true, false);
    assert(b.cursor_col == 512);
    text_buffer::insert_codepoint_smart(b, 'a');
    text_buffer::insert_codepoint_smart(b, 'b');
    text_buffer::insert_codepoint_smart(b, 'c');
    text_buffer::insert_codepoint_smart(b, 0x754C);
    text_buffer::insert_codepoint_smart(b, '(');
    assert(b.cursor_col == 519);
    let full = str(base[..], "abc界()");
    assert_text(b, full);
    text_buffer::backspace(b);
    assert_text(b, str(base[..], "abc界"));
    assert(text_buffer::undo(b));
    assert_text(b, full);
    text_buffer::move_line_edge(b, true, false);
    text_buffer::move_cursor(b, 0, -3);
    assert(b.cursor_col == 515);
    text_buffer::delete_forward(b);
    assert_text(b, str(base[..], "abc()"));
    assert(text_buffer::undo(b));
    assert_text(b, full);
    text_buffer::move_line_edge(b, true, false);
    app_controller::mark_active_editor_dirty(st);
    assert(app_controller::save_active_file(st, 4));
    assert_disk(path, full);
    app_controller::open_file_by_full_path(st, str(dir, "/pane0.txt"), "pane0.txt");
    app_controller::select_open_file(st, 0);
    assert(b.cursor_col == full.len);
    text_buffer::insert_newline(b);
    assert_text(b, str(full, "\n"));
    assert(text_buffer::undo(b) && b.cursor_col == full.len);
    assert_text(b, full);
    write_stdout("PASS ordered typing, UTF-8, paired delimiters, movement and history past 512 bytes\n");
}

fn test_suggestions(dir: const u8[:]) {
    var st = app_controller::AppState { headless_mode: true, .. };
    let path = str(dir, "/main.k");
    var base: u8[>..] = [];
    for _ in 514 { base.push(' '); }
    assert(os::write_file_atomic(path, str(base[..], "demo")));
    app_controller::open_file_by_full_path(st, path, "main.k");
    text_buffer::move_line_edge(st.editor_buf, true, false);
    st.comp_open = true;
    var item = ide_state::CompletionItem{ .. };
    item.label.append("demo");
    item.insert_text.append("应用😀\n\t调用()");
    st.comp_items.push(item);
    assert(app_controller::accept_completion(st));
    let expanded = str(base[..], "应用😀\n\t调用()");
    assert(app_controller::save_active_file(st, 5));
    assert_disk(path, expanded);
    assert(text_buffer::undo(st.editor_buf));
    assert_text(st.editor_buf, str(base[..], "demo"));
    let snippets = str(dir, "/snippets.json");
    assert(os::write_file_atomic(snippets, "{\"test\":{\"prefix\":\"demo\",\"body\":[\"before中文after\",\"\\t😀$0\"]}}"));
    ext_declarative::load_snippets_file(snippets, "local-test", ide_state::LANG_K);
    assert(ext_declarative::snippet_count() == 1);
    assert(app_controller::try_expand_snippet_at_cursor(st));
    assert(app_controller::save_active_file(st, 6));
    assert_disk(path, str(base[..], "before中文after\n\t😀"));
    assert(text_buffer::undo(st.editor_buf));
    assert_text(st.editor_buf, str(base[..], "demo"));
    let mk = str(dir, "/Makefile");
    assert(os::write_file_atomic(mk, ""));
    app_controller::open_file_by_full_path(st, mk, "Makefile");
    text_buffer::paste_text(st.editor_buf, "all:\n\t@echo ok\n");
    app_controller::mark_active_editor_dirty(st);
    assert(app_controller::save_active_file(st, 7));
    assert_disk(mk, "all:\n\t@echo ok\n");
    write_stdout("PASS UTF-8 multi-line completion, declarative snippet, single undo and literal Makefile tab\n");
}

fn test_builtin_emmet(dir: const u8[:]) {
    ext_declarative::clear_all_contributions();
    ext_declarative::register_builtin_emmet();
    var st = app_controller::AppState { headless_mode: true, .. };
    let path = str(dir, "/index.html");
    assert(os::write_file_atomic(path, "div"));
    app_controller::open_file_by_full_path(st, path, "index.html");
    st.active_input = app_controller::INPUT_EDITOR;
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 3;
    assert(app_controller::try_expand_snippet_at_cursor(st));
    assert(text_buffer::line_text(st.editor_buf, 0) == "<div>");
    assert(st.editor_buf.lines.len == 3 && text_buffer::line_text(st.editor_buf, 2) == "</div>");
    write_stdout("PASS built-in Emmet expands HTML abbreviation through the editor Tab path\n");
}

fn test_final_newline() {
    var b = text_buffer::TextBuffer { .. };
    text_buffer::load_text(b, "alpha\n中文");
    assert(text_buffer::needs_final_newline(true, 2));
    assert(!text_buffer::needs_final_newline(true, 0));
    assert(text_buffer::insert_final_newline(b));
    assert_text(b, "alpha\n中文\n");
    assert(b.dirty && text_buffer::undo(b));
    assert_text(b, "alpha\n中文");
    assert(text_buffer::insert_final_newline(b));
    assert(text_buffer::undo(b));
    text_buffer::load_text(b, "already\n");
    assert(!text_buffer::insert_final_newline(b));
    assert_text(b, "already\n");
    b.load_complete = false;
    assert(!text_buffer::insert_final_newline(b));
}

fn test_editor_contrib_features() {
    var b = text_buffer::TextBuffer { .. };
    text_buffer::load_text(b, "fooBar baz");
    b.cursor_col = 6;
    text_buffer::move_word_part(b, -1, false);
    assert(b.cursor_col == 3);
    text_buffer::move_word_part(b, 1, false);
    assert(b.cursor_col == 6);
    text_buffer::move_word_part(b, 1, false);
    assert(b.cursor_col == 10);
    text_buffer::load_text(b, "foo bar");
    b.cursor_col = 7;
    text_buffer::move_word(b, -1, false);
    assert(b.cursor_col == 4);
    text_buffer::move_word(b, 1, false);
    assert(b.cursor_col == 7);

    text_buffer::load_text(b, "fooBar baz");
    b.cursor_col = 1;
    assert(text_buffer::smart_select(b));
    let sl, sc, el, ec = text_buffer::normalized_selection(b);
    assert(sl == 0 && sc == 0 && el == 0 && ec == 6);
    assert(text_buffer::smart_select(b));
    let sl2, sc2, el2, ec2 = text_buffer::normalized_selection(b);
    assert(sl2 == 0 && sc2 == 0 && el2 == 0 && ec2 == 10);
    assert(text_buffer::smart_select(b));
    let sl3, sc3, el3, ec3 = text_buffer::normalized_selection(b);
    assert(sl3 == 0 && sc3 == 0 && el3 == 0 && ec3 == 10);
    text_buffer::load_text(b, "foo foo\nbar foo\nfood");
    var hl_lines: i64[>..] = [];
    var hl_c0: i64[>..] = [];
    var hl_c1: i64[>..] = [];
    assert(text_buffer::word_highlight_spans(b, 0, 1, hl_lines, hl_c0, hl_c1) == 3);
    assert(hl_lines[0] == 0 && hl_c0[0] == 0 && hl_c1[0] == 3);
    assert(hl_lines[1] == 0 && hl_c0[1] == 4 && hl_c1[1] == 7);
    assert(hl_lines[2] == 1 && hl_c0[2] == 4 && hl_c1[2] == 7);

    text_buffer::load_text(b, "one two\n中文");
    b.has_sel = true;
    b.sel_anchor_line = 0;
    b.sel_anchor_col = 0;
    b.cursor_line = 0;
    b.cursor_col = 3;
    assert(text_buffer::replace_selection_in_place(b, "ONE"));
    assert_text(b, "ONE two\n中文");
    assert(b.cursor_line == 0 && b.cursor_col == 3);
    assert(text_buffer::undo(b));
    assert_text(b, "one two\n中文");
    b.has_sel = true;
    b.sel_anchor_line = 0;
    b.sel_anchor_col = 0;
    b.cursor_line = 0;
    b.cursor_col = 3;
    assert(text_buffer::replace_selection_in_place(b, "A\nB"));
    assert_text(b, "A\nB two\n中文");
    assert(b.cursor_line == 1 && b.cursor_col == 1);
    assert(text_buffer::undo(b));
    assert_text(b, "one two\n中文");

    text_buffer::load_text(b, "a");
    b.cursor_col = 1;
    text_buffer::paste_text(b, "中\nb");
    assert_text(b, "a中\nb");
    assert(text_buffer::undo(b));
    assert_text(b, "a");

    text_buffer::load_text(b, "ab\ncd");
    b.cursor_line = 1;
    b.cursor_col = 1;
    text_buffer::insert_codepoint(b, 'X');
    assert_text(b, "ab\ncXd");
    assert(b.cursor_line == 1 && b.cursor_col == 2);
    assert(text_buffer::undo(b));
    assert_text(b, "ab\ncd");
    assert(b.cursor_line == 1 && b.cursor_col == 1);
    assert(text_buffer::redo(b));
    assert(b.cursor_line == 1 && b.cursor_col == 2);

    text_buffer::load_text(b, "ab");
    b.cursor_col = 1;
    assert(text_buffer::transpose_characters(b));
    assert_text(b, "ba");
    assert(b.cursor_col == 2);
    assert(text_buffer::undo(b));
    assert_text(b, "ab");
    text_buffer::load_text(b, "a界b");
    b.cursor_col = 4;
    assert(text_buffer::transpose_characters(b));
    assert_text(b, "ab界");
    assert(b.cursor_col == 5);
    b.has_sel = true;
    b.sel_anchor_col = 0;
    assert(!text_buffer::transpose_characters(b));

    text_buffer::load_text(b, "first\n界 second\nlast");
    text_buffer::select_line_at(b, 1);
    var selected_line: u8[>..] = [];
    text_buffer::copy_selection(b, selected_line);
    assert(selected_line[..] == "界 second");
    text_buffer::clear_selection(b);
    b.cursor_line = 1;
    b.cursor_col = 2;
    text_buffer::duplicate_current_line(b);
    assert_text(b, "first\n界 second\n界 second\nlast");
    assert(text_buffer::undo(b));
    assert_text(b, "first\n界 second\nlast");
    assert(text_buffer::delete_current_line(b));
    assert_text(b, "first\nlast");
    assert(text_buffer::undo(b));
    assert_text(b, "first\n界 second\nlast");

    var unusual: u8[>..] = [];
    unusual.append("a");
    unusual.push(0xE2); unusual.push(0x80); unusual.push(0xA8);
    unusual.push(0xC2); unusual.push(0x85);
    assert(text_buffer::count_unusual_line_terminators(unusual[..]) == 2);
    var hidden: u8[>..] = [];
    hidden.push(0xE2); hidden.push(0x80); hidden.push(0xAE);
    hidden.push(0xE2); hidden.push(0x80); hidden.push(0x8B);
    hidden.push(0xEF); hidden.push(0xBB); hidden.push(0xBF);
    assert(text_buffer::count_unicode_highlight_chars(hidden[..]) == 3);

    assert(text_buffer::section_header_level("  ### title") == 3);
    assert(text_buffer::section_header_level("####title") == 0);
    assert(text_buffer::section_header_level("plain") == 0);
    write_stdout("PASS word-part navigation, smart selection, in-place replacement, paste, cursor undo, Unicode warnings and section headers\n");
}

fn test_editor_core_acceptance() {
    var b = text_buffer::TextBuffer { .. };

    // Find/replace keeps whole-word and case-insensitive behavior while one
    // undo restores the complete bulk edit.
    text_buffer::load_text(b, "foo foo\nfood\nFOO");
    assert(text_buffer::replace_all_in_buffer_ex(b, "foo", "bar", false, true, false, false, false) == 3);
    assert_text(b, "bar bar\nfood\nbar");
    assert(text_buffer::undo(b));
    assert_text(b, "foo foo\nfood\nFOO");

    // Comment toggling preserves indentation and is symmetric across a
    // repeated command.
    text_buffer::load_text(b, "  one");
    text_buffer::toggle_line_comment(b, "//");
    assert_text(b, "  // one");
    text_buffer::toggle_line_comment(b, "//");
    assert_text(b, "  one");

    // Auto-indent and explicit multi-line indentation are atomic edits.
    text_buffer::load_text(b, "if {");
    b.cursor_col = 4;
    text_buffer::insert_newline_auto_indent(b, 2);
    assert_text(b, "if {\n  ");
    assert(text_buffer::undo(b));
    assert_text(b, "if {");
    text_buffer::load_text(b, "a\nb");
    b.has_sel = true;
    b.sel_anchor_line = 0; b.sel_anchor_col = 0;
    b.cursor_line = 1; b.cursor_col = 1;
    assert(text_buffer::indent_lines(b, 4, true, false));
    assert_text(b, "    a\n    b");
    assert(text_buffer::indent_lines(b, 4, true, true));
    assert_text(b, "a\nb");

    // Fold state is reversible and bracket matching ignores quoted braces.
    text_buffer::load_text(b, "fn f() {\n  let s = \"}\"; // }\n  return 1;\n}\n");
    text_buffer::rebuild_fold_cache(b);
    assert(text_buffer::find_fold_end(b, 0) == 3);
    text_buffer::toggle_fold_at(b, 0);
    assert(text_buffer::is_fold_collapsed(b, 0) && text_buffer::is_line_hidden_by_fold(b, 3));
    text_buffer::toggle_fold_at(b, 0);
    assert(!text_buffer::is_fold_collapsed(b, 0));
    b.cursor_line = 0; b.cursor_col = 7;
    let ml, mc = text_buffer::find_matching_bracket(b);
    assert(ml == 3 && mc == 0);

    // Multi-cursor insertion clamps UTF-8 columns and rejects duplicates.
    text_buffer::load_text(b, "界foo\nbar");
    b.cursor_line = 0; b.cursor_col = 0;
    text_buffer::add_extra_cursor(b, 0, 0);
    assert(b.extra_cursor_len == 0);
    text_buffer::add_extra_cursor(b, 1, 1);
    text_buffer::add_extra_cursor(b, 1, 1);
    assert(b.extra_cursor_len == 1 && b.extra_cursors[0].line == 1 && b.extra_cursors[0].col == 1);
    write_stdout("PASS find/replace, comments, indentation, folding, bracket matching and multicursor acceptance\n");
}

fn test_separators(dir: const u8[:]) {
    var st = app_controller::AppState { headless_mode: true, .. };
    let path = str(dir, "/mixed.txt");
    let raw = "a\r\nb\nc\r\n";
    assert(os::write_file_atomic(path, raw));
    app_controller::open_file_by_full_path(st, path, "mixed.txt");
    assert(app_controller::save_active_file(st, 8));
    assert_disk(path, raw);
    st.editor_buf.cursor_line = 1;
    text_buffer::insert_codepoint(st.editor_buf, '!');
    app_controller::mark_active_editor_dirty(st);
    let changed = "a\r\n!b\nc\r\n";
    assert_text(st.editor_buf, changed);
    text_buffer::insert_newline(st.editor_buf);
    assert_text(st.editor_buf, "a\r\n!\r\nb\nc\r\n");
    assert(text_buffer::undo(st.editor_buf));
    assert_text(st.editor_buf, changed);
    assert(text_buffer::replace_all_in_buffer_ex(st.editor_buf, "b", "B", true, false, false, false, false) == 1);
    assert_text(st.editor_buf, "a\r\n!B\nc\r\n");
    assert(text_buffer::undo(st.editor_buf));
    assert_text(st.editor_buf, changed);
    assert(app_controller::set_focused_eol(st, true));
    assert(!app_controller::set_focused_eol(st, true));
    assert(app_controller::save_active_file(st, 9));
    assert_disk(path, "a\r\n!b\r\nc\r\n");
    app_controller::open_file_by_full_path(st, str(dir, "/pane0.txt"), "pane0.txt");
    app_controller::select_open_file(st, 0);
    assert(text_buffer::undo(st.editor_buf));
    assert_text(st.editor_buf, changed);
    assert(text_buffer::redo(st.editor_buf));
    assert_text(st.editor_buf, "a\r\n!b\r\nc\r\n");
    assert(app_controller::set_focused_eol(st, false));
    assert_text(st.editor_buf, "a\n!b\nc\n");
    assert(text_buffer::undo(st.editor_buf));
    assert_text(st.editor_buf, "a\r\n!b\r\nc\r\n");
    write_stdout("PASS mixed LF and CRLF survive clean saves, edits, explicit conversion, tab switches and history\n");
}

// Recompute independently from line zero, without using the cached prefix.
fn check_lex_cache(st: app_controller::AppState&) {
    assert(app_controller::lex_needs_update(st));
    app_controller::rebuild_lex_states(st);
    let n = st.line_lex_states.len;
    assert(st.editor_buf.lex_valid_lines == n && st.line_bracket_depths.len == n);
    assert(!app_controller::lex_needs_update(st));
    var depth: i32 = 0;
    var state = syntax_lexer::LEX_NORMAL;
    var spans: syntax_lexer::TokenSpan[>..] = [];
    let lang = app_controller::effective_lang_id(st, st.active_file_idx);
    for i in n {
        assert(st.line_lex_states[i] == state && st.line_bracket_depths[i] == depth);
        state = syntax_lexer::tokenize_line_stateful_depth(text_buffer::line_text(st.editor_buf, i), lang, state, depth, spans);
    }
}

fn test_lex_cache(dir: const u8[:]) {
    var st = app_controller::AppState { headless_mode: true, .. };
    let file = str(dir, "/lex.k");
    var src: u8[>..] = [];
    for i in 50000 {
        if i == 3999 {
            for _ in 520 { src.push(' '); }
            src.append("/*\n");
        } else if i == 4080 { src.append("*/\n"); }
        else { src.append("a\n"); }
    }
    assert(os::write_file_atomic(file, src[..]));
    app_controller::open_file_by_full_path(st, file, "lex.k");
    assert(st.editor_buf.large_file_mode && st.editor_buf.lines.len == 50001);
    check_lex_cache(st);
    assert(st.line_lex_states.len == 4000 && text_buffer::lex_start(true, 4000, 4000, 4240) == 3999);
    st.editor_scroll_line = 4080;
    check_lex_cache(st);
    assert(st.line_lex_states[4080] == syntax_lexer::LEX_BLOCK_COMMENT);
    assert(st.line_lex_states[4081] == syntax_lexer::LEX_NORMAL);
    st.editor_scroll_line = 25000;
    check_lex_cache(st);
    // The unchanged output of the first edit must not conceal a later edit.
    st.editor_buf.cursor_line = 200;
    text_buffer::insert_codepoint(st.editor_buf, 'q');
    st.editor_buf.cursor_line = 25001;
    st.editor_buf.cursor_col = 0;
    text_buffer::insert_codepoint(st.editor_buf, '{');
    assert(st.editor_buf.lex_valid_lines == 200 && st.editor_buf.lex_last_edit == 25001);
    check_lex_cache(st);
    assert(st.line_bracket_depths[25002] == 1);
    assert(text_buffer::undo(st.editor_buf));
    check_lex_cache(st);
    assert(st.line_bracket_depths[25002] == 0);
    assert(text_buffer::redo(st.editor_buf));
    st.editor_scroll_line += 12;
    check_lex_cache(st);
    assert(st.line_bracket_depths[25002] == 1);
    text_buffer::paste_text(st.editor_buf, "/*\n");
    check_lex_cache(st);
    assert(st.line_lex_states[25002] == syntax_lexer::LEX_BLOCK_COMMENT);
    assert(text_buffer::undo(st.editor_buf));
    check_lex_cache(st);
    assert(app_controller::set_focused_language(st, ide_state::LANG_MARKDOWN));
    check_lex_cache(st);
    assert(st.line_bracket_depths[25002] == 0);
    text_buffer::load_text(st.editor_buf, "new file\n");
    check_lex_cache(st);
    assert(st.line_lex_states.len == 2);
    write_stdout("PASS incremental lexer equals a full scan after scrolling, long comments, grouped changes, undo, redo and language changes\n");
}

fn check_module(st: app_controller::AppState&, dir: const u8[:], name: const u8[:], host: const u8[:]) {
    let file = str(dir, "/", name);
    assert(os::write_file_atomic(file, "/* module\ncomment */\nconst value = 1;"));
    app_controller::open_file_by_full_path(st, file, name);
    let idx = st.active_file_idx;
    assert(app_controller::effective_lang_id(st, idx) == ide_state::LANG_TS);
    assert(app_controller::document_language(st, idx, false) == host);
    app_controller::rebuild_lex_states(st);
    assert(st.line_lex_states.len == 3);
    assert(st.line_lex_states[1] == syntax_lexer::LEX_BLOCK_COMMENT);
    assert(st.line_lex_states[2] == syntax_lexer::LEX_NORMAL);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    let _ = syntax_lexer::tokenize_line_stateful(text_buffer::line_text(st.editor_buf, 2),
        app_controller::effective_lang_id(st, idx), st.line_lex_states[2], spans);
    assert(spans.len > 0 && spans[0].kind == syntax_lexer::TOK_KEYWORD);
}

fn test_module_detection(dir: const u8[:]) {
    var st = app_controller::AppState { headless_mode: true, .. };
    assert(ide_state::clamp_lang_id(-1) == ide_state::LANG_PLAIN);
    assert(ide_state::clamp_lang_id(ide_state::LANG_DIFF) == ide_state::LANG_DIFF);
    assert(ide_state::clamp_lang_id(ide_state::LANG_RST) == ide_state::LANG_RST);
    assert(ide_state::clamp_lang_id(ide_state::LANG_RST + 1) == ide_state::LANG_PLAIN);
    assert(ide_state::detect_lang_id("file.cts.bak") == ide_state::LANG_PLAIN);
    check_module(st, dir, "common.cjs", "javascript");
    check_module(st, dir, "module.mts", "typescript");
    check_module(st, dir, "common.cts", "typescript");
    app_controller::select_open_file(st, 0);
    assert(app_controller::document_language(st, 0, false) == "javascript");
    write_stdout("PASS module language IDs, multiline comment state and keyword highlighting across tabs\n");
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-editor-roundtrip-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    test_hidden_panes(dir[..], true);
    test_hidden_panes(dir[..], false);
    write_stdout("PASS vertical and horizontal layout transitions retain both hidden documents and undo\n");
    test_overflow(dir[..]);
    test_suggestions(dir[..]);
    test_builtin_emmet(dir[..]);
    test_final_newline();
    test_editor_contrib_features();
    test_editor_core_acceptance();
    test_separators(dir[..]);
    test_module_detection(dir[..]);
    test_lex_cache(dir[..]);
}
