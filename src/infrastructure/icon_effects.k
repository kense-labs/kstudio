// Composite static file icon effects that cannot be expressed by a single
// KGPUI brush. Geometry, coverage, color stops and blending all use KGPUI.
namespace icon_effects;

import std;
import math;
import kgpui;
import src.infrastructure.icon_stroke;
import src.infrastructure.icon_filters;

const EDGE: i64 = 64;
const BYTES: i64 = EDGE * EDGE * 4;

enum Spread { Pad, Reflect, Repeat }

struct GradientOptions {
    center: kgpui::Point,
    radius: f32 = -1,
    spread: Spread = Spread.Pad,
}

root struct Drawing {
    tags: kgpui::SvgTag[>..<],
    attrs: kgpui::SvgAttr[>..<],
    gradients: kgpui::SvgGradient[>..<],
    stops: kgpui::SvgStop[>..<],
    options: GradientOptions[>..],
    view: kgpui::Rect,
    visits: i64,
    stroke_cells: i64,
    filters: i64,
    active_masks: i64[..24],
}

fn layers_fit(available: i64, isolated: bool, masked: bool) -> bool
    ensures layer_capacity: !result || !isolated || available >= BYTES
    ensures mask_capacity: !result || !masked || (isolated && available >= 2 * BYTES)
    ensures sufficient: !(available >= 0 && (!isolated || available >= BYTES) && (!masked || (isolated && available >= 2 * BYTES))) || result
{
    if masked { return isolated && available >= 2 * BYTES; }
    if isolated { return available >= BYTES; }
    return available >= 0;
}

fn can_visit(depth: i64, visits: i64) -> bool
    ensures nesting: !result || (depth >= 0 && depth < 24)
    ensures traversal: !result || (visits >= 0 && visits < 768)
    ensures permitted: !(depth >= 0 && depth < 24 && visits >= 0 && visits < 768) || result
{
    return depth >= 0 && depth < 24 && visits >= 0 && visits < 768;
}

fn viewport(doc: Drawing&, matrix: kgpui::Affine&) -> bool {
    let root = doc.tags[0];
    let spec = kgpui::attr(root, doc.attrs[..], "viewBox");
    var v = [0 as f32; 4];
    if spec.len == 0 {
        let w, a = kgpui::svg_scalar(kgpui::attr(root, doc.attrs[..], "width"), EDGE);
        let h, b = kgpui::svg_scalar(kgpui::attr(root, doc.attrs[..], "height"), EDGE);
        if !a || !b { return false; }
        v[2] = w; v[3] = h;
    } else if kgpui::numbers(spec, v) != 4 { return false; }
    if v[2] <= 0 || v[3] <= 0 { return false; }
    doc.view = kgpui::Rect { v[0], v[1], v[2], v[3] };
    let ratio = kgpui::attr(root, doc.attrs[..], "preserveAspectRatio");
    var sx: f32 = EDGE / v[2];
    var sy: f32 = EDGE / v[3];
    if ratio != "none" {
        if ratio != "" && ratio != "xMidYMid" && ratio != "xMidYMid meet" { return false; }
        sx = min(sx, sy); sy = sx;
    }
    matrix = kgpui::Affine { sx, 0, 0, sy, EDGE / 2 - sx * (v[0] + v[2] / 2), EDGE / 2 - sy * (v[1] + v[3] / 2) };
    return is_finite(sx) && is_finite(sy) && is_finite(matrix.e) && is_finite(matrix.f);
}

fn coordinate(raw: const u8[:], fallback: f32, offset: f32, size: f32, relative: bool) -> f32, bool {
    let value, ok = kgpui::svg_scalar(raw, fallback, true);
    if relative && (raw.len == 0 || ends_with(raw, "%")) { return offset + value * size, ok; }
    return value, ok;
}

// Register radial stops with KGPUI using its gradient collector. Only this
// temporary tag table is retagged; references keep their original index.
fn prepare_paints(doc: Drawing&) -> bool {
    var table: kgpui::SvgTag[>..<] = [];
    table.append(doc.tags[..]);
    for i in table.len {
        let tag = table[i];
        if tag.name != "radialGradient" && tag.name != "linearGradient" { continue; }
        let spread = kgpui::attr(tag, doc.attrs[..], "spreadMethod");
        var options = GradientOptions { .. };
        if spread == "reflect" { options.spread = Spread.Reflect; }
        else if spread == "repeat" { options.spread = Spread.Repeat; }
        else if spread != "" && spread != "pad" { return false; }
        if tag.name == "radialGradient" {
            let user = kgpui::attr(tag, doc.attrs[..], "gradientUnits") == "userSpaceOnUse";
            let v = doc.view;
            let diagonal = sqrt((v.w * v.w + v.h * v.h) * 0.5);
            let x, a = coordinate(kgpui::attr(tag, doc.attrs[..], "cx"), 0.5, v.x, v.w, user);
            let y, b = coordinate(kgpui::attr(tag, doc.attrs[..], "cy"), 0.5, v.y, v.h, user);
            let r, c = coordinate(kgpui::attr(tag, doc.attrs[..], "r"), 0.5, 0, diagonal, user);
            if !a || !b || !c || r < 0 || kgpui::attr(tag, doc.attrs[..], "fx") != "" ||
               kgpui::attr(tag, doc.attrs[..], "fy") != "" || kgpui::attr(tag, doc.attrs[..], "fr") != "" { return false; }
            options.center = kgpui::Point { x, y };
            options.radius = r;
            table[i].name = "linearGradient";
        }
        doc.options.push(options);
    }
    return kgpui::collect_gradients(table[..], doc.attrs[..], kgpui::Color { .. }, doc.view, doc.gradients, doc.stops) &&
           doc.gradients.len == doc.options.len;
}

fn needs_sampling(doc: Drawing&, brush: kgpui::SvgBrush) -> bool {
    if brush.gradient < 0 { return false; }
    let options = doc.options[brush.gradient];
    return options.radius >= 0 || options.spread != Spread.Pad;
}

// Wrap before interpolating stops. Floor also maps negative positions on
// the start side of a linear gradient into the same periodic interval.
fn spread_position(t: f64, spread: Spread) -> f64 {
    if spread == Spread.Repeat { return t - floor(t); }
    if spread == Spread.Reflect {
        let phase = t - 2 * floor(t / 2);
        return if phase > 1 { 2 - phase } else { phase };
    }
    return t;
}

fn project(p: kgpui::Projection, x: f64, y: f64) -> f64 {
    return p.x * x + p.y * y + p.offset;
}

// Two inverse projections map a sample back to the unit circle, preserving
// elliptical, skewed and rotated gradients. Get subpixel coverage separately.
fn paint(doc: Drawing&, mask: kgpui::StrokeMask&, index: i64, style: kgpui::SvgStyle, dst: u8[:]) -> bool {
    let tag = doc.tags[index];
    var path = kgpui::SvgPath { .. };
    let fill = needs_sampling(doc, style.fill);
    let stroke = needs_sampling(doc, style.stroke);
    if !fill && !stroke {
        return icon_stroke::paint(path, mask, dst, style, tag, doc.attrs[..], doc.gradients[..], doc.stops[..], doc.stroke_cells);
    }
    for pass in 2 {
        var s = style;
        let brush = if pass == 0 { s.fill } else { s.stroke };
        if brush.alpha == 0 { continue; }
        if pass == 0 { s.stroke.alpha = 0; } else { s.fill.alpha = 0; }
        if !needs_sampling(doc, brush) {
            if !icon_stroke::paint(path, mask, dst, s, tag, doc.attrs[..], doc.gradients[..], doc.stops[..], doc.stroke_cells) { return false; }
            continue;
        }
        let options = doc.options[brush.gradient];
        var g = doc.gradients[brush.gradient];
        var box = kgpui::Rect { .. };
        if !g.units {
            let bounds, ok = kgpui::object_box(doc.tags[..], doc.attrs[..], index, kgpui::shape_scale(s.matrix));
            if !ok { return false; }
            box = bounds;
        }
        let radial = options.radius >= 0;
        if radial {
            g.a = options.center;
            g.b = kgpui::Point { g.a.x + options.radius, g.a.y };
        }
        let solid = g.a.x == g.b.x && g.a.y == g.b.y;
        let px, x_ok = kgpui::projection(g, s.matrix, box);
        if !x_ok { return false; }
        var py = kgpui::Projection { .. };
        if radial {
            g.b = kgpui::Point { g.a.x, g.a.y + options.radius };
            let second, y_ok = kgpui::projection(g, s.matrix, box);
            if !y_ok { return false; }
            py = second;
        }
        var coverage: u8[>..] = [];
        coverage.resize(BYTES, 0);
        if pass == 0 { s.fill.gradient = -1; } else { s.stroke.gradient = -1; }
        if !icon_stroke::paint(path, mask, coverage[..], s, tag, doc.attrs[..], doc.gradients[..], doc.stops[..], doc.stroke_cells) { return false; }
        for p in EDGE * EDGE {
            let alpha = coverage[4 * p + 3];
            if alpha == 0 { continue; }
            let x: f64 = p % EDGE + 0.5;
            let y: f64 = p / EDGE + 0.5;
            let u = project(px, x, y);
            var t = u;
            if radial {
                let v = project(py, x, y);
                t = sqrt(u * u + v * v);
            }
            if !is_finite(t) { return false; }
            let color = kgpui::color_at(doc.stops[g.start..g.end], if solid { 1.0 } else { spread_position(t, options.spread) });
            kgpui::composite(dst, 4 * p, color, (alpha as f64) / 255);
        }
    }
    return true;
}

fn effect(doc: Drawing&, reference: const u8[:], name: const u8[:]) -> i64 {
    if reference == "" || reference == "none" { return -1; }
    if reference.len < 7 || !starts_with(reference, "url(#") || !ends_with(reference, ")") { return -2; }
    let id = kgpui::svg_target(doc.tags[..], doc.attrs[..], reference[4..reference.len - 1]);
    if id < 0 || doc.tags[id].name != name { return -2; }
    return id;
}

// Apply the declared filter or mask region in the target's coordinate space.
// Only the region uses bounding-box units. Mask content is in user space.
fn crop(doc: Drawing&, target: i64, def: kgpui::SvgTag, matrix: kgpui::Affine, data: u8[:]) -> bool {
    let key = if def.name == "mask" { "maskUnits" } else { "filterUnits" };
    let units = kgpui::attr(def, doc.attrs[..], key);
    let user = units == "userSpaceOnUse";
    if !user && units != "" && units != "objectBoundingBox" { return false; }
    var m = matrix;
    if !user {
        let box, ok = kgpui::object_box(doc.tags[..], doc.attrs[..], target, kgpui::shape_scale(matrix));
        if !ok || box.w <= 0 || box.h <= 0 { return false; }
        m = kgpui::compose_matrix(m, kgpui::Affine { box.w, 0, 0, box.h, box.x, box.y });
    }
    let v = doc.view;
    let x, a = coordinate(kgpui::attr(def, doc.attrs[..], "x"), -0.1, v.x, v.w, user);
    let y, b = coordinate(kgpui::attr(def, doc.attrs[..], "y"), -0.1, v.y, v.h, user);
    let w, c = coordinate(kgpui::attr(def, doc.attrs[..], "width"), 1.2, 0, v.w, user);
    let h, d = coordinate(kgpui::attr(def, doc.attrs[..], "height"), 1.2, 0, v.h, user);
    let det = (m.a as f64) * m.d - (m.b as f64) * m.c;
    if !a || !b || !c || !d || w <= 0 || h <= 0 || !is_finite(det) || det == 0 { return false; }
    for i in EDGE * EDGE {
        let dx: f64 = (i % EDGE + 0.5) - m.e;
        let dy: f64 = (i / EDGE + 0.5) - m.f;
        let u = (dx * m.d - dy * m.c) / det;
        let vpos = (dy * m.a - dx * m.b) / det;
        if u < x || u >= x + w || vpos < y || vpos >= y + h { data[4 * i + 3] = 0; }
    }
    return true;
}

fn filter_fits(count: i64, elements: i64) -> bool
    ensures filter_limit: !result || (count >= 0 && count < 24)
    ensures simple_blur: !result || elements == 1
    ensures supported: count < 0 || count >= 24 || elements != 1 || result
{
    return count >= 0 && count < 24 && elements == 1;
}

// A transparent flood blended behind SourceGraphic is the identity. Some
// exporters include these two operations before every Gaussian blur.
fn neutral_background(doc: Drawing&, index: i64) -> bool {
    let flood = doc.tags[index];
    let blend = doc.tags[index + 1];
    let id = kgpui::attr(flood, doc.attrs[..], "result");
    let mode = kgpui::attr(blend, doc.attrs[..], "mode");
    return flood.name == "feFlood" && blend.name == "feBlend" && flood.end == index + 1 &&
           blend.end == index + 2 && id != "" && kgpui::attr(flood, doc.attrs[..], "flood-opacity") == "0" &&
           kgpui::attr(blend, doc.attrs[..], "in") == "SourceGraphic" && kgpui::attr(blend, doc.attrs[..], "in2") == id &&
           (mode == "" || mode == "normal");
}

fn blur(doc: Drawing&, target: i64, value: const u8[:], matrix: kgpui::Affine, data: u8[:]) -> bool {
    let inline = value.len > 8 && starts_with(value, "blur(") && ends_with(value, "px)");
    let index = effect(doc, value, "filter");
    var first = index + 1;
    if inline {
        if !filter_fits(doc.filters, 1) { return false; }
    } else {
        if index < 0 { return false; }
        let region = doc.tags[index];
        let units = kgpui::attr(region, doc.attrs[..], "primitiveUnits");
        if units != "" && units != "userSpaceOnUse" { return false; }
        if icon_filters::pipeline_fits(doc.filters, region.end - first) {
            if !icon_filters::apply(data, doc.tags[first..region.end], doc.attrs[..], matrix, doc.filters) { return false; }
            doc.filters += 1;
            return crop(doc, target, region, matrix, data);
        }
        if region.end == first + 3 && neutral_background(doc, first) { first += 2; }
        if !filter_fits(doc.filters, region.end - first) { return false; }
        let op = doc.tags[first];
        let input = kgpui::attr(op, doc.attrs[..], "in");
        if op.name != "feGaussianBlur" || (input != "" && input != "SourceGraphic") ||
           kgpui::attr(op, doc.attrs[..], "edgeMode") != "" { return false; }
    }
    let amount = if inline { value[5..value.len - 3] } else { kgpui::attr(doc.tags[first], doc.attrs[..], "stdDeviation") };
    doc.filters += 1;
    return icon_filters::gaussian(data, amount, matrix) && (inline || crop(doc, target, doc.tags[index], matrix, data));
}

enum Blend { Normal, Multiply, Screen, Dodge, Color, Invalid }

fn blend_mode(mode: const u8[:]) -> Blend {
    if mode == "" || mode == "normal" { return Blend.Normal; }
    if mode == "multiply" { return Blend.Multiply; }
    if mode == "screen" { return Blend.Screen; }
    if mode == "color-dodge" { return Blend.Dodge; }
    if mode == "color" { return Blend.Color; }
    return Blend.Invalid;
}

// Clamp the denominator to the numerator for colors that saturate at white.
// The positive lower bound keeps black over white at zero, without 0/0.
fn dodge_denominator(back: i64, front: i64) -> i64
    requires channels: back >= 0 && back <= 255 && front >= 0 && front <= 255
    ensures positive: result >= 1 && result <= 255
    ensures saturated: back == 0 || back + front < 255 || result == back
    ensures unsaturated: back + front >= 255 || result == 255 - front
    ensures bounded: result >= back
{
    if back == 0 && front == 255 { return 1; }
    if back >= 255 - front { return back; }
    return 255 - front;
}

// Compositing's non-separable Color uses different coefficients from
// SVG luminance masks. Keep hundredths of a channel until gamut clipping.
fn color_luminosity(r: i64, g: i64, b: i64) -> i64
    requires channels: r >= 0 && r <= 255 && g >= 0 && g <= 255 && b >= 0 && b <= 255
    ensures color_range: result >= 0 && result <= 25500
    ensures gray: r != g || g != b || result == 100 * r
    ensures weights: result == 30 * r + 59 * g + 11 * b
{
    return 30 * r + 59 * g + 11 * b;
}

fn mix_channel(front: u8, blended: f64, alpha: u8) -> u8 {
    return kgpui::svg_channel(front + (blended - front) * alpha / 255);
}

fn blend_channel(back: u8, front: u8, alpha: u8, mode: Blend) -> u8 {
    if mode == Blend.Dodge {
        return mix_channel(front, (back as f64) * 255 / dodge_denominator(back, front), alpha);
    }
    let product = (back as f64) * front / 255;
    let blended = if mode == Blend.Multiply { product } else { (back as f64) + front - product };
    return mix_channel(front, blended, alpha);
}

fn blend_ink(back: kgpui::Color, front: kgpui::Color, alpha: u8, mode: Blend) -> kgpui::Color {
    if alpha == 0 || mode == Blend.Normal { return front; }
    if mode != Blend.Color {
        return kgpui::Color {
            blend_channel(back.r, front.r, alpha, mode),
            blend_channel(back.g, front.g, alpha, mode),
            blend_channel(back.b, front.b, alpha, mode)
        };
    }
    // SetLum followed by ClipColor scales all channels about the same
    // luminosity. Since the initial span is <= 255 only one end can clip.
    let target = color_luminosity(back.r, back.g, back.b);
    let origin = color_luminosity(front.r, front.g, front.b);
    let low = origin - 100 * (min(front.r, min(front.g, front.b)) as i64);
    let high = 100 * (max(front.r, max(front.g, front.b)) as i64) - origin;
    var scale: f64 = 1;
    if low > target { scale = (target as f64) / low; }
    else if high > 25500 - target { scale = ((25500 - target) as f64) / high; }
    return kgpui::Color {
        mix_channel(front.r, (target + (100 * (front.r as i64) - origin) * scale) / 100, alpha),
        mix_channel(front.g, (target + (100 * (front.g as i64) - origin) * scale) / 100, alpha),
        mix_channel(front.b, (target + (100 * (front.b as i64) - origin) * scale) / 100, alpha)
    };
}

// Scale coefficients by 10000 before summation so an opaque white
// mask remains exactly 1.0 even at a half-integer rounding boundary.
fn luminance_weight(r: i64, g: i64, b: i64) -> i64
    requires channel_range: r >= 0 && r <= 255 && g >= 0 && g <= 255 && b >= 0 && b <= 255
    ensures luma_range: result >= 0 && result <= 2550000
    ensures neutral_gray: r != g || g != b || result == r * 10000
    ensures coefficients: result == r * 2126 + g * 7152 + b * 722
{
    return r * 2126 + g * 7152 + b * 722;
}

fn composite(dst: u8[:], src: const u8[:], alpha: f32, clips: const u32[:], matte: const u8[:], luminance: bool, mode: Blend) {
    for p in EDGE * EDGE {
        let i = p * 4;
        if src[i + 3] == 0 { continue; }
        var amount: f64 = (alpha as f64) * src[i + 3] / 255;
        if clips.len > 0 { amount *= popcount(clips[p]) / 16.0; }
        if matte.len > 0 {
            amount *= (matte[i + 3] as f64) / 255;
            if luminance { amount *= (luminance_weight(matte[i], matte[i + 1], matte[i + 2]) as f64) / 2550000; }
        }
        let front = kgpui::Color { src[i], src[i + 1], src[i + 2] };
        let ink = blend_ink(kgpui::Color { dst[i], dst[i + 1], dst[i + 2] }, front, dst[i + 3], mode);
        kgpui::composite(dst, i, kgpui::SvgBrush { ink: ink, .. }, amount);
    }
}

// Recursion follows direct children or one mask reference. Bound cumulative
// visits as well as depth, so reusing a mask cannot expand work indefinitely.
recursive fn draw(doc: Drawing&, mask: kgpui::StrokeMask&, index: i64, parent: kgpui::SvgStyle, dst: u8[:], scratch: u8[:], depth: i64, matte_root: bool) -> bool {
    if !can_visit(depth, doc.visits) { return false; }
    doc.visits += 1;
    let tag = doc.tags[index];
    let name = tag.name;
    if name == "defs" || name == "title" || name == "desc" || name == "clipPath" || name == "filter" ||
       name == "linearGradient" || name == "radialGradient" || (name == "mask" && !matte_root) ||
       kgpui::attr(tag, doc.attrs[..], "display") == "none" { return true; }
    var s = parent;
    if !kgpui::presentation(s, tag, doc.attrs[..], doc.gradients[..]) { return false; }
    let opacity, ok = kgpui::svg_scalar(kgpui::attr(tag, doc.attrs[..], "opacity"), 1, true);
    let clip = kgpui::attr(tag, doc.attrs[..], "clip-path");
    let clipped = clip != "" && clip != "none";
    let filter = kgpui::attr(tag, doc.attrs[..], "filter");
    let filtered = filter != "" && filter != "none";
    let mode = blend_mode(kgpui::attr(tag, doc.attrs[..], "mix-blend-mode"));
    let group = kgpui::attr(tag, doc.attrs[..], "isolation");
    if mode == Blend.Invalid { return false; }
    if group != "" && group != "auto" && group != "isolate" { return false; }
    let mask_id = effect(doc, kgpui::attr(tag, doc.attrs[..], "mask"), "mask");
    if !ok || mask_id == -2 { return false; }
    let isolate = opacity < 1 || clipped || mask_id >= 0 || filtered || mode != Blend.Normal || group == "isolate";
    let size = if isolate { BYTES } else { 0 };
    if !layers_fit(scratch.len, isolate, mask_id >= 0) { return false; }
    let pixels = if isolate { scratch[..size] } else { dst };
    if isolate { for i in size { pixels[i] = 0; } }
    if name == "svg" || name == "g" || matte_root {
        var child = index + 1;
        while child < tag.end {
            if !draw(doc, mask, child, s, pixels, scratch[size..], depth + 1, false) { return false; }
            child = doc.tags[child].end;
        }
    } else if !paint(doc, mask, index, s, pixels) { return false; }
    if !isolate { return true; }
    if filtered && !blur(doc, index, filter, s.matrix, pixels) { return false; }
    let extra = if mask_id >= 0 { BYTES } else { 0 };
    let matte = scratch[size..size + extra];
    var luminance = true;
    if mask_id >= 0 {
        for active in doc.active_masks { if active == mask_id { return false; } }
        if doc.active_masks.len >= 24 { return false; }
        doc.active_masks.push(mask_id);
        let def = doc.tags[mask_id];
        let kind = kgpui::attr(def, doc.attrs[..], "mask-type");
        let units = kgpui::attr(def, doc.attrs[..], "maskContentUnits");
        if (kind != "" && kind != "alpha" && kind != "luminance") || (units != "" && units != "userSpaceOnUse") { return false; }
        luminance = kind != "alpha";
        for i in extra { matte[i] = 0; }
        let base = kgpui::SvgStyle { matrix: s.matrix, .. };
        if !draw(doc, mask, mask_id, base, matte, scratch[size + extra..], depth + 1, true) || !crop(doc, index, def, s.matrix, matte[..]) { return false; }
        let _ = doc.active_masks.pop();
    }
    var clips: u32[>..<] = [];
    if clipped && !kgpui::push_clip(mask, doc.tags[..], doc.attrs[..], index, s.matrix, clips) { return false; }
    composite(dst, pixels, clamp(opacity, 0.0, 1.0), clips[..], matte[..], luminance, mode);
    return true;
}

fn render(xml: const u8[:], rgba: u8[>..<]&) -> bool {
    var doc = Drawing { .. };
    var matrix = kgpui::Affine { .. };
    var mask = kgpui::StrokeMask { .. };
    if !kgpui::svg_tokens(xml, doc.tags, doc.attrs) || doc.tags.len > 512 ||
       !viewport(doc, matrix) || !prepare_paints(doc) || !kgpui::reset(mask, EDGE, EDGE) { return false; }
    var data: u8[>..] = [];
    data.resize(BYTES, 0);
    var layers: u8[>..] = [];
    layers.resize(min(24, doc.tags.len) * BYTES, 0);
    if !draw(doc, mask, 0, kgpui::SvgStyle { matrix: matrix, .. }, data[..], layers[..], 0, false) { return false; }
    rgba.clear();
    rgba.append(data[..]);
    return true;
}
