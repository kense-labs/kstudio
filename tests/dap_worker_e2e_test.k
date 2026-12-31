// Launch this same K binary under the real LLDB adapter. The child verifies
// and writes its argv so a request that drops arguments cannot pass.
import std;
import os;
import channel;
import kstudio from "..";
import kstudio.src.infrastructure.dap_client;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.stdio_proc;

// LLDB may report an unverified breakpoint on these synthetic sources.
// Check the adapter's reply and the live request path, not a breakpoint hit.
fn check_breakpoint_updates(hub: async_worker::WorkerHub&, dir: const u8[:]) {
    var r = async_worker::DapResp { .. };
    let first = str(dir, "/before.k");
    let second = str(dir, "/after.k");
    assert(os::write_file_atomic(first, "fn main() {}"));
    for i in 3 {
        if i == 1 { assert(os::rename_file(first, second)); }
        if i < 2 {
            var p = dap_client::DapBreakpointReq { line: 1, enabled: true, .. };
            p.path.append(if i == 0 { first[..] } else { second[..] });
            async_worker::g_dap_bps_tx.push(p);
        }
        let seq = 10 + i;
        assert(async_worker::send_dap_req(hub, async_worker::DapReq { kind: async_worker::DREQ_SYNC_BPS, seq: seq, .. }));
        async_worker::g_dap_bps_tx.clear();
        var done = false;
        for _ in 400 {
            while async_worker::poll_dap(hub, r) {
                if r.kind == async_worker::DRESP_BPS && r.seq == seq {
                    assert(r.ok);
                    let bps .= async_worker::dap_bps_rx_mut(r.slot);
                    if i == 2 { assert(bps.len == 0); }
                    else {
                        assert(bps.len == 1 && bps[0].status != 0 && bps[0].path[..] == (if i == 0 { first[..] } else { second[..] }));
                    }
                    done = true;
                }
            }
            if done { break; }
            stdio_proc::sleep_ms(25);
        }
        assert(done);
    }
    assert(os::write_file_atomic(str(dir, "/done"), "done"));
    write_stdout("PASS live LLDB and DAP worker acknowledged add, rename and clear during one running session\n");
}

fn main() {
    let argv = args();
    if os::file_exists(".kstudio-dap-test-child") {
        assert(argv.len == 4 && argv[1] == "hello world" && argv[2] == "引号\"" && argv[3] == "--demo");
        assert(os::write_file_atomic("child.txt", str(argv[1], "\n", argv[2], "\n", argv[3])));
        // Keep the child alive until the three setBreakpoints requests finish.
        for _ in 1800 {
            if os::file_exists("done") { return; }
            stdio_proc::sleep_ms(25);
        }
        return;
    }
    var binary: u8[>..] = [];
    assert(realpath(argv[0], binary));
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-dap-launch-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    assert(os::make_dir_all(str(dir[..], "/.kstudio")));
    assert(os::write_file_atomic(str(dir[..], "/.kstudio-dap-test-child"), "worker"));
    let manifest = "{\"configurations\":[{\"name\":\"argv\",\"type\":\"lldb\",\"request\":\"launch\",\"program\":\"${file}\",\"args\":[\"hello world\",\"引号\\\"\",\"--demo\"]}]}";
    assert(os::write_file_atomic(str(dir[..], "/.kstudio/launch.json"), manifest));
    var configs: dap_client::LaunchConfig[>..] = [];
    dap_client::load_launch_configs(dir[..], binary[..], configs);
    assert(configs.len > 0);
    let cfg = configs[0];
    assert(cfg.program[..] == binary[..] && cfg.args_json.len > 0);
    var req = async_worker::DapReq {
        kind: async_worker::DREQ_START, seq: 7, stop_on_entry: cfg.stop_on_entry,
        path: cfg.program, cwd: cfg.cwd, adapter_cmd: cfg.adapter_cmd,
        adapter_arg1: cfg.adapter_arg1, adapter_type: cfg.adapter_type,
        request: cfg.request, args_json: cfg.args_json, ..
    };
    let attach = async_worker::dap_launch_config(async_worker::DapReq { request: "attach", .. });
    assert(attach.request[..] == "attach");
    var hub = async_worker::WorkerHub { started: true, .. };
    hub.dap_req_ch = channel::open<async_worker::DapReqPacket>(8);
    hub.dap_resp_ch = channel::open<async_worker::DapRespPacket>(16);
    let tid = thread_spawn(async_worker::dap_worker, hub.dap_req_ch, hub.dap_resp_ch, hub.workspace_cancel);
    assert(tid >= 0);
    // Populate after spawning. A worker reading thread-local globals will see
    // no breakpoint, even though launch itself can still succeed.
    async_worker::g_dap_bps_tx.push(dap_client::DapBreakpointReq { path: "paused.k", line: 47, enabled: false, .. });
    assert(async_worker::send_dap_req(hub, req));
    async_worker::g_dap_bps_tx.clear();
    var r = async_worker::DapResp { .. };
    var ack = false;
    var received = false;
    var trace: u8[>..] = [];
    let result_file = str(dir[..], "/child.txt");
    // A launch may wait for initialize, launch, configurationDone and a deferred
    // launch response (5 + 12 + 5 + 3 seconds). Leave time for the child to run.
    for _ in 1200 {
        while async_worker::poll_dap(hub, r) {
            if r.kind == async_worker::DRESP_BPS && r.seq == req.seq {
                let bps .= async_worker::dap_bps_rx_mut(r.slot);
                assert(bps.len == 1 && bps[0].path[..] == "paused.k" && bps[0].line == 47 && !bps[0].enabled);
                ack = r.ok;
                received = true;
            }
            if r.kind == async_worker::DRESP_STATE {
                let outputs .= async_worker::dap_outs_mut(r.slot);
                trace.clear();
                for i in outputs.len { trace.append(outputs[i].text[..]); trace.push('\n'); }
            }
        }
        if received && !ack { break; }
        if ack && os::file_exists(result_file) { break; }
        stdio_proc::sleep_ms(25);
    }
    let launched = ack && os::file_exists(result_file);
    if launched { check_breakpoint_updates(hub, dir[..]); }
    channel::close<async_worker::DapReqPacket>(hub.dap_req_ch);
    assert(thread_wait(tid));
    channel::close<async_worker::DapRespPacket>(hub.dap_resp_ch);
    channel::release<async_worker::DapReqPacket>(hub.dap_req_ch);
    channel::release<async_worker::DapRespPacket>(hub.dap_resp_ch);
    var bytes: u8[>..] = [];
    let wrote = os::read_file(result_file, bytes);
    if !launched || !wrote {
        print("LLDB launch received=", received, " ok=", ack, " state=", r.dbg_state,
              " child file=", wrote, " reason=", r.stopped_reason[..], "\n", trace[..]);
    }
    assert(received && launched && wrote);
    assert(bytes[..] == "hello world\n引号\"\n--demo");
    write_stdout("PASS DAP launch.json through worker to LLDB and real child argv, attach request mapping\n");
}
