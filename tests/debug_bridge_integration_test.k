import std;
import channel;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.debug_state;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.exthost_bridge;

fn main() {
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, false, false);
    st.headless_mode = false;
    st.folder_path.append("/tmp/kstudio-debug-bridge");
    let dap = channel::open<async_worker::DapReqPacket>(4, 8192);
    let ext = channel::open<async_worker::ExtResp>(4);
    defer { channel::close<async_worker::DapReqPacket>(dap); channel::release<async_worker::DapReqPacket>(dap); };
    defer { channel::close<async_worker::ExtResp>(ext); channel::release<async_worker::ExtResp>(ext); };
    st.workers.dap_req_ch = dap;
    st.workers.ext_resp_ch = ext;
    st.workers.started = true;

    var start = async_worker::ExtResp { kind: async_worker::ERESP_DEBUG, page: exthost_bridge::DEBUG_EV_START, .. };
    start.category.append("worker");
    start.install_str.append("launch");
    start.url1.append("/tmp/worker.k");
    start.url2.append(st.folder_path[..]);
    start.chunk.append("{\"stopOnEntry\":true}");
    assert(channel::try_send<async_worker::ExtResp>(ext, start) > 0);
    assert(app_controller::poll_workers(st, 1000));
    assert(st.debug_toolbar_active && st.dap_state == debug_state::DBG_LAUNCHING);
    let launch = channel::try_recv_any<async_worker::DapReqPacket>(dap);
    match launch {
        Value v => {
            assert(v.item.header.kind == async_worker::DREQ_START);
            assert(v.item.header.adapter_type[..] == "worker");
            assert(v.item.header.request[..] == "launch");
            assert(v.item.header.path[..] == "/tmp/worker.k");
            assert(v.item.header.cwd[..] == st.folder_path[..]);
        },
        _ => { assert(false); },
    }

    let stop = async_worker::ExtResp { kind: async_worker::ERESP_DEBUG, page: exthost_bridge::DEBUG_EV_STOP, .. };
    assert(channel::try_send<async_worker::ExtResp>(ext, stop) > 0);
    assert(app_controller::poll_workers(st, 1001));
    let shutdown = channel::try_recv_any<async_worker::DapReqPacket>(dap);
    match shutdown {
        Value v => { assert(v.item.header.kind == async_worker::DREQ_STOP); },
        _ => { assert(false); },
    }
    write_stdout("PASS app controller maps extension debug events to DAP start/stop requests\n");
}
