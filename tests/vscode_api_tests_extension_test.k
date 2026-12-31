import std;
import json;
import kstudio from "..";
import kstudio.src.infrastructure.exthost_bridge;

fn notify(s: exthost_bridge::ExtHostSession&, raw: const u8[:]) {
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(raw, nodes, decoded);
    assert(err.len == 0 && root);
    let method, ok = json::as_string(json::member(root, "method"));
    assert(ok);
    exthost_bridge::process_notification(s, method, json::member(root, "params"));
}

fn main() {
    var s = exthost_bridge::ExtHostSession { .. };
    notify(s, "{\"method\":\"statusBar/set\",\"params\":{\"id\":\"api\",\"text\":\"Ready\",\"visible\":true}}");
    assert(s.pending_status_bar && s.status_text[..] == "Ready");
    notify(s, "{\"method\":\"configuration/change\",\"params\":{\"section\":\"editor.tabSize\",\"value\":4}}");
    assert(s.pending_configuration.len == 1 && s.pending_configuration[0].section[..] == "editor.tabSize");
    notify(s, "{\"method\":\"output/create\",\"params\":{\"id\":1,\"name\":\"Build\"}}");
    notify(s, "{\"method\":\"output/append\",\"params\":{\"id\":1,\"text\":\"ok\\n\"}}");
    notify(s, "{\"method\":\"output/dispose\",\"params\":{\"id\":1}}");
    assert(s.pending_outputs.len == 3 && s.pending_outputs[0].kind == exthost_bridge::OUT_EV_CREATE &&
           s.pending_outputs[1].kind == exthost_bridge::OUT_EV_APPEND &&
           s.pending_outputs[2].kind == exthost_bridge::OUT_EV_DISPOSE);
    notify(s, "{\"method\":\"terminal/open\",\"params\":{\"id\":\"term\",\"name\":\"K\"}}");
    notify(s, "{\"method\":\"terminal/sendText\",\"params\":{\"id\":\"term\",\"text\":\"k check\"}}");
    assert(s.pending_terminals.len == 2 && s.pending_terminals[1].text[..] == "k check");
    notify(s, "{\"method\":\"workspace/applyEdit\",\"params\":{\"fsPath\":\"/tmp/a.k\",\"text\":\"fn main() {}\"}}");
    assert(s.pending_edits.len == 1 && s.pending_edits[0].path[..] == "/tmp/a.k");
    print("PASS extension API notification contract for status, configuration, output, terminal and workspace edit\n");
}
