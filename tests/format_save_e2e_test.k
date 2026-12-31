// Controller-to-server round trip. A real K language server formats only the
// unsaved version. External reloads and local edits can race subsequent replies.
import std;
import os;
import time;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.lsp_protocol;
import kstudio.src.domain.ide_state;
import kstudio.src.infrastructure.first_line;
import kstudio.src.domain.text_buffer;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.storage;

fn now_ms() -> i64 { return time::monotonic_ns() / 1000000; }

fn assert_disk(path: const u8[:], expected: const u8[:]) {
    var content: u8[>..] = [];
    assert(os::read_file(path, content));
    if content[..] != expected { print("unexpected disk content [", content[..], "]\n"); }
    assert(content[..] == expected);
}

fn assert_editor(st: const app_controller::AppState&, expected: const u8[:], dirty: bool) {
    var content: u8[>..] = [];
    text_buffer::serialize_text(st.editor_buf, content);
    if content[..] != expected { print("unexpected buffer [", content[..], "] toast=", st.toast_text[..], "\n"); }
    assert(content[..] == expected);
    assert(st.editor_buf.dirty == dirty && st.open_files[st.active_file_idx].dirty == dirty);
}

fn await_server(st: app_controller::AppState&, state: i32) {
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, now_ms());
        if st.lsp_state == state { return; }
        stdio_proc::sleep_ms(10);
    }
    print("server state=", st.lsp_state, " expected=", state, " toast=", st.toast_text[..], "\n");
    assert(false);
}

fn main() {
    var isolated: u8[>..] = [];
    assert(env("KSTUDIO_DATA_DIR", isolated) && isolated.len > 0);
    var ws: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-format-save-", ws));
    defer { let _ = os::remove_dir_all(ws[..]); };
    let path = str(ws[..], "/main.k");
    let original = "fn main() {}\n";
    let edited = "fn main(){\nlet n=41;\nprint(n);\n}\n";
    let formatted = "fn main() {\n    let n = 41;\n    print(n);\n}\n";
    assert(os::write_file_atomic(path, original));
    assert(kense_storage::set_workspace_trusted(ws[..], true));
    var st = app_controller::AppState { headless_mode: true, auto_check_updates: false, auto_update_disabled: true, .. };
    assert(app_controller::open_folder_path(st, ws[..], now_ms()));
    assert(st.workspace_trusted);
    app_controller::open_file_by_full_path(st, path, "main.k");
    assert(st.active_file_idx >= 0 && st.open_files[st.active_file_idx].full_path[..] == path);
    assert_editor(st, original, false);
    async_worker::start(st.workers);
    defer async_worker::stop(st.workers);
    st.headless_mode = false;
    st.editor_format_on_save = true;
    st.editor_tab_size = 4;
    app_controller::send_lsp_did_open_active(st);
    await_server(st, lsp_protocol::LSP_READY);
    let original_seq = st.lsp_bound_seq;
    assert(st.lsp_bound_path[..] == path && st.lsp_bound_id[..] == "k");
    let script = str(ws[..], "/run");
    assert(os::write_file_atomic(script, "hello\n"));
    assert(first_line::register("^fn main", "k"));
    app_controller::open_file_by_full_path(st, script, "run");
    assert(st.lsp_bound_lang < 0 && st.lsp_state == lsp_protocol::LSP_STOPPED);
    assert(app_controller::replace_buffer_contents(st, original));
    assert(st.lsp_change_pending);
    let _ = app_controller::poll_workers(st, now_ms() + 250);
    await_server(st, lsp_protocol::LSP_READY);
    assert(st.lsp_bound_path[..] == script && st.lsp_bound_lang == ide_state::LANG_K);
    let reopened = st.lsp_bound_seq;
    assert(reopened > original_seq);
    assert(!app_controller::lsp_response_current(st.lsp_bound_lang, reopened, -1, original_seq));
    assert(!app_controller::lsp_response_current(st.lsp_bound_lang, reopened, ide_state::LANG_PYTHON, 0));
    assert(app_controller::lsp_response_current(st.lsp_bound_lang, reopened, ide_state::LANG_K, 0));
    assert(app_controller::set_focused_language(st, ide_state::LANG_PLAIN));
    let _ = app_controller::poll_workers(st, now_ms());
    assert(st.lsp_bound_lang < 0 && st.lsp_state == lsp_protocol::LSP_STOPPED);
    assert(app_controller::set_focused_language(st, -1, true));
    await_server(st, lsp_protocol::LSP_READY);
    assert(st.lsp_bound_seq > reopened && st.lsp_bound_path[..] == script);
    assert(app_controller::replace_buffer_contents(st, "hello\n"));
    let _ = app_controller::poll_workers(st, now_ms() + 250);
    assert(st.lsp_bound_lang < 0 && st.lsp_state == lsp_protocol::LSP_STOPPED);
    assert_disk(script, "hello\n");
    app_controller::open_file_by_full_path(st, path, "main.k");
    await_server(st, lsp_protocol::LSP_READY);
    assert(st.lsp_bound_path[..] == path && st.lsp_bound_id[..] == "k");
    write_stdout("PASS live k lsp rebind on first-line edits and manual/automatic mode, reject stale replies\n");
    assert(app_controller::replace_buffer_contents(st, edited));
    assert_editor(st, edited, true);
    assert(!app_controller::save_active_file(st, now_ms()));
    assert(st.save_after_format && st.edit_request_id > 0 && !st.edit_via_host);
    assert_disk(path, original);
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, now_ms());
        if !st.save_after_format { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(!st.save_after_format && st.edit_request_id == 0);
    assert_editor(st, formatted, false);
    assert_disk(path, formatted);
    write_stdout("PASS live k lsp format on save writes the formatted unsaved revision after dispatch\n");

    let second = "fn main(){\nprint(42);\n}\n";
    let external = "fn main(){\nprint(99);\n}\n";
    assert(os::write_file_atomic(path, second));
    app_controller::load_active_file_into_editor(st);
    assert_editor(st, second, false);
    assert(!app_controller::save_active_file(st, now_ms()));
    assert(st.save_after_format && st.edit_request_id > 0 && !st.edit_via_host);
    let before_reload = st.edit_revision;
    let request = st.edit_request_seq;
    assert(app_controller::current_edit_request(st, request, false));
    // The external write has exactly the same length. No worker reply has been
    // dispatched yet, and the editor is still clean when the reload happens.
    assert(os::write_file_atomic(path, external));
    app_controller::load_active_file_into_editor(st);
    assert_editor(st, external, false);
    assert(st.open_files[st.active_file_idx].revision > before_reload);
    assert(st.save_after_format && !app_controller::current_edit_request(st, request, false));
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, now_ms());
        if !st.save_after_format { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(!st.save_after_format && st.edit_request_id == 0);
    assert_editor(st, external, false);
    assert_disk(path, external);
    write_stdout("PASS live k lsp late format reply preserves externally rewritten and reloaded file\n");

    let newer = "fn main(){\nprint(43);\n}\n";
    assert(app_controller::replace_buffer_contents(st, second));
    assert(!app_controller::save_active_file(st, now_ms()));
    assert(st.save_after_format && st.edit_request_id > 0 && !st.edit_via_host);
    let sent_revision = st.edit_revision;
    assert(app_controller::replace_buffer_contents(st, newer));
    assert(st.open_files[st.active_file_idx].revision != sent_revision);
    // A stop acknowledgement runs in the same FIFO after the format reply.
    // Don't infer completion from a sleep or the absence of an immediate save.
    st.lsp_seq += 1;
    assert(async_worker::send_lsp_req(st.workers, async_worker::LspReq { kind: async_worker::LREQ_STOP, seq: st.lsp_seq, .. }));
    await_server(st, lsp_protocol::LSP_STOPPED);
    assert_disk(path, external);
    assert_editor(st, newer, true);
    assert(!st.save_after_format && st.edit_request_id == 0);
    write_stdout("PASS stale formatting reply keeps newer dirty text and leaves disk unchanged\n");
}
