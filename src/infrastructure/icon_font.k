// Theme-local TrueType faces and glyph descriptors never leave the icon worker.
// Only the colorized image (or a foreground mask) reaches the UI.
namespace icon_font;

import std;
import json;
import kgpui;
import src.infrastructure.ext_theme_loader;
import src.infrastructure.icon_assets;
import src.infrastructure.icon_woff;
import src.infrastructure.icon_glyph;

const FONT_BUDGET: i64 = 8388608;
const FONT_LIMIT: i64 = 8;
const SOURCE_LIMIT: i64 = 4;

struct Face {
    id: u8[..128] = "",
    start: i64 = 0,
    end: i64 = 0,
    percent: i64 = 150,
}

struct Glyph {
    face: i64 = -1,
    code: i64 = 0,
    percent: i64 = 0,
    rgba: i64 = -1,
}

root struct Book {
    generation: i64 = 0,
    bytes: u8[>..] = [],
    faces: Face[>..] = [],
    glyphs: Glyph[>..] = [],
}

fn reset(book: Book&, generation: i64) {
    book.generation = generation;
    book.bytes.clear();
    book.faces.clear();
    book.glyphs.clear();
}

fn scalar(code: i64) -> bool
    ensures font_scalar: !result || (code > 0 && code <= 1114111)
    ensures no_surrogate: !result || code < 55296 || code > 57343
    ensures scalar_allowed: !(code > 0 && code <= 1114111 && (code < 55296 || code > 57343)) || result
{
    return code > 0 && code <= 1114111 && (code < 55296 || code > 57343);
}

fn hex_step(prefix: i64, digit: i64) -> i64
    ensures code_range: result == -1 || (result >= 0 && result <= 1114111)
    ensures code_value: result < 0 || (prefix >= 0 && digit >= 0 && digit < 16 && result == prefix * 16 + digit)
    ensures valid_digit: !(prefix >= 0 && prefix <= 69631 && digit >= 0 && digit < 16) || result >= 0
{
    if prefix < 0 || prefix > 69631 || digit < 0 || digit >= 16 { return -1; }
    return prefix * 16 + digit;
}

// A CSS escape contains at most six hex digits, optionally followed by
// whitespace. Literal UTF-8 must represent exactly one scalar.
fn character(raw: const u8[:]) -> i64 {
    if raw.len == 0 || raw.len > 8 { return 0; }
    var code: i64 = 0;
    if raw[0] == '\\' && raw.len > 1 {
        let end = if raw[raw.len - 1] == ' ' { raw.len - 1 } else { raw.len };
        if end < 2 || end > 7 { return 0; }
        for i in 1..end {
            let digit = ext_theme_loader::hex_nibble(raw[i]);
            code = hex_step(code, digit);
            if code < 0 { return 0; }
        }
    } else {
        if !kgpui::valid_utf8(raw) { return 0; }
        let cp, n = kgpui::utf8_decode(raw, 0);
        if n != raw.len { return 0; }
        code = cp;
    }
    return if scalar(code) { code } else { 0 };
}

fn size_or(value: i64, base: i64) -> i64
    requires base_size: base >= 25 && base <= 400
    ensures font_size: result >= 25 && result <= 400
    ensures explicit_size: value < 25 || value > 400 || result == value
    ensures default_size: (value >= 25 && value <= 400) || result == base
{
    if value < 25 || value > 400 { return base; }
    return value;
}

fn percentage(node: json::Node?, base: i64) -> i64 {
    let value, ok = json::as_string(node);
    if !ok || value.len < 2 || value.len > 8 || !ends_with(value, "%") { return base; }
    let number = value[..value.len - 1];
    let pixels, parsed = kgpui::svg_scalar(number, 0);
    if !parsed || !(pixels >= 25 && pixels <= 400) { return base; }
    return size_or((pixels + 0.5) as! i64, base);
}

fn font_fits(used: i64, extra: i64) -> bool
    ensures font_total: !result || (used >= 0 && extra > 0 && used + extra <= FONT_BUDGET)
    ensures font_file: !result || extra <= 4194304
    ensures font_space: !(used >= 0 && used <= FONT_BUDGET && extra > 0 && extra <= 4194304 && extra <= FONT_BUDGET - used) || result
{
    return used >= 0 && used <= FONT_BUDGET && extra > 0 && extra <= 4194304 && extra <= FONT_BUDGET - used;
}

fn valid_span(start: i64, end: i64, size: i64) -> bool
    ensures font_span: !result || (start >= 0 && start < end && end <= size && size <= FONT_BUDGET)
    ensures font_bytes: !result || end - start <= 4194304
    ensures font_available: !(start >= 0 && start < end && end <= size && size <= FONT_BUDGET && end - start <= 4194304) || result
{
    return start >= 0 && start < end && end <= size && size <= FONT_BUDGET && end - start <= 4194304;
}

fn add_face(book: Book&, sfnt: const u8[:]) -> bool {
    if !font_fits(book.bytes.len, sfnt.len) || !icon_glyph::valid_directory(sfnt) { return false; }
    let _, ok = kgpui::truetype(sfnt);
    if !ok { return false; }
    book.bytes.append(sfnt);
    return true;
}

fn source(book: Book&, root: const u8[:], base: const u8[:], node: json::Node?) -> bool {
    let path, ok = json::as_string(json::member(node, "path"));
    if !ok || path.len == 0 || path.len > 1023 - base.len || path[0] == '/' { return false; }
    let format, specified = json::as_string(json::member(node, "format"));
    if specified && format != "woff" && format != "truetype" && format != "ttf" { return false; }
    var raw: u8[>..] = [];
    if !icon_assets::read_asset(root, str(base, path), 4194304, raw) { return false; }
    if starts_with(raw[..], "wOFF") {
        var sfnt: u8[>..] = [];
        return icon_woff::unpack(raw[..], sfnt) && add_face(book, sfnt[..]);
    }
    return add_face(book, raw[..]);
}

fn array_first(node: json::Node?) -> json::Node? {
    if node { match node.val { Arr => { return node.first; }, _ => {}, } }
    return null;
}

// A missing default face must not silently select another font's codepoints.
// Keep the declaration order and leave a zero-length span for failed faces.
fn load(book: Book&, root: const u8[:], base: const u8[:], fonts: json::Node?) {
    var item = array_first(fonts);
    while item && book.faces.len < FONT_LIMIT {
        let id, named = json::as_string(json::member(item, "id"));
        var face = Face { start: book.bytes.len, end: book.bytes.len, .. };
        if named && id.len <= 128 { face.id.append(id); }
        face.percent = percentage(json::member(item, "size"), 150);
        var src = array_first(json::member(item, "src"));
        for _ in SOURCE_LIMIT {
            if !src || book.bytes.len >= FONT_BUDGET { break; }
            if source(book, root, base, src) {
                face.end = book.bytes.len;
                break;
            }
            src .= src.next;
        }
        book.faces.push(face);
        item .= item.next;
    }
}

fn definition(book: const Book&, node: json::Node?) -> Glyph {
    let missing = Glyph { .. };
    let raw, present = json::as_string(json::member(node, "fontCharacter"));
    if !present { return missing; }
    let code = character(raw);
    if code == 0 { return missing; }
    let name = json::member(node, "fontId");
    let id, named = json::as_string(name);
    if name && (!named || id.len == 0 || id.len > 128) { return missing; }
    for i in book.faces.len {
        let face = book.faces[i];
        if named && id != face.id[..] { continue; }
        if !valid_span(face.start, face.end, book.bytes.len) { return missing; }
        var glyph = Glyph { face: i, code: code, percent: percentage(json::member(node, "fontSize"), face.percent), .. };
        let color, specified = json::as_string(json::member(node, "fontColor"));
        if specified {
            let ink, ok = kgpui::parse_rgba(color);
            if ok { glyph.rgba = kgpui::packed(ink); }
        }
        return glyph;
    }
    return missing;
}

fn alpha(coverage: i64, opacity: i64) -> i64
    requires coverage_byte: coverage >= 0 && coverage <= 255
    requires opacity_byte: opacity >= 0 && opacity <= 255
    ensures glyph_alpha: result >= 0 && result <= coverage
    ensures fully_opaque: opacity != 255 || result == coverage
    ensures fully_clear: opacity != 0 || result == 0
{
    if opacity == 255 { return coverage; }
    if opacity == 0 { return 0; }
    let value = (coverage * opacity + 127) / 255;
    return clamp(value, 0, coverage);
}

fn live_glyph(active: i64, requested: i64, index: i64, count: i64) -> bool
    ensures same_font_generation: !result || (active > 0 && active == requested)
    ensures glyph_ordinal: !result || (index >= 0 && index < count)
    ensures glyph_current: !(active > 0 && active == requested && index >= 0 && index < count) || result
{
    return active > 0 && active == requested && index >= 0 && index < count;
}

fn render(book: const Book&, generation: i64, index: i64, out: u8[>..]&) -> bool {
    out.clear();
    if !live_glyph(book.generation, generation, index, book.glyphs.len) { return false; }
    let glyph = book.glyphs[index];
    if glyph.face < 0 || glyph.face >= book.faces.len { return false; }
    let face = book.faces[glyph.face];
    if !valid_span(face.start, face.end, book.bytes.len) ||
       !icon_glyph::render(book.bytes[face.start..face.end], glyph.code, glyph.percent, out) { return false; }
    if glyph.rgba < 0 { return true; }
    let ink = kgpui::rgb(glyph.rgba >> 8).ink;
    let opacity = glyph.rgba & 255;
    for i in out.len / 4 {
        let pos = 4 * i;
        out[pos] = ink.r;
        out[pos + 1] = ink.g;
        out[pos + 2] = ink.b;
        out[pos + 3] = alpha(out[pos + 3], opacity) as u8;
    }
    return true;
}
