import std;
import kstudio from "..";
import kstudio.src.infrastructure.exthost_bridge;

fn apply_notification(s: exthost_bridge::ExtHostSession&, raw: const u8[:]) {
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(raw, doc, decoded);
    assert(err.len == 0 && root);
    let params = json::member(root, "params");
    let meth, ok = json::as_string(json::member(root, "method"));
    assert(ok && params);
    exthost_bridge::process_notification(s, meth, params);
}

fn main() {
    var s = exthost_bridge::ExtHostSession { .. };
    apply_notification(s, "{\"method\":\"webview/open\",\"params\":{\"id\":\"panel.one\",\"viewType\":\"demo.panel\",\"title\":\"Panel\"}}");
    apply_notification(s, "{\"method\":\"webview/html\",\"params\":{\"id\":\"panel.one\",\"html\":\"<h1>ok</h1>\",\"localResourceRoots\":[\"/tmp/ext\"]}}");
    apply_notification(s, "{\"method\":\"webview/postMessage\",\"params\":{\"id\":\"panel.one\",\"message\":\"ping\"}}");
    apply_notification(s, "{\"method\":\"webview/view/register\",\"params\":{\"viewType\":\"demo.view\"}}");
    apply_notification(s, "{\"method\":\"webview/view/dispose\",\"params\":{\"viewType\":\"demo.view\"}}");
    apply_notification(s, "{\"method\":\"webview/dispose\",\"params\":{\"id\":\"panel.one\"}}");
    assert(s.pending_wvs.len == 6);
    assert(s.pending_wvs[0].kind == exthost_bridge::WV_EV_OPEN && !s.pending_wvs[0].is_view);
    assert(s.pending_wvs[1].kind == exthost_bridge::WV_EV_HTML && s.pending_wvs[1].root_dir[..] == "/tmp/ext");
    assert(s.wv_arena[s.pending_wvs[1].payload_off..s.pending_wvs[1].payload_off + s.pending_wvs[1].payload_len] == "<h1>ok</h1>");
    assert(s.pending_wvs[2].kind == exthost_bridge::WV_EV_MESSAGE);
    assert(s.pending_wvs[3].is_view && s.pending_wvs[3].id[..] == "view:demo.view");
    assert(s.pending_wvs[4].is_view && s.pending_wvs[4].kind == exthost_bridge::WV_EV_DISPOSE);
    assert(s.pending_wvs[5].kind == exthost_bridge::WV_EV_DISPOSE);
    write_stdout("PASS pure K webview panel/view event lifecycle, HTML resource root and message payload\n");
}
