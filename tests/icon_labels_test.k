import std;
import math;
import os;
import kgpui;
import kstudio from "..";
import kstudio.src.infrastructure.icon_labels;

fn inspect(text: const u8[:], size: f32, bold: bool) -> i64 {
    var data: u8[>..] = [];
    assert(icon_labels::outline(text, 3.5, 42.5, size, bold, data));
    assert(data.len > 0 && data.len <= 32768);
    for c in data {
        assert((c >= '0' && c <= '9') || c == ' ' || c == '.' || c == '-' || c == '+' ||
               c == 'e' || c == 'E' || c == 'M' || c == 'L' || c == 'Z');
    }
    let xml = str("<svg viewBox='0 0 64 64'><path d='", data[..], "' fill='#92ad71'/></svg>");
    var pixels: u8[>..<] = [];
    assert(kgpui::raster_svg(pixels, xml, 64, 64) && pixels.len == 16384);
    var coverage: i64 = 0;
    for p in 4096 { coverage += pixels[4 * p + 3]; }
    assert(coverage > 0);
    return coverage;
}

fn test_shape() {
    assert(inspect("WIT", 12.35, true) > inspect("WIT", 12.35, false));
    assert(inspect("Mx", 38, true) > inspect("Mx", 38, false));
    let _ = inspect("<'&", 20, false);
    let _ = inspect("WIT", 9.1714, true);
    var data: u8[>..] = [];
    assert(icon_labels::outline("O", 4, 26, 24, false, data));
    var path = kgpui::SvgPath { .. };
    assert(kgpui::svg_path(path, data[..]) && path.starts.len == 2);
    var pixels: u8[>..<] = [];
    assert(kgpui::raster_svg(pixels, str("<svg viewBox='0 0 32 32'><path d='", data[..], "'/></svg>"), 32, 32));
    // Preserve the counter of O and its baseline. The vertical stem on
    // either side of the counter should still be solid on its middle row.
    assert(pixels[(17 * 32 + 13) * 4 + 3] == 0);
    var left = false;
    var right = false;
    for x in 32 {
        if pixels[(17 * 32 + x) * 4 + 3] == 255 {
            if x < 13 { left = true; } else { right = true; }
        }
    }
    assert(left && right);
    assert(icon_labels::outline(" O", 4, 26, 24, false, data));
    var shifted = kgpui::SvgPath { .. };
    assert(kgpui::svg_path(shifted, data[..]) && shifted.points.len == path.points.len);
    let face, ok = kgpui::truetype(icon_labels::FONT_LATIN_REGULAR);
    assert(ok);
    let advance = kgpui::glyph_advance(face, kgpui::glyph_id(face, 32)) * 24.0 / face.units;
    assert(advance > 0);
    for i in path.points.len {
        assert(abs(shifted.points[i].x - path.points[i].x - advance) < 0.001);
        assert(shifted.points[i].y == path.points[i].y);
    }
    write_stdout("PASS embedded regular and bold outlines, label coverage, transparent counters and space advance\n");
}

fn test_bounds() {
    for text in ["", "    ", "\x1f", "\x7f", "x\ny", "non-ASCII 中文", "12345678901234567"] {
        var stale: u8[>..] = [];
        stale.append("stale");
        assert(!icon_labels::outline(text, 0, 0, 12, true, stale) && stale.len == 0);
    }
    var data: u8[>..] = [];
    assert(icon_labels::outline("1234567890123456", 0, 0, 12, true, data));
    assert(!icon_labels::outline("A", 0, 0, 0, false, data) && data.len == 0);
    assert(!icon_labels::outline("A", 0, 0, -1, false, data));
    assert(!icon_labels::outline("A", 0, 0, 257, false, data));
    assert(!icon_labels::outline("A", 65537, 0, 10, false, data));
    assert(!icon_labels::outline("A", 0, -65537, 10, false, data));
    assert(icon_labels::outline("!", -65536, 65536, 256, false, data));
    assert(!icon_labels::outline("@@@@@@@@@@@@@@@@", 0, 0, 256, false, data) && data.len == 0);
    assert(icon_labels::fits(32767, 1) && !icon_labels::fits(32767, 2));
    assert(!icon_labels::fits(10, 9223372036854775807));
    write_stdout("PASS static ASCII, size, position, output byte budget and empty-on-failure checks\n");
}

fn main() {
    test_shape();
    test_bounds();
}
