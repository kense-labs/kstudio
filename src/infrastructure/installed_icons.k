// File icon contributions are data. Only the normal extension registry may
// supply roots, after its enabled and workspace trust checks.
namespace installed_icons;

import std;
import json;
import kgpui;
import src.infrastructure.file_icons;
import src.infrastructure.icon_assets;
import channel;
import sync;
import src.infrastructure.icon_worker;

const MAX_THEMES: i64 = 128;
const MAX_PIXELS: i64 = 33554432;
const BUILTIN: const u8[:] = "material-icon-theme";

struct ThemeEntry {
    id: u8[..256] = "",
    label: u8[..256] = "",
    root: u8[..1024] = "",
    path: u8[..1024] = "",
}

var g_themes: ThemeEntry[>..] = [];

fn theme_count() -> i64 { return g_themes.len; }
fn theme_id(i: i64) -> const u8[:] {
    if i < 0 || i >= g_themes.len { return ""; }
    return g_themes[i].id[..];
}
fn theme_label(i: i64) -> const u8[:] {
    if i < 0 || i >= g_themes.len { return ""; }
    return g_themes[i].label[..];
}

fn theme_index(id: const u8[:]) -> i64 {
    for i in g_themes.len {
        if g_themes[i].id[..] == id { return i; }
    }
    return -1;
}

fn clean_text(s: const u8[:]) -> bool {
    for c in s { if c < 32 || c == 127 { return false; } }
    return true;
}

// Reject an invalid field as a whole. Truncation could select a different
// extension or make two providers appear to have the same name.
fn valid_text(size: i64, limit: i64, clean: bool) -> bool
    ensures bounded: !result || (size > 0 && size <= limit)
    ensures printable: !result || clean
    ensures whole_field: !(size > 0 && size <= limit && clean) || result
{
    return size > 0 && size <= limit && clean;
}

fn label_token(size: i64, first: bool, last: bool) -> bool
    ensures label_key: !result || (size >= 3 && size <= 256 && size - 2 > 0)
    ensures label_delimiters: !result || (first && last)
    ensures label_placeholder: !(size >= 3 && size <= 256 && first && last) || result
{
    return size >= 3 && size <= 256 && first && last;
}

// Extension manifests can name a default string in package.nls.json.
// Parse it once per registration, and only if a contributed label uses it.
// An unavailable string falls back to the theme ID, never a raw %token%.
fn read_labels(root: const u8[:], nodes: json::Node[>..]&, decoded: u8[>..]&, text: u8[>..]&) -> json::Node? {
    var raw: u8[>..] = [];
    if !icon_assets::read_asset(root, "package.nls.json", 262144, raw) { return null; }
    let start: i64 = if starts_with(raw[..], "\xef\xbb\xbf") { 3 } else { 0 };
    text.append(raw[start..]);
    let labels, err = json::parse(text[..], nodes, decoded);
    if err.len > 0 { return null; }
    return labels;
}

// First provider wins. Project themes cannot shadow a user installation
// or take over the bundled Material theme.
fn register_themes(root: const u8[:], contrib: json::Node?) {
    if !valid_text(root.len, 1023, clean_text(root)) { return; }
    let themes = json::member(contrib, "iconThemes");
    if !themes { return; }
    match themes.val { Arr => {}, _ => { return; }, }
    var attempted = false;
    var text: u8[>..] = [];
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    var labels: json::Node? = null;
    var cur = themes.first;
    while cur && g_themes.len < MAX_THEMES {
        let id, has_id = json::as_string(json::member(cur, "id"));
        let label, has_label = json::as_string(json::member(cur, "label"));
        let path, has_path = json::as_string(json::member(cur, "path"));
        if has_id && has_path && valid_text(id.len, 256, clean_text(id)) && id != BUILTIN &&
           valid_text(path.len, 1023, clean_text(path)) && theme_index(id) < 0 {
            var normalized: u8[>..] = [];
            if !icon_assets::asset_path(path, normalized) { cur .= cur.next; continue; }
            var entry = ThemeEntry { .. };
            entry.id.append(id);
            if has_label && valid_text(label.len, 256, clean_text(label)) {
                if label_token(label.len, label[0] == '%', label[label.len - 1] == '%') {
                    if !attempted {
                        attempted = true;
                        labels .= read_labels(root, nodes, decoded, text);
                    }
                    let localized, ok = json::as_string(json::member(labels, label[1..label.len - 1]));
                    if ok && valid_text(localized.len, 256, clean_text(localized)) { entry.label.append(localized); }
                } else { entry.label.append(label); }
            }
            if entry.label.len == 0 { entry.label.append(id); }
            entry.root.append(root);
            entry.path.append(normalized[..]);
            g_themes.push(entry);
        }
        cur .= cur.next;
    }
}

// The active theme owns the normalized paths and a bounded lazy image
// cache. The UI copies a raster immediately, before the next lookup.
struct Image {
    start: i64 = 0,
    end: i64 = 0,
    owner: i64 = -1,
    offset: i64 = -1,
    pending: bool = false,
    failed: bool = false,
    use_ink: bool = false,
    tint: i64 = -1,
}

var g_selected: i64 = -1;
var g_ready: bool = false;
var g_paths: u8[>..] = [];
var g_images: Image[>..] = [];
var g_cache: u8[>..] = [];
var g_owners: i64[>..] = [];
var g_next_slot: i64 = 0;

// State below, including the cache, belongs exclusively to the UI. A
// generation is tied to a single selection, not to the extension ID.
var g_worker = icon_worker::Worker { .. };
var g_generation: i64 = 0;
var g_loading: bool = false;
var g_queued: bool = false;
var g_inflight: i64 = 0;
var g_retry: bool = false;

fn next_generation(previous: i64) -> i64
    requires valid: previous >= 0 && previous < 9223372036854775807
    ensures fresh_generation: result > previous
    ensures increment: result == previous + 1
{
    return previous + 1;
}

fn unload() {
    // Never reuse a generation while an old reply can still exist.
    if g_generation == 9223372036854775807 {
        icon_worker::stop(g_worker);
        g_generation = 0;
    }
    g_generation = next_generation(g_generation);
    if g_worker.tid >= 0 {
        sync::atomic_i64_store(g_worker.current, g_generation);
        // Wake an idle worker on deselection too. A full queue already
        // guarantees a wakeup and the same generation check.
        let release = icon_worker::Request { generation: g_generation, index: icon_worker::RELEASE, .. };
        let _ = channel::try_send<icon_worker::Request>(g_worker.requests, release);
    }
    g_loading = false;
    g_queued = false;
    g_retry = false;
    g_inflight = 0;
    g_selected = -1;
    g_ready = false;
    g_paths.clear();
    g_images.clear();
    g_cache.clear();
    g_owners.clear();
    g_next_slot = 0;
    file_icons::clear_custom_rules();
}

fn clear_all() {
    unload();
    g_themes.clear();
}

fn shutdown() {
    clear_all();
    icon_worker::stop(g_worker);
}

fn pending() -> bool { return g_loading || g_inflight > 0 || g_retry; }
fn cached_count() -> i64 { return g_owners.len; }

fn loading(id: const u8[:]) -> bool {
    return g_loading && theme_id(g_selected) == id;
}

fn load_failed(id: const u8[:]) -> bool {
    return g_selected >= 0 && !g_loading && !g_ready && theme_id(g_selected) == id;
}

fn active() -> bool { return g_ready; }

fn can_queue(count: i64, limit: i64, queued: bool, failed: bool) -> bool
    ensures single_request: !result || (!queued && !failed)
    ensures queue_bound: !result || (count >= 0 && count < limit)
    ensures queue_ready: !(count >= 0 && count < limit && !queued && !failed) || result
{
    return count >= 0 && count < limit && !queued && !failed;
}

fn accepts_reply(current: i64, received: i64, selected: i64) -> bool
    ensures reject_stale: !result || current == received
    ensures require_selection: !result || (selected >= 0 && current > 0)
    ensures current_selection: !(selected >= 0 && current > 0 && current == received) || result
{
    return selected >= 0 && current > 0 && current == received;
}

fn valid_asset(start: i64, end: i64, total: i64, owner: i64, count: i64) -> bool
    ensures valid_path: !result || (start >= 0 && start <= end && end <= total && end - start <= 1023)
    ensures alias_bounds: !result || (start == end && owner == -1) || (start < end && owner >= 0 && owner < count)
    ensures accept_path: !(start >= 0 && start < end && end <= total && end - start <= 1023 && owner >= 0 && owner < count) || result
{
    return start >= 0 && start <= end && end <= total && end - start <= 1023 &&
        ((start == end && owner == -1) || (start < end && owner >= 0 && owner < count));
}

fn glyph_asset(at: i64, end: i64, size: i64, owner: i64, index: i64) -> bool
    ensures no_image_path: !result || (at >= 0 && at == end && end <= size)
    ensures own_ordinal: !result || (index >= 0 && owner == index)
    ensures glyph_asset_allowed: !(at >= 0 && at == end && end <= size && index >= 0 && owner == index) || result
{
    return at >= 0 && at == end && end <= size && index >= 0 && owner == index;
}

fn install(reply: const icon_worker::Reply&) -> bool {
    if reply.assets.len == 0 || reply.assets.len > file_icons::MAX_DEFINITIONS { return false; }
    var usable = false;
    for i in reply.assets.len {
        let a = reply.assets[i];
        if a.glyph {
            if !glyph_asset(a.start, a.end, reply.data.len, a.owner, i) { return false; }
        } else if !valid_asset(a.start, a.end, reply.data.len, a.owner, reply.assets.len) { return false; }
        if a.owner >= 0 { usable = true; }
    }
    if !usable { return false; }
    if !file_icons::install_custom_rules(reply.text, reply.definitions, reply.rules, reply.assets.len) { return false; }
    g_paths.append(reply.data);
    for a in reply.assets {
        g_images.push(Image { start: a.start, end: a.end, owner: a.owner, use_ink: a.tint, .. });
    }
    return true;
}

// Dispatch never waits. If a previous selection filled the channel, leave
// the item unmarked so the next frame can retry after stale work is skipped.
fn enqueue(index: i64, path: const u8[:]) -> i32 {
    var req = icon_worker::Request { generation: g_generation, index: index, .. };
    req.root.append(g_themes[g_selected].root[..]);
    req.path.append(path);
    return channel::try_send<icon_worker::Request>(g_worker.requests, req);
}

fn dispatch_theme() {
    if !g_loading || g_queued { return; }
    let rc = enqueue(icon_worker::THEME, g_themes[g_selected].path[..]);
    if rc < 0 { g_loading = false; }
    g_queued = rc > 0;
}

fn select_theme(id: const u8[:]) {
    var index: i64 = -1;
    if id.len > 0 && id != BUILTIN {
        if g_selected >= 0 && theme_id(g_selected) == id { return; }
        index = theme_index(id);
    }
    if g_selected == index { return; }
    unload();
    if index < 0 { return; }
    g_selected = index;
    g_loading = icon_worker::start(g_worker, g_generation);
    dispatch_theme();
}

fn next_slot(slot: i64, count: i64) -> i64
    requires valid: slot >= 0 && slot < count
    ensures range: result >= 0 && result < count
    ensures wrap: slot != count - 1 || result == 0
    ensures advance: slot == count - 1 || result == slot + 1
{
    if slot == count - 1 { return 0; }
    return slot + 1;
}

fn cache_image(index: i64, rgba: const u8[:]) -> i64 {
    if rgba.len != icon_assets::RGBA_BYTES { return -1; }
    // A decoder can accept an unsupported SVG and return a blank canvas.
    // Preserve the bundled fallback for missing or invisible artwork.
    var visible = false;
    for i in rgba.len / 4 {
        if rgba[i * 4 + 3] != 0 { visible = true; break; }
    }
    if !visible { return -1; }
    if g_cache.len <= MAX_PIXELS - icon_assets::RGBA_BYTES {
        let start = g_cache.len;
        g_cache.append(rgba);
        g_owners.push(index);
        return start;
    }
    let slot = g_next_slot;
    g_next_slot = next_slot(slot, g_owners.len);
    let old = g_owners[slot];
    let start = g_images[old].offset;
    g_images[old].offset = -1;
    g_images[old].tint = -1;
    g_owners[slot] = index;
    for i in rgba.len { g_cache[start + i] = rgba[i]; }
    return start;
}

fn accept(reply: const icon_worker::Reply&) {
    if !accepts_reply(g_generation, reply.generation, g_selected) { return; }
    let idx = reply.index;
    if idx == icon_worker::THEME {
        if g_loading && g_queued {
            g_loading = false;
            g_queued = false;
            g_ready = install(reply);
        }
        return;
    }
    if !g_ready || idx < 0 || idx >= g_images.len || !g_images[idx].pending || g_inflight == 0 { return; }
    g_images[idx].pending = false;
    g_inflight -= 1;
    let start = cache_image(idx, reply.data);
    g_images[idx].offset = start;
    g_images[idx].failed = start < 0;
}

// Consume a bounded batch before building the frame. No previously returned
// pixel slice is live here. The UI requests another frame until settled.
fn poll() {
    if g_worker.tid < 0 || !pending() { return; }
    g_retry = false;
    for _ in 16 {
        let response = channel::try_recv_any<icon_worker::Reply>(g_worker.replies);
        match response {
            Value v => { accept(v.item); },
            Empty => { break; },
            Closed => {
                let failed = g_selected;
                unload();
                g_selected = failed;
                icon_worker::stop(g_worker);
                return;
            },
        }
    }
    dispatch_theme();
}

fn pixels(id: const u8[:], ink: kgpui::Color) -> const u8[:] {
    if !g_ready || id.len == 0 { return ""; }
    let definition = file_icons::custom_definition_index(id);
    if definition < 0 || definition >= g_images.len { return ""; }
    let idx = g_images[definition].owner;
    if idx < 0 || idx >= g_images.len { return ""; }
    let image = g_images[idx];
    let start = image.offset;
    if start < 0 {
        if can_queue(g_inflight, icon_worker::CAPACITY, image.pending, image.failed) {
            let rc = enqueue(idx, g_paths[image.start..image.end]);
            if rc > 0 {
                g_images[idx].pending = true;
                g_inflight += 1;
            } else if rc == 0 { g_retry = true; }
            else { g_images[idx].failed = true; }
        }
        return "";
    }
    if image.use_ink {
        let tint = (ink.r as i64) * 65536 + (ink.g as i64) * 256 + ink.b;
        if image.tint != tint {
            for i in icon_assets::RGBA_BYTES / 4 {
                let pos = start + i * 4;
                g_cache[pos] = ink.r;
                g_cache[pos + 1] = ink.g;
                g_cache[pos + 2] = ink.b;
            }
            g_images[idx].tint = tint;
        }
    }
    return g_cache[start..start + icon_assets::RGBA_BYTES];
}
