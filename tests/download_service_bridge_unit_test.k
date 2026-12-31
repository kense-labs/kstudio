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
    apply(s, "{\"method\":\"download/start\",\"params\":{\"id\":7,\"uri\":\"https://example.test/a.vsix\",\"total\":1000}}");
    apply(s, "{\"method\":\"download/progress\",\"params\":{\"id\":7,\"bytes\":512,\"total\":1000}}");
    apply(s, "{\"method\":\"download/done\",\"params\":{\"id\":7,\"bytes\":1000,\"total\":1000,\"ok\":true}}");
    assert(s.pending_downloads.len == 3);
    assert(s.pending_downloads[0].kind == exthost_bridge::DOWNLOAD_EV_START && s.pending_downloads[0].uri[..] == "https://example.test/a.vsix");
    assert(s.pending_downloads[1].kind == exthost_bridge::DOWNLOAD_EV_PROGRESS && s.pending_downloads[1].bytes == 512);
    assert(s.pending_downloads[2].kind == exthost_bridge::DOWNLOAD_EV_DONE && s.pending_downloads[2].ok);
    write_stdout("PASS download service start/progress/done lifecycle and payloads\n");
}
