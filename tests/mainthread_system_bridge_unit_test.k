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
    apply(s, "{\"method\":\"editor/insets\",\"params\":{\"key\":\"main\",\"value\":\"top=24,bottom=8\",\"number\":32}}");
    apply(s, "{\"method\":\"connection/metered\",\"params\":{\"key\":\"network\",\"enabled\":true}}");
    apply(s, "{\"method\":\"github/action\",\"params\":{\"key\":\"pull\",\"value\":\"open\"}}");
    apply(s, "{\"method\":\"power/change\",\"params\":{\"key\":\"battery\",\"enabled\":false,\"number\":87}}");
    assert(s.pending_system.len == 4);
    assert(s.pending_system[0].kind == exthost_bridge::SYSTEM_EV_INSETS && s.pending_system[0].number == 32);
    assert(s.pending_system[1].kind == exthost_bridge::SYSTEM_EV_METERED && s.pending_system[1].enabled);
    assert(s.pending_system[2].kind == exthost_bridge::SYSTEM_EV_GITHUB && s.pending_system[2].value[..] == "open");
    assert(s.pending_system[3].kind == exthost_bridge::SYSTEM_EV_POWER && !s.pending_system[3].enabled && s.pending_system[3].number == 87);
    write_stdout("PASS editor insets, metered connection, GitHub and power system events\n");
}
