// Exercise the entire SVG path used by extension assets, not just the effects pass.
import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.icon_assets;
import kstudio.src.infrastructure.icon_effects;

fn render(body: const u8[:], pixels: u8[>..<]&) -> bool {
    let raw = str("<svg viewBox='0 0 64 64'>", body, "</svg>");
    return icon_assets::render_svg(raw, pixels);
}

fn radial_and_cascade() {
    var pixels: u8[>..<] = [];
    let stops = "<linearGradient id='c'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></linearGradient>";
    let radial = "<radialGradient id='r' href='#c' gradientUnits='userSpaceOnUse' cx='16' cy='32' r='16' gradientTransform='scale(2 1)'/>";
    let shape = "<rect width='64px' height='64px' class='hot' fill='lime' style='stroke:gray;stroke-width:2px'/>";
    assert(render(str("<style>.hot{fill:url(#r)}</style><defs>", radial, stops, "</defs>", shape), pixels));
    let middle = icon_assets::pixel_offset(32, 32);
    let east = icon_assets::pixel_offset(48, 32);
    let south = icon_assets::pixel_offset(32, 48);
    assert(pixels.len == 16384 && pixels[middle] > 240 && pixels[middle + 1] == 0 && pixels[middle + 3] == 255);
    assert(pixels[east] >= 120 && pixels[east] <= 128 && pixels[east + 2] >= 127 && pixels[east + 2] <= 135);
    assert(pixels[south] == 0 && pixels[south + 2] == 255);
    assert(pixels[0] == 128 && pixels[1] == 128 && pixels[2] == 128);
    // The default gradient is relative to the shape, including its offset.
    let box = "<radialGradient id='r' xlink:href='#c'/><rect x='12' y='8' width='40' height='16' fill='url(#r)'/>";
    assert(render(str(stops, box), pixels));
    let center = icon_assets::pixel_offset(32, 16);
    assert(pixels[center] > 230 && pixels[center + 2] < 25 && pixels[middle + 3] == 0);
    assert(!render("<radialGradient id='r' fx='1'><stop/></radialGradient><path fill='url(#r)' d='M0 0H64V64Z'/>", pixels));
    write_stdout("PASS SVG CSS cascade, px, named colors, inherited and transformed radial gradients\n");
}

fn mask_and_layers() {
    var pixels: u8[>..<] = [];
    let l = icon_assets::pixel_offset(12, 32);
    let r = icon_assets::pixel_offset(48, 32);
    let color = "<rect width='64' height='64' fill='navy'/>";
    let def = "<mask id='m' x='8' width='48' y='0' height='64' maskUnits='userSpaceOnUse'><rect width='32' height='64' fill='gray'/><rect x='32' width='32' height='64' fill='white'/></mask>";
    // Applying opacity per child would leave the overlap too dark.
    assert(render(str(def, "<g style='mask:url(#m);opacity:.5'>", color, color, "</g>"), pixels));
    assert(pixels[l + 2] == 128 && pixels[l + 3] == 64 && pixels[r + 2] == 128 && pixels[r + 3] == 128);
    assert(pixels[icon_assets::pixel_offset(6, 32) + 3] == 0 && pixels[icon_assets::pixel_offset(56, 32) + 3] == 0);
    let opaque = "<mask id='m' mask-type='alpha'><rect width='64' height='64' fill='black'/></mask>";
    let clip = "<clipPath id='c'><rect width='32' height='64'/></clipPath>";
    assert(render(str(opaque, clip, "<g mask='url(#m)' clip-path='url(#c)'>", color, "</g>"), pixels));
    assert(pixels[l + 3] == 255 && pixels[r + 3] == 0);
    let blend = "<rect width='32' height='64' fill='gray' style='mix-blend-mode:multiply'/><rect x='32' width='32' height='64' fill='silver' style='mix-blend-mode:screen'/>";
    assert(render(str(color, blend), pixels));
    assert(pixels[l] == 0 && pixels[l + 2] == 64 && pixels[r] == 192 && pixels[r + 2] == 224);
    write_stdout("PASS SVG luminance and alpha masks, clipping, group opacity, multiply and screen\n");
}

fn filters_and_limits() {
    var pixels: u8[>..<] = [];
    let def = "<filter id='f' x='0' y='0' width='64' height='64' filterUnits='userSpaceOnUse'><feGaussianBlur stdDeviation='2'/></filter>";
    let shape = "<rect x='20' y='20' width='24' height='24' fill='#f10'/>";
    assert(render(str(def, "<g filter='url(#f)'>", shape, "</g>"), pixels));
    let outside = icon_assets::pixel_offset(18, 32);
    let center = icon_assets::pixel_offset(32, 32);
    assert(pixels[outside] == 255 && pixels[outside + 1] == 17 && pixels[outside + 3] > 0 && pixels[outside + 3] < 128);
    assert(pixels[center + 3] == 255);
    var reference: u8[>..] = [];
    reference.append(pixels[..]);
    assert(render(str("<g filter='blur(2px)'>", shape, "</g>"), pixels) && pixels[..] == reference[..]);
    let exported = "<filter id='f' x='0' y='0' width='64' height='64' filterUnits='userSpaceOnUse'><feFlood result='clear' flood-opacity='0'/><feBlend in='SourceGraphic' in2='clear'/><feGaussianBlur stdDeviation='2'/></filter>";
    assert(render(str(exported, "<g filter='url(#f)'>", shape, "</g>"), pixels) && pixels[..] == reference[..]);
    assert(!render(str("<g filter='blur(13px)'>", shape, "</g>"), pixels));
    assert(!render(str("<filter id='f'><feOffset/><feGaussianBlur/></filter><g filter='url(#f)'>", shape, "</g>"), pixels));
    assert(!render(str("<g mask='url(https://example.invalid/m)'>", shape, "</g>"), pixels));
    assert(!render(str("<mask id='a' mask='url(#a)'>", shape, "</mask><g mask='url(#a)'>", shape, "</g>"), pixels));
    assert(!render(str("<script/>", shape), pixels));
    assert(!render(str("<g onclick='noop()'>", shape, "</g>"), pixels));
    assert(!render(str("<link href='https://example.invalid/style'/>", shape), pixels));
    assert(!render(str("<g stroke-width='1%px'>", shape, "</g>"), pixels));
    assert(pixels[..] == reference[..]);
    assert(icon_effects::can_visit(23, 767) && !icon_effects::can_visit(24, 767) && !icon_effects::can_visit(0, 768));
    assert(icon_effects::filter_fits(23, 1) && !icon_effects::filter_fits(24, 1) && !icon_effects::filter_fits(0, 2));
    assert(icon_effects::layers_fit(32768, true, true) && !icon_effects::layers_fit(32767, true, true));
    assert(!icon_effects::layers_fit(32768, false, true) && !icon_effects::layers_fit(16383, true, false));
    write_stdout("PASS SVG isolated blur, premultiplied edges, external references, cycles and budgets\n");
}

fn main() {
    radial_and_cascade();
    mask_and_layers();
    filters_and_limits();
}
