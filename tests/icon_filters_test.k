// Verify filter semantics after parsing the complete extension SVG.
import std;
import os;
import math;
import kstudio from "..";
import kstudio.src.infrastructure.icon_assets;
import kstudio.src.infrastructure.icon_filters;
import kstudio.src.infrastructure.icon_blur;

const FILTER: const u8[:] = "<filter id='f' filterUnits='userSpaceOnUse' x='0' y='0' width='64' height='64'>";
const RECT: const u8[:] = "<rect x='20' y='20' width='8' height='8' fill='#ff0000'/>";
const BLUR: const u8[:] = "<feGaussianBlur stdDeviation='0' in='SourceAlpha' result='cloud'/>";
const TINT: const u8[:] = "<feFlood result='tint' flood-color='#c4c7ce' flood-opacity='.5'/>";
const COMBINE: const u8[:] = "<feComposite operator='in' in='tint' in2='shifted'/>";
const HARD: const u8[:] = "<feColorMatrix in='SourceAlpha' result='hard' values='0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 127 0'/>";
const FADE: const u8[:] = "<feColorMatrix values='0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 .3 0'/>";
const START: const u8[:] = "<feFlood flood-opacity='0' result='clear'/>";
const END: const u8[:] = "<feBlend in2='clear' result='shadow'/><feBlend in='SourceGraphic' in2='shadow'/>";

fn render(ops: const u8[:], pixels: u8[>..<]&, rect: const u8[:] = RECT) -> bool {
    let raw = str("<svg viewBox='0 0 64 64'>", FILTER, ops, "</filter><g filter='url(#f)'>", rect, "</g></svg>");
    return icon_assets::render_svg(raw, pixels);
}

fn glow() {
    var pixels: u8[>..<] = [];
    let shift = "<feOffset in='cloud' dx='10.5' dy='-3' result='shifted'/>";
    assert(render(str(BLUR, shift, TINT, COMBINE), pixels));
    let center = icon_assets::pixel_offset(32, 20);
    assert(pixels[center] == 196 && pixels[center+1] == 199 && pixels[center+2] == 206 && pixels[center+3] == 128);
    for y in 64 {
        for x in 64 {
            let alpha = pixels[icon_assets::pixel_offset(x,y)+3];
            if y < 17 || y >= 25 || x < 30 || x > 38 { assert(alpha == 0); }
            else if x == 30 || x == 38 { assert(alpha == 64); }
            else { assert(alpha == 128); }
        }
    }
    let soft = "<feGaussianBlur in='SourceAlpha' result='cloud' stdDeviation='1'/>";
    assert(render(str(soft, shift, TINT, COMBINE), pixels));
    let fringe = pixels[icon_assets::pixel_offset(29,20)+3];
    assert(fringe > 0 && fringe < 64 && pixels[center+3] > 100);
    assert(!render(str(BLUR, shift, TINT, "<feComposite operator='out' in='tint' in2='shifted'/>"), pixels));
    assert(!render(str(BLUR, shift, TINT, "<feComposite operator='in' in='tint' in2='unknown'/>"), pixels));
    assert(!render(str(BLUR, shift, "<feFlood result='shifted'/>", COMBINE), pixels));
    assert(!render(str(BLUR, shift, "<feFlood result='tint' flood-color='url(http://example.invalid)'/>", COMBINE), pixels));
    assert(!render(str(BLUR, "<feOffset in='cloud' dx='65' result='shifted'/>", TINT, COMBINE), pixels));
    assert(!render(str(BLUR, "<feOffset in='unbound' result='shifted'/>", TINT, COMBINE), pixels));
    write_stdout("PASS SVG tinted glow, fractional and negative offsets, alpha-only output and invalid inputs\n");
}

fn shadow() {
    var pixels: u8[>..<] = [];
    let shift = "<feOffset dy='8'/><feGaussianBlur stdDeviation='0'/>";
    let source = "<rect x='20' y='20' width='8' height='8' fill='#ff0000' fill-opacity='.25'/>";
    assert(render(str(START, HARD, shift, FADE, END), pixels, source));
    let center = icon_assets::pixel_offset(24,24);
    let below = icon_assets::pixel_offset(24,32);
    assert(pixels[center] == 255 && pixels[center+3] == 64);
    assert(pixels[below] == 0 && pixels[below+3] == 77 && pixels[below+7] == 77);
    assert(pixels[icon_assets::pixel_offset(24,36)+3] == 0);
    let soft = "<feOffset in='hard' dy='8'/><feGaussianBlur stdDeviation='1'/>";
    assert(render(str(START, HARD, soft, FADE, END), pixels));
    assert(pixels[center] == 255 && pixels[center+3] == 255);
    let fringe = pixels[icon_assets::pixel_offset(24,36)+3];
    assert(fringe > 0 && fringe < 77 && pixels[below+3] > 70);
    assert(!render(str(START, HARD, shift, "<feColorMatrix values='1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 .3 0'/>", END), pixels));
    assert(!render(str(START, HARD, shift, "<feColorMatrix type='saturate' values='.5'/>", END), pixels));
    assert(!render(str(START, HARD, shift, FADE, "<feBlend in2='clear' result='shadow'/><feBlend mode='multiply' in='SourceGraphic' in2='shadow'/>"), pixels));
    assert(!render(str("<feFlood flood-opacity='0' result='clear' flood-color='url(http://example.invalid)'/>", HARD, shift, FADE, END), pixels));
    assert(!render(str(START, HARD, "<feOffset dy='8' width='20'/><feGaussianBlur/>", FADE, END), pixels));
    assert(!render(str(START, HARD, "<feOffset result='clear' dy='8'/><feGaussianBlur/>", FADE, END), pixels));
    assert(!render(str(START, HARD, "<feOffset dy='8'/><feGaussianBlur stdDeviation='13'/>", FADE, END), pixels));
    write_stdout("PASS SVG drop shadow, original source alpha, opacity, blur, and graph rejection\n");
}

fn scaled() {
    var pixels: u8[>..<] = [];
    let shape = "<rect x='8' y='16' width='16' height='32' fill='red' transform='scale(2 1)' filter='blur(1px)'/>";
    assert(icon_assets::render_svg(str("<svg viewBox='0 0 64 64'>", shape, "</svg>"), pixels));
    let west = pixels[icon_assets::pixel_offset(14,32)+3];
    let north = pixels[icon_assets::pixel_offset(32,14)+3];
    assert(west > 50 && west < 65 && north > 10 && north < 20);
    assert(!icon_assets::render_svg("<svg viewBox='0 0 64 64'><rect width='10' height='10' transform='matrix(1 0 .3 1 0 0)' filter='blur(1px)'/></svg>", pixels));
    var data = [0 as u8; 16384];
    data[icon_assets::pixel_offset(32,32)+3] = 255;
    assert(!icon_blur::apply_axes(data[..], 0, 13) && !icon_blur::apply_axes(data[..], NAN, 1));
    assert(icon_blur::apply_axes(data[..], 1, 0));
    assert(data[icon_assets::pixel_offset(31,32)+3] == 62 && data[icon_assets::pixel_offset(32,31)+3] == 0);
    assert(icon_filters::pipeline_fits(23,4) && icon_filters::pipeline_fits(23,7));
    assert(!icon_filters::pipeline_fits(24,4) && !icon_filters::pipeline_fits(-1,7) && !icon_filters::pipeline_fits(0,5));
    assert(icon_filters::sample_index(63,63) == 16383 && icon_filters::sample_index(-1,0) == -1 && icon_filters::sample_index(0,64) == -1);
    write_stdout("PASS SVG nonuniform transform, independent Gaussian axes, shear rejection and bounds\n");
}

fn inspect(dir: const u8[:]) {
    for name in ["warp", "light_warp", "yeoman", "perl6", "pdf"] {
        var data: u8[>..] = [];
        assert(icon_assets::decode_icon(dir, str("file_type_", name, ".svg"), data));
        assert(data.len == 16384);
        var solid: i64 = 0;
        var partial: i64 = 0;
        for i in 4096 {
            if data[4*i+3] == 255 { solid += 1; }
            else if data[4*i+3] > 0 { partial += 1; }
        }
        print(name, " opaque=", solid, " translucent=", partial, "\n");
        assert(solid > 100 && partial > 50);
    }
}

fn main() {
    glow();
    shadow();
    scaled();
    let argv = args();
    if argv.len == 3 && argv[1] == "--inspect" { inspect(argv[2]); }
}
