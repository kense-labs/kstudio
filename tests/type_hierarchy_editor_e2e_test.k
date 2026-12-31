import std;
import os;
import time;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.lsp_protocol;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.storage;

fn now_ms() -> i64 { return time::monotonic_ns() / 1000000; }

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-type-hierarchy-editor-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let file = str(dir[..], "/main.cpp");
    let source = "class Base {};\nclass Derived : public Base {};\nint main() { Derived value; return 0; }\n";
    assert(os::write_file_atomic(file[..], source));
    let compile_db = str("[{\"directory\":\"", dir[..], "\",\"file\":\"", file[..], "\",\"command\":\"clang++ -std=c++14 -c main.cpp\"}]");
    assert(os::write_file_atomic(str(dir[..], "/compile_commands.json"), compile_db[..]));
    assert(kense_storage::set_workspace_trusted(dir[..], true));
    var st = app_controller::AppState { headless_mode: true, auto_check_updates: false, auto_update_disabled: true, .. };
    assert(app_controller::open_folder_path(st, dir[..], now_ms()) && st.workspace_trusted);
    app_controller::enter_workspace(st);
    app_controller::open_file_by_full_path(st, file[..], "main.cpp");
    st.active_input = app_controller::INPUT_EDITOR;
    async_worker::start(st.workers);
    defer async_worker::stop(st.workers);
    st.headless_mode = false;
    app_controller::send_lsp_did_open_active(st);
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, now_ms());
        if st.lsp_state == lsp_protocol::LSP_READY && !st.lsp_change_pending { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(st.lsp_state == lsp_protocol::LSP_READY);
    st.editor_buf.cursor_line = 1;
    st.editor_buf.cursor_col = 8;
    assert(app_controller::peek_type_hierarchy_at_cursor(st, now_ms()));
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, now_ms());
        if st.ref_peek_open && st.ref_peek_hits.len > 0 { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(st.ref_peek_open && st.ref_peek_hits.len > 0);
    assert(st.ref_peek_hits[0].line == 1);
    assert(ends_with(st.ref_peek_hits[0].file[..], "main.cpp"));
    write_stdout("PASS editor type hierarchy command opens live clangd supertype peek\n");
}
