// Pure IDE automation surface. Legacy numeric state may arrive from an old
// profile, but the public semantic mirror always identifies the code editor.
import std;
import kstudio from "..";
import kstudio.src.infrastructure.automation_bridge;

fn main() {
    var state = automation_bridge::AutoStateSnapshot { mode: 0, .. };
    var json_out: u8[>..] = [];
    automation_bridge::format_state_json(state, json_out);
    assert(find(json_out[..], "\"mode\":\"ide\"") >= 0);
    assert(find(json_out[..], "agents") < 0);

    var html_out: u8[>..] = [];
    automation_bridge::format_mirror_html(state, html_out);
    assert(find(html_out[..], "data-mode='ide'") >= 0);
    assert(find(html_out[..], "agents") < 0);
    print("PASS pure IDE automation state and semantic mirror\n");
}
