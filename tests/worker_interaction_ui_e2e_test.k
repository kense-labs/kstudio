// Verify the UI-mode extension interaction round trip through the live worker.
import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.storage;

fn wait_activation(hub: async_worker::WorkerHub&, seq: i64) {
    var resp = async_worker::ExtResp { .. };
    for _ in 600 {
        while async_worker::poll_ext(hub, resp) {
            if resp.kind == async_worker::ERESP_ACTIVATE && resp.seq == seq {
                assert(resp.ok);
                return;
            }
        }
        stdio_proc::sleep_ms(10);
    }
    assert(false);
}

fn main() {
    var mode: u8[>..] = [];
    if !env("KSTUDIO_EXTENSION_INTERACTION", mode) || mode[..] != "ui" {
        write_stdout("SKIP UI interaction test, set KSTUDIO_EXTENSION_INTERACTION=ui to run\n");
        return;
    }
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-interaction-ui-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); }
    let ext = str(dir, "/.kstudio/extensions/interaction");
    assert(os::make_dir_all(ext));
    assert(os::write_file_atomic(str(ext, "/package.json"),
        "{\"name\":\"interaction\",\"publisher\":\"test\",\"main\":\"main.js\"}"));
    assert(os::write_file_atomic(str(ext, "/main.js"),
        "const v=require('vscode');exports.activate=()=>{v.commands.registerCommand('test.choose',async()=>{return await v.window.showQuickPick(['a','b']);});};"));
    assert(kense_storage::set_workspace_trusted(dir[..], true));
    var hub = async_worker::WorkerHub { .. };
    async_worker::start(hub);
    defer async_worker::stop(hub);
    assert(async_worker::send_ext_activate(hub, 1, dir[..], ext[..], "test.interaction"));
    wait_activation(hub, 1);
    assert(async_worker::send_ext_exec_cmd(hub, 2, "test.choose"));
    var done = false;
    var saw_request = false;
    var result = async_worker::ExtResp { .. };
    for _ in 1200 {
        while async_worker::poll_ext(hub, result) {
            if result.kind == async_worker::ERESP_INTERACTION && result.ok {
                saw_request = true;
                assert(result.interaction_kind == 2 && find(result.interaction_items[..], "b") >= 0);
                assert(async_worker::send_ext_interaction_response(hub, 3, result.interaction_id, result.interaction_kind, true, 1, "b"));
            } else if result.kind == async_worker::ERESP_EXEC_CMD && result.seq == 2 {
                assert(result.ok && result.chunk[..] == "b");
                done = true;
            }
        }
        if done { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(saw_request && done);
    write_stdout("PASS live UI interaction request and out-of-band response round trip\n");
}
