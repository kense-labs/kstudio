// Local icon themes are untrusted data. Anchor reads at the opened extension
// directory and validate the same descriptor we read from.
namespace icon_assets;

import std;
import binary;
import ffi;
import kgpui;
import src.infrastructure.icon_css;
import src.infrastructure.icon_markup;
import src.infrastructure.icon_effects;
import src.infrastructure.icon_refs;
import src.infrastructure.icon_svg;

const EDGE: i64 = 64;
const RGBA_BYTES: i64 = EDGE * EDGE * 4;
const MAX_SVG: i64 = 262144;
const MAX_PNG: i64 = 2097152;
const MAX_IMAGE_EDGE: i64 = 1024;

fn asset_fits(size: i64, limit: i64) -> bool
    ensures bounded: !result || (size > 0 && size <= limit)
    ensures accept: !(size > 0 && size <= limit) || result
{
    return size > 0 && size <= limit;
}

fn image_fits(width: i64, height: i64) -> bool
    ensures bounded: !result || (width > 0 && height > 0 && width <= MAX_IMAGE_EDGE && height <= MAX_IMAGE_EDGE)
    ensures accept: !(width > 0 && height > 0 && width <= MAX_IMAGE_EDGE && height <= MAX_IMAGE_EDGE) || result
{
    return width > 0 && height > 0 && width <= MAX_IMAGE_EDGE && height <= MAX_IMAGE_EDGE;
}

fn allow_parent(depth: i64, final_part: bool) -> bool
    ensures confined: !result || depth > 0
    ensures has_file: !result || !final_part
    ensures accept: depth <= 0 || final_part || result
{
    return depth > 0 && !final_part;
}

// Resolve ".." lexically so no parent traversal is ever issued to the OS.
// Explicitly reject URI schemes, Windows drives and backslash separators.
fn asset_path(relative: const u8[:], name: u8[>..]&) -> bool {
    name.clear();
    if relative.len == 0 || relative.len > 1023 || relative[0] == '/' { return false; }
    var offsets: i64[>..] = [];
    var start: i64 = 0;
    for i in relative.len + 1 {
        if i < relative.len {
            let c = relative[i];
            if c < 32 || c == 127 || c == ':' || c == '\\' { return false; }
            if c != '/' { continue; }
        }
        let part = relative[start..i];
        start = i + 1;
        if part == "" || part == "." {
            if i == relative.len { return false; }
            continue;
        }
        if part == ".." {
            if !allow_parent(offsets.len, i == relative.len) { return false; }
            name.resize(offsets.pop());
            continue;
        }
        offsets.push(name.len);
        if name.len > 0 { name.push('/'); }
        name.append(part);
    }
    return name.len > 0;
}

// The K runtime does not expose openat. Darwin's O_NOFOLLOW_ANY rejects
// symlinks at every path component, including changes during lookup.
const AT_FDCWD: i32 = -2;
const O_NONBLOCK: i32 = 4;
const O_NOFOLLOW: i32 = 0x100;
const O_DIRECTORY: i32 = 0x100000;
const O_CLOEXEC: i32 = 0x1000000;
const O_NOFOLLOW_ANY: i32 = 0x20000000;
extern ptr fn open_at(fp: u64, dir: i32, path: u64, flags: i32) -> i32;
extern ptr fn close_fd(fp: u64, fd: i32) -> i32;
extern ptr fn stat_fd(fp: u64, fd: i32, info: u64) -> i32;
extern ptr fn read_fd(fp: u64, fd: i32, buf: u64, size: i64) -> i64;

fn read_asset(root: const u8[:], relative: const u8[:], max_bytes: i64, out: u8[>..]&) -> bool {
    out.clear();
    if max_bytes <= 0 || root.len == 0 || root.len > 1023 { return false; }
    for c in root { if c == 0 { return false; } }
    var name: u8[>..] = [];
    if !asset_path(relative, name) { return false; }
    name.push(0);
    var dir: u8[>..] = [];
    var end = root.len;
    while end > 1 && root[end - 1] == '/' { end -= 1; }
    dir.append(root[..end]); dir.push(0);
    let lib = ffi::dlopen("/usr/lib/libSystem.B.dylib");
    if lib == 0 { return false; }
    defer ffi::dlclose(lib);
    let open = ffi::dlsym(lib, "openat");
    let close = ffi::dlsym(lib, "close");
    let read = ffi::dlsym(lib, "read");
    var stat = ffi::dlsym(lib, "fstat$INODE64");
    if stat == 0 { stat = ffi::dlsym(lib, "fstat"); }
    if open == 0 || close == 0 || read == 0 || stat == 0 { return false; }
    let base = open_at(open, AT_FDCWD, ffi::slice_ptr(dir[..]), O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW);
    if base < 0 { return false; }
    defer { let _ = close_fd(close, base); };
    let fd = open_at(open, base, ffi::slice_ptr(name[..]), O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW_ANY);
    if fd < 0 { return false; }
    defer { let _ = close_fd(close, fd); };
    // Darwin stat64 stores st_mode at byte 4 and st_size at byte 96.
    var info: u8[144] = [0; 144];
    if stat_fd(stat, fd, ffi::slice_ptr(info[..])) != 0 || (binary::u16le(info, 4) & 0xf000) != 0x8000 { return false; }
    let size = binary::u64le(info, 96) as! i64;
    if !asset_fits(size, max_bytes) { return false; }
    out.resize(size, 0);
    var pos: i64 = 0;
    while pos < size {
        let n = read_fd(read, fd, ffi::slice_ptr(out[pos..]), size - pos);
        if n <= 0 || n > size - pos { out.clear(); return false; }
        pos += n;
    }
    // A growing file must not silently become a truncated, valid-looking theme.
    if read_fd(read, fd, ffi::slice_ptr(info[..]), 1) != 0 { out.clear(); return false; }
    return true;
}

fn pixel_offset(x: i64, y: i64) -> i64
    requires inside: x >= 0 && x < EDGE && y >= 0 && y < EDGE
    ensures inside: result >= 0 && result <= RGBA_BYTES - 4
    ensures row_major: result == 4 * (y * EDGE + x)
{
    return (y * EDGE + x) * 4;
}

// Integrate the covered source area, weighting colors by alpha before
// averaging. Thin strokes survive reduction without transparent color halos.
fn fit_png(rgba: const u8[:], width: i64, height: i64, out: u8[>..]&) {
    if width == EDGE && height == EDGE { out.append(rgba); return; }
    let edge = max(width, height);
    let w = max(1, (width * EDGE + edge / 2) / edge);
    let h = max(1, (height * EDGE + edge / 2) / edge);
    let left = (EDGE - w) / 2;
    let top = (EDGE - h) / 2;
    let area = width * height;
    out.resize(RGBA_BYTES, 0);
    for y in h {
        let y0 = y * height;
        let y1 = y0 + height;
        for x in w {
            let x0 = x * width;
            let x1 = x0 + width;
            var colors: i64[3] = [0; 3];
            var alpha: i64 = 0;
            for sy in y0 / h..(y1 + h - 1) / h {
                let dy = min(y1, (sy + 1) * h) - max(y0, sy * h);
                for sx in x0 / w..(x1 + w - 1) / w {
                    let dx = min(x1, (sx + 1) * w) - max(x0, sx * w);
                    let src = (sy * width + sx) * 4;
                    let weight = dx * dy * rgba[src + 3];
                    alpha += weight;
                    for c in 3 { colors[c] += weight * rgba[src + c]; }
                }
            }
            if alpha == 0 { continue; }
            let dst = pixel_offset(left + x, top + y);
            for c in 3 { out[dst + c] = ((colors[c] + alpha / 2) / alpha) as u8; }
            out[dst + 3] = ((alpha + area / 2) / area) as u8;
        }
    }
}

fn render_svg(raw: const u8[:], rgba: u8[>..<]&) -> bool {
    var styled: u8[>..] = [];
    var clean: u8[>..] = [];
    var expanded: u8[>..] = [];
    var markup: u8[>..] = [];
    var labels: icon_markup::Label[>..] = [];
    let annotated = find(raw, "<text") >= 0 || find(raw, "<metadata") >= 0 || find(raw, "&") >= 0;
    if annotated && !icon_markup::prepare(raw, markup, labels) { return false; }
    let source = if annotated { markup[..] } else { raw };
    let has_sheet = find(source, "<style") >= 0;
    if has_sheet && !icon_css::expand(source, styled) { return false; }
    if !icon_svg::normalize(if has_sheet { styled[..] } else { source }, clean, labels[..]) || clean.len > MAX_SVG { return false; }
    let linked = find(clean[..], "href=") >= 0;
    if linked && !icon_refs::expand(clean[..], expanded) { return false; }
    let xml = if linked { expanded[..] } else { clean[..] };
    // Detect possible nonuniform strokes before drawing any fills. The
    // effects renderer delegates uniform strokes to the regular renderer.
    let transformed_stroke = find(xml, " stroke=") >= 0 && (find(xml, "matrix(") >= 0 ||
        find(xml, "scale(") >= 0 || find(xml, "preserveAspectRatio=\"none\"") >= 0);
    if transformed_stroke || find(xml, "<radialGradient") >= 0 || find(xml, " mask=") >= 0 || find(xml, " filter=") >= 0 ||
       find(xml, " mix-blend-mode=") >= 0 || find(xml, " spreadMethod=") >= 0 {
        return icon_effects::render(xml, rgba);
    }
    return kgpui::raster_svg(rgba, xml, EDGE, EDGE);
}

fn decode_icon(root: const u8[:], relative: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var raw: u8[>..] = [];
    var rgba: u8[>..<] = [];
    if relative.len < 4 { return false; }
    var ext: u8[..4] = "";
    ext.append(relative[relative.len - 4..]);
    to_lower(ext[..]);
    if ext[..] == ".png" {
        if !read_asset(root, relative, MAX_PNG, raw) || raw.len < 45 ||
           binary::u32be(raw[..], 8) != 13 || raw[12..16] != "IHDR" { return false; }
        let w: i64 = binary::u32be(raw[..], 16);
        let h: i64 = binary::u32be(raw[..], 20);
        if !image_fits(w, h) { return false; }
        let width, height, ok = kgpui::decode_png(rgba, raw[..]);
        if !ok || width != w || height != h || rgba.len != w * h * 4 { return false; }
        fit_png(rgba[..], w, h, out);
        return true;
    }
    if ext[..] != ".svg" { return false; }
    if !read_asset(root, relative, MAX_SVG, raw) { return false; }
    var markers: i64 = 0;
    for c in raw {
        if c == '<' { markers += 1; }
        if c == 0 || markers > 512 { return false; }
    }
    let start: i64 = if starts_with(raw[..], "\xef\xbb\xbf") { 3 } else { 0 };
    if !render_svg(raw[start..], rgba) { return false; }
    if rgba.len != RGBA_BYTES { return false; }
    out.append(rgba[..]);
    return true;
}
