import std;
import json;
import kstudio from "..";
import kstudio.src.infrastructure.exthost_bridge;
import kstudio.src.infrastructure.updater;

fn main() {
    var s = exthost_bridge::ExtHostSession { .. };
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse("{\"method\":\"github/action\",\"params\":{\"key\":\"pull\",\"value\":\"open\"}}", nodes, decoded);
    assert(err.len == 0 && root);
    let method, ok = json::as_string(json::member(root, "method"));
    assert(ok);
    exthost_bridge::process_notification(s, method, json::member(root, "params"));
    assert(s.pending_system.len == 1 && s.pending_system[0].kind == exthost_bridge::SYSTEM_EV_GITHUB &&
           s.pending_system[0].value[..] == "open");
    assert(updater::is_github_url("https://api.github.com/repos/kense-labs/kstudio/releases/latest"));
    assert(updater::is_github_url("https://objects.githubusercontent.com/release/app"));
    assert(!updater::is_github_url("https://github.com.evil.invalid/release"));
    assert(!updater::is_github_url("https://evil-github.com/release"));
    print("PASS GitHub action notification and host-isolated release URL handling\n");
}
