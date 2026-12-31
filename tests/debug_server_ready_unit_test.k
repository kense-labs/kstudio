import std;
import kstudio from "..";
import kstudio.src.infrastructure.exthost_bridge;

fn main() {
    var s = exthost_bridge::ExtHostSession { .. };
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse("{\"method\":\"debug/serverReady\",\"params\":{\"type\":\"worker\",\"name\":\"K server\",\"host\":\"127.0.0.1\",\"port\":43123}}", doc, dec);
    assert(root && err.len == 0);
    let meth, ok = json::as_string(json::member(root, "method"));
    assert(ok);
    exthost_bridge::process_notification(s, meth, json::member(root, "params"));
    assert(s.pending_debug.len == 1);
    assert(s.pending_debug[0].kind == exthost_bridge::DEBUG_EV_SERVER_READY);
    assert(s.pending_debug[0].debug_type[..] == "worker" && s.pending_debug[0].host[..] == "127.0.0.1" && s.pending_debug[0].port == 43123);
    print("PASS pure K debug server ready bridge preserves host port and debug identity\n");
}
