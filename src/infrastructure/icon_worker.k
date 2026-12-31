// Parse installed themes and rasterize their assets away from the UI.
// Requests own both path components. Replies carry values, never parser nodes.
namespace icon_worker;

import std;
import json;
import sync;
import channel;
import src.infrastructure.file_icons;
import src.infrastructure.icon_assets;
import src.infrastructure.icon_font;
import src.infrastructure.ext_theme_loader;

const MAX_THEME_BYTES: i64 = 2097152;
const CAPACITY: i64 = 32;
const THEME: i64 = -1;
const RELEASE: i64 = -2;

struct Request {
    generation: i64,
    index: i64,
    root: u8[..1024] = "",
    path: u8[..1024] = "",
}

struct Asset {
    start: i64,
    end: i64,
    owner: i64,
    glyph: bool = false,
    tint: bool = false,
}

// A theme supplies a rule table, asset offsets and normalized paths.
// An image supplies RGBA only. Empty data denotes a failed load.
struct Reply {
    generation: i64,
    index: i64,
    text: u8[..],
    definitions: file_icons::CustomEntry[..],
    rules: file_icons::CustomEntry[..],
    assets: Asset[..],
    data: u8[..],
}

struct Worker {
    tid: i64 = -1,
    current: sync::AtomicI64 = sync::AtomicI64 { .. },
    requests: channel::Channel<Request> = channel::Channel<Request> { .. },
    replies: channel::Channel<Reply> = channel::Channel<Reply> { .. },
}

fn relative_fits(base: i64, path: i64) -> bool
    ensures directory: !result || (base >= 0 && base < 1023)
    ensures asset: !result || (path > 0 && path <= 1023 - base)
    ensures within: !(base >= 0 && base < 1023 && path > 0 && path <= 1023 - base) || result
{
    return base >= 0 && base < 1023 && path > 0 && path <= 1023 - base;
}

// Map identical normalized paths to the first definition, without changing
// the order that the theme's lookup table uses for definition ordinals.
fn group_paths(paths: const u8[:], assets: Asset[:]) {
    var order: i64[>..] = [];
    for i in assets.len {
        if assets[i].end > assets[i].start { order.push(i); }
    }
    stable_sort(order[..]) { a, b =>
        compare(paths[assets[a].start..assets[a].end], paths[assets[b].start..assets[b].end]) < 0
    };
    var owner: i64 = -1;
    for i in order {
        if owner < 0 || paths[assets[i].start..assets[i].end] != paths[assets[owner].start..assets[owner].end] {
            owner = i;
        }
        assets[i].owner = owner;
    }
}

fn read_theme(req: const Request&, table: file_icons::CustomTable&, assets: Asset[>..]&, paths: u8[>..]&, book: icon_font::Book&) -> bool {
    var raw: u8[>..] = [];
    if !icon_assets::read_asset(req.root[..], req.path[..], MAX_THEME_BYTES, raw) { return false; }
    var clean: u8[>..] = [];
    let start: i64 = if starts_with(raw[..], "\xef\xbb\xbf") { 3 } else { 0 };
    ext_theme_loader::strip_jsonc(raw[start..], clean);
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(clean[..], doc, decoded);
    if !root || err.len != 0 { return false; }
    let defs = json::member(root, "iconDefinitions");
    if !defs || !file_icons::parse_custom_rules(root, table) { return false; }
    let mask, has_mask = json::as_bool(json::member(root, "usesCurrentColor"));
    var base: i64 = 0;
    for i in req.path.len { if req.path[i] == '/' { base = i + 1; } }
    let fonts = json::member(root, "fonts");
    if fonts { icon_font::load(book, req.root[..], req.path[..base], fonts); }
    var has_glyph = false;
    var node = defs.first;
    while node {
        if assets.len >= file_icons::MAX_DEFINITIONS { return false; }
        let path, ok = json::as_string(json::member(node, "iconPath"));
        let from = paths.len;
        if ok && relative_fits(base, path.len) && path[0] != '/' {
            var normalized: u8[>..] = [];
            var joined: u8[..1024] = "";
            joined.append(req.path[0..base]);
            joined.append(path);
            if icon_assets::asset_path(joined[..], normalized) { paths.append(normalized[..]); }
        }
        var asset = Asset { start: from, end: paths.len, owner: -1, tint: has_mask && mask, .. };
        // Preserve the definition ordinal even for images and malformed entries.
        // An explicit image takes precedence over a glyph, as in file_icons.rs.
        if book.faces.len > 0 {
            var glyph = icon_font::Glyph { .. };
            if !ok { glyph = icon_font::definition(book, node); }
            if glyph.face >= 0 {
                asset.owner = assets.len;
                asset.glyph = true;
                asset.tint = glyph.rgba < 0;
                has_glyph = true;
            }
            book.glyphs.push(glyph);
        }
        assets.push(asset);
        node .= node.next;
    }
    if paths.len == 0 && !has_glyph { return false; }
    group_paths(paths[..], assets[..]);
    return true;
}

fn process(req: const Request&, replies: channel::Channel<Reply>, current: sync::AtomicI64, book: icon_font::Book&) -> bool {
    var data: u8[>..] = [];
    if req.index == THEME {
        var table = file_icons::CustomTable { .. };
        var assets: Asset[>..] = [];
        icon_font::reset(book, req.generation);
        if read_theme(req, table, assets, data, book) {
            if req.generation != sync::atomic_i64_load(current) { return true; }
            return channel::send_blocking<Reply>(replies, Reply {
                generation: req.generation, index: THEME,
                text: table.text[..], definitions: table.definitions[..], rules: table.rules[..],
                assets: assets[..], data: data[..]
            });
        }
        icon_font::reset(book, req.generation);
        data.clear();
    } else if req.path.len == 0 {
        if !icon_font::render(book, req.generation, req.index, data) { data.clear(); }
    } else if !icon_assets::decode_icon(req.root[..], req.path[..], data) {
        data.clear();
    }
    if req.generation != sync::atomic_i64_load(current) { return true; }
    return channel::send_blocking<Reply>(replies, Reply {
        generation: req.generation, index: req.index, data: data[..], ..
    });
}

thread_fn run(requests: channel::Channel<Request>, replies: channel::Channel<Reply>, current: sync::AtomicI64) {
    defer channel::close<Reply>(replies);
    var book = icon_font::Book { .. };
    loop {
        let req, ok = channel::recv_blocking<Request>(requests);
        if !ok || channel::is_closed<Request>(requests) { break; }
        let generation = sync::atomic_i64_load(current);
        if book.generation != generation { icon_font::reset(book, generation); }
        if req.generation != generation || req.index == RELEASE { continue; }
        if !process(req, replies, current, book) { break; }
    }
}

fn stop(w: Worker&) {
    if w.requests.id != 0 { channel::close<Request>(w.requests); }
    if w.replies.id != 0 { channel::close<Reply>(w.replies); }
    if w.tid >= 0 { thread_wait(w.tid); }
    if w.requests.id != 0 { channel::release<Request>(w.requests); }
    if w.replies.id != 0 { channel::release<Reply>(w.replies); }
    if w.current.h != 0 { sync::atomic_i64_free(w.current); }
    w = Worker { .. };
}

fn start(w: Worker&, generation: i64) -> bool {
    if w.tid >= 0 { return true; }
    w.current = sync::atomic_i64_new(generation);
    w.requests = channel::open<Request>(CAPACITY);
    // Bound the number of large theme replies, even under rapid switching.
    w.replies = channel::open<Reply>(4);
    if w.current.h != 0 && w.requests.id != 0 && w.replies.id != 0 {
        w.tid = thread_spawn(run, w.requests, w.replies, w.current);
    }
    if w.tid >= 0 { return true; }
    stop(w);
    return false;
}
