import std;
import os;
import kui;
import kgpui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.lsp_client;
import kstudio.src.domain.lsp_protocol;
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



fn key(st: app_controller::AppState&, ui: kui_ui::Ui&, name: const u8[:], ctrl: bool = false) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, ctrl: ctrl, .. }, name);
    app_controller::handle_keyboard(st, ui, stamp);
    ui.clear_events();
}

fn wait_list(st: app_controller::AppState&, ui: kui_ui::Ui&) {
    key(st, ui, ".", true);
    assert(st.code_action_request.seq > 0);
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, stamp);
        if st.lsp_code_actions_open || st.code_action_request.seq == 0 { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(st.lsp_code_actions_open && st.lsp_code_actions.len > 0);
    assert(st.lsp_code_actions[0].kind[..] == "quickfix" && st.code_action_text.len > 0);
}

fn main() {
    assert(lsp_protocol::action_span_valid(1, 2, 3));
    assert(!lsp_protocol::action_span_valid(1, 3, 3));
    assert(!lsp_protocol::action_span_valid(-1, 1, 1));
    assert(!lsp_protocol::action_span_valid(0, 0, 0));
    assert(!lsp_protocol::action_span_valid(2147483647, 1, 2147483647));
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-action-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let path = str(dir[..], "/main.k");
    let source = "import os;\nfn probe() needs { Clock } {\n    let _ = file_exists(\"sample\");\n}\nfn main() { probe(); }\n";
    assert(os::write_file_atomic(path, source));
    assert(kense_storage::set_workspace_trusted(dir[..], true));
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, headless_mode: true, auto_check_updates: false, auto_update_disabled: true, .. };
    assert(app_controller::open_folder_path(st, dir[..], stamp) && st.workspace_trusted);
    app_controller::enter_workspace(st);
    app_controller::open_file_by_full_path(st, path, "main.k");
    st.ide_bottom_panel = false;
    st.active_input = app_controller::INPUT_EDITOR;
    async_worker::start(st.workers);
    defer async_worker::stop(st.workers);
    st.headless_mode = false;
    app_controller::send_lsp_did_open_active(st);
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, stamp);
        if st.lsp_state == lsp_protocol::LSP_READY { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(st.lsp_state == lsp_protocol::LSP_READY);
    st.editor_buf.cursor_line = 2;
    st.editor_buf.cursor_col = 14;
    frame(ui, st, dl);
    let history = st.editor_buf.undo_len;
    if !st.supports_code_actions {
        st.zh = false;
        let seq = st.lsp_seq;
        key(st, ui, ".", true);
        assert(st.lsp_seq == seq && st.code_action_request.seq == 0 && !st.lsp_code_actions_open);
        assert(st.notif_history.len > 0 && st.notif_history[st.notif_history.len - 1].message[..] == "No quick fixes available");
        assert(st.editor_buf.undo_len == history);
        print("PASS server lacks codeActionProvider, no RPC, editor unchanged, explicit unavailable message\n");
        return;
    }
    key(st, ui, ".", true);
    assert(st.code_action_request.seq > 0);
    key(st, ui, "Escape");
    assert(st.code_action_request.seq == 0);
    for _ in 100 { let _ = app_controller::poll_workers(st, stamp); stdio_proc::sleep_ms(10); }
    assert(!st.lsp_code_actions_open);
    wait_list(st, ui);
    key(st, ui, "Escape");
    assert(!st.lsp_code_actions_open && st.code_action_text.len == 0);
    wait_list(st, ui);
    st.editor_buf.cursor_col += 1;
    app_controller::apply_lsp_code_action(st, 0, stamp);
    st.editor_buf.cursor_col -= 1;
    assert(!st.lsp_code_actions_open && st.editor_buf.undo_len == history);
    wait_list(st, ui);
    st.code_action_request.revision += 1;
    app_controller::apply_lsp_code_action(st, 0, stamp);
    assert(!st.lsp_code_actions_open && st.editor_buf.undo_len == history);
    wait_list(st, ui);
    st.lsp_code_actions[0].edit_count += 1;
    app_controller::apply_lsp_code_action(st, 0, stamp);
    assert(!st.lsp_code_actions_open && st.editor_buf.undo_len == history);
    print("PASS live Ctrl+. rejects stale cursor, version and incomplete edits, Escape cancels pending and visible actions\n");
    st.lsp_change_pending = true;
    let version = st.lsp_doc_ver;
    wait_list(st, ui);
    assert(st.lsp_doc_ver > version && !st.lsp_change_pending);
    frame(ui, st, dl);
    lsp_client::select_edit_arena_slot(0);
    lsp_client::select_edit_arena_slot(1);
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-ed-ca-row"), 0));
    assert(!st.lsp_code_actions_open && st.editor_buf.undo_len == history + 1);
    var after: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, after);
    assert(after[..] != source);
    let fixed = str(dir[..], "/fixed.k");
    assert(os::write_file_atomic(fixed, after[..]));
    var output: u8[>..] = [];
    var diagnostics: k_tools::DiagnosticItem[>..] = [];
    var rc: i32 = -1;
    assert(k_tools::run_k_tool(k_tools::KTOOL_CHECK, fixed, dir[..], output, diagnostics, rc) && rc == 0);
    key(st, ui, "Z", true);
    after.clear();
    text_buffer::serialize_text(st.editor_buf, after);
    assert(after[..] == source);
    print("PASS synchronized K LSP quick fix survives worker slot reuse, click applies, k check passes, Ctrl+Z restores source\n");
}

