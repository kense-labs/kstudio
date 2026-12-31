// Pure-K workspace extension recommendation reader.
namespace extension_recommendations;

import std;
import os;
import json;

const MAX_RECOMMENDATIONS: i64 = 64;
const MAX_RECOMMENDATION_ID: i64 = 128;

fn valid_id(id: const u8[:]) -> bool
{
    if id.len == 0 || id.len > MAX_RECOMMENDATION_ID { return false; }
    var dots: i64 = 0;
    for c in id {
        if c == '.' { dots += 1; continue; }
        if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
             (c >= '0' && c <= '9') || c == '-' || c == '_') { return false; }
    }
    return dots == 1;
}

fn contains(ids: const u8[..128][>..]&, id: const u8[:]) -> bool {
    for i in ids.len { if ids[i][..] == id { return true; } }
    return false;
}

fn parse(raw: const u8[:], out: u8[..128][>..]&) -> i64
    requires bounded_input: raw.len <= 262144
{
    out.clear();
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(raw, doc, decoded);
    if !root || err.len > 0 { return 0; }
    let list = json::member(root, "recommendations");
    if !list { return 0; }
    match list.val { Arr => {}, _ => { return 0; }, }
    var item = list.first;
    while item && out.len < MAX_RECOMMENDATIONS {
        let id, ok = json::as_string(item);
        if ok && valid_id(id) && !contains(out, id) {
            var copy_id: u8[..128] = "";
            copy_id.append(id);
            out.push(copy_id);
        }
        item .= item.next;
    }
    return out.len;
}

fn load(path: const u8[:], out: u8[..128][>..]&) -> bool {
    var raw: u8[>..] = [];
    if path.len == 0 || !os::read_file(path, raw) || raw.len > 262144 { out.clear(); return false; }
    return parse(raw[..], out) > 0;
}
