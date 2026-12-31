import std;
import os;
import kgpui;
import kstudio from "..";
import kstudio.src.infrastructure.icon_refs;

fn test_gradients() {
    // Forward link and a chained xlink. Local x2 and the nearer y1 must win.
    let raw = str("<svg viewBox='0 0 8 8'><defs><linearGradient id='copy' href='#mid' x2='8'/>",
        "<linearGradient id='mid' xlink:href='#base' y1='0'/>",
        "<linearGradient id='base' gradientUnits='userSpaceOnUse' x2='2' y1='4'>",
        "<stop id='one' offset='0' stop-color='#f00'/><stop offset='1' stop-color='#00f'/></linearGradient>",
        "<linearGradient id='own' href='#copy'><stop stop-color='#0f0'/></linearGradient></defs>",
        "<rect width='8' height='4' fill='url(#copy)'/><rect y='4' width='8' height='4' fill='url(#own)'/></svg>");
    var xml: u8[>..] = [];
    var pixels: u8[>..<] = [];
    assert(icon_refs::expand(raw, xml) && find(xml[..], "href") == -1);
    assert(kgpui::raster_svg(pixels, xml[..], 8, 8) && pixels.len == 256);
    assert(pixels[0] > 224 && pixels[2] < 32 && pixels[28] < 32 && pixels[30] > 224);
    assert(pixels[128] == 0 && pixels[129] == 255 && pixels[130] == 0);

    let units = str("<svg viewBox='0 0 8 8'><defs><linearGradient id='empty' gradientUnits='userSpaceOnUse'/>",
        "<linearGradient id='paint' href='#empty' x2='8'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></linearGradient></defs>",
        "<rect width='8' height='4' fill='url(#paint)'/><rect y='4' width='8' height='4' fill='url(#empty)'/></svg>");
    assert(icon_refs::expand(units, xml) && kgpui::raster_svg(pixels, xml[..], 8, 8));
    assert(pixels[0] > 224 && pixels[30] > 224 && pixels[131] == 0);

    let mixed = str("<svg><defs><linearGradient id='a' x2='32' gradientTransform='rotate(30)'><stop stop-color='blue'/></linearGradient>",
        "<radialGradient id='b' href='#a' r='5'/><radialGradient id='c' href='#b'/></defs></svg>");
    assert(icon_refs::expand(mixed, xml));
    var tags: kgpui::SvgTag[>..<] = [];
    var attrs: kgpui::SvgAttr[>..<] = [];
    assert(kgpui::svg_tokens(xml[..], tags, attrs));
    assert(tags.len == 8 && tags[7].name == "stop" && tags[7].parent == 6);
    assert(kgpui::attr(tags[6], attrs[..], "gradientTransform") == "rotate(30)");
    assert(kgpui::attr(tags[6], attrs[..], "x2") == "" && kgpui::attr(tags[6], attrs[..], "r") == "5");
    write_stdout("PASS chained gradients, cross-kind templates, inherited coordinates, local overrides and real pixels\n");
}

fn test_instances() {
    let raw = str("<svg viewBox='0 0 8 8'><use href='#shape' x='1' y='1' fill='red' transform='scale(2)'/>",
        "<defs><g id='shape' transform='translate(1)'><rect width='1' height='1'/>",
        "<rect id='blue' x='1' width='1' height='1' fill='blue'/></g></defs><use xlink:href='#blue'/></svg>");
    var xml: u8[>..] = [];
    assert(icon_refs::expand(raw, xml));
    assert(find(xml[..], "href") < 0 && find(xml[..], "<use") < 0);
    var pixels: u8[>..<] = [];
    assert(kgpui::raster_svg(pixels, xml[..], 8, 8));
    for y in 8 {
        for x in 8 {
            let i = (y * 8 + x) * 4;
            if x == 1 && y == 0 { assert(pixels[i + 2] == 255); }
            else if x >= 4 && y >= 2 && y < 4 { assert(pixels[i + (if x < 6 { 0 } else { 2 })] == 255); }
            else { assert(pixels[i + 3] == 0); }
        }
    }
    write_stdout("PASS local shape instances, transforms, translation and inherited paint\n");
}

fn reject(xml: const u8[:]) {
    var out: u8[>..] = [];
    out.append("stale");
    assert(!icon_refs::expand(xml, out) && out.len == 0);
}

fn test_symbols() {
    // The template itself sits outside defs. Neither it nor the source
    // coordinates should appear in the output. Two uses share one viewBox.
    let raw = str("<svg viewBox='0 0 16 16'><use href='#a' fill='red' width='8' height='8'/>",
        "<symbol id='a' viewBox='2 1 4 2'><g><rect x='2' y='1' width='4' height='2'/>",
        "<rect x='4' y='1' width='2' height='2' fill='blue'/></g></symbol>",
        "<use xlink:href='#a' width='4' height='2' transform='translate(2 0) scale(2)' x='2' y='5' fill='#0f0'/></svg>");
    var xml: u8[>..] = [];
    var pixels: u8[>..<] = [];
    assert(icon_refs::expand(raw, xml) && find(xml[..], "<symbol") < 0 && find(xml[..], "<use") < 0);
    assert(kgpui::raster_svg(pixels, xml[..], 16, 16));
    for y in 16 {
        for x in 16 {
            let i = (y * 16 + x) * 4;
            if x < 8 && y >= 2 && y < 6 { assert(pixels[i + (if x < 4 { 0 } else { 2 })] == 255 && pixels[i + 3] == 255); }
            else if x >= 6 && x < 14 && y >= 10 && y < 14 { assert(pixels[i + (if x < 10 { 1 } else { 2 })] == 255 && pixels[i + 3] == 255); }
            else { assert(pixels[i + 3] == 0); }
        }
    }

    // Slice a 2:1 symbol into a square, clip overdraw to each viewport,
    // stretch another and preserve explicitly requested visible overflow.
    let clipped = str("<svg viewBox='0 0 16 16'><defs>",
        "<symbol id='crop' width='4' height='4' viewBox='0 0 4 2' preserveAspectRatio='xMidYMid slice'>",
        "<rect x='-1' y='-1' width='6' height='4' fill='red'/><rect width='1' height='2' fill='blue'/></symbol>",
        "<symbol id='wide' viewBox='0 0 4 2' preserveAspectRatio='none' fill='blue'><rect width='4' height='2'/></symbol>",
        "<symbol id='free' viewBox='0 0 2 2' overflow='visible'><rect x='-1' width='4' height='2' fill='blue'/></symbol></defs>",
        "<use href='#crop' x='2' y='2'/><use href='#wide' x='8' y='2' width='4' height='4'/>",
        "<use href='#free' x='4' y='8' width='2' height='2'/></svg>");
    assert(icon_refs::expand(clipped, xml) && kgpui::raster_svg(pixels, xml[..], 16, 16));
    for y in 16 {
        for x in 16 {
            let i = (y * 16 + x) * 4;
            if x >= 2 && x < 6 && y >= 2 && y < 6 { assert(pixels[i] == 255 && pixels[i + 3] == 255); }
            else if (x >= 8 && x < 12 && y >= 2 && y < 6) || (x >= 3 && x < 7 && y >= 8 && y < 10) {
                assert(pixels[i + 2] == 255 && pixels[i + 3] == 255);
            } else { assert(pixels[i + 3] == 0); }
        }
    }
    write_stdout("PASS symbol viewports, inherited paints, repeated use, transforms, meet, slice, stretch and clipping\n");
}

fn test_symbol_bounds() {
    for definition in ["viewBox='0 0 0 2'", "viewBox='0 0 1'", "viewBox='0 0 -2 1'",
                       "viewBox='0 0 1 1' preserveAspectRatio='other'", "viewBox='0 0 1 1' refX='1'",
                       "viewBox='0 0 2 2' overflow='auto'", "viewBox='0 0 2 2' transform='scale(3)'"] {
        reject(str("<svg><symbol id='s' ", definition, "><rect width='1' height='1'/></symbol>",
                   "<use href='#s' width='2' height='2'/></svg>"));
    }
    for size in ["width='-2' height='2'", "width='2' height='0'", "width='100%' height='2'", "width='1'"] {
        reject(str("<svg><symbol id='s' viewBox='0 0 2 2'><circle r='1'/></symbol><use href='#s' ", size, "/></svg>"));
    }
    reject("<svg><symbol id='a' viewBox='0 0 2 2'><use href='#a'/></symbol><use href='#a' width='2' height='2'/></svg>");
    reject("<svg><symbol id='s' viewBox='0 0 2 2'><image href='external'/></symbol><use href='#s' width='2' height='2'/></svg>");
    reject("<svg><symbol id='s' viewBox='0 0 2 2'><circle r='1'/></symbol><use id='__kstudio_view_3' href='#s' width='2' height='2'/></svg>");
    assert(icon_refs::symbol_fits(502, 1, true) && !icon_refs::symbol_fits(503, 1, true));
    assert(icon_refs::symbol_fits(507, 1, false) && !icon_refs::symbol_fits(508, 1, false));
    assert(!icon_refs::symbol_fits(0, 0, false) && !icon_refs::symbol_fits(0, 9223372036854775807, true));
    write_stdout("PASS invalid symbol viewports, recursion, generated-ID collisions and marker budgets rejected\n");
}

fn test_bounds() {
    reject("<svg><linearGradient id='a' href='#a'><stop/></linearGradient></svg>");
    reject("<svg><linearGradient id='a' href='#b'/><radialGradient id='b' href='#a'/></svg>");
    reject("<svg><linearGradient href='#a'/><rect id='a'/></svg>");
    reject("<svg><linearGradient href='https://example.invalid/#a'/></svg>");
    reject("<svg><use href='#absent'/></svg>");
    reject("<svg><g id='a'><use href='#a'/></g></svg>");
    reject("<svg><rect id='a'/><circle id='a'/><use href='#a'/></svg>");
    reject("<svg><rect id='a'/><circle id='b'/><use href='#a' xlink:href='#b'/></svg>");
    reject("<svg><rect id='a'/><use href='#a' x='1)scale(2'/></svg>");
    reject("<svg><rect id='a'/><use href='file.svg#a'/></svg>");
    reject("<svg><image href='file:///tmp/absent'/></svg>");
    var out: u8[>..] = [];
    var chain: u8[>..] = [];
    chain.append("<svg><linearGradient id='g0'><stop/></linearGradient>");
    for i in 1..16 { chain.append(str("<linearGradient id='g", i, "' href='#g", i - 1, "'/>")); }
    assert(icon_refs::expand(str(chain[..], "</svg>"), out));
    reject(str(chain[..], "<linearGradient id='g16' href='#g15'/></svg>"));
    // The first fanout exceeds the byte ratio, the second the marker limit.
    var large: u8[>..] = [];
    large.resize(2000, 32);
    var copies: u8[>..] = [];
    for i in 12 { copies.append("<use href='#a'/>"); }
    reject(str("<svg><path id='a' d='M0 0", large[..], "L10 10'/>", copies[..], "</svg>"));
    for i in 120 { copies.append("<use href='#a'/>"); }
    reject(str("<svg><path id='a' d='M0 0L10 10'/>", copies[..], "</svg>"));
    assert(icon_refs::fits(262143, 1, 262144) && !icon_refs::fits(262143, 2, 262144));
    assert(!icon_refs::fits(1, 9223372036854775807, 262144));
    write_stdout("PASS cyclic, malformed, external, ambiguous and oversized SVG references rejected atomically\n");
}

fn main() {
    test_gradients();
    test_instances();
    test_symbols();
    test_symbol_bounds();
    test_bounds();
}
