namespace codicon_mask;

import std;
import math;
import kgpui;

// Offline vector rasterizations, in kind_id order. Each block contains
// square alpha planes for the standard icon sizes at 1x and 2x.
let PLANES: const u8[:] = embed_file("../../assets/codicons.bin");
const BLOCK_BYTES: i64 = 25216;

fn plane_offset(dim: i64) -> i64
    ensures available: (result >= 0) == (dim == 24 || dim == 32 || dim == 40 || dim == 48 || dim == 64 || dim == 80 || dim == 96)
    ensures within_block: result == -1 || (result >= 0 && dim > 0 && dim <= 96 && result + dim * dim <= 25216)
{
    if dim == 24 { return 0; }
    if dim == 32 { return 576; }
    if dim == 40 { return 1600; }
    if dim == 48 { return 3200; }
    if dim == 64 { return 5504; }
    if dim == 80 { return 9600; }
    if dim == 96 { return 16000; }
    return -1;
}

fn load_plane(rgba: u8[>..<]&, id: i64, dim: i64) -> bool {
    if id < 0 || id >= 24 || dim < 1 || dim > 96 { return false; }
    let offset = plane_offset(dim);
    if offset < 0 || offset > BLOCK_BYTES - dim * dim { return false; }
    let start = id * BLOCK_BYTES + offset;
    let count = dim * dim;
    if start < 0 || start + count > PLANES.len { return false; }
    rgba.clear();
    rgba.resize(count * 4, 0);
    for i in count {
        rgba[4 * i + 3] = PLANES[start + i];
    }
    return true;
}

// The four scan rows contribute up to 64, 64, 64 and 63 alpha units.
// A partially covered final row retains the full 16 units per sample.
fn coverage_alpha(samples: i64, last_row_full: bool) -> i64
    requires count: samples >= 0 && samples <= 16
    ensures byte_range: result >= 0 && result <= 255
    ensures clear: samples != 0 || result == 0
    ensures solid: samples != 16 || result == 255
    ensures last_full: samples == 0 || !last_row_full || result == samples * 16 - 1
    ensures last_partial: samples == 16 || last_row_full || result == samples * 16
{
    if samples == 0 { return 0; }
    if samples == 16 { return 255; }
    return samples * 16 - (if last_row_full { 1 } else { 0 });
}

// Doubling the number of chords quarters the error of a smooth arc.
// Bound the work even for a large control polygon.
fn chord_count(error_eighths: i64) -> i64
    ensures budget: result >= 2 && result <= 64
    ensures flat: error_eighths >= 2 || result == 2
    ensures curved: error_eighths < 32 || result >= 16
{
    if error_eighths < 2 { return 2; }
    if error_eighths < 8 { return 4; }
    if error_eighths < 32 { return 8; }
    if error_eighths < 128 { return 16; }
    if error_eighths < 512 { return 32; }
    return 64;
}

fn axis_error(a: f32, b: f32, c: f32, d: f32) -> f32 {
    // Compare the cubic to its chord at t = 1/3 and t = 2/3.
    let u = 8.0 * a - 15.0 * b + 6.0 * c + d;
    let v = a + 6.0 * b - 15.0 * c + 8.0 * d;
    return max(abs(u), abs(v)) / 27.0;
}

fn sample_grid(value: f32) -> f32 {
    return floor(value * 256.0) / 256.0;
}

fn flatten(path: kgpui::SvgPath&, a: kgpui::Point, b: kgpui::Point, c: kgpui::Point, d: kgpui::Point) {
    let dx = axis_error(a.x, b.x, c.x, d.x);
    let dy = axis_error(a.y, b.y, c.y, d.y);
    let error = max(dx, dy) + 0.5 * min(dx, dy);
    let n = chord_count(round(error * 8.0) as i64);
    for i in 1..n {
        let t = (i as f32) / n;
        let u = 1.0 - t;
        let w0 = u * u * u;
        let w1 = 3.0 * t * u * u;
        let w2 = 3.0 * t * t * u;
        let w3 = t * t * t;
        path.points.push(kgpui::Point {
            sample_grid(w0 * a.x + w1 * b.x + w2 * c.x + w3 * d.x),
            sample_grid(w0 * a.y + w1 * b.y + w2 * c.y + w3 * d.y),
        });
    }
    path.points.push(d);
}

// Only the bundled absolute, explicitly commanded paths use this fast path.
// Other SVG syntax stays with the general KGPUI renderer.
fn outline(path: kgpui::SvgPath&, commands: const u8[:], scale: f32) -> bool {
    var pos: i64 = 0;
    var pen = kgpui::Point { .. };
    var open = false;
    while pos < commands.len {
        kgpui::svg_space(commands, pos);
        if pos < 0 || pos >= commands.len { break; }
        let op = commands[pos];
        pos += 1;
        if op == 'Z' {
            if !open { return false; }
            open = false;
            continue;
        }
        if op != 'M' && !open { return false; }
        let count = if op == 'C' { 6 } else if op == 'M' || op == 'L' { 2 } else if op == 'V' || op == 'H' { 1 } else { 0 };
        if count == 0 { return false; }
        var values: f32[6] = [0.0; 6];
        for i in count {
            kgpui::svg_space(commands, pos);
            let value, ok = kgpui::svg_number(commands, pos, false);
            if !ok || abs(value) > 64.0 { return false; }
            values[i] = sample_grid(value * scale);
        }
        if op == 'C' {
            let end = kgpui::Point { values[4], values[5] };
            flatten(path, pen, kgpui::Point { values[0], values[1] }, kgpui::Point { values[2], values[3] }, end);
            pen = end;
        } else {
            if op == 'M' {
                path.starts.push(path.points.len);
                open = true;
            }
            if op == 'V' { pen.y = values[0]; }
            else if op == 'H' { pen.x = values[0]; }
            else { pen = kgpui::Point { values[0], values[1] }; }
            path.points.push(pen);
        }
    }
    return !open && path.starts.len > 0;
}

fn raster(rgba: u8[>..<]&, xml: const u8[:], dim: i64) -> bool {
    if dim < 2 || dim > 256 { return false; }
    var tags: kgpui::SvgTag[>..<] = [];
    var attrs: kgpui::SvgAttr[>..<] = [];
    if !kgpui::svg_tokens(xml, tags, attrs) { return false; }
    if tags.len < 2 { return false; }
    if tags.len > 2 { return false; }
    // A stroke, opacity or transform needs the full SVG compositor.
    for attr in attrs {
        let key = attr.key;
        if key == "fill" && attr.value != "currentColor" { return false; }
        if key != "d" && key != "viewBox" && key != "width" && key != "height" &&
            key != "xmlns" && key != "fill" { return false; }
    }
    if tags[0].name != "svg" || tags[1].name != "path" { return false; }
    let box = kgpui::attr(tags[0], attrs, "viewBox");
    let side = if box == "0 0 16 16" { 16.0 } else if box == "0 0 24 24" { 24.0 } else { 0.0 };
    if side == 0.0 { return false; }
    var path = kgpui::SvgPath { .. };
    if !outline(path, kgpui::attr(tags[1], attrs, "d"), dim / side) { return false; }
    // Mirror before the half-open fill so exact sample ties belong to
    // the preceding span. Reverse the mask again before painting.
    for i in path.points.len {
        path.points[i].x = dim - path.points[i].x;
        path.points[i].y = dim - path.points[i].y;
    }
    var mask = kgpui::StrokeMask { .. };
    if !kgpui::reset(mask, dim, dim) || !kgpui::fill_svg(mask, path) { return false; }
    let pixels = dim * dim;
    if mask.bits.len != pixels { return false; }
    rgba.clear();
    rgba.resize(pixels * 4, 0);
    for i in pixels {
        let bits = mask.bits[pixels - 1 - i];
        let samples = popcount(bits);
        if samples >= 0 && samples <= 16 {
            rgba[4 * i + 3] = coverage_alpha(samples, (bits & 15) == 15) as u8;
        }
    }
    return true;
}
