import std;
import os;
import time;
import kgpui;
import kui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.preferences;
import kstudio.src.domain.lsp_protocol;
import kstudio.src.domain.text_buffer;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.lsp_client;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.storage;
import kstudio.src.interfaces.ide_view;
import kstudio.src.interfaces.motion;

fn now_ms() -> i64 { return time::monotonic_ns() / 1000000; }

fn frame(st: app_controller::AppState&, ui: kui_ui::Ui&, dl: kui_ui::DrawList&) {
    let now = now_ms();
    kense_motion::begin_frame(now, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let root = ide_view::render_ide(ui, st, now);
    kui_ui::finish_frame(ui, dl, root.idx);
    ui.clear_events();
}

fn key(st: app_controller::AppState&, ui: kui_ui::Ui&, name: const u8[:], ctrl: bool = false, shift: bool = false) {
    ui.clear_events();
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, shift: shift, ctrl: ctrl, .. }, name);
    app_controller::handle_keyboard(st, ui, now_ms());
    ui.clear_events();
}

fn has_label(dl: const kui_ui::DrawList&, label: const u8[:]) -> bool {
    for cmd in dl.texts {
        if dl.text_slice(cmd) == label { return true; }
    }
    return false;
}

fn hint_announced(ui: const kui_ui::Ui&, label: const u8[:]) -> bool {
    for i in ui.nodes.len {
        if ui.nodes[i].aria_len > 0 && ui.nodes[i].style.role == kgpui::Role.Group &&
           ui.node_str(ui.nodes[i].aria_offset, ui.nodes[i].aria_len) == label { return true; }
    }
    return false;
}

fn wait_reply(st: app_controller::AppState&, kind: i32) {
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, now_ms());
        if st.lsp_state == lsp_protocol::LSP_READY && !st.lsp_change_pending {
            if kind == async_worker::LREQ_INLAY_HINTS && st.lsp_inlay_hints.len >= 3 { return; }
            if kind == async_worker::LREQ_SIGNATURE && st.lsp_sig_open { return; }
            if kind == async_worker::LREQ_COMPLETION && st.comp_open && st.completion_request.seq == 0 &&
               st.comp_items.len > 0 && st.comp_items[0].score == 100 { return; }
        }
        stdio_proc::sleep_ms(10);
    }
    print("timeout kind=", kind, " state=", st.lsp_state, " hints=", st.lsp_inlay_hints.len, " items=", st.comp_items.len,
          " seq=", st.lsp_seq, " deferred=", st.deferred_cursor_kind, " input=", st.active_input, "\n");
    assert(false);
}

fn test_rejections(st: app_controller::AppState&, ui: kui_ui::Ui&) {
    st.completion_request = app_controller::capture_editor_request(st, 91);
    var items: lsp_client::LspCompletionItem[>..] = [];
    var old = lsp_client::LspCompletionItem { .. };
    old.label.append("obsolete");
    items.push(old);
    assert(!app_controller::apply_completion_reply(st, 90, items));
    st.editor_buf.cursor_col += 1;
    assert(!app_controller::apply_completion_reply(st, 91, items));
    st.editor_buf.cursor_col -= 1;
    st.completion_request.revision += 1;
    assert(!app_controller::apply_completion_reply(st, 91, items));
    st.completion_request = app_controller::capture_editor_request(st, 92);
    st.workspace_trusted = false;
    assert(!app_controller::apply_completion_reply(st, 92, items));
    st.workspace_trusted = true;
    st.signature_request = app_controller::capture_editor_request(st, 93);
    st.signature_request.document_id += 1;
    assert(!app_controller::apply_signature_reply(st, 93, true, "old()", "", 0));
    st.signature_request = app_controller::capture_editor_request(st, 94);
    key(st, ui, "Escape");
    assert(!app_controller::apply_completion_reply(st, 92, items));
    assert(!app_controller::apply_signature_reply(st, 94, true, "old()", "", 0));
    assert(!st.comp_open && !st.lsp_sig_open);
    var empty: lsp_client::LspInlayHint[>..] = [];
    st.hint_request = app_controller::capture_editor_request(st, 95);
    assert(!app_controller::apply_inlay_reply(st, 94, empty) && st.lsp_inlay_hints.len >= 3);
    st.hint_request.revision += 1;
    assert(!app_controller::apply_inlay_reply(st, 95, empty) && st.lsp_inlay_hints.len >= 3);
    write_stdout("PASS stale request, moved cursor, wrong identity/revision, revoked trust, Escape and stale hint clearing\n");
}

fn test_reference_preview(st: app_controller::AppState&, ui: kui_ui::Ui&, dl: kui_ui::DrawList&) {
    st.editor_buf.cursor_line = 2;
    st.editor_buf.cursor_col = 17;
    key(st, ui, "F12", false, true);
    assert(st.reference_request.seq > 0);
    key(st, ui, "Escape");
    assert(st.reference_request.seq == 0 && !st.ref_peek_open);
    key(st, ui, "F12", false, true);
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, now_ms());
        if st.ref_peek_open && st.ref_peek_hits.len >= 2 && st.ref_peek_word[..] == "add_nums" { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(st.ref_peek_open && st.ref_peek_hits.len >= 2 && st.ref_peek_word[..] == "add_nums");
    var selected: i64 = -1;
    for i in st.ref_peek_hits.len {
        if st.ref_peek_hits[i].file[..] == "main.k" && st.ref_peek_hits[i].line == 1 { selected = i; }
    }
    assert(selected >= 0 && find(st.ref_peek_hits[selected].preview[..], "fn add_nums") >= 0);
    let history = st.editor_buf.undo_len;
    let lines = kui_ui::eid_hash("kense-ide-line");
    let zone_id = kui_ui::eid_hash("kense-ed-ref-zone");
    st.ref_peek_sel = selected;
    frame(st, ui, dl);
    assert(has_label(dl, "add_nums") && has_label(dl, st.ref_peek_hits[selected].preview[..]));
    let anchor = ui.bounds_of(kui_ui::eid_index(lines, 2));
    let next = ui.bounds_of(kui_ui::eid_index(lines, 3));
    let zone = ui.bounds_of(zone_id);
    assert(anchor.size.height > 0.0 && zone.size.height > 100.0);
    assert(zone.origin.y >= anchor.origin.y + anchor.size.height - 0.5);
    assert(next.origin.y >= zone.origin.y + zone.size.height - 0.5);
    assert(st.ref_zone_line == 2 && st.editor_buf.cursor_line == 2 && st.editor_buf.cursor_col == 17);
    text_buffer::toggle_fold_at(st.editor_buf, 1);
    assert(text_buffer::is_line_hidden_by_fold(st.editor_buf, 2));
    frame(st, ui, dl);
    assert(st.ref_peek_open && !has_label(dl, "Jump"));
    text_buffer::toggle_fold_at(st.editor_buf, 1);
    frame(st, ui, dl);
    assert(has_label(dl, "Jump") && st.editor_buf.undo_len == history && !st.editor_buf.dirty);
    assert(text_buffer::line_text(st.editor_buf, 3) == "    print(sum); // 输出");
    write_stdout("PASS inline zone separates source rows, hides inside fold and restores without text, caret or undo changes\n");
    let b = ui.bounds_of(kui_ui::eid_hash("kense-ed-ref-jump"));
    assert(b.size.width > 0.0 && b.size.height > 0.0);
    let x = b.origin.x + b.size.width * 0.5;
    let y = b.origin.y + b.size.height * 0.5;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    frame(st, ui, dl);
    assert(!st.ref_peek_open && st.editor_buf.cursor_line == 0);
    frame(st, ui, dl);
    let closed = ui.bounds_of(kui_ui::eid_index(lines, 3));
    assert(!has_label(dl, "Jump") && closed.origin.y < next.origin.y - 100.0);
    assert(st.editor_buf.undo_len == history && !st.editor_buf.dirty);
    write_stdout("PASS Shift+F12 cancels prior request, shows live declaration and usage, click jumps to declaration\n");
}

fn test_rename(st: app_controller::AppState&, ui: kui_ui::Ui&, dl: kui_ui::DrawList&) {
    st.editor_buf.cursor_line = 2;
    st.editor_buf.cursor_col = 17;
    st.active_input = app_controller::INPUT_EDITOR;
    key(st, ui, "F2");
    assert(st.rename_open && st.rename_orig[..] == "add_nums");
    st.rename_buf.clear();
    st.rename_buf.append("1invalid");
    key(st, ui, "Return");
    assert(st.rename_open && st.edit_request_id == 0);
    st.editor_buf.cursor_line = 0;
    key(st, ui, "Return");
    assert(!st.rename_open && st.edit_request_id == 0);
    st.editor_buf.cursor_line = 2;
    key(st, ui, "F2");
    frame(st, ui, dl);
    assert(st.rename_open && has_label(dl, if st.zh { "重命名符号（回车应用）" } else { "Rename Symbol (Enter to apply)" }));
    for _ in 8 { key(st, ui, "Backspace"); }
    assert(st.rename_buf.len == 0);
    let name = "sum_pair";
    for i in name.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: name[i], .. }, "");
    }
    app_controller::handle_keyboard(st, ui, now_ms());
    ui.clear_events();
    assert(st.rename_buf[..] == name);
    key(st, ui, "Return");
    assert(!st.rename_open && st.edit_request_id > 0);
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, now_ms());
        if st.edit_request_id == 0 { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(st.edit_request_id == 0);
    assert(starts_with(text_buffer::line_text(st.editor_buf, 0), "fn sum_pair("));
    assert(text_buffer::line_text(st.editor_buf, 2) == "    let sum = sum_pair(20, 22);");
    key(st, ui, "Z", true);
    assert(starts_with(text_buffer::line_text(st.editor_buf, 0), "fn add_nums("));
    assert(text_buffer::line_text(st.editor_buf, 2) == "    let sum = add_nums(20, 22);");
    write_stdout("PASS F2 rejects invalid and moved targets, real server edits declaration and call, one undo restores both\n");
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-hints-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let path = str(dir[..], "/main.k");
    let before = "fn add_nums(a: i64, b: i64) -> i64 { return a + b; }\nfn main() {\n    let sum = ";
    let after = ";\n    print(sum); // 输出\n}\n";
    let source = str(before, "add_nums(20, 22)", after);
    assert(os::write_file_atomic(path, source));
    assert(os::write_file_atomic(str(dir[..], "/other.k"), "fn another() {}\n"));
    assert(kense_storage::set_workspace_trusted(dir[..], true));
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, headless_mode: true, auto_check_updates: false, auto_update_disabled: true, .. };
    assert(app_controller::open_folder_path(st, dir[..], now_ms()) && st.workspace_trusted);
    app_controller::enter_workspace(st);
    app_controller::open_file_by_full_path(st, path, "main.k");
    st.ide_bottom_panel = false;
    st.active_input = app_controller::INPUT_EDITOR;
    async_worker::start(st.workers);
    defer async_worker::stop(st.workers);
    st.headless_mode = false;
    app_controller::send_lsp_did_open_active(st);
    wait_reply(st, async_worker::LREQ_INLAY_HINTS);
    app_controller::request_active_semantic_tokens(st, path[..]);
    var semantic_ready = false;
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, now_ms());
        if st.lsp_semantic_tokens.len > 0 { semantic_ready = true; break; }
        stdio_proc::sleep_ms(10);
    }
    assert(semantic_ready && st.lsp_semantic_tokens[0].length_u16 > 0);
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, now_ms());
        if st.outline_symbols.len > 0 { break; }
        stdio_proc::sleep_ms(10);
    }
    st.editor_scroll_line = 0;
    st.zh = false;
    frame(st, ui, dl);
    var saw_lens = false;
    for cmd in dl.texts { if find(dl.text_slice(cmd), "CodeLens") >= 0 { saw_lens = true; break; } }
    assert(saw_lens);
    assert(has_label(dl, ": i64") && has_label(dl, "a:") && has_label(dl, "b:"));
    st.zh = false;
    frame(st, ui, dl);
    assert(hint_announced(ui, "Line 3, UTF-16 column 12, type : i64"));
    assert(hint_announced(ui, "Line 3, UTF-16 column 24, parameter a:"));
    assert(hint_announced(ui, "Line 3, UTF-16 column 28, parameter b:"));
    st.zh = true;
    frame(st, ui, dl);
    assert(hint_announced(ui, "行 3，UTF-16 列 24，参数 a:"));
    app_controller::change_preference(st, preferences::LSP_INLAY_ENABLED, false, now_ms());
    frame(st, ui, dl);
    assert(!has_label(dl, "a:") && !has_label(dl, "b:"));
    assert(!hint_announced(ui, "行 3，UTF-16 列 24，参数 a:"));
    st.zh = false;
    app_controller::change_preference(st, preferences::LSP_INLAY_ENABLED, true, now_ms());
    wait_reply(st, async_worker::LREQ_INLAY_HINTS);
    frame(st, ui, dl);
    assert(has_label(dl, "a:") && has_label(dl, "b:"));
    write_stdout("PASS live k lsp type and parameter inlay labels rendered and hidden, English and Chinese accessible names\n");
    test_rejections(st, ui);
    test_reference_preview(st, ui, dl);
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 3;
    assert(app_controller::peek_call_hierarchy_at_cursor(st, now_ms()));
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, now_ms());
        if st.ref_peek_open && st.ref_peek_hits.len > 0 { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(st.ref_peek_open && st.ref_peek_hits.len > 0 && st.ref_peek_hits[0].line == 3);
    key(st, ui, "Escape");
    assert(!st.ref_peek_open);
    write_stdout("PASS call hierarchy command returns live incoming caller in the editor peek view\n");
    test_rename(st, ui, dl);

    assert(app_controller::replace_buffer_contents(st, str(before, "add_nums(20 22)", after)));
    assert(st.lsp_inlay_hints.len == 0);
    st.editor_buf.cursor_line = 2;
    st.editor_buf.cursor_col = 25;
    st.active_input = app_controller::INPUT_EDITOR;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: ',', .. }, "");
    app_controller::handle_keyboard(st, ui, now_ms());
    ui.clear_events();
    assert(st.lsp_change_pending && st.deferred_cursor_kind == async_worker::LREQ_SIGNATURE);
    wait_reply(st, async_worker::LREQ_SIGNATURE);
    assert(st.lsp_sig_param == 1 && find(st.lsp_sig_label[..], "add_nums") >= 0);
    frame(st, ui, dl);
    assert(has_label(dl, st.lsp_sig_label[..]));
    assert(has_label(dl, if st.zh { "参数 2" } else { "Parameter 2" }));
    key(st, ui, "Escape");
    assert(!st.lsp_sig_open);
    wait_reply(st, async_worker::LREQ_INLAY_HINTS);
    write_stdout("PASS comma sends signature after didChange, active parameter 2, Escape closes and inlays refresh\n");

    assert(app_controller::replace_buffer_contents(st, str(before, "add(20, 22)", after)));
    st.editor_buf.cursor_line = 2;
    st.editor_buf.cursor_col = 17;
    st.active_input = app_controller::INPUT_EDITOR;
    key(st, ui, "Space", true);
    assert(st.deferred_cursor_kind == async_worker::LREQ_COMPLETION);
    wait_reply(st, async_worker::LREQ_COMPLETION);
    assert(st.comp_items[0].label[..] == "add_nums" && st.comp_items[0].kind == ide_state::COMP_FN);
    assert(st.inline_completion_visible && st.inline_completion_text[..] == "_nums");
    app_controller::change_preference(st, preferences::INLINE_SUGGEST, false, now_ms());
    assert(!st.inline_completion_visible && st.comp_open);
    app_controller::change_preference(st, preferences::INLINE_SUGGEST, true, now_ms());
    assert(st.inline_completion_visible && st.inline_completion_text[..] == "_nums");
    frame(st, ui, dl);
    assert(has_label(dl, "add_nums"));
    key(st, ui, "Tab");
    assert(!st.comp_open && !st.inline_completion_visible && text_buffer::line_text(st.editor_buf, 2) == "    let sum = add_nums(20, 22);");
    key(st, ui, "Z", true);
    assert(text_buffer::line_text(st.editor_buf, 2) == "    let sum = add(20, 22);");
    var disk: u8[>..] = [];
    assert(os::read_file(path, disk) && disk[..] == source);
    write_stdout("PASS real Ctrl+Space completion, editor popup, Tab replaces prefix, single undo and unchanged disk\n");
}
