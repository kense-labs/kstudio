// Normalize SVG presentation attributes used by file icon packs. Reuse
// KGPUI's tokenizer, never evaluate CSS, load URLs or modify the extension.
namespace icon_svg;

import std;
import kgpui;
import math;
import src.infrastructure.icon_markup;
import src.infrastructure.icon_labels;

fn presentation(key: const u8[:]) -> bool {
    return key == "fill" || key == "fill-opacity" || key == "fill-rule" || key == "color" ||
           key == "opacity" || key == "stroke" || key == "stroke-width" || key == "stroke-opacity" ||
           key == "stroke-linecap" || key == "stroke-linejoin" || key == "stroke-miterlimit" ||
           key == "stop-color" || key == "stop-opacity" || key == "clip-path" || key == "clip-rule" ||
           key == "display" || key == "mask" || key == "mask-type" || key == "filter" ||
           key == "stroke-dasharray" || key == "mix-blend-mode" || key == "isolation";
}

// SVG user units and CSS pixels have the same size. Do not remove the
// suffix from IDs, transforms, percentages or arbitrary attribute text.
fn scalar_length(key: const u8[:]) -> bool {
    return key == "stroke-width" || key == "width" || key == "height" || key == "x" || key == "y" ||
           key == "r" || key == "rx" || key == "ry" || key == "cx" || key == "cy" ||
           key == "x1" || key == "y1" || key == "x2" || key == "y2";
}

fn paint_color(value: const u8[:]) -> const u8[:] {
    if value == "gray" || value == "grey" { return "#808080"; }
    if value == "silver" { return "#c0c0c0"; }
    if value == "navy" { return "#000080"; }
    if value == "lime" { return "#00ff00"; }
    if value == "azure" { return "#f0ffff"; }
    if value == "yellow" { return "#ffff00"; }
    if value == "orange" { return "#ffa500"; }
    if value == "purple" { return "#800080"; }
    if value == "maroon" { return "#800000"; }
    if value == "olive" { return "#808000"; }
    if value == "teal" { return "#008080"; }
    if value == "aqua" || value == "cyan" { return "#00ffff"; }
    if value == "fuchsia" || value == "magenta" { return "#ff00ff"; }
    return value;
}

fn append_attr(out: u8[>..]&, key: const u8[:], value: const u8[:]) -> bool {
    if find(value, "\"") >= 0 || find(value, "<") >= 0 || find(value, "&") >= 0 { return false; }
    out.push(' '); out.append(key); out.append("=\""); out.append(value); out.push('"');
    return true;
}

fn can_add(count: i64) -> bool
    ensures room: !result || (count >= 0 && count < 32)
    ensures allowed: count < 0 || count >= 32 || result
{
    return count >= 0 && count < 32;
}

// Replace skew functions with matrices in place in the transform list.
fn transform(out: u8[>..]&, key: const u8[:], value: const u8[:]) -> bool {
    var at: i64 = 0;
    var text: u8[>..] = [];
    var count: i64 = 0;
    while at < value.len {
        let offset = find(value[at..], "skew");
        if offset < 0 { break; }
        if !can_add(count) { return false; }
        count += 1;
        let start = at + offset;
        text.append(value[at..start]);
        if start + 5 > value.len { return false; }
        let axis = value[start + 4];
        at = start + 5;
        kgpui::svg_space(value, at);
        if (axis != 'X' && axis != 'Y') || at >= value.len || value[at] != '(' { return false; }
        at += 1;
        let close = find(value[at..], ")");
        if close <= 0 { return false; }
        let angle, ok = kgpui::svg_scalar(value[at..at + close], 0);
        let radians = (angle as f64) * PI / 180;
        if !ok || abs(cos(radians)) < 0.000001 { return false; }
        let slope = sin(radians) / cos(radians);
        if axis == 'X' { text.append(str("matrix(1 0 ", slope, " 1 0 0)")); }
        else { text.append(str("matrix(1 ", slope, " 0 1 0 0)")); }
        at += close + 1;
    }
    text.append(value[at..]);
    let _, ok = kgpui::svg_transform(text[..]);
    return ok && append_attr(out, key, text[..]);
}

fn write_attr(out: u8[>..]&, key: const u8[:], value: const u8[:]) -> bool {
    if starts_with(key, "on") { return false; }
    if starts_with(key, "data-") { return true; }
    if (key == "transform" || key == "gradientTransform") && find(value, "skew") >= 0 {
        return transform(out, key, value);
    }
    if key == "stroke-dasharray" { return trim(value) == "none"; }
    if key == "fill" || key == "stroke" || key == "color" || key == "stop-color" {
        return append_attr(out, key, paint_color(trim(value)));
    }
    if scalar_length(key) && ends_with(value, "px") {
        let number = value[..value.len - 2];
        if number.len == 0 || trim(number).len != number.len { return false; }
        let _, ok = kgpui::svg_scalar(number, 0);
        return ok && append_attr(out, key, number);
    }
    return append_attr(out, key, value);
}

fn emit_attr(out: u8[>..]&, key: const u8[:], value: const u8[:], label: bool, fonts: bool, pen: icon_markup::Pen&) -> bool {
    if fonts && icon_markup::font_key(key) { return icon_markup::configure(pen, key, value); }
    if label {
        if key == "x" || key == "y" { return icon_markup::configure(pen, key, value); }
        if !presentation(key) && key != "id" && key != "class" && key != "transform" && key != "xml:space" { return false; }
    }
    return write_attr(out, key, value);
}

fn element(tag: kgpui::SvgTag, index: i64) -> const u8[:] {
    if tag.name == "text" || tag.name == "tspan" {
        return if tag.end == index + 1 { "path" } else { "g" };
    }
    return tag.name;
}

fn write_tag(out: u8[>..]&, tag: kgpui::SvgTag, attrs: const kgpui::SvgAttr[:], index: i64,
             pen: icon_markup::Pen&, content: const u8[:], has_text: bool) -> bool {
    if tag.name == "script" || tag.name == "link" || tag.name == "image" || tag.name == "foreignObject" ||
       tag.name == "style" { return false; }
    let label = tag.name == "text" || tag.name == "tspan";
    let fonts = label || (has_text && (tag.name == "g" || tag.name == "svg"));
    out.push('<'); out.append(element(tag, index));
    let style = kgpui::attr(tag, attrs, "style");
    var rules: kgpui::SvgAttr[..32] = [];
    var pos: i64 = 0;
    while pos < style.len {
        var end = pos;
        while end < style.len && style[end] != ';' { end += 1; }
        let item = trim(style[pos..end]);
        pos = end + 1;
        if item.len == 0 { continue; }
        let split = find(item, ":");
        if split < 1 { return false; }
        let key = trim(item[..split]);
        let value = trim(item[split + 1..]);
        if key == "-inkscape-stroke" && value == "none" { continue; }
        if key == "white-space" && value == "pre" { continue; }
        if key == "mix-blend-mode" && value == "normal" { continue; }
        // No supported filter reads the background image.
        if key == "enable-background" && starts_with(value, "new ") {
            var bounds = [0 as f32; 4];
            if kgpui::numbers(value[4..], bounds) != 4 { return false; }
            continue;
        }
        if label && starts_with(key, "font-variant-") && value == "normal" { continue; }
        if (!presentation(key) && !(fonts && icon_markup::font_key(key))) || value.len == 0 || !can_add(rules.len) { return false; }
        if find(value, "url(") >= 0 && !(starts_with(value, "url(#") && ends_with(value, ")")) { return false; }
        rules.push(kgpui::SvgAttr { key, value });
    }
    for i in tag.start..tag.start + tag.count {
        let a = attrs[i];
        if a.key == "style" { continue; }
        var overridden = false;
        for r in rules { if a.key == r.key { overridden = true; break; } }
        if !overridden && !emit_attr(out, a.key, a.value, label, fonts, pen) { return false; }
    }
    for i in rules.len {
        var last = true;
        for j in i + 1..rules.len { if rules[j].key == rules[i].key { last = false; break; } }
        if last && !emit_attr(out, rules[i].key, rules[i].value, label, fonts, pen) { return false; }
    }
    if label && content.len > 0 {
        var outline: u8[>..] = [];
        if !icon_labels::outline(content, pen.x, pen.y, pen.size, pen.bold, outline) ||
           !append_attr(out, "d", outline[..]) { return false; }
    }
    out.push('>');
    return true;
}

fn normalize(raw: const u8[:], out: u8[>..]&, labels: const icon_markup::Label[:] = []) -> bool {
    out.clear();
    var tags: kgpui::SvgTag[>..<] = [];
    var attrs: kgpui::SvgAttr[>..<] = [];
    if !kgpui::svg_tokens(raw, tags, attrs) { return false; }
    var skip: i64 = 0;
    var first_skipped: i64 = 0;
    var cursor: i64 = 0;
    var pens: icon_markup::Pen[>..] = [];
    for i in tags.len {
        let tag = tags[i];
        var pen = icon_markup::Pen { .. };
        if labels.len > 0 && tag.parent >= 0 { pen = pens[tag.parent]; }
        if i >= skip && (tag.name == "metadata" || tag.name == "sodipodi:namedview") {
            first_skipped = i;
            skip = tag.end;
        }
        if i < skip {
            if !icon_markup::inert(tag, attrs[..]) { return false; }
        } else if tag.name == "text" || tag.name == "tspan" {
            if cursor >= labels.len { return false; }
            let content = labels[cursor].text[..];
            if tag.name == "text" {
                if tag.end != i + 1 && (tag.end != i + 2 || tags[i + 1].name != "tspan") { return false; }
            } else if tag.parent < 0 || tags[tag.parent].name != "text" || tag.end != i + 1 { return false; }
            if (content.len == 0) != (tag.end > i + 1) || !write_tag(out, tag, attrs[..], i, pen, content, true) { return false; }
            cursor += 1;
        } else if !write_tag(out, tag, attrs[..], i, pen, "", labels.len > 0) { return false; }
        if labels.len > 0 { pens.push(pen); }
        var index = i;
        while index >= 0 && tags[index].end == i + 1 {
            if index >= skip || index < first_skipped {
                out.append("</"); out.append(element(tags[index], index)); out.push('>');
            }
            index = tags[index].parent;
        }
        if out.len > 262144 { return false; }
    }
    return cursor == labels.len;
}
