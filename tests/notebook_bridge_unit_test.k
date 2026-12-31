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
    apply(s, "{\"method\":\"notebook/open\",\"params\":{\"notebookId\":\"nb1\",\"uri\":\"file:///tmp/demo.ipynb\",\"cellCount\":3}}");
    apply(s, "{\"method\":\"notebook/change\",\"params\":{\"notebookId\":\"nb1\",\"cellCount\":4}}");
    apply(s, "{\"method\":\"notebook/kernel\",\"params\":{\"notebookId\":\"nb1\",\"kernelId\":\"k-main\"}}");
    apply(s, "{\"method\":\"notebook/renderer\",\"params\":{\"notebookId\":\"nb1\",\"rendererId\":\"render-html\"}}");
    apply(s, "{\"method\":\"notebook/close\",\"params\":{\"notebookId\":\"nb1\"}}");
    assert(s.pending_notebooks.len == 5);
    assert(s.pending_notebooks[0].kind == exthost_bridge::NOTEBOOK_EV_OPEN && s.pending_notebooks[0].cell_count == 3);
    assert(s.pending_notebooks[1].kind == exthost_bridge::NOTEBOOK_EV_CHANGE && s.pending_notebooks[1].cell_count == 4);
    assert(s.pending_notebooks[2].kernel_id[..] == "k-main");
    assert(s.pending_notebooks[3].renderer_id[..] == "render-html");
    assert(s.pending_notebooks[4].kind == exthost_bridge::NOTEBOOK_EV_CLOSE);
    write_stdout("PASS notebook open/change/kernel/renderer/close lifecycle and payloads\n");
}
