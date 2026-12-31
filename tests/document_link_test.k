import std;
import json;
import kstudio from "..";
import kstudio.src.domain.lsp_protocol;
import kstudio.src.infrastructure.lsp_client;

fn main() {
    assert(!lsp_protocol::inline_progress_due(0, true, 0, 999));
    assert(!lsp_protocol::inline_progress_due(1, false, 0, 999));
    assert(!lsp_protocol::inline_progress_due(1, true, 11, 210));
    assert(lsp_protocol::inline_progress_due(1, true, 11, 211));
    assert(!lsp_protocol::inline_progress_due(1, true, 500, 100));
    assert(!lsp_protocol::inline_progress_due(1, true, -1, 500));
    assert(!lsp_protocol::inline_progress_due(1, true, 0, -1));
    print("PASS inline progress threshold, stale requests and clock reset");
    assert(lsp_protocol::link_range_contains(1, 5, 2, 4, 1, 5));
    assert(lsp_protocol::link_range_contains(1, 5, 2, 4, 2, 3));
    assert(!lsp_protocol::link_range_contains(1, 5, 2, 4, 2, 4));
    assert(!lsp_protocol::link_range_contains(1, 5, 1, 5, 1, 5));
    assert(!lsp_protocol::link_range_contains(2, 3, 1, 7, 1, 5));
    assert(!lsp_protocol::link_range_contains(0, -1, 0, 2, 0, 0));
    let raw = "{\"range\":{\"start\":{\"line\":1,\"character\":3},\"end\":{\"line\":1,\"character\":9}},\"data\":{\"key\":[false,7,\"\\\\\\\"}\"]}}";
    let body = str("{\"id\":8,\"result\":[{},",raw,"],\"jsonrpc\":\"2.0\"}");
    var payload: u8[>..] = [];
    assert(lsp_client::link_payload(body, 1, payload) && payload[..] == raw);
    assert(!lsp_client::link_payload(body, 2, payload) && payload.len == 0);
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let item, err = json::parse(raw, nodes, decoded);
    assert(err.len == 0 && lsp_client::link_covers(item, 1, 4) && !lsp_client::link_covers(item, 1, 9));
    var target: u8[..2048] = "";
    assert(lsp_client::copy_link_target(item, target) == lsp_client::LINK_UNAVAILABLE);
    assert(lsp_client::select_link(body, 1, 4, target, payload) == lsp_client::LINK_UNAVAILABLE && payload[..] == raw);
    let bad = str("{\"result\":{\"unexpected\":", raw, "}}");
    assert(lsp_client::select_link(bad, 1, 4, target, payload) == lsp_client::LINK_MISS && payload.len == 0);
    let denied = str("{\"result\":[{\"target\":\"command:run\",", raw[1..], "]}");
    assert(lsp_client::select_link(denied, 1, 4, target, payload) == lsp_client::LINK_UNAVAILABLE && target.len == 0 && payload.len == 0);
    print("PASS exclusive ranges, malformed boundaries, preserved opaque nested provider data and absent targets\n");
}
