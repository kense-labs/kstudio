// Kense Domain Layer: Pure-K JSON encoding/decoding helpers (Zero I/O).

namespace json_codec;

import std;
import json;

fn jb_key(out: u8[>..]&, key: const u8[:], comma: bool) {
    if comma { out.push(','); }
    json::format_string(out, key);
    out.push(':');
}

fn jb_str(out: u8[>..]&, key: const u8[:], val: const u8[:], comma: bool) {
    jb_key(out, key, comma);
    json::format_string(out, val);
}

fn jb_i64(out: u8[>..]&, key: const u8[:], val: i64, comma: bool) {
    jb_key(out, key, comma);
    format(out, val);
}

fn jb_bool(out: u8[>..]&, key: const u8[:], val: bool, comma: bool) {
    jb_key(out, key, comma);
    out.append(if val { "true" } else { "false" });
}

fn j_str(root: json::Node?, key: const u8[:], out: u8[>..]&) -> bool {
    let n = json::member(root, key);
    let s, ok = json::as_string(n);
    if !ok { return false; }
    out.clear();
    out.append(s);
    return true;
}

fn j_i64(root: json::Node?, key: const u8[:], def: i64) -> i64 {
    let n = json::member(root, key);
    let v, ok = json::as_i64(n);
    if ok { return v; }
    let s, sok = json::as_string(n);
    if sok && s.len > 0 {
        let pv, pok = parse_int(s);
        if pok { return pv; }
    }
    return def;
}

fn j_bool(root: json::Node?, key: const u8[:], def: bool) -> bool {
    let n = json::member(root, key);
    let v, ok = json::as_bool(n);
    if ok { return v; }
    let iv, iok = json::as_i64(n);
    if iok { return iv != 0; }
    return def;
}

fn body_str(body: const u8[:], key: const u8[:], out: u8[>..]&) -> bool {
    if body.len == 0 { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(body, nodes, dec);
    if perr.len > 0 || !root { return false; }
    let n = json::member(root, key);
    let s, ok = json::as_string(n);
    if !ok { return false; }
    var tmp: u8[>..] = [];
    tmp.append(s);
    out.clear();
    out.append(tmp[..]);
    return true;
}

fn body_i64(body: const u8[:], key: const u8[:], def: i64) -> i64 {
    if body.len == 0 { return def; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(body, nodes, dec);
    if perr.len > 0 || !root { return def; }
    return j_i64(root, key, def);
}

fn body_bool(body: const u8[:], key: const u8[:], def: bool) -> bool {
    if body.len == 0 { return def; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(body, nodes, dec);
    if perr.len > 0 || !root { return def; }
    return j_bool(root, key, def);
}
