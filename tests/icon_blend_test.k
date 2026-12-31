// Pixel checks exercise the production normalization and compositing path.
import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.icon_assets;
import kstudio.src.infrastructure.icon_effects;

fn expect_pixel(pixels: const u8[:], x: i64, y: i64, r: u8, g: u8, b: u8, a: u8 = 255) {
    let i = icon_assets::pixel_offset(x, y);
    assert(pixels.len == icon_assets::RGBA_BYTES);
    assert(pixels[i] == r && pixels[i + 1] == g && pixels[i + 2] == b && pixels[i + 3] == a);
}

fn render(body: const u8[:], pixels: u8[>..<]&) -> bool {
    return icon_assets::render_svg(str("<svg viewBox='0 0 64 64'>", body, "</svg>"), pixels);
}

fn color_dodge() {
    // Compare every pair with independently rounded, saturated integer division.
    for back in 256 {
        for front in 256 {
            let v = icon_effects::blend_channel(back as u8, front as u8, 255, icon_effects::Blend.Dodge);
            let d = 255 - front;
            let expected = if back == 0 { 0 } else if d == 0 { 255 } else { min(255, (255 * back + d / 2) / d) };
            assert(v == expected);
        }
    }
    var p: u8[>..<] = [];
    let layer = "<rect width='64' height='64' style='mix-blend-mode:color-dodge' fill='#ff7f00'/>";
    assert(render(str("<rect width='32' height='64' fill='#004088'/>", layer), p));
    expect_pixel(p[..], 16, 32, 0, 128, 136);
    expect_pixel(p[..], 48, 32, 255, 127, 0);
    assert(render("<rect width='64' height='64' fill='#404040' opacity='.5'/><rect width='64' height='64' fill='black' mix-blend-mode='color-dodge'/>", p));
    expect_pixel(p[..], 32, 32, 32, 32, 32);
    write_stdout("PASS color-dodge all 65536 channel pairs, transparent and translucent backdrops\n");
}

fn color_blend() {
    var p: u8[>..<] = [];
    let source = "<rect width='64' height='64' style='mix-blend-mode:color;fill:red'/>";
    let low = "<rect width='32' height='64' fill='#404040'/>";
    let high = "<rect x='32' width='32' height='64' fill='#808080'/>";
    assert(render(str(low, high, source), p));
    // Both ends of ClipColor preserve the target luminosity instead of
    // clamping each component independently.
    expect_pixel(p[..], 16, 32, 213, 0, 0);
    expect_pixel(p[..], 48, 32, 255, 74, 74);
    assert(render(str("<rect width='32' height='64' fill='#404040' opacity='.5'/>", source), p));
    expect_pixel(p[..], 16, 32, 234, 0, 0);
    expect_pixel(p[..], 48, 32, 255, 0, 0);
    let color = "<rect width='64' height='64' fill='#4080c0'/><rect width='64' height='64' fill='#788864' mix-blend-mode='color'/>";
    assert(render(color, p));
    expect_pixel(p[..], 32, 32, 109, 125, 89);
    assert(render(str(low, "<g style='isolation:isolate'>", source, "</g>"), p));
    expect_pixel(p[..], 16, 32, 255, 0, 0);
    assert(!render("<rect width='64' height='64' mix-blend-mode='unknown'/>", p));
    write_stdout("PASS Color blend in gamut, high/low clipping, isolation and backdrop alpha\n");
}

fn spreads() {
    var p: u8[>..<] = [];
    let start = "<linearGradient id='l' gradientUnits='userSpaceOnUse' x1='16' x2='32' spreadMethod='";
    let stops = "<stop stop-color='red'/><stop offset='1' stop-color='blue'/>";
    let shape = "<rect width='64' height='64' fill='url(#l)'/>";
    let tail = str("'>", stops, "</linearGradient>", shape);
    assert(render(str(start, "reflect", tail), p));
    for x in [15, 16, 47, 48] { expect_pixel(p[..], x, 32, 247, 0, 8); }
    for x in [0, 31, 32, 63] { expect_pixel(p[..], x, 32, 8, 0, 247); }
    assert(render(str(start, "repeat", tail), p));
    for x in [0, 16, 32, 48] { expect_pixel(p[..], x, 32, 247, 0, 8); }
    for x in [15, 31, 47, 63] { expect_pixel(p[..], x, 32, 8, 0, 247); }
    assert(render(str("<radialGradient id='l' cx='16.5' cy='16.5' r='8' gradientUnits='userSpaceOnUse' spreadMethod='reflect'>", stops, "</radialGradient>", shape), p));
    expect_pixel(p[..], 16, 16, 255, 0, 0);
    expect_pixel(p[..], 24, 16, 0, 0, 255);
    expect_pixel(p[..], 32, 16, 255, 0, 0);
    assert(render(str("<linearGradient id='l' x1='1' x2='1' spreadMethod='repeat'>", stops, "</linearGradient>", shape), p));
    expect_pixel(p[..], 32, 32, 0, 0, 255);
    assert(!render(str(start, "unknown", tail), p));
    write_stdout("PASS linear and radial reflect, repeat, negative positions and zero-length gradients\n");
}

fn check_pack(root: const u8[:]) {
    var p: u8[>..] = [];
    assert(icon_assets::decode_icon(root, "file_type_bazel_version.svg", p));
    expect_pixel(p[..], 18, 18, 255, 228, 117);
    assert(icon_assets::decode_icon(root, "file_type_bazel_ignore.svg", p));
    expect_pixel(p[..], 18, 18, 255, 134, 152);
    assert(icon_assets::decode_icon(root, "file_type_uiua.svg", p));
    let left = icon_assets::pixel_offset(8, 32);
    let bottom = icon_assets::pixel_offset(32, 56);
    assert(p[left] > 100 && p[left + 2] == 153 && p[left + 3] == 255);
    assert(p[bottom + 1] > 100 && p[bottom + 2] == 153 && p[bottom + 3] == 255);
    write_stdout("PASS VSCode Icons Bazel version, Bazel ignore and Uiua pixels\n");
}

fn main() {
    color_dodge();
    color_blend();
    spreads();
    let argv = args();
    if argv.len == 2 { check_pack(argv[1]); }
}
