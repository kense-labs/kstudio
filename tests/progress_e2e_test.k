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
import kstudio.src.infrastructure.exthost_bridge;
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


fn test_tickets(st: app_controller::AppState&) {
    var first = exthost_bridge::ExtHostProgressEv { id: 2, active: true, ticket: 4, .. };
    var other = exthost_bridge::ExtHostProgressEv { id: 3, active: true, ticket: 5, .. };
    app_controller::receive_extension_progress(st, first, stamp);
    app_controller::receive_extension_progress(st, other, stamp);
    assert(!app_controller::request_progress_cancel(st, 0));
    first.active = false;
    first.ticket = 1;
    app_controller::receive_extension_progress(st, first, stamp);
    assert(st.ext_progress.len == 2);
    first.ticket = 4;
    app_controller::receive_extension_progress(st, first, stamp);
    assert(st.ext_progress.len == 1 && st.ext_progress[0].id == 3);
    other.active = false;
    app_controller::receive_extension_progress(st, other, stamp);
    assert(st.ext_progress.len == 0);
}

fn activate(st: app_controller::AppState&, dir: const u8[:]) {
    let ext = str(dir, "/.kstudio/extensions/worker");
    assert(os::make_dir_all(ext));
    assert(os::write_file_atomic(str(ext, "/package.json"), "{\"name\":\"worker\",\"publisher\":\"test\",\"main\":\"main.js\"}"));
    assert(os::write_file_atomic(str(ext, "/main.js"),
        str("const v=require('vscode');exports.activate=()=>{",
            "v.commands.registerCommand('test.cancel',()=>v.window.withProgress({location:v.ProgressLocation.Notification,title:'Indexing',cancellable:true},async(p,t)=>{",
            "p.report({message:'Scanning',increment:35});const start=Date.now();",
            "while(!t.isCancellationRequested && Date.now()-start<8000)await new Promise(r=>setTimeout(r,10));",
            "return t.isCancellationRequested?'cancelled':'timeout';}));",
            "v.commands.registerCommand('test.fail',()=>v.window.withProgress({location:v.ProgressLocation.Window,title:'Failing'},async(p)=>{throw new Error('progress boom');}));};")));
    assert(async_worker::send_ext_activate(st.workers, 10, dir, ext, "test.worker"));
    var resp = async_worker::ExtResp { .. };
    for _ in 1200 {
        while async_worker::poll_ext(st.workers, resp) {
            if resp.kind == async_worker::ERESP_ACTIVATE && resp.seq == 10 { assert(resp.ok); return; }
        }
        stdio_proc::sleep_ms(10);
    }
    assert(false);
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-progress-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let path = str(dir[..], "/main.k");
    assert(os::write_file_atomic(path, "import std;\nfn main() { print(missing_name); }\n"));
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, headless_mode: true, .. };
    app_controller::init_app(st, false, false);
    test_tickets(st);
    st.auto_check_updates = false;
    st.auto_update_disabled = true;
    assert(kense_storage::set_workspace_trusted(dir[..], true));
    assert(app_controller::open_folder_path(st, dir[..], 1));
    app_controller::enter_workspace(st);
    app_controller::open_file_by_full_path(st, path, "main.k");
    async_worker::start(st.workers);
    defer async_worker::stop(st.workers);
    st.headless_mode = false;
    st.notif_dnd = true;
    st.notif_history.clear();
    st.notif_toasts.clear();
    let bell = kui_ui::eid_hash("kense-ide-st-bell");
    let clear = kui_ui::eid_hash("kense-notif-clr");
    app_controller::trigger_k_tool(st, k_tools::KTOOL_CHECK, stamp);
    assert(st.k_tool_running);
    frame(ui, st, dl);
    click(ui, st, dl, bell);
    assert(st.notif_open && ui.bounds_of(kui_ui::eid_hash("kense-tool-running")).size.width > 0.0);
    for _ in 1800 {
        let _ = app_controller::poll_workers(st, stamp);
        if !st.k_tool_running { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(!st.k_tool_running && st.notif_history.len > 0);
    let error = st.notif_history[st.notif_history.len - 1];
    assert(error.severity == ide_state::NOTIF_ERROR && error.action_kind == 2);
    st.ide_bottom_panel = false;
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-notif-history-action"), error.id));
    assert(!st.notif_open && st.ide_bottom_panel && st.ide_bottom_tab == app_controller::BOTTOM_TAB_PROBLEMS);
    print("PASS real K check error and notification action opens Problems\n");
    activate(st, dir[..]);
    assert(async_worker::send_ext_exec_cmd(st.workers, 11, "test.cancel"));
    for _ in 600 {
        let _ = app_controller::poll_workers(st, stamp);
        if st.ext_progress.len == 1 && st.ext_progress[0].total == 35 { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(st.ext_progress.len == 1);
    let ev = st.ext_progress[0];
    assert(ev.total == 35 && ev.title[..] == "Indexing" && ev.message[..] == "Scanning");
    frame(ui, st, dl);
    assert(ui.bounds_of(kui_ui::eid_hash("kense-progress-status")).size.width > 0.0);
    click(ui, st, dl, bell);
    click(ui, st, dl, clear);
    assert(st.notif_history.len == 0 && st.ext_progress.len == 1);
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-progress-cancel"), ev.ticket));
    app_controller::receive_extension_progress(st, ev, stamp);
    assert(st.ext_progress[0].cancel_requested && !app_controller::request_progress_cancel(st, 0));
    for _ in 900 {
        let _ = app_controller::poll_workers(st, stamp);
        if st.ext_progress.len == 0 && st.notif_history.len > 0 { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(st.ext_progress.len == 0 && st.notif_history.len == 1);
    assert(st.notif_history[0].message[..] == "cancelled");
    print("PASS live 35% report, clear preserves task, UI click cancels running extension\n");
    click(ui, st, dl, clear);
    assert(async_worker::send_ext_exec_cmd(st.workers, 12, "test.fail"));
    for _ in 200 {
        let _ = app_controller::poll_workers(st, stamp);
        stdio_proc::sleep_ms(10);
    }
    assert(st.ext_progress.len == 0 && st.notif_history.len == 1);
    assert(st.notif_history[0].message[..] == "progress boom" && st.notif_history[0].severity == ide_state::NOTIF_ERROR);
    print("PASS failed progress and command merged into one error\n");
}

