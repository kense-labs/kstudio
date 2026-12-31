import std;
import json;
import os;
import kui;
import kgpui;
import kstudio from "..";
import kstudio.src.infrastructure.lsp_client;
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.stdio_proc;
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


fn key(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, name: const u8[:], shift: bool = false, meta: bool = false) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, shift: shift, meta: meta, .. }, name);
    frame(ui, st, dl);
}



fn follow(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, meta: bool) {
    let b = ui.bounds_of(kui_ui::eid_index(kui_ui::eid_hash("kense-ide-line"), 0));
    assert(b.size.width > 180.0 && b.size.height > 0.0);
    let x = b.origin.x + 115.0;
    let y = b.origin.y + b.size.height * 0.5;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, meta: meta, ctrl: !meta, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, meta: meta, ctrl: !meta, clicks: 1, .. }, "");
    frame(ui, st, dl);
    frame(ui, st, dl);
}


// A second instance of this K executable provides a lazy DocumentLink.
// Use real JSON-RPC frames so the server can check the opaque data on resolve.
fn serve() {
    var pending: u8[>..] = [];
    var body: u8[>..] = [];
    var path: u8[>..] = [];
    assert(realpath(".", path));
    let raw = "{\"range\":{\"start\":{\"line\":0,\"character\":9},\"end\":{\"line\":0,\"character\":19}},\"data\":{\"key\":[27,\"名\"]}}";
    loop {
        if !lsp_client::try_decode_lsp_message(pending, body) {
            var bytes: u8[>..] = [];
            if !read_stdin(bytes, 1) { break; }
            pending.append(bytes[..]);
            continue;
        }
        var doc: json::Node[>..] = [];
        var dec: u8[>..] = [];
        let request, err = json::parse(body[..], doc, dec);
        assert(err.len == 0);
        let method, _ = json::as_string(json::member(request, "method"));
        let id, ok = json::as_i64(json::member(request, "id"));
        if method == "exit" { break; }
        if !ok { continue; }
        var response: u8[>..] = [];
        response.append("{\"jsonrpc\":\"2.0\",\"id\":");
        format(response, id);
        response.append(",\"result\":");
        if method == "initialize" {
            assert(find(body[..], "\"documentLink\"") >= 0);
            response.append("{\"capabilities\":{\"documentLinkProvider\":{\"resolveProvider\":true},\"definitionProvider\":true}}");
        } else if method == "textDocument/documentLink" {
            response.append("[{\"range\":{\"start\":{\"line\":2,\"character\":1},\"end\":{\"line\":2,\"character\":3}}},");
            response.append(raw);
            response.push(']');
        } else if method == "documentLink/resolve" {
            assert(find(body[..], raw) >= 0);
            response.append("{\"range\":{\"start\":{\"line\":0,\"character\":9},\"end\":{\"line\":0,\"character\":19}},\"target\":");
            json::format_string(response, str("file://",path[..],"/target.h#L2,3"));
            response.push('}');
        } else if method == "textDocument/definition" {
            response.append("{\"uri\":");
            json::format_string(response, str("file://",path[..],"/target.h"));
            response.append(",\"range\":{\"start\":{\"line\":0,\"character\":1},\"end\":{\"line\":0,\"character\":2}}}");
        } else { response.append("null"); }
        response.push('}');
        var frame_data: u8[>..] = [];
        lsp_client::encode_lsp_message(response[..], frame_data);
        write_stdout(frame_data[..]);
    }
}

// Element geometry remains cached after removal. Test the current frame.
fn check_progress(ui: const kui_ui::Ui&, dl: const kui_ui::DrawList&, visible: bool, zh: bool) {
    let label = if zh { "语言服务处理中…  Esc 取消" } else { "Language service…  Esc to cancel" };
    var painted = false;
    var announced = false;
    for cmd in dl.texts {
        if dl.text_slice(cmd) == label { painted = true; }
    }
    for i in ui.nodes.len {
        if ui.nodes[i].aria_len > 0 && ui.node_str(ui.nodes[i].aria_offset, ui.nodes[i].aria_len) == label { announced = true; }
    }
    assert(painted == visible && announced == visible);
}

fn wait_navigation(st: app_controller::AppState&) {
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, stamp);
        if st.navigation_request.seq == 0 && st.deferred_cursor_kind == 0 { return; }
        stdio_proc::sleep_ms(10);
    }
    assert(false);
}

fn test_server(root: const u8[:], exe: const u8[:], lazy: bool) {
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, headless_mode: true, auto_check_updates: false, auto_update_disabled: true, .. };
    st.zh = lazy;
    let path = str(root, "/main.cpp");
    assert(app_controller::open_folder_path(st, root, stamp) && st.workspace_trusted);
    app_controller::enter_workspace(st);
    app_controller::open_file_by_full_path(st, path, "main.cpp");
    st.active_input = app_controller::INPUT_EDITOR;
    st.ide_bottom_panel = false;
    lsp_client::clear_custom_servers();
    if lazy {
        lsp_client::register_custom_server(ide_state::LANG_C, "K link fixture", exe, "--links", "");
    } else {
        lsp_client::register_custom_server(ide_state::LANG_C, "clangd", "clangd", "-j=1", "--background-index=false");
    }
    async_worker::start(st.workers);
    defer async_worker::stop(st.workers);
    st.headless_mode = false;
    app_controller::send_lsp_did_open_active(st);
    for _ in 1200 {
        let _ = app_controller::poll_workers(st, stamp);
        if st.lsp_state == lsp_protocol::LSP_READY { break; }
        stdio_proc::sleep_ms(10);
    }
    print("server ",st.lsp_server_name[..]," ready ",st.lsp_state," provider ",st.supports_document_links,"\n");
    if lazy { assert(st.lsp_server_name[..] == "K link fixture"); }
    assert(st.supports_document_links && st.lsp_state == lsp_protocol::LSP_READY);
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 12;
    assert(app_controller::follow_editor_link(st, stamp));
    // A definition fallback could open the same header. Check the actual worker reply.
    var reply = async_worker::LspResp { .. };
    for _ in 1200 {
        if async_worker::poll_lsp(st.workers, reply) {
            if reply.seq == st.navigation_request.seq && reply.kind == async_worker::LRESP_DOCUMENT_LINK { break; }
        } else { stdio_proc::sleep_ms(10); }
    }
    assert(reply.kind == async_worker::LRESP_DOCUMENT_LINK && reply.ok);
    assert(starts_with(reply.link_target[..], "file://") && find(reply.link_target[..], "/target.h") >= 0);
    assert(app_controller::consume_navigation_reply(st, reply.seq));
    print("PASS worker returned a document link before definition fallback\n");
    assert(app_controller::follow_editor_link(st, stamp));
    let seq = st.navigation_request.seq;
    assert(seq > 0 && !app_controller::consume_navigation_reply(st, seq - 1) && st.navigation_request.seq == seq);
    st.editor_buf.cursor_col = 13;
    wait_navigation(st);
    assert(st.open_files[st.active_file_idx].full_path[..] == path);
    assert(app_controller::follow_editor_link(st, stamp));
    let marker = kui_ui::eid_hash("kense-inline-progress");
    frame(ui, st, dl);
    check_progress(ui, dl, false, st.zh);
    stamp += 160;
    frame(ui, st, dl);
    check_progress(ui, dl, true, st.zh);
    let indicator = ui.bounds_of(marker);
    let line = ui.bounds_of(kui_ui::eid_index(kui_ui::eid_hash("kense-ide-line"), 0));
    assert(indicator.size.width > 0.0 && indicator.origin.y >= line.origin.y && indicator.origin.y < line.origin.y + line.size.height);
    st.editor_buf.cursor_col = 14;
    frame(ui, st, dl);
    check_progress(ui, dl, false, st.zh);
    st.editor_buf.cursor_col = 13;
    frame(ui, st, dl);
    check_progress(ui, dl, false, st.zh);
    stamp += 200;
    frame(ui, st, dl);
    check_progress(ui, dl, true, st.zh);
    key(ui, st, dl, "Escape");
    check_progress(ui, dl, false, st.zh);
    print("PASS measured inline progress after 200ms, cursor move, restart and Escape");
    assert(st.navigation_request.seq == 0);
    assert(app_controller::follow_editor_link(st, stamp));
    st.navigation_request.revision += 1;
    wait_navigation(st);
    assert(st.open_files[st.active_file_idx].full_path[..] == path);
    st.workspace_trusted = false;
    assert(!app_controller::follow_editor_link(st, stamp) && st.navigation_request.seq == 0);
    st.workspace_trusted = true;
    if lazy {
        st.editor_buf.cursor_line = 1;
        st.editor_buf.cursor_col = 5;
        assert(app_controller::follow_editor_link(st, stamp));
        wait_navigation(st);
        assert(st.open_files[st.active_file_idx].name[..] == "target.h");
        assert(st.editor_buf.cursor_line == 0 && st.editor_buf.cursor_col == 1);
        app_controller::open_file_by_full_path(st, path, "main.cpp");
        st.active_input = app_controller::INPUT_EDITOR;
        for _ in 600 {
            let _ = app_controller::poll_workers(st, stamp);
            if st.lsp_state == lsp_protocol::LSP_READY { break; }
            stdio_proc::sleep_ms(10);
        }
        st.editor_buf.cursor_line = 0;
        st.editor_buf.cursor_col = 12;
    }
    frame(ui, st, dl);
    frame(ui, st, dl);
    follow(ui, st, dl, true);
    assert(st.navigation_request.seq > 0);
    stamp += 200;
    frame(ui, st, dl);
    check_progress(ui, dl, true, st.zh);
    wait_navigation(st);
    frame(ui, st, dl);
    check_progress(ui, dl, false, st.zh);
    assert(st.open_files[st.active_file_idx].name[..] == "target.h");
    if lazy {
        assert(st.editor_buf.cursor_line == 1 && st.editor_buf.cursor_col == 2);
        print("PASS real stdio documentLink/resolve retains opaque data, uses selected range and falls back to definition on miss\n");
    } else {
        assert(st.editor_buf.cursor_line == 0 && st.editor_buf.cursor_col == 0);
        print("PASS clangd include link, measured editor click, stale sequence, moved cursor, version, Escape and trust guards\n");
    }
}

fn main() {
    let argv = args();
    if argv.len > 1 && argv[1] == "--links" { serve(); return; }
    var cwd: u8[>..] = [];
    assert(realpath(".", cwd));
    let exe = if argv[0][0] == '/' { str(argv[0]) } else { str(cwd[..], "/", argv[0]) };
    assert(exe.len <= 128);
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-links-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    assert(os::write_file_atomic(str(root[..], "/main.cpp"), "#include \"target.h\"\nint main() { return answer; }\n"));
    assert(os::write_file_atomic(str(root[..], "/target.h"), "// target\nconst int answer = 7;\n"));
    assert(kense_storage::set_workspace_trusted(root[..], true));
    test_server(root[..], exe, true);
    test_server(root[..], exe, false);
    lsp_client::clear_custom_servers();
}

