// Embedded Material artwork. Decode only icons that actually reach the UI.
namespace material_images;

import std;
import kgpui;

let INDEX: const u8[:] = embed_file("../../assets/material-icons/icons.tsv");
let PACK: const u8[:] = embed_file("../../assets/material-icons/icons.bin");
const EDGE: i64 = 64;
const RGBA_BYTES: i64 = EDGE * EDGE * 4;

struct IconEntry {
    name_at: i64, name_end: i64,
    start: i64, length: i64,
    pixels_at: i64 = -1,
}

var g_entries: IconEntry[>..] = [];
var g_pixels: u8[>..] = [];

fn valid_region(offset: i64, length: i64, size: i64) -> bool
    ensures inside: !result || (offset >= 0 && offset <= size && length > 0 && length <= size - offset)
    ensures fits: !(offset >= 0 && offset <= size && length > 0 && length <= size - offset) || result
{
    return offset >= 0 && offset <= size && length > 0 && length <= size - offset;
}

fn number(raw: const u8[:]) -> i64 {
    if raw.len == 0 || raw.len > 9 { return -1; }
    var n: i64 = 0;
    for c in raw {
        if c < '0' || c > '9' { return -1; }
        n = n * 10 + (c - '0');
    }
    return n;
}

fn load_index() -> bool {
    if g_entries.len > 0 { return true; }
    var entries: IconEntry[>..] = [];
    var pos: i64 = 0;
    var next: i64 = 0;
    while pos < INDEX.len {
        let name = pos;
        while pos < INDEX.len && INDEX[pos] != '\t' { pos += 1; }
        let end = pos;
        if end == name || end >= INDEX.len { return false; }
        if entries.len > 0 {
            let prev = entries[entries.len - 1];
            if compare(INDEX[prev.name_at..prev.name_end], INDEX[name..end]) >= 0 { return false; }
        }
        pos += 1;
        let from = pos;
        while pos < INDEX.len && INDEX[pos] != '\t' { pos += 1; }
        if pos >= INDEX.len { return false; }
        let offset = number(INDEX[from..pos]);
        pos += 1;
        let count = pos;
        while pos < INDEX.len && INDEX[pos] != '\n' { pos += 1; }
        let size = number(INDEX[count..pos]);
        if offset != next || !valid_region(offset, size, PACK.len) { return false; }
        entries.push(IconEntry { name_at: name, name_end: end, start: offset, length: size, .. });
        next += size;
        pos += 1;
    }
    if next != PACK.len || entries.len == 0 { return false; }
    g_entries.append(entries[..]);
    return true;
}

fn icon_index(id: const u8[:]) -> i64 {
    if id.len == 0 || !load_index() { return -1; }
    var lo: i64 = 0;
    var hi = g_entries.len;
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        let entry = g_entries[mid];
        let cmp = compare(id, INDEX[entry.name_at..entry.name_end]);
        if cmp == 0 { return mid; }
        if cmp < 0 { hi = mid; } else { lo = mid + 1; }
    }
    return -1;
}

// Resvg exports PNG with rounded straight channels. Recover the original
// premultiplied byte before truncating to straight RGB for the sprite atlas.
fn atlas_channel(channel: i64, alpha: i64) -> i64
    requires color_byte: channel >= 0 && channel <= 255
    requires opacity_byte: alpha >= 0 && alpha <= 255
    ensures byte_range: result >= 0 && result <= 255
    ensures transparent: alpha != 0 || result == 0
    ensures opaque: alpha != 255 || result == channel
    ensures black: channel != 0 || result == 0
{
    if alpha == 0 || channel == 0 { return 0; }
    if alpha == 255 { return channel; }
    let premultiplied = (channel * alpha + 127) / 255;
    let straight = premultiplied * 255 / alpha;
    return max(0, min(255, straight));
}

// Consume the result immediately. KUI copies the bytes into the current frame.
fn pixels(id: const u8[:]) -> const u8[:] {
    let i = icon_index(id);
    if i < 0 { return ""; }
    let entry = g_entries[i];
    var offset = entry.pixels_at;
    if offset < 0 {
        var rgba: u8[>..<] = [];
        let w, h, ok = kgpui::decode_png(rgba, PACK[entry.start..entry.start + entry.length]);
        if !ok || w != EDGE || h != EDGE || rgba.len != RGBA_BYTES { return ""; }
        for pixel in EDGE * EDGE {
            let base = pixel * 4;
            let alpha = rgba[base + 3] as i64;
            if alpha == 255 { continue; }
            for c in 3 {
                let value = rgba[base + c] as i64;
                if value >= 0 && value <= 255 && alpha >= 0 && alpha <= 255 {
                    rgba[base + c] = atlas_channel(value, alpha) as u8;
                }
            }
        }
        offset = g_pixels.len;
        g_pixels.append(rgba[..]);
        g_entries[i].pixels_at = offset;
    }
    return g_pixels[offset..offset + RGBA_BYTES];
}
