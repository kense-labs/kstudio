// Extension fonts are data only. Use the KGPUI outline parser and a local
// mask instead of registering a font with the host or running hint programs.
namespace icon_glyph;

import std;
import math;
import kgpui;

fn request_fits(bytes: i64, code: i64, percent: i64) -> bool
    ensures font_length: !result || (bytes >= 12 && bytes <= 4194304)
    ensures glyph_scalar: !result || (code > 0 && code <= 1114111 && (code < 55296 || code > 57343))
    ensures glyph_percent: !result || (percent >= 25 && percent <= 400)
    ensures glyph_request: !(bytes >= 12 && bytes <= 4194304 && code > 0 && code <= 1114111 &&
                             (code < 55296 || code > 57343) && percent >= 25 && percent <= 400) || result
{
    return bytes >= 12 && bytes <= 4194304 && code > 0 && code <= 1114111 &&
           (code < 55296 || code > 57343) && percent >= 25 && percent <= 400;
}

fn table_fits(start: i64, length: i64, directory: i64, bytes: i64) -> bool
    ensures glyph_table_start: !result || (directory >= 12 && start >= directory)
    ensures glyph_table_end: !result || (length > 0 && start + length <= bytes && bytes <= 4194304)
    ensures glyph_table_accept: !(directory >= 12 && start >= directory && start <= bytes &&
                                  bytes <= 4194304 && length > 0 && length <= bytes - start) || result
{
    return directory >= 12 && start >= directory && start <= bytes &&
           bytes <= 4194304 && length > 0 && length <= bytes - start;
}

// Accept a single sfnt with sorted, unique table tags. The table payloads
// may occur in any order but must not alias the directory or each other.
fn valid_directory(font: const u8[:]) -> bool {
    if font.len < 12 || (kgpui::tt32(font, 0) != 65536 && font[..4] != "true") { return false; }
    let count = kgpui::tt16(font, 4);
    let end = 12 + 16 * count;
    if count < 1 || count > 128 || end > font.len { return false; }
    for i in count {
        let pos = 12 + 16 * i;
        if i > 0 && kgpui::tt32(font, pos - 16) >= kgpui::tt32(font, pos) { return false; }
        let start = kgpui::tt32(font, pos + 8);
        let length = kgpui::tt32(font, pos + 12);
        if start % 4 != 0 || !table_fits(start, length, end, font.len) { return false; }
        for j in i {
            let other = kgpui::tt32(font, 20 + 16 * j);
            if other < start + length && other + kgpui::tt32(font, 24 + 16 * j) > start { return false; }
        }
    }
    return true;
}

fn outline_fits(points: i64, contours: i64, components: i64) -> bool
    ensures glyph_points: !result || (points > 0 && points <= 8192)
    ensures glyph_contours: !result || (contours > 0 && contours <= points && contours <= 512)
    ensures glyph_components: !result || (components > 0 && components <= 64)
    ensures glyph_outline_accept: !(points > 0 && points <= 8192 && contours > 0 && contours <= points &&
                                   contours <= 512 && components > 0 && components <= 64) || result
{
    return points > 0 && points <= 8192 && contours > 0 && contours <= points &&
           contours <= 512 && components > 0 && components <= 64;
}

// KGPUI bounds the decoder itself (depth 16, 256 components, 65536
// points). Check the expanded composite before flattening its curves.
fn safe_outline(face: kgpui::TrueTypeFace, id: i64) -> bool {
    var outline = kgpui::GlyphOutline { .. };
    if !kgpui::tt_outline(face, outline, id, 0) ||
       !outline_fits(outline.points.len, outline.ends.len, outline.components) { return false; }
    for p in outline.points {
        if !kgpui::finite_point(p) || abs(p.x) > 4 * face.units || abs(p.y) > 4 * face.units { return false; }
    }
    return true;
}

fn render(font: const u8[:], code: i64, percent: i64, out: u8[>..]&) -> bool {
    out.clear();
    if !request_fits(font.len, code, percent) || !valid_directory(font) { return false; }
    let face, ok = kgpui::truetype(font);
    if !ok { return false; }
    let id = kgpui::glyph_id(face, code);
    if id <= 0 || id >= face.count || !safe_outline(face, id) { return false; }

    // Four samples per logical pixel along each axis in the 16px icon slot.
    // Honor the theme's scale relative to a 12px label. Recenter visible ink
    // and shrink oversized artwork uniformly rather than clipping its edges.
    let size: f32 = 48.0 * percent / 100.0;
    var path = kgpui::SvgPath { .. };
    if !kgpui::glyph_path(face, id, kgpui::Point { .. }, size, path) ||
       path.points.len < 3 || path.points.len > 16384 { return false; }
    let box = kgpui::bounds_of(path);
    if !(box.w > 0 && box.h > 0) { return false; }
    let scale: f32 = min(1.0, 62.0 / max(box.w, box.h));
    let move = kgpui::Affine { a: scale, d: scale, e: 32 - (box.x + box.w / 2) * scale,
                              f: 32 - (box.y + box.h / 2) * scale, .. };
    var mask = kgpui::StrokeMask { .. };
    if !kgpui::apply_transform(path, move) || !kgpui::reset(mask, 64, 64) || !kgpui::fill_svg(mask, path) { return false; }
    for bits in mask.bits {
        if bits == 0 { continue; }
        kgpui::tint(mask, kgpui::Color { 255, 255, 255 });
        out.append(mask.rgba[..]);
        return true;
    }
    return false;
}
