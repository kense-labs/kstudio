// Small static SVG labels use the same embedded fonts as the workbench.
// No font data, markup or path commands are taken from the input text.
namespace icon_labels;

import std;
import math;
import kgpui;

let FONT_LATIN_REGULAR: const u8[:] = embed_file("../../assets/fonts/LatinRegular.ttf");
let FONT_LATIN_BOLD: const u8[:] = embed_file("../../assets/fonts/LatinBold.ttf");

const MAX_CHARS: i64 = 16;
const MAX_LABEL_BYTES: i64 = 32768;

fn printable(code: i64) -> bool
    ensures ascii_only: !result || (code >= 32 && code < 127)
    ensures printable_ascii: !(code >= 32 && code < 127) || result
{
    return code >= 32 && code < 127;
}

fn valid_length(count: i64) -> bool
    ensures short_label: !result || (count > 0 && count <= MAX_CHARS)
    ensures accept_length: !(count > 0 && count <= MAX_CHARS) || result
{
    return count > 0 && count <= MAX_CHARS;
}

fn fits(used: i64, extra: i64) -> bool
    ensures path_budget: !result || (used >= 0 && extra > 0 && used + extra <= MAX_LABEL_BYTES)
    ensures accept_command: !(used >= 0 && used < MAX_LABEL_BYTES && extra > 0 && extra <= MAX_LABEL_BYTES - used) || result
{
    return used >= 0 && used < MAX_LABEL_BYTES && extra > 0 && extra <= MAX_LABEL_BYTES - used;
}

// KGPUI flattens TrueType curves into separate contours. Preserve winding
// and close each contour individually so counters remain transparent.
fn append_glyph(path: kgpui::SvgPath&, data: u8[>..]&) -> bool {
    for i in path.starts.len {
        let start = path.starts[i];
        let end = if i + 1 < path.starts.len { path.starts[i + 1] } else { path.points.len };
        if start < 0 || start >= end || end > path.points.len { return false; }
        for j in start..end {
            let p = path.points[j];
            if !is_finite(p.x) || !is_finite(p.y) { return false; }
            let command = str(if j == start { "M" } else { "L" }, p.x, " ", p.y, if j == end - 1 { "Z" } else { "" });
            if !fits(data.len, command.len) { return false; }
            data.append(command);
        }
    }
    return true;
}

// SVG text coordinates specify the horizontal pen and alphabetic baseline.
// Spaces advance the pen without emitting a contour. Never publish a prefix.
fn outline(text: const u8[:], x: f32, y: f32, size: f32, bold: bool, out: u8[>..]&) -> bool {
    out.clear();
    if !valid_length(text.len) || !(size > 0 && size <= 256) || !(abs(x) <= 65536 && abs(y) <= 65536) { return false; }
    for c in text { if !printable(c) { return false; } }
    let face, ok = kgpui::truetype(if bold { FONT_LATIN_BOLD } else { FONT_LATIN_REGULAR });
    if !ok || face.units <= 0 { return false; }
    var path = kgpui::SvgPath { .. };
    var data: u8[>..] = [];
    var pen = x;
    for c in text {
        let id = kgpui::glyph_id(face, c);
        if id <= 0 || id >= face.count || !kgpui::glyph_path(face, id, kgpui::Point { pen, y }, size, path) ||
           !append_glyph(path, data) { return false; }
        pen += kgpui::glyph_advance(face, id) * size / face.units;
    }
    if data.len == 0 { return false; }
    out.append(data[..]);
    return true;
}
