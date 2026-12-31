// Static SVG filters used by extension artwork. Only two bounded alpha
// pipelines are supported. Validate the entire graph before allocating
// an intermediate image, and never resolve an input outside this filter.
namespace icon_filters;

import std;
import math;
import kgpui;
import src.infrastructure.icon_blur;

const EDGE: i64 = icon_blur::EDGE;
const BYTES: i64 = icon_blur::BYTES;

fn pipeline_fits(count: i64, steps: i64) -> bool
    ensures filter_budget: !result || (count >= 0 && count < 24)
    ensures pipeline_length: !result || steps == 4 || steps == 7
    ensures supported: count < 0 || count >= 24 || (steps != 4 && steps != 7) || result
{
    return count >= 0 && count < 24 && (steps == 4 || steps == 7);
}

fn sample_index(x: i64, y: i64) -> i64
    ensures exterior: (x >= 0 && x < EDGE && y >= 0 && y < EDGE) || result == -1
    ensures interior: !(x >= 0 && x < EDGE && y >= 0 && y < EDGE) || result == (y * EDGE + x) * 4 + 3
    ensures alpha_bounds: result == -1 || (result >= 3 && result < BYTES)
{
    if x < 0 || x >= EDGE || y < 0 || y >= EDGE { return -1; }
    return (y * EDGE + x) * 4 + 3;
}

// A transformed circular Gaussian remains separable in raster axes if
// the two rows of the linear transform are orthogonal. Reject shear.
fn gaussian(data: u8[:], amount: const u8[:], m: kgpui::Affine) -> bool {
    let sigma, ok = kgpui::svg_scalar(amount, 0);
    let a = m.a as f64;
    let b = m.b as f64;
    let c = m.c as f64;
    let d = m.d as f64;
    let sx = sqrt(a*a + c*c);
    let sy = sqrt(b*b + d*d);
    if !ok || sigma < 0 || !is_finite(sx) || !is_finite(sy) ||
       sx <= 0 || sy <= 0 || abs(a*b + c*d) > 0.000001 * sx * sy { return false; }
    return icon_blur::apply_axes(data, sx * sigma, sy * sigma);
}

fn result_name(id: const u8[:]) -> bool {
    return id != "" && id != "SourceGraphic" && id != "SourceAlpha" && id != "BackgroundImage" &&
           id != "BackgroundAlpha" && id != "FillPaint" && id != "StrokePaint";
}

fn follows(op: kgpui::SvgTag, prev: kgpui::SvgTag, attrs: const kgpui::SvgAttr[:]) -> bool {
    let input = kgpui::attr(op, attrs, "in");
    return input == "" || (result_name(input) && input == kgpui::attr(prev, attrs, "result"));
}

fn supported_attrs(op: kgpui::SvgTag, attrs: const kgpui::SvgAttr[:]) -> bool {
    let name = op.name;
    for i in op.start..op.start + op.count {
        let k = attrs[i].key;
        if k == "id" || (k == "result" && result_name(attrs[i].value)) { continue; }
        if k == "in" && name != "feFlood" && attrs[i].value.len > 0 { continue; }
        if name == "feFlood" && (k == "flood-color" || k == "flood-opacity") { continue; }
        if name == "feOffset" && (k == "dx" || k == "dy") { continue; }
        if name == "feGaussianBlur" && k == "stdDeviation" { continue; }
        if name == "feColorMatrix" && (k == "values" || (k == "type" && attrs[i].value == "matrix")) { continue; }
        if name == "feComposite" && (k == "operator" || k == "in2") { continue; }
        if name == "feBlend" && (k == "in2" || (k == "mode" && attrs[i].value == "normal")) { continue; }
        return false;
    }
    return true;
}

fn alpha_factor(op: kgpui::SvgTag, attrs: const kgpui::SvgAttr[:]) -> f64, bool {
    var v = [0 as f32; 20];
    if kgpui::numbers(kgpui::attr(op, attrs, "values"), v) != 20 { return 0, false; }
    for i in 20 {
        if !is_finite(v[i]) || v[i] < 0 || (i != 18 && v[i] != 0) { return 0, false; }
    }
    return v[18] as f64, true;
}

struct Shadow {
    dx: f64,
    dy: f64,
    before: f64 = 1,
    after: f64 = 1,
    ink: kgpui::Color,
}

fn offset(shadow: Shadow&, op: kgpui::SvgTag, attrs: const kgpui::SvgAttr[:], m: kgpui::Affine) -> bool {
    let x, a = kgpui::svg_scalar(kgpui::attr(op, attrs, "dx"), 0);
    let y, b = kgpui::svg_scalar(kgpui::attr(op, attrs, "dy"), 0);
    shadow.dx = (m.a as f64) * x + (m.c as f64) * y;
    shadow.dy = (m.b as f64) * x + (m.d as f64) * y;
    return a && b && is_finite(shadow.dx) && is_finite(shadow.dy) &&
           abs(shadow.dx) <= EDGE && abs(shadow.dy) <= EDGE;
}

// Blur SourceAlpha, translate it, then composite a solid flood into it.
fn glow(s: Shadow&, ops: const kgpui::SvgTag[:], attrs: const kgpui::SvgAttr[:], m: kgpui::Affine) -> bool {
    let shape = ["feGaussianBlur", "feOffset", "feFlood", "feComposite"];
    if ops.len != shape.len { return false; }
    for i in shape.len { if ops[i].name != shape[i] { return false; } }
    let shifted = kgpui::attr(ops[1], attrs, "result");
    let color = kgpui::attr(ops[2], attrs, "result");
    if kgpui::attr(ops[0], attrs, "in") != "SourceAlpha" || !follows(ops[1], ops[0], attrs) ||
       !result_name(shifted) || color == shifted || !follows(ops[3], ops[2], attrs) ||
       kgpui::attr(ops[3], attrs, "in2") != shifted || kgpui::attr(ops[3], attrs, "operator") != "in" { return false; }
    let value = kgpui::attr(ops[2], attrs, "flood-color");
    let fill, ok = kgpui::svg_rgba(if value == "" { "black" } else { value }, kgpui::Rgba { .. });
    let opacity, valid = kgpui::svg_scalar(kgpui::attr(ops[2], attrs, "flood-opacity"), 1, true);
    if !ok || value == "currentColor" || !valid || !is_finite(opacity) || opacity < 0 || opacity > 1 { return false; }
    s.ink = fill.ink;
    s.after = (fill.alpha as f64) * opacity;
    return offset(s, ops[1], attrs, m);
}

// A transparent backdrop, hard alpha, translation, blur, alpha attenuation,
// and SourceGraphic over the resulting black shadow. Reject overwritten inputs.
fn drop(s: Shadow&, ops: const kgpui::SvgTag[:], attrs: const kgpui::SvgAttr[:], m: kgpui::Affine) -> bool {
    let shape = ["feFlood", "feColorMatrix", "feOffset", "feGaussianBlur", "feColorMatrix", "feBlend", "feBlend"];
    if ops.len != shape.len { return false; }
    for i in shape.len { if ops[i].name != shape[i] { return false; } }
    let clear = kgpui::attr(ops[0], attrs, "result");
    let shadow = kgpui::attr(ops[5], attrs, "result");
    let color = kgpui::attr(ops[0], attrs, "flood-color");
    if color != "" {
        let _, valid = kgpui::svg_rgba(color, kgpui::Rgba { .. });
        if !valid { return false; }
    }
    if !result_name(clear) || !result_name(shadow) || kgpui::attr(ops[0], attrs, "flood-opacity") != "0" ||
       kgpui::attr(ops[1], attrs, "in") != "SourceAlpha" || kgpui::attr(ops[5], attrs, "in2") != clear ||
       kgpui::attr(ops[6], attrs, "in") != "SourceGraphic" || kgpui::attr(ops[6], attrs, "in2") != shadow { return false; }
    for i in 2..6 {
        if kgpui::attr(ops[i-1], attrs, "result") == clear || !follows(ops[i], ops[i-1], attrs) { return false; }
    }
    let before, a = alpha_factor(ops[1], attrs);
    let after, b = alpha_factor(ops[4], attrs);
    s.before = before;
    s.after = after;
    return a && b && offset(s, ops[2], attrs, m);
}

// Sample a subpixel translation with transparent borders. Saturate the
// first color matrix at each source pixel, before interpolation.
fn translate(src: const u8[:], dst: u8[:], s: Shadow) {
    let x0 = floor(-s.dx) as i64;
    let y0 = floor(-s.dy) as i64;
    let u = -s.dx - x0;
    let v = -s.dy - y0;
    let wx = [1 - u, u];
    let wy = [1 - v, v];
    for y in EDGE {
        for x in EDGE {
            var alpha: f64 = 0;
            for j in 2 {
                for i in 2 {
                    let at = sample_index(x + x0 + i, y + y0 + j);
                    if at >= 0 { alpha += wx[i] * wy[j] * min(255.0, src[at] * s.before); }
                }
            }
            dst[icon_blur::offset(x,y) + 3] = kgpui::svg_channel(alpha);
        }
    }
}

fn apply(data: u8[:], ops: const kgpui::SvgTag[:], attrs: const kgpui::SvgAttr[:], m: kgpui::Affine, count: i64) -> bool {
    if data.len != BYTES || !pipeline_fits(count, ops.len) { return false; }
    for op in ops { if op.parent != ops[0].parent || !supported_attrs(op, attrs) { return false; } }
    let overlay = ops.len == 7;
    var s = Shadow { .. };
    if overlay {
        if !drop(s, ops, attrs, m) { return false; }
    } else if !glow(s, ops, attrs, m) { return false; }
    let amount = kgpui::attr(ops[if overlay { 3 } else { 0 }], attrs, "stdDeviation");
    var layer: u8[>..] = [];
    layer.resize(BYTES, 0);
    if overlay {
        translate(data, layer[..], s);
        if !gaussian(layer[..], amount, m) { return false; }
    } else {
        if !gaussian(data, amount, m) { return false; }
        translate(data, layer[..], s);
    }
    for i in EDGE * EDGE {
        let p = i * 4;
        layer[p] = s.ink.r; layer[p+1] = s.ink.g; layer[p+2] = s.ink.b;
        layer[p+3] = kgpui::svg_channel(layer[p+3] * s.after);
        if overlay {
            let ink = kgpui::Color { data[p], data[p+1], data[p+2] };
            kgpui::composite(layer[..], p, kgpui::SvgBrush { ink: ink, .. }, (data[p+3] as f64) / 255);
        }
    }
    for i in BYTES { data[i] = layer[i]; }
    return true;
}
