// Flatten local paint templates and simple shape instances before rasterization.
// All references bind to the original token table. No I/O or recursive cloning.
namespace icon_refs;

import std;
import math;
import kgpui;

const ICON_REF_MAX_BYTES: i64 = 262144;
const MAX_MARKERS: i64 = 512;
const MAX_CHAIN: i64 = 16;
const VIEWPORT_PREFIX: const u8[:] = "__kstudio_view_";

struct Writer {
    limit: i64,
    markers: i64 = 0,
    xml: u8[>..] = [],
}

fn output_limit(size: i64) -> i64
    requires supported: size >= 0 && size <= ICON_REF_MAX_BYTES
    ensures bounded: result >= size && result <= ICON_REF_MAX_BYTES
    ensures proportional: result <= size * 8
{
    if size <= ICON_REF_MAX_BYTES / 8 {
        // The supported-size contract bounds this multiplication before it is
        // evaluated, keeping the allocation limit inside i64.
        return size * 8;
    }
    return ICON_REF_MAX_BYTES;
}

fn fits(used: i64, extra: i64, limit: i64) -> bool
    ensures bounded: !result || (used >= 0 && extra >= 0 && used <= limit && extra <= limit - used && limit <= ICON_REF_MAX_BYTES)
    ensures accept: !(used >= 0 && extra >= 0 && used <= limit && extra <= limit - used && limit <= ICON_REF_MAX_BYTES) || result
{
    if used < 0 || extra < 0 || limit < 0 || limit > ICON_REF_MAX_BYTES || used > limit { return false; }
    if extra > limit - used { return false; }
    return true;
}

fn can_follow(depth: i64, repeated: bool) -> bool
    ensures bounded: !result || (depth >= 0 && depth < MAX_CHAIN)
    ensures acyclic: !result || !repeated
    ensures accept: depth < 0 || depth >= MAX_CHAIN || repeated || result
{
    return depth >= 0 && depth < MAX_CHAIN && !repeated;
}

fn put(w: Writer&, text: const u8[:]) -> bool {
    if !fits(w.xml.len, text.len, w.limit) { return false; }
    w.xml.append(text);
    return true;
}

fn marker(w: Writer&, prefix: const u8[:], name: const u8[:]) -> bool {
    if !fits(w.markers, 1, MAX_MARKERS) { return false; }
    w.markers += 1;
    return put(w, prefix) && put(w, name);
}

// The tokenizer has already rejected '<' and '&' inside quoted values.
fn attribute(w: Writer&, key: const u8[:], value: const u8[:]) -> bool {
    if find(value, "\"") >= 0 { return false; }
    return put(w, " ") && put(w, key) && put(w, "=\"") && put(w, value) && put(w, "\"");
}

fn gradient(name: const u8[:]) -> bool {
    return name == "linearGradient" || name == "radialGradient";
}

fn is_link(key: const u8[:]) -> bool { return key == "href" || key == "xlink:href"; }

// The linear scan ends at either the matching slot or the one-past-end
// sentinel. Never expose that sentinel as a valid reference.
fn lookup_result(index: i64, count: i64) -> i64
    requires scanned: index >= 0 && index <= count
    ensures range: result >= -1 && result < count
    ensures found: index == count || result == index
    ensures missing: index < count || result == -1
{
    return if index == count { -1 } else { index };
}

fn find_id(tags: const kgpui::SvgTag[:], attrs: const kgpui::SvgAttr[:], id: const u8[:]) -> i64 {
    var i: i64 = 0;
    while i < tags.len
        invariant 0 <= i && i <= tags.len
        decreases tags.len - i
    {
        if kgpui::attr(tags[i], attrs, "id") == id { break; }
        i += 1;
    }
    return lookup_result(i, tags.len);
}

// Resolve forward references once. Reject ambiguous IDs, empty fragments,
// conflicting links and any URL that is not a local fragment.
fn resolve(tags: const kgpui::SvgTag[:], attrs: const kgpui::SvgAttr[:], links: i64[>..]&) -> bool {
    for i in tags.len {
        let tag = tags[i];
        let id = kgpui::attr(tag, attrs, "id");
        if id.len > 256 || (id.len > 0 && find_id(tags[..i], attrs, id) >= 0) { return false; }
        var target: i64 = -1;
        for j in tag.start..tag.start + tag.count {
            if !is_link(attrs[j].key) { continue; }
            let url = attrs[j].value;
            if !(gradient(tag.name) || tag.name == "use") || url.len < 2 || url.len > 257 || url[0] != '#' { return false; }
            for c in url[1..] { if c <= 32 || c == '#' || c == 127 { return false; } }
            let found = find_id(tags, attrs, url[1..]);
            if found < 0 || (target >= 0 && target != found) { return false; }
            target = found;
        }
        if tag.name == "use" && (target < 0 || tag.end != i + 1) { return false; }
        links.push(target);
    }
    return true;
}

fn write_attrs(w: Writer&, tag: kgpui::SvgTag, attrs: const kgpui::SvgAttr[:], clone: bool) -> bool {
    for j in tag.start..tag.start + tag.count {
        let a = attrs[j];
        if is_link(a.key) || (clone && a.key == "id") { continue; }
        if tag.name == "use" && (a.key == "x" || a.key == "y" || a.key == "width" || a.key == "height") { continue; }
        if clone && tag.name == "symbol" {
            if a.key == "viewBox" || a.key == "preserveAspectRatio" || a.key == "width" || a.key == "height" || a.key == "overflow" { continue; }
            if a.key == "x" || a.key == "y" || a.key == "refX" || a.key == "refY" || a.key == "transform" { return false; }
        }
        if !attribute(w, a.key, a.value) { return false; }
    }
    return true;
}

fn output_name(name: const u8[:]) -> const u8[:] {
    // A symbol is never painted at its definition, even outside <defs>.
    if name == "symbol" { return "defs"; }
    return if name == "use" { "g" } else { name };
}

fn close_tags(w: Writer&, tags: const kgpui::SvgTag[:], first: i64, at: i64) -> bool {
    var node = at;
    while node >= first && tags[node].end == at + 1 {
        let name = output_name(tags[node].name);
        if !marker(w, "</", name) || !put(w, ">") { return false; }
        node = tags[node].parent;
    }
    return true;
}

fn inheritable(key: const u8[:], kind: const u8[:], source: const u8[:]) -> bool {
    if key == "gradientUnits" || key == "gradientTransform" || key == "spreadMethod" { return true; }
    if kind != source { return false; }
    if kind == "linearGradient" { return key == "x1" || key == "x2" || key == "y1" || key == "y2"; }
    return key == "cx" || key == "cy" || key == "r" || key == "fx" || key == "fy" || key == "fr";
}

// Nearest explicit value wins. Common attributes and stops can cross gradient
// kinds, but a radial template cannot supply linear coordinates or vice versa.
fn inherit(w: Writer&, tags: const kgpui::SvgTag[:], attrs: const kgpui::SvgAttr[:], links: const i64[:], start: i64) -> bool {
    let kind = tags[start].name;
    var seen: kgpui::SvgAttr[..9] = [];
    var visited: i64[..MAX_CHAIN] = [];
    var stops: i64 = -1;
    var index = start;
    while index >= 0 {
        let tag = tags[index];
        var repeated = false;
        for prior in visited { if prior == index { repeated = true; break; } }
        if !gradient(tag.name) || !can_follow(visited.len, repeated) { return false; }
        visited.push(index);
        if stops < 0 && tag.end > index + 1 { stops = index; }
        for j in tag.start..tag.start + tag.count {
            let a = attrs[j];
            if !inheritable(a.key, kind, tag.name) { continue; }
            var overridden = false;
            for prior in seen { if prior.key == a.key { overridden = true; break; } }
            if overridden { continue; }
            if a.value.len == 0 || seen.len >= 9 || (index != start && !attribute(w, a.key, a.value)) { return false; }
            seen.push(a);
        }
        index = links[index];
    }
    if !put(w, ">") { return false; }
    // A template can supply just the coordinate system. Zero stops paint
    // nothing, represented by one transparent stop for KGPUI's collector.
    if stops < 0 { return marker(w, "<", "stop") && put(w, " stop-opacity=\"0\"/>"); }
    // Local children will be written by the normal traversal.
    if stops == start { return true; }
    for i in stops + 1..tags[stops].end {
        let stop = tags[i];
        if stop.name != "stop" || stop.parent != stops || !marker(w, "<", "stop") ||
           !write_attrs(w, stop, attrs, true) || !put(w, "/>") { return false; }
    }
    return true;
}

// Reserve both markers for every cloned element, the viewport group and
// the closing use marker. A clipped instance adds a clipPath, a rectangle
// and a clipping group. The writer also checks bytes and all enclosing tags.
fn symbol_fits(used: i64, nodes: i64, clipped: bool) -> bool
    ensures nonempty: !result || (used >= 0 && nodes > 0 && nodes <= MAX_MARKERS)
    ensures viewport_budget: !result || used + 2 * nodes + 3 <= MAX_MARKERS
    ensures clipping_budget: !result || !clipped || used + 2 * nodes + 8 <= MAX_MARKERS
    ensures accepts: !(used >= 0 && used <= MAX_MARKERS && nodes > 0 && nodes <= MAX_MARKERS && used + 2 * nodes + 3 <= MAX_MARKERS &&
                       (!clipped || used + 2 * nodes + 8 <= MAX_MARKERS)) || result
{
    if used < 0 || used > MAX_MARKERS || nodes <= 0 || nodes > MAX_MARKERS { return false; }
    return used + 2 * nodes + (if clipped { 8 } else { 3 }) <= MAX_MARKERS;
}

// Resolve explicit viewport sizes only. Percentage/auto sizing depends on
// the surrounding SVG layout, which the standalone icon pass cannot infer.
fn extent(tag: kgpui::SvgTag, symbol: kgpui::SvgTag, attrs: const kgpui::SvgAttr[:], key: const u8[:]) -> f32, bool {
    let raw = kgpui::attr(tag, attrs, key);
    return kgpui::svg_scalar(if raw.len > 0 { raw } else { kgpui::attr(symbol, attrs, key) }, 0);
}

fn open_viewport(w: Writer&, attrs: const kgpui::SvgAttr[:], tag: kgpui::SvgTag, symbol: kgpui::SvgTag, index: i64, clipped: bool) -> bool {
    let width, a = extent(tag, symbol, attrs, "width");
    let height, b = extent(tag, symbol, attrs, "height");
    var box = [0 as f32; 4];
    if !a || !b || width <= 0 || height <= 0 || kgpui::numbers(kgpui::attr(symbol, attrs, "viewBox"), box) != 4 ||
       box[2] <= 0 || box[3] <= 0 { return false; }
    var sx = width / box[2];
    var sy = height / box[3];
    let ratio = trim(kgpui::attr(symbol, attrs, "preserveAspectRatio"));
    if ratio != "none" {
        if ratio == "xMidYMid slice" { sx = max(sx, sy); }
        else if ratio == "" || ratio == "xMidYMid" || ratio == "xMidYMid meet" { sx = min(sx, sy); }
        else { return false; }
        sy = sx;
    }
    let dx = (width - box[2] * sx) / 2 - box[0] * sx;
    let dy = (height - box[3] * sy) / 2 - box[1] * sy;
    if sx <= 0 || sy <= 0 || !is_finite(sx) || !is_finite(sy) || !is_finite(dx) || !is_finite(dy) { return false; }
    if clipped {
        // Clip in viewport coordinates, before applying the viewBox mapping.
        let id = str(VIEWPORT_PREFIX, index);
        if !marker(w, "<", "clipPath") || !attribute(w, "id", id) || !put(w, ">") ||
           !marker(w, "<", "rect") || !attribute(w, "width", str(width)) || !attribute(w, "height", str(height)) ||
           !put(w, "/>") || !marker(w, "</", "clipPath") || !put(w, ">") ||
           !marker(w, "<", "g") || !attribute(w, "clip-path", str("url(#", id, ")")) || !put(w, ">") { return false; }
    }
    let mapping = str("matrix(", sx, " 0 0 ", sy, " ", dx, " ", dy, ")");
    return marker(w, "<", "g") && attribute(w, "transform", mapping) && write_attrs(w, symbol, attrs, true) && put(w, ">");
}

// A use element contributes inherited presentation on the wrapper. Its x/y
// translation follows its own transform and precedes the target's transform.
fn instance(w: Writer&, tags: const kgpui::SvgTag[:], attrs: const kgpui::SvgAttr[:], index: i64, target: i64) -> bool {
    let tag = tags[index];
    if !put(w, ">") { return false; }
    let x = kgpui::attr(tag, attrs, "x");
    let y = kgpui::attr(tag, attrs, "y");
    let shifted = x.len != 0 || y.len != 0;
    if shifted {
        let _, valid_x = kgpui::svg_scalar(x, 0);
        let _, valid_y = kgpui::svg_scalar(y, 0);
        if !valid_x || !valid_y || !marker(w, "<", "g") || !put(w, " transform=\"translate(") ||
           !put(w, if x.len == 0 { "0" } else { x }) || !put(w, " ") ||
           !put(w, if y.len == 0 { "0" } else { y }) || !put(w, ")\">") { return false; }
    }
    var first = target;
    let source = tags[target];
    var clipped = false;
    if source.name == "symbol" {
        first += 1;
        let overflow = kgpui::attr(source, attrs, "overflow");
        clipped = overflow != "visible";
        if (clipped && overflow != "" && overflow != "hidden") ||
           !symbol_fits(w.markers, source.end - first, clipped) || !open_viewport(w, attrs, tag, source, index, clipped) { return false; }
    }
    for i in first..source.end {
        let n = tags[i].name;
        if n != "g" && n != "path" && n != "polygon" && n != "polyline" && n != "rect" &&
           n != "circle" && n != "ellipse" && n != "line" { return false; }
        if !marker(w, "<", n) || !write_attrs(w, tags[i], attrs, true) || !put(w, ">") ||
           !close_tags(w, tags, first, i) { return false; }
    }
    if source.name == "symbol" && (!marker(w, "</", "g") || !put(w, ">")) { return false; }
    if clipped && (!marker(w, "</", "g") || !put(w, ">")) { return false; }
    return !shifted || (marker(w, "</", "g") && put(w, ">"));
}

fn expand(raw: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if raw.len == 0 || raw.len > ICON_REF_MAX_BYTES { return false; }
    // Generated viewport clips must never capture a source ID or reference.
    if find(raw, "<symbol") >= 0 && find(raw, VIEWPORT_PREFIX) >= 0 { return false; }
    var tags: kgpui::SvgTag[>..<] = [];
    var attrs: kgpui::SvgAttr[>..<] = [];
    var links: i64[>..] = [];
    if !kgpui::svg_tokens(raw, tags, attrs) || tags.len > MAX_MARKERS ||
       !resolve(tags[..], attrs[..], links) { return false; }
    var w = Writer { limit: output_limit(raw.len), .. };
    for i in tags.len {
        let tag = tags[i];
        let name = output_name(tag.name);
        if !marker(w, "<", name) || !write_attrs(w, tag, attrs[..], false) { return false; }
        if tag.name == "use" {
            if !instance(w, tags[..], attrs[..], i, links[i]) { return false; }
        } else if gradient(tag.name) {
            if !inherit(w, tags[..], attrs[..], links[..], i) { return false; }
        } else if !put(w, ">") { return false; }
        if !close_tags(w, tags[..], 0, i) { return false; }
    }
    out.append(w.xml[..]);
    return true;
}
