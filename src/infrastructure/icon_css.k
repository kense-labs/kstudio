// A static subset for exported icon artwork. Only single class selectors
// participate, so source order wins and existing inline declarations come last.
namespace icon_css;

import std;
import kgpui;
import src.infrastructure.icon_svg;
import src.infrastructure.icon_markup;

struct Rule { name: const u8[:], body: const u8[:] }

fn rule_fits(count: i64, size: i64) -> bool
    ensures capacity: !result || (count >= 0 && count < 32)
    ensures bounded: !result || (size > 0 && size <= 1024)
    ensures accepted: !(count >= 0 && count < 32 && size > 0 && size <= 1024) || result
{
    return count >= 0 && count < 32 && size > 0 && size <= 1024;
}

fn expansion_fits(used: i64, extra: i64) -> bool
    ensures bounded: !result || (used >= 0 && used <= 262144)
    ensures budget: !result || (extra >= 0 && extra <= 262144 - used)
    ensures accepted: !(used >= 0 && used <= 262144 && extra >= 0 && extra <= 262144 - used) || result
{
    return used >= 0 && used <= 262144 && extra >= 0 && extra <= 262144 - used;
}

fn identifier(s: const u8[:]) -> bool {
    if s.len == 0 || s.len > 128 || !(ascii::is_alpha(s[0]) || s[0] == '_') { return false; }
    for c in s { if !ascii::is_alnum(c) && c != '-' && c != '_' { return false; } }
    return true;
}

fn declarations(s: const u8[:]) -> bool {
    var any = false;
    for part in split(s, ';') {
        let item = trim(part);
        if item.len == 0 { continue; }
        let key, rest, found = split_once(item, ':');
        let value = trim(rest);
        if !found || value.len == 0 { return false; }
        if icon_markup::font_key(trim(key)) {
            var pen = icon_markup::Pen { .. };
            if !icon_markup::configure(pen, trim(key), value) { return false; }
            any = true;
            continue;
        }
        if !icon_svg::presentation(trim(key)) { return false; }
        if starts_with(value, "url(#") && ends_with(value, ")") {
            if value.len <= 6 || !identifier(value[5..value.len - 1]) { return false; }
        } else {
            for c in value {
                if !ascii::is_alnum(c) && c != '-' && c != '.' && c != '#' && c != '%' { return false; }
            }
        }
        any = true;
    }
    return any;
}

fn parse_rules(sheet: const u8[:], rules: Rule[..32]&) -> bool {
    var rest = trim(sheet);
    while rest.len > 0 {
        let selector, tail, opened = split_once(rest, '{');
        let value, next, closed = split_once(tail, '}');
        if !opened || !closed || selector.len < 2 || selector[0] != '.' { return false; }
        let name = trim_end(selector[1..]);
        let body = trim(value);
        if !identifier(name) || !rule_fits(rules.len, body.len) || !declarations(body) { return false; }
        rules.push(Rule { name, body });
        rest = trim(next);
    }
    return true;
}

// Mask stylesheet text so KGPUI can validate the XML. Keep byte offsets
// for splicing only affected tags, preserving titles and all other nodes.
struct Element { start: i64, after_style: i64 = 0 }

fn extract(raw: const u8[:], xml: u8[:], rules: Rule[..32]&, nodes: Element[>..]&) -> bool
    requires same_length: raw.len == xml.len
{
    var pos: i64 = 0;
    while pos < xml.len {
        if xml[pos] != '<' { pos += 1; continue; }
        let s = xml[pos..];
        if s.len < 2 { return false; }
        if starts_with(s, "<!--") || starts_with(s, "<?xml") {
            let delimiter = if s[1] == '!' { "-->" } else { "?>" };
            let end = find(s, delimiter);
            if end < 0 { return false; }
            pos += end + delimiter.len;
            continue;
        }
        if starts_with(s, "</") { pos += 2; continue; }
        if nodes.len >= 512 { return false; }
        var node = Element { start: pos, .. };
        if starts_with(s, "<style") {
            let end = position(s, '>');
            if end < 6 || end >= s.len || s[end - 1] == '/' { return false; }
            let body = pos + end + 1;
            let close = find(xml[body..], "</style>");
            if close < 0 || !parse_rules(raw[body..body + close], rules) { return false; }
            let sheet = xml[body..body + close];
            var i: i64 = 0;
            while i < sheet.len
                invariant 0 <= i && i <= sheet.len
                decreases sheet.len - i
            {
                sheet[i] = ' ';
                i += 1;
            }
            node.after_style = body + close + 8;
            pos = node.after_style;
        } else { pos += 1; }
        nodes.push(node);
    }
    return true;
}

fn expand(raw: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if !expansion_fits(0, raw.len) { return false; }
    var xml: u8[>..] = [];
    xml.append(raw);
    var rules: Rule[..32] = [];
    var nodes: Element[>..] = [];
    var tags: kgpui::SvgTag[>..<] = [];
    var attrs: kgpui::SvgAttr[>..<] = [];
    if !extract(raw, xml[..], rules, nodes) || !kgpui::svg_tokens(xml[..], tags, attrs) || tags.len != nodes.len { return false; }
    var result_xml: u8[>..] = [];
    var start: i64 = 0;
    for i in tags.len {
        let tag = tags[i];
        let node = nodes[i];
        if node.start < start || node.start >= raw.len { return false; }
        if node.after_style > 0 {
            if tag.name != "style" || (tag.count != 0 && (tag.count != 1 || kgpui::attr(tag, attrs[..], "type") != "text/css")) { return false; }
            result_xml.append(raw[start..node.start]);
            start = node.after_style;
            continue;
        }
        let classes = words(kgpui::attr(tag, attrs[..], "class"));
        var style: u8[>..] = [];
        for r in rules {
            for name in classes {
                if name == r.name { style.append(r.body); style.push(';'); break; }
            }
        }
        if style.len == 0 { continue; }
        result_xml.append(raw[start..node.start]);
        result_xml.push('<'); result_xml.append(tag.name);
        for j in tag.start..tag.start + tag.count {
            let a = attrs[j];
            if position(a.value, '>') >= 0 { return false; }
            if a.key != "style" && !icon_svg::append_attr(result_xml, a.key, a.value) { return false; }
        }
        style.append(kgpui::attr(tag, attrs[..], "style"));
        if !expansion_fits(result_xml.len, style.len + 9) || !icon_svg::append_attr(result_xml, "style", style[..]) { return false; }
        let end = position(raw[node.start..], '>');
        if end < 1 || end >= raw.len - node.start { return false; }
        start = node.start + end;
        if raw[start - 1] == '/' { start -= 1; }
    }
    if !expansion_fits(result_xml.len, raw.len - start) { return false; }
    result_xml.append(raw[start..]);
    out.append(result_xml[..]);
    return true;
}
