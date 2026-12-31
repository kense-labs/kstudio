import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.icon_assets;
import kstudio.src.infrastructure.icon_stroke;

fn render(body: const u8[:], pixels: u8[>..<]&) -> bool {
    let raw = str("<svg viewBox='0 0 64 64'>", body, "</svg>");
    return icon_assets::render_svg(raw, pixels);
}

fn alpha(pixels: const u8[:], x: i64, y: i64) -> u8 {
    return pixels[icon_assets::pixel_offset(x, y) + 3];
}

fn affine_strokes() {
    assert(icon_stroke::charge(262143, 1) == 262144 && icon_stroke::charge(262144, 1) == -1);
    assert(icon_stroke::charge(1, 9223372036854775807) == -1 && icon_stroke::charge(-1, 0) == -1);
    assert(icon_stroke::path_fits(16384) && !icon_stroke::path_fits(16385) && !icon_stroke::path_fits(0));
    assert(icon_stroke::slot(63, 63) == 4095);
    var pixels: u8[>..<] = [];
    let path = "<path fill='none' stroke='red' stroke-width='4' stroke-opacity='.5' d='M8 12H24V48H8Z'/>";
    assert(render(str("<g transform='scale(2 1)'>", path, "</g>"), pixels));
    // The vertical edges double in thickness, and segments share one mask at joins.
    assert(alpha(pixels[..], 12, 24) == 128 && alpha(pixels[..], 11, 24) == 0);
    assert(alpha(pixels[..], 32, 10) == 128 && alpha(pixels[..], 32, 9) == 0);
    assert(alpha(pixels[..], 16, 12) == 128 && alpha(pixels[..], 32, 32) == 0);
    let shape = "<rect x='4' y='8' width='16' height='12' fill='red' stroke='blue' stroke-width='2'/>";
    let skew = ["skewX(45)", "skewY(45)"];
    let matrix = ["matrix(1 0 1 1 0 0)", "matrix(1 1 0 1 0 0)"];
    var reference: u8[>..] = [];
    for i in 2 {
        assert(render(str("<g transform='", skew[i], "'>", shape, "</g>"), pixels));
        reference.clear();
        reference.append(pixels[..]);
        assert(render(str("<g transform='", matrix[i], "'>", shape, "</g>"), pixels));
        assert(pixels[..] == reference[..]);
    }
    assert(!render(str("<g transform='skewX(90)'>", path, "</g>"), pixels));
    assert(!render(str("<g transform='scale(0 1)'>", path, "</g>"), pixels));
    assert(pixels[..] == reference[..]);
    write_stdout("PASS affine stroke width, shared joins, both skews, singular transforms and limits\n");
}

fn labels_and_metadata() {
    var pixels: u8[>..<] = [];
    let label = "<text x='3' y='45' font-size='22' font-weight='bold' fill='#cc2233'>WIT</text>";
    assert(render(label, pixels));
    var visible: i64 = 0;
    for p in 4096 { if pixels[4 * p + 3] > 0 { visible += 1; } }
    assert(visible > 60);
    var reference: u8[>..] = [];
    reference.append(pixels[..]);
    let grouped = "<g font-weight='700' font-size='22px' fill='#cc2233'><text x='3' y='45'><tspan font-family=\"'Segoe UI'\">WIT</tspan></text></g>";
    let styled = "<style>.label{font-family: Arial, Helvetica, sans-serif; font-size:22px; font-weight:700; fill:#cc2233}</style><text class='label' x='3' y='45'>WIT</text>";
    let meta = "<sodipodi:namedview/><metadata><rdf:RDF><cc:Work><dc:title>caption</dc:title></cc:Work></rdf:RDF></metadata>";
    assert(render(grouped, pixels) && pixels[..] == reference[..]);
    assert(render(styled, pixels) && pixels[..] == reference[..]);
    assert(render(str("<g data-name='&lt;Path&gt;'>", label, meta, "</g>"), pixels) && pixels[..] == reference[..]);
    let bad = ["<text>A&amp;B</text>", "<text>12345678901234567</text>", "<text>中文</text>",
               "<text><tspan>A</tspan><tspan>B</tspan></text>", "<metadata><script/></metadata>",
               "<script/>", "<link/>", "<rect onclick='run()'/>", "<text font-family='url(http://example.invalid/a)'>W</text>"];
    for i in bad.len {
        assert(!render(str(label, bad[i]), pixels));
        assert(pixels[..] == reference[..]);
    }
    let three = str(label, label, label);
    assert(!render(str(three, three, three), pixels));
    assert(!icon_assets::render_svg("<!DOCTYPE svg><svg><text>W</text></svg>", pixels));
    assert(pixels[..] == reference[..]);
    write_stdout("PASS inherited, styled and nested labels, inert metadata, rejected markup and transactional output\n");
}

fn inspect(root: const u8[:]) {
    let names = ["file_type_wit", "file_type_mxml", "folder_type_auth", "folder_type_auth_opened",
                 "folder_type_schema", "folder_type_schema_opened", "folder_type_wit", "folder_type_wit_opened",
                 "file_type_skipper", "file_type_csv", "file_type_cargo", "file_type_flowgorithm", "file_type_tsdown"];
    var pixels: u8[>..] = [];
    for i in names.len {
        assert(icon_assets::decode_icon(root, str(names[i], ".svg"), pixels));
        assert(pixels.len == 16384);
        var visible: i64 = 0;
        var accent: i64 = 0;
        for p in 4096 {
            let offset = p * 4;
            if pixels[offset + 3] == 0 { continue; }
            visible += 1;
            let r = pixels[offset];
            let g = pixels[offset + 1];
            let b = pixels[offset + 2];
            if (i == 0 && r > 220 && g > 220 && b > 220) ||
               (i == 1 && r == 196 && g == 23 && b == 24) ||
               ((i == 2 || i == 3) && r == 239 && g == 200 && b == 0) ||
               ((i == 4 || i == 5) && r == 255 && g == 122 && b == 33) { accent += 1; }
        }
        assert(visible > 60 && (i >= 6 || accent > 10));
    }
    let blocked = ["affinity", "alchemy", "electron", "gimp", "nushell", "polyglot", "vvvvvv", "xaml"];
    for i in blocked.len {
        assert(!icon_assets::decode_icon(root, str("file_type_", blocked[i], ".svg"), pixels));
        assert(pixels.len == 0);
    }
    write_stdout("PASS 13 real artwork assets, label and folder colors, 8 blocked script/link assets\n");
}

fn main() {
    affine_strokes();
    labels_and_metadata();
    let argv = args();
    if argv.len == 2 { inspect(argv[1]); }
}
