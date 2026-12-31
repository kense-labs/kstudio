import std;
import os;
import kgpui;
import kstudio from "..";
import kstudio.src.infrastructure.icon_glyph;
import kstudio.src.infrastructure.icon_labels;

// Scan the actual mask rather than only checking the return value. The UI
// applies tint later, so all coverage lives in the alpha channel.
fn inspect(pixels: const u8[:]) -> i64 {
    assert(pixels.len == 16384);
    var left: i64 = 64;
    var top: i64 = 64;
    var right: i64 = -1;
    var bottom: i64 = -1;
    var partial = false;
    for i in 4096 {
        let p = i * 4;
        assert(pixels[p] == 255 && pixels[p + 1] == 255 && pixels[p + 2] == 255);
        let a = pixels[p + 3];
        if a == 0 { continue; }
        if a < 255 { partial = true; }
        let x = i % 64;
        let y = i / 64;
        left = min(left, x);
        right = max(right, x);
        top = min(top, y);
        bottom = max(bottom, y);
    }
    assert(partial && left <= right && top <= bottom);
    assert(left >= 1 && right <= 62 && top >= 1 && bottom <= 62);
    assert(abs(left + right - 63) <= 1 && abs(top + bottom - 63) <= 1);
    return max(right - left, bottom - top) + 1;
}

fn mask_and_scale() {
    let font = icon_labels::FONT_LATIN_REGULAR;
    var pixels: u8[>..] = [];
    let scales = [25, 50, 100, 150, 400];
    var previous: i64 = 0;
    for percent in scales {
        assert(icon_glyph::render(font, 'O', percent, pixels));
        let extent = inspect(pixels[..]);
        assert(extent > previous);
        previous = extent;
        // Winding must preserve the counter even at the smallest size.
        assert(pixels[(32 * 64 + 32) * 4 + 3] == 0);
    }
    assert(previous == 62);
    assert(icon_glyph::render(font, 0xe9, 150, pixels));
    assert(inspect(pixels[..]) >= 32);
    var copy: u8[>..] = [];
    copy.append(pixels[..]);
    assert(icon_glyph::render(font, 'e', 150, pixels) && pixels[..] != copy[..]);
    assert(icon_glyph::render(font, 0xe9, 150, pixels) && pixels[..] == copy[..]);
    write_stdout("PASS centered white glyph masks, alpha, counters, 25..400 percent sizing and composite accents\n");
}

fn rejects(font: const u8[:], code: i64, percent: i64) {
    var pixels: u8[>..] = [];
    pixels.append("stale");
    assert(!icon_glyph::render(font, code, percent, pixels) && pixels.len == 0);
}

fn invalid_fonts() {
    let font = icon_labels::FONT_LATIN_REGULAR;
    for code in [-1, 0, 32, 0xd800, 0xdfff, 0x10ffff, 0x110000, 9223372036854775807] {
        rejects(font, code, 150);
    }
    for percent in [-1, 0, 24, 401, 9223372036854775807] { rejects(font, 'O', percent); }
    for end in [0, 11, 12, 345, 5000, font.len - 1] { rejects(font[..end], 'O', 150); }
    var data: u8[>..] = [];
    data.append(font);
    data[5] = 129;
    rejects(data[..], 'O', 150);
    data[5] = font[5];
    for i in 4 { data[28 + i] = font[12 + i]; }
    rejects(data[..], 'O', 150);
    for i in 4 {
        data[28 + i] = font[28 + i];
        data[36 + i] = font[20 + i];
    }
    rejects(data[..], 'O', 150);
    for i in 4 { data[36 + i] = 255; }
    rejects(data[..], 'O', 150);

    // Redirect the first component of the embedded acute e to itself.
    // The decoder must bound recursion even for a valid sfnt directory.
    data.clear();
    data.append(font);
    let face, ok = kgpui::truetype(font);
    let id = kgpui::glyph_id(face, 0xe9);
    assert(ok && id > 0);
    var glyphs: i64 = -1;
    for i in kgpui::tt16(font, 4) {
        let pos = 12 + 16 * i;
        if font[pos..pos + 4] == "glyf" { glyphs = kgpui::tt32(font, pos + 8); }
    }
    let pos = glyphs + kgpui::tt_location(face, id);
    assert(glyphs > 0 && kgpui::tt16(font, pos) == 65535);
    data[pos + 12] = (id / 256) as u8;
    data[pos + 13] = (id % 256) as u8;
    rejects(data[..], 0xe9, 150);
    data[pos + 12] = 255;
    data[pos + 13] = 255;
    rejects(data[..], 0xe9, 150);
    write_stdout("PASS invalid sfnt tables, missing, blank and invalid scalars, recursive and out-of-range components\n");
}

fn limits() {
    assert(icon_glyph::request_fits(4194304, 0x10ffff, 400));
    assert(!icon_glyph::request_fits(4194305, 65, 150));
    assert(icon_glyph::table_fits(128, 128, 128, 256));
    assert(!icon_glyph::table_fits(127, 128, 128, 256));
    assert(!icon_glyph::table_fits(128, 9223372036854775807, 128, 256));
    assert(icon_glyph::outline_fits(8192, 512, 64));
    assert(!icon_glyph::outline_fits(8193, 512, 64));
    assert(!icon_glyph::outline_fits(8192, 513, 64));
    assert(!icon_glyph::outline_fits(8192, 512, 65));
    assert(!icon_glyph::outline_fits(2, 3, 1));
    write_stdout("PASS font, table span and expanded outline budgets\n");
}

// Optional direct check for both pinned Seti versions, including glyphs
// without a file-name association. The two faces have 168 and 169 entries.
fn seti(path: const u8[:]) {
    var font: u8[>..] = [];
    var pixels: u8[>..] = [];
    assert(os::read_file(path, font));
    let face, ok = kgpui::truetype(font[..]);
    assert(ok);
    let count = if kgpui::glyph_id(face, 0xe0a9) > 0 { 169 } else { 168 };
    for i in count {
        let code = 0xe001 + i;
        assert(kgpui::glyph_id(face, code) > 0);
        if !icon_glyph::render(font[..], code, 150, pixels) {
            print("Cannot render Seti scalar ", code, "\n");
            assert(false);
        }
        assert(inspect(pixels[..]) > 0);
    }
    print("PASS all ", count, " Seti private-use mappings have visible, centered masks\n");
}

fn main() {
    mask_and_scale();
    invalid_fonts();
    limits();
    let argv = args();
    for i in 1..argv.len { seti(argv[i]); }
}
