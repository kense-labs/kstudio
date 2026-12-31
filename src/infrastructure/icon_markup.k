// Keep non-image metadata and the literal contents of short SVG labels
// separate from markup. All tags still pass through the KGPUI XML parser.
namespace icon_markup;

import std;
import kgpui;

struct Label { text: u8[..16] = "" }

fn label_fits(count: i64, bytes: i64) -> bool
    ensures label_count: !result || (count >= 0 && count < 8)
    ensures label_bytes: !result || (bytes >= 0 && bytes <= 16)
    ensures label_allowed: !(count >= 0 && count < 8 && bytes >= 0 && bytes <= 16) || result
{
    return count >= 0 && count < 8 && bytes >= 0 && bytes <= 16;
}

fn can_mask(start: i64, end: i64, size: i64) -> bool
    ensures mask_span: !result || (0 <= start && start <= end && end <= size)
    ensures mask_allowed: !(0 <= start && start <= end && end <= size) || result
{
    return 0 <= start && start <= end && end <= size;
}

fn blank(xml: u8[:], start: i64, end: i64) -> bool {
    if !can_mask(start, end, xml.len) { return false; }
    var i = start;
    while i < end
        invariant start <= i && i <= end
        decreases end - i
    {
        xml[i] = ' ';
        i += 1;
    }
    return true;
}

// Leave all quoting and delimiters intact. Only inert data-* attributes
// may contain predefined XML escapes; never expand an entity into markup.
fn tag_end(raw: const u8[:], xml: u8[:], pos: i64&) -> bool {
    while pos < raw.len {
        kgpui::svg_space(raw, pos);
        if pos == raw.len { break; }
        if raw[pos] == '/' { pos += 1; return pos < raw.len && raw[pos] == '>'; }
        if raw[pos] == '>' { return true; }
        let key = kgpui::xml_name(raw, pos);
        if key.len == 0 { return false; }
        kgpui::svg_space(raw, pos);
        if pos >= raw.len || raw[pos] != '=' { return false; }
        pos += 1;
        kgpui::svg_space(raw, pos);
        if pos >= raw.len || (raw[pos] != 34 && raw[pos] != 39) { return false; }
        let quote = raw[pos];
        pos += 1;
        while pos < raw.len && raw[pos] != quote {
            if raw[pos] == '<' || raw[pos] == 0 { return false; }
            if raw[pos] == '&' {
                if !starts_with(key, "data-") { return false; }
                let value = raw[pos..];
                var len: i64 = 0;
                for entity in ["&lt;", "&gt;", "&amp;", "&quot;", "&apos;"] {
                    if starts_with(value, entity) { len = entity.len; break; }
                }
                if len == 0 || !blank(xml, pos, pos + len) { return false; }
                pos += len;
            } else { pos += 1; }
        }
        if pos == raw.len { return false; }
        pos += 1;
    }
    return false;
}

fn prepare(raw: const u8[:], xml: u8[>..]&, labels: Label[>..]&) -> bool {
    if raw.len > 262144 || !kgpui::valid_utf8(raw) || find(raw, "\x00") >= 0 { return false; }
    labels.clear();
    xml.clear();
    xml.append(raw);
    var i: i64 = 0;
    var metadata = false;
    while i < raw.len {
        if raw[i] != '<' { i += 1; continue; }
        let part = raw[i..];
        if starts_with(part, "<!--") || starts_with(part, "<?xml") {
            let delimiter = if raw[i + 1] == '!' { "-->" } else { "?>" };
            let end = find(part, delimiter);
            if end < 0 { return false; }
            i += end + delimiter.len;
            continue;
        }
        i += 1;
        let close = i < raw.len && raw[i] == '/';
        if close { i += 1; }
        let name = kgpui::xml_name(raw, i);
        if name.len == 0 || !tag_end(raw, xml[..], i) { return false; }
        let empty = raw[i - 1] == '/';
        i += 1;
        if name == "metadata" {
            if close != metadata { return false; }
            metadata = !close && !empty;
        }
        let label = !close && (name == "text" || name == "tspan");
        if !label && !metadata { continue; }
        let start = i;
        while i < raw.len && raw[i] != '<' { i += 1; }
        if label {
            let value = raw[start..i];
            if metadata || empty || !label_fits(labels.len, value.len) { return false; }
            var item = Label { .. };
            for c in value {
                if c < 32 || c > 126 || c == '&' { return false; }
                item.text.push(c);
            }
            labels.push(item);
        }
        if !blank(xml[..], start, i) { return false; }
    }
    return !metadata;
}

fn inert(tag: kgpui::SvgTag, attrs: const kgpui::SvgAttr[:]) -> bool {
    let name = tag.name;
    if name != "metadata" && name != "sodipodi:namedview" && !starts_with(name, "rdf:") &&
       !starts_with(name, "dc:") && !starts_with(name, "cc:") { return false; }
    for i in tag.start..tag.start + tag.count {
        let key = attrs[i].key;
        if starts_with(key, "on") || key == "style" || key == "href" || ends_with(key, ":href") { return false; }
    }
    return true;
}

// A single unpositioned span inherits its pen and font from the text node.
// Font family names are descriptive only. All glyphs come from the IDE.
struct Pen {
    x: f32 = 0,
    y: f32 = 0,
    size: f32 = 16,
    bold: bool = false,
}

fn family(value: const u8[:]) -> bool {
    if value.len == 0 || value.len > 128 { return false; }
    for c in value {
        if !ascii::is_alnum(c) && c != 39 && c != '-' && c != ',' && c != ' ' { return false; }
    }
    return true;
}

fn font_key(key: const u8[:]) -> bool {
    return key == "font-size" || key == "font-weight" || key == "font-family";
}

fn configure(pen: Pen&, key: const u8[:], value: const u8[:]) -> bool {
    if key == "font-family" { return family(value); }
    if key == "font-weight" {
        if value == "bold" || value == "700" { pen.bold = true; return true; }
        if value == "normal" || value == "400" { pen.bold = false; return true; }
        return false;
    }
    let number = if ends_with(value, "px") { value[..value.len - 2] } else { value };
    if trim(number).len == 0 { return false; }
    let n, ok = kgpui::svg_scalar(number, 0);
    if !ok { return false; }
    if key == "x" { pen.x = n; }
    else if key == "y" { pen.y = n; }
    else if key == "font-size" && n > 0 && n <= 256 { pen.size = n; }
    else { return false; }
    return true;
}
