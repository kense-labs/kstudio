// Rasterize strokes in the original user coordinate system. A circle swept
// along a segment can become a tilted ellipse after an SVG transform.
namespace icon_stroke;

import std;
import math;
import kgpui;

const EDGE: i64 = 64;
const MAX_CELLS: i64 = 262144;

fn path_fits(points: i64) -> bool
    ensures outline_limit: !result || (points > 0 && points <= 16384)
    ensures outline_allowed: !(points > 0 && points <= 16384) || result
{
    return points > 0 && points <= 16384;
}

// Limit the combined work over every affected subpath, including masks.
// Each tested pixel needs at most 16 inverse transforms.
fn charge(used: i64, cells: i64) -> i64
    ensures stroke_budget: result == -1 || (result >= 0 && result <= MAX_CELLS)
    ensures charge_exact: result < 0 || (used >= 0 && cells >= 0 && result == used + cells)
    ensures charge_accept: !(used >= 0 && used <= MAX_CELLS && cells >= 0 && cells <= MAX_CELLS - used) || result >= 0
{
    if used < 0 || used > MAX_CELLS || cells < 0 || cells > MAX_CELLS - used { return -1; }
    return used + cells;
}

fn slot(x: i64, y: i64) -> i64
    requires pixel: x >= 0 && y >= 0 && x < EDGE && y < EDGE
    ensures mask_index: result >= 0 && result < EDGE * EDGE
    ensures pixel_location: result == y * EDGE + x
{
    return y * EDGE + x;
}

fn inverse(m: kgpui::Affine, inv: kgpui::Affine&) -> bool {
    let det = (m.a as f64) * m.d - (m.b as f64) * m.c;
    if !is_finite(det) || det == 0 { return false; }
    inv = kgpui::Affine { (m.d / det) as! f32, (-m.b / det) as! f32, (-m.c / det) as! f32, (m.a / det) as! f32,
        (((m.c as f64) * m.f - (m.d as f64) * m.e) / det) as! f32,
        (((m.b as f64) * m.e - (m.a as f64) * m.f) / det) as! f32 };
    for v in [inv.a, inv.b, inv.c, inv.d, inv.e, inv.f] { if !is_finite(v) { return false; } }
    return true;
}

fn cover(path: kgpui::SvgPath&, mask: kgpui::StrokeMask&, m: kgpui::Affine, radius: f32, used: i64&) -> bool {
    var inv = kgpui::Affine { .. };
    if !inverse(m, inv) || path.starts.len == 0 { return false; }
    if mask.width != EDGE || mask.height != EDGE || mask.bits.len != EDGE * EDGE { return false; }
    let rx = radius * sqrt(m.a * m.a + m.c * m.c);
    let ry = radius * sqrt(m.b * m.b + m.d * m.d);
    if !is_finite(rx) || !is_finite(ry) { return false; }
    for i in mask.bits.len { mask.bits[i] = 0; }
    for sub in path.starts.len {
        let start = path.starts[sub];
        let end = if sub + 1 == path.starts.len { path.points.len } else { path.starts[sub + 1] };
        if start < 0 || end > path.points.len || end - start < 2 { return false; }
        for i in start + 1..end {
            let a = path.points[i - 1];
            let b = path.points[i];
            let p = kgpui::map_point(m, a);
            let q = kgpui::map_point(m, b);
            if !kgpui::finite_point(p) || !kgpui::finite_point(q) { return false; }
            let left = floor(clamp(min(p.x, q.x) - rx, 0.0, EDGE)) as i64;
            let right = ceil(clamp(max(p.x, q.x) + rx, 0.0, EDGE)) as i64;
            let top = floor(clamp(min(p.y, q.y) - ry, 0.0, EDGE)) as i64;
            let bottom = ceil(clamp(max(p.y, q.y) + ry, 0.0, EDGE)) as i64;
            if left < 0 || top < 0 || right > EDGE || bottom > EDGE { return false; }
            let next = charge(used, (right - left) * (bottom - top));
            if next < 0 { return false; }
            used = next;
            for y in top..bottom {
                for x in left..right {
                    let j = slot(x, y);
                    var bits = mask.bits[j];
                    if bits == 65535 { continue; }
                    // Coverage is a union. A join must never be darkened twice.
                    for sample in 16 {
                        let bit = (1 as u32) << sample;
                        if (bits & bit) != 0 { continue; }
                        let point = kgpui::Point { x + (sample % 4 + 0.5) * 0.25, y + (sample / 4 + 0.5) * 0.25 };
                        let local = kgpui::map_point(inv, point);
                        if !kgpui::finite_point(local) { return false; }
                        if kgpui::near_segment(local, a, b, radius) { bits |= bit; }
                    }
                    mask.bits[j] = bits;
                }
            }
        }
    }
    return true;
}

fn paint(path: kgpui::SvgPath&, mask: kgpui::StrokeMask&, dst: u8[:], style: kgpui::SvgStyle, tag: kgpui::SvgTag,
         attrs: const kgpui::SvgAttr[:], gradients: const kgpui::SvgGradient[:], stops: const kgpui::SvgStop[:], used: i64&) -> bool {
    let m = style.matrix;
    let sx = sqrt(m.a * m.a + m.b * m.b);
    let sy = sqrt(m.c * m.c + m.d * m.d);
    let scale = max(sx, sy);
    if scale <= 0 || !is_finite(scale) { return false; }
    if style.stroke.alpha <= 0 || style.stroke_alpha <= 0 || style.width <= 0 ||
       (abs(sx - sy) <= scale * 0.0001 && abs(m.a * m.c + m.b * m.d) <= scale * scale * 0.0001) {
        return kgpui::paint_shape(path, mask, dst, style, tag, attrs, gradients, stops, []);
    }
    if !kgpui::shape_path(path, tag, attrs, 0.075 / scale) || !path_fits(path.points.len) { return false; }
    let box = kgpui::bounds_of(path);
    if style.fill.alpha > 0 && style.fill_alpha > 0 {
        // Fill and stroke use the same flattened contours. Only the fill
        // needs a copy in device coordinates.
        var outline = kgpui::SvgPath { .. };
        outline.points.append(path.points[..]);
        outline.starts.append(path.starts[..]);
        for i in mask.bits.len { mask.bits[i] = 0; }
        if !kgpui::apply_transform(outline, m) || !kgpui::fill_svg(mask, outline, style.rule) ||
           !kgpui::composite_mask(mask, dst, style.fill, style.fill_alpha, m, box, gradients, stops, []) { return false; }
    }
    if !cover(path, mask, m, style.width / 2, used) { return false; }
    return kgpui::composite_mask(mask, dst, style.stroke, style.stroke_alpha, m, box, gradients, stops, []);
}
