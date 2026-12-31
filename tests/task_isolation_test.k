// Exercise real PTY sessions, disk-backed grants and the actual task picker data.
import std;
import os;
import time;
import channel;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.domain.ide_state;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.terminal_pty;

fn now_ms() -> i64 { return time::monotonic_ns() / 1000000; }

fn await_file(st: app_controller::AppState&, path: const u8[:], expected: const u8[:]) {
    var raw: u8[>..] = [];
    for _ in 200 {
        let _ = app_controller::poll_terminals(st);
        raw.clear();
        if os::read_file(path, raw) && raw[..] == expected { return; }
        stdio_proc::sleep_ms(10);
    }
    print("Expected ", expected, " in ", path, " got ", raw[..], "\n");
    assert(false);
}

fn await_exit(st: app_controller::AppState&, idx: i64, status: i32) {
    for _ in 200 {
        let _ = app_controller::poll_terminals(st);
        if !st.term_sessions[idx].alive { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(!st.term_sessions[idx].alive && st.term_sessions[idx].last_exit_code == status);
}

fn create_project(b: const u8[:], shell: const u8[:]) {
    assert(os::make_dir_all(str(b, "/.kstudio")));
    let settings = str("{\"terminal_shell\":\"", shell, "\"}");
    assert(os::write_file_atomic(str(b, "/.kstudio/settings.json"), settings));
    var exact: u8[>..] = [];
    exact.append("printf ok > boundary #");
    exact.resize(256, 'x');
    var excessive: u8[>..] = [];
    excessive.append("printf truncated > unsafe #");
    excessive.resize(257, 'y');
    var json: u8[>..] = [];
    json.append("{\"tasks\":[{\"label\":\"cwd\",\"command\":\"pwd -P > where\"},");
    json.append("{\"label\":\"literal\",\"command\":\"printf '<%s>' > args.out\",\"args\":[\"a b\",\"'\",\"$HOME\",\"\"]},");
    json.append("{\"label\":\"exact\",\"command\":\"");
    json.append(exact[..]);
    json.append("\"},{\"label\":\"oversized\",\"command\":\"");
    json.append(excessive[..]);
    json.append("\"}]}");
    assert(os::write_file_atomic(str(b, "/.kstudio/tasks.json"), json[..]));
}

fn check_failures(st: app_controller::AppState&, b: const u8[:], shell: const u8[:]) {
    assert(!app_controller::run_workspace_task_idx(st, 3, now_ms()));
    assert(find(st.toast_text[..], "256") >= 0 && !os::file_exists(str(b, "/unsafe")));
    assert(!app_controller::run_workspace_task_idx(st, 4, now_ms()));
    assert(!app_controller::start_task_terminal(st, "", now_ms()));
    assert(!app_controller::start_task_terminal(st, "printf bad > unsafe\x00ignored", now_ms()));
    assert(!app_controller::open_terminal_in_directory(st, str(b, "/missing"), now_ms()));
    st.headless_mode = true;
    assert(!app_controller::run_workspace_task_idx(st, 0, now_ms()));
    st.headless_mode = false;

    // A non-executable file reaches posix_spawn. Repeated errors must not
    // consume any of the six global PTY slots or change focus.
    let bad_shell = str(b, "/not-executable");
    assert(os::write_file_atomic(bad_shell, ""));
    st.terminal_shell.clear();
    st.terminal_shell.append("/bin/does-not-exist");
    assert(!app_controller::run_workspace_task_idx(st, 0, now_ms()));
    assert(find(st.toast_text[..], "failed") >= 0);
    for _ in 7 {
        var probe = terminal_pty::TermSession { .. };
        assert(!terminal_pty::spawn_shell(probe, 10, bad_shell, b, 80, 16, "pwd"));
        assert(!probe.alive && probe.slot == -1 && probe.master_fd == -1 && probe.pid == -1);
    }
    st.terminal_shell.clear();
    st.terminal_shell.append(shell);
    assert(st.term_sessions.len == 1 && st.active_term_idx == 0 && st.term_sessions[0].alive);
    assert(!os::file_exists(str(b, "/where")) && !os::file_exists(str(b, "/unsafe")));
}

fn check_switch(root: const u8[:], shell: const u8[:]) {
    let a = str(root, "/project A");
    let b = str(root, "/project B's workspace");
    assert(os::make_dir_all(a));
    create_project(b, shell);
    var canonical: u8[>..] = [];
    assert(realpath(b, canonical));
    canonical.push('\n');
    var st = app_controller::AppState { zh: false, headless_mode: false, auto_check_updates: false, auto_update_disabled: true, .. };
    defer {
        while st.term_sessions.len > 0 { app_controller::close_terminal_at(st, st.term_sessions.len - 1); }
    };
    assert(!app_controller::start_task_terminal(st, "pwd", now_ms()));
    assert(app_controller::open_folder_path(st, a, now_ms()));
    st.terminal_shell.clear();
    st.terminal_shell.append("/bin/sh");
    assert(app_controller::open_new_terminal(st, now_ms()));
    let manual_pid = st.term_sessions[0].pid;
    // A pending edit in the user's shell must survive switching and revocation.
    assert(terminal_pty::write_bytes(st.term_sessions[0], "printf manual > hand"));
    assert(app_controller::open_folder_path(st, b, now_ms()));
    assert(st.workspace_tasks.len == 4 && !st.workspace_trusted);
    assert(!app_controller::run_workspace_task_idx(st, 0, now_ms()));
    app_controller::run_task_in_terminal(st, "printf bad > unsafe", now_ms());
    assert(st.term_sessions.len == 1);
    app_controller::set_workspace_trust(st, true, now_ms());
    assert(st.workspace_trusted && st.terminal_shell[..] == shell);
    // Simulate another window revoking its on-disk grant.
    assert(kense_storage::set_workspace_trusted(b, false));
    assert(!app_controller::run_workspace_task_idx(st, 0, now_ms()));
    assert(kense_storage::set_workspace_trusted(b, true));
    assert(!app_controller::launch_terminal(st, a, "pwd > unsafe", now_ms()));
    check_failures(st, b, shell);

    assert(app_controller::run_workspace_task_idx(st, 0, now_ms()));
    assert(st.term_sessions.len == 2 && st.active_term_idx == 1 && st.term_sessions[1].is_task);
    assert(st.term_sessions[1].pid != manual_pid && st.term_sessions[1].cwd[..] == b);
    assert(st.term_sessions[1].title[..] == str("Task ", shell[5..shell.len]));
    await_file(st, str(b, "/where"), canonical[..]);
    await_exit(st, 1, 0);
    assert(!os::file_exists(str(a, "/where")) && !os::file_exists(str(a, "/hand")));
    assert(app_controller::run_workspace_task_idx(st, 1, now_ms()));
    await_file(st, str(b, "/args.out"), "<a b><'><$HOME><>");
    assert(app_controller::run_workspace_task_idx(st, 2, now_ms()));
    await_file(st, str(b, "/boundary"), "ok");
    app_controller::run_task_in_terminal(st, "exit 17", now_ms());
    assert(st.term_sessions.len == 5);
    await_exit(st, 4, 17);
    app_controller::run_task_in_terminal(st, "printf ready > running; /bin/sleep 1; printf leak > unsafe", now_ms());
    await_file(st, str(b, "/running"), "ready");
    assert(st.term_sessions.len == 6 && st.term_sessions[5].alive);
    assert(!app_controller::run_workspace_task_idx(st, 0, now_ms()));
    assert(find(st.toast_text[..], "Close one") >= 0 && st.active_term_idx == 5);
    app_controller::set_workspace_trust(st, false, now_ms());
    assert(!app_controller::run_workspace_task_idx(st, 0, now_ms()));
    assert(st.term_sessions.len == 1 && st.term_sessions[0].pid == manual_pid);
    assert(terminal_pty::write_bytes(st.term_sessions[0], "\r"));
    await_file(st, str(a, "/hand"), "manual");
    assert(app_controller::open_terminal_in_directory(st, b, now_ms()));
    assert(!st.term_sessions[1].is_task && st.term_sessions[1].cwd[..] == b);
    assert(terminal_pty::write_bytes(st.term_sessions[1], "pwd -P > interactive\r"));
    await_file(st, str(b, "/interactive"), canonical[..]);
    app_controller::set_workspace_trust(st, true, now_ms());
    assert(app_controller::run_workspace_task_idx(st, 0, now_ms()));
    assert(app_controller::open_folder_path(st, a, now_ms()));
    assert(st.term_sessions.len == 2 && !st.term_sessions[0].is_task && !st.term_sessions[1].is_task);
    stdio_proc::sleep_ms(1050);
    assert(!os::file_exists(str(b, "/unsafe")) && !os::file_exists(str(a, "/unsafe")));
    print("PASS ", shell, " workspace task isolation, literal args, launch failures and revocation\n");
}

fn check_task_refresh(root: const u8[:]) {
    let nested = str(root, "/module one");
    let config = str(root, "/.vscode/tasks.json");
    let first = "{\"tasks\":[{\"label\":\"test\",\"command\":\"printf old > marker\"}]}";
    let second = str("// Project settings\n{ \"tasks\":[ /* a comment */ ",
        "{\"label\":\"test\",\"command\":\"printf new > marker\",\"options\":{\"cwd\":\"module one\",},},",
        "{\"label\":\"expanded\",\"command\":\"printf '%s' > url\",\"args\":[\"https://host/a\",],",
        "\"options\":{\"cwd\":\"${workspaceFolder}/module one\"}},",
        "{\"label\":\"outside\",\"command\":\"printf wrong > invalid\",\"options\":{\"cwd\":\"..\"}},",
        "{\"label\":\"symlink\",\"command\":\"printf wrong > invalid\",\"options\":{\"cwd\":\"link\"}},",
        "{\"label\":\"missing\",\"command\":\"printf wrong > invalid\",\"options\":{\"cwd\":\"missing\"}},",
        "{\"label\":\"empty\",\"command\":\"printf wrong > invalid\",\"options\":{\"cwd\":\"\"}},],}");
    assert(os::make_dir_all(nested) && os::make_dir_all(str(root, "/.vscode")));
    assert(symlink("..", str(root, "/link")));
    assert(os::write_file_atomic(config, first));
    var st = app_controller::AppState { zh: false, headless_mode: false, auto_update_disabled: true, .. };
    defer { while st.term_sessions.len > 0 { app_controller::close_terminal_at(st, st.term_sessions.len - 1); } };
    assert(app_controller::open_folder_path(st, root, now_ms()));
    app_controller::set_workspace_trust(st, true, now_ms());
    st.terminal_shell.clear(); st.terminal_shell.append("/bin/sh");
    assert(st.workspace_tasks.len == 1);
    assert(os::write_file_atomic(config, second));
    app_controller::refresh_explorer(st);
    assert(st.workspace_tasks.len == 6);
    assert(app_controller::run_workspace_task_idx(st, 0, now_ms()));
    await_exit(st, 0, 0);
    await_file(st, str(nested, "/marker"), "new");
    assert(!os::file_exists(str(root, "/marker")));
    assert(app_controller::run_workspace_task_idx(st, 1, now_ms()));
    await_exit(st, 1, 0);
    await_file(st, str(nested, "/url"), "https://host/a");
    for i in 2..6 { assert(!app_controller::run_workspace_task_idx(st, i as! i32, now_ms())); }
    assert(st.term_sessions.len == 2);
    assert(os::write_file_atomic(config, first));
    app_controller::open_quick_pick(st, ide_state::QP_FILES, ">");
    assert(st.workspace_tasks.len == 1);
    assert(os::write_file_atomic(config, second));
    app_controller::refresh_explorer(st);
    assert(!app_controller::run_workspace_task_idx(st, 0, now_ms()));
    assert(st.term_sessions.len == 2 && !os::file_exists(str(root, "/marker")));
    assert(st.workspace_tasks.len == 6 && find(st.toast_text[..], "changed") >= 0);
    assert(os::delete_file(config));
    assert(!app_controller::run_workspace_task_idx(st, 1, now_ms()) && st.workspace_tasks.len == 0);
    write_stdout("PASS task refresh, stale selection rejection, JSONC, relative and expanded directories and workspace boundary\n");
}

fn check_debug_launch(root: const u8[:]) {
    let launch = str(root, "/.kstudio/launch.json");
    assert(os::make_dir_all(str(root, "/.kstudio")));
    let a = str(root, "/a.k");
    let b = str(root, "/b.k");
    assert(os::write_file_atomic(a, "fn main() { print(1); }\n"));
    assert(os::write_file_atomic(b, "fn main() { print(2); }\n"));
    let current = "// current file\n{\"configurations\":[{\"name\":\"Current\",\"type\":\"k\",\"program\":\"${file}\",\"args\":[\"${fileBasename}\"],},]}";
    assert(os::write_file_atomic(launch, current));
    var st = app_controller::AppState { zh: false, headless_mode: false, auto_update_disabled: true, .. };
    assert(app_controller::open_folder_path(st, root, now_ms()));
    app_controller::set_workspace_trust(st, true, now_ms());
    assert(st.dap_configs.len == 1 && st.dap_configs[0].program[..] == a);
    app_controller::open_file_by_full_path(st, b, "b.k");
    assert(st.active_file_idx == 1 && st.open_files[1].full_path[..] == b);
    let dap = channel::open<async_worker::DapReqPacket>(8);
    defer { channel::close<async_worker::DapReqPacket>(dap); channel::release<async_worker::DapReqPacket>(dap); };
    st.workers.dap_req_ch = dap;
    st.workers.started = true;
    for i in 3 {
        if i == 1 {
            st.split_editor = true;
            st.split_file_idx = 0;
            st.active_editor_pane = 1;
        }
        if i == 2 {
            assert(os::write_file_atomic(launch, "{\"configurations\":[{\"name\":\"Current\",\"type\":\"k\",\"program\":\"${workspaceFolder}/b.k\"}]}"));
        }
        app_controller::start_live_debug(st, 0, now_ms());
        let packet = channel::try_recv_any<async_worker::DapReqPacket>(dap);
        match packet {
            Value v => {
                assert(v.item.header.kind == async_worker::DREQ_START);
                let target = if i == 1 { a[..] } else { b[..] };
                assert(v.item.header.path[..] == target);
                if i == 0 { assert(v.item.header.args_json[..] == "\"b.k\""); }
                if i == 1 { assert(v.item.header.args_json[..] == "\"a.k\""); }
            },
            _ => { assert(false); },
        }
    }
    assert(os::write_file_atomic(launch, "{ broken"));
    app_controller::start_live_debug(st, 0, now_ms());
    let no_packet = channel::try_recv_any<async_worker::DapReqPacket>(dap);
    match no_packet { Empty => {}, _ => { assert(false); }, }
    st.workers.started = false;
    write_stdout("PASS debug channel targets the focused document, reloads launch.json and rejects malformed targets\n");
}

fn main() {
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-task-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };
    let profile = str(tmp[..], "/settings");
    assert(os::make_dir_all(profile));
    assert(setenv("HOME", tmp[..]) && setenv("ZDOTDIR", tmp[..]));
    assert(setenv("KSTUDIO_DATA_DIR", profile) && setenv("KSTUDIO_HOME_OVERRIDE", str(tmp[..], "/extensions")));
    check_switch(str(tmp[..], "/sh"), "/bin/sh");
    check_switch(str(tmp[..], "/zsh"), "/bin/zsh");
    check_task_refresh(str(tmp[..], "/tasks"));
    check_debug_launch(str(tmp[..], "/debug"));
}
