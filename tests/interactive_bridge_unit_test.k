import std;
import kstudio from "..";
import kstudio.src.infrastructure.exthost_bridge;

fn apply(s: exthost_bridge::ExtHostSession&, raw: const u8[:]) {
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(raw, doc, dec);
    assert(err.len == 0 && root);
    let meth, ok = json::as_string(json::member(root, "method"));
    assert(ok);
    exthost_bridge::process_notification(s, meth, json::member(root, "params"));
}

fn main() {
    var s = exthost_bridge::ExtHostSession { .. };
    apply(s, "{\"method\":\"interactive/open\",\"params\":{\"id\":\"i1\",\"uri\":\"file:///tmp/demo.k\"}}");
    apply(s, "{\"method\":\"interactive/evaluate\",\"params\":{\"id\":\"i1\",\"code\":\"1+1\",\"result\":\"2\"}}");
    apply(s, "{\"method\":\"interactive/close\",\"params\":{\"id\":\"i1\"}}");
    assert(s.pending_interactive.len == 3);
    assert(s.pending_interactive[0].kind == exthost_bridge::INTERACTIVE_EV_OPEN && s.pending_interactive[0].uri[..] == "file:///tmp/demo.k");
    assert(s.pending_interactive[1].kind == exthost_bridge::INTERACTIVE_EV_EVALUATE && s.pending_interactive[1].code[..] == "1+1" && s.pending_interactive[1].result[..] == "2");
    assert(s.pending_interactive[2].kind == exthost_bridge::INTERACTIVE_EV_CLOSE);
    print("PASS pure K interactive bridge preserves open, evaluate and close payloads\n");
}
