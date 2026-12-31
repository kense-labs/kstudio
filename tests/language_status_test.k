import std;
import os;
import kgpui;
import kui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;
import kstudio.src.domain.text_buffer;
import kstudio.src.interfaces.ide_view;
import kstudio.src.interfaces.motion;

var stamp: i64 = 100;

fn frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    stamp += 16;
    kense_motion::begin_frame(stamp, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let root = ide_view::render_ide(ui, st, stamp);
    kui_ui::finish_frame(ui, dl, root.idx);
    ui.clear_events();
}

fn choose(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, name: const u8[:]) {
    let b = ui.bounds_of(kui_ui::eid_hash("kense-st-lang"));
    assert(b.size.width > 0.0 && b.size.height > 0.0);
    let x = b.origin.x + b.size.width * 0.5;
    let y = b.origin.y + b.size.height * 0.5;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    frame(ui, st, dl);
    assert(st.quick_open_visible && st.qp_mode == ide_state::QP_LANGUAGE);
    for i in name.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: name[i], .. }, "");
    }
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Return");
    app_controller::handle_keyboard(st, ui, stamp);
    ui.clear_events();
    frame(ui, st, dl);
    assert(!st.quick_open_visible && !st.editor_buf.dirty);
}

fn check_document(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, lang: i32, label: const u8[:], keyword: bool) {
    let idx = st.active_file_idx;
    assert(app_controller::effective_lang_id(st, idx) == lang);
    assert(app_controller::document_language(st, idx, true) == label);
    app_controller::rebuild_lex_states(st);
    frame(ui, st, dl);
    assert(kui_ui::drawlist_has_text(dl, label));
    assert(st.lex_language == lang && st.lex_document_id == st.open_files[idx].document_id);
    assert(st.line_lex_states.len == 3 && st.line_lex_states[1] == syntax_lexer::LEX_BLOCK_COMMENT);
    assert(st.line_lex_states[2] == syntax_lexer::LEX_NORMAL);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    for i in 0..3 {
        spans.clear();
        let _ = syntax_lexer::tokenize_line_stateful(text_buffer::line_text(st.editor_buf, i), lang, st.line_lex_states[i], spans);
        assert(spans.len > 0);
        if i < 2 { assert(spans[0].kind == syntax_lexer::TOK_COMMENT); }
        else { assert((spans[0].kind == syntax_lexer::TOK_KEYWORD) == keyword); }
    }
    print("PASS status, document identity, comments and keyword state for ", label, "\n");
}

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-language-mode-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let file = str(root[..], "/main.k");
    let other = str(root[..], "/lib.rs");
    assert(os::write_file_atomic(file, "/* first\nsecond */\nnamespace example;"));
    assert(os::write_file_atomic(other, "/* first\nsecond */\npub fn example() {}"));
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, root[..], 1));
    app_controller::enter_workspace(st);
    app_controller::open_file_by_full_path(st, file, "main.k");
    let original = st.active_file_idx;
    check_document(ui, st, dl, ide_state::LANG_K, "K", true);
    choose(ui, st, dl, "rust");
    check_document(ui, st, dl, ide_state::LANG_RUST, "Rust", false);
    assert(!app_controller::set_focused_language(st, -1, false));
    app_controller::open_file_by_full_path(st, other, "lib.rs");
    check_document(ui, st, dl, ide_state::LANG_RUST, "Rust", true);
    app_controller::select_open_file(st, original);
    check_document(ui, st, dl, ide_state::LANG_RUST, "Rust", false);
    choose(ui, st, dl, "auto");
    check_document(ui, st, dl, ide_state::LANG_K, "K", true);
    assert(st.open_files[original].lang_override == -1 && !st.open_files[original].dirty);
}
