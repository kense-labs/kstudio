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
    apply(s, "{\"method\":\"comments/open\",\"params\":{\"threadId\":\"t1\",\"uri\":\"file:///tmp/a.k\",\"body\":\"review\",\"line\":4}}");
    apply(s, "{\"method\":\"comments/update\",\"params\":{\"threadId\":\"t1\",\"body\":\"resolved\",\"line\":4,\"resolved\":true}}");
    apply(s, "{\"method\":\"comments/dispose\",\"params\":{\"threadId\":\"t1\"}}");
    assert(s.pending_comments.len == 3);
    assert(s.pending_comments[0].kind == exthost_bridge::COMMENT_EV_OPEN && s.pending_comments[0].uri[..] == "file:///tmp/a.k");
    assert(s.pending_comments[1].kind == exthost_bridge::COMMENT_EV_UPDATE && s.pending_comments[1].resolved);
    assert(s.pending_comments[2].kind == exthost_bridge::COMMENT_EV_DISPOSE && s.pending_comments[2].thread_id[..] == "t1");
    write_stdout("PASS comments bridge open/update/dispose lifecycle and payloads\n");
}
