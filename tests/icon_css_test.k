import std;
import os;
import kgpui;
import kstudio from "..";
import kstudio.src.infrastructure.icon_svg;
import kstudio.src.infrastructure.icon_css;

fn reject(s: const u8[:]) {
    var out: u8[>..] = [];
    out.append("old");
    assert(!icon_css::expand(s, out) && out.len == 0);
}

fn test_cascade() {
    let raw = "<svg viewBox='0 0 2 1'><defs><style type='text/css'>.p{fill:#009900}.accent-1 { fill: #cc0000; }</style></defs><g class='p'><rect width='1' height='1' class='accent-1 p' fill='#111'/><rect x='1' width='1' height='1' class='p' style='fill:#0000bb'/></g><style>.accent-1{fill:#ff0000}</style></svg>";
    var expanded: u8[>..] = [];
    var normalized: u8[>..] = [];
    var rgba: u8[>..<] = [];
    assert(icon_css::expand(raw, expanded));
    assert(find(expanded[..], "<style") < 0 && find(expanded[..], "</style>") < 0);
    assert(icon_svg::normalize(expanded[..], normalized));
    assert(kgpui::raster_svg(rgba, normalized[..], 2, 1));
    assert(rgba.len == 8 && rgba[0] == 255 && rgba[1] == 0 && rgba[2] == 0 && rgba[3] == 255);
    assert(rgba[4] == 0 && rgba[5] == 0 && rgba[6] == 187 && rgba[7] == 255);
    write_stdout("PASS single class selectors, source order, presentation and inline precedence\n");
}

fn test_structure() {
    let raw = "<?xml version='1.0'?><svg><!-- <style>.a{fill:red}</style> --><title>图标</title><g class='a'><desc>kept</desc><path class='abc'/></g><defs><style>.a{fill:url(#color-1)}</style></defs></svg>";
    var expanded: u8[>..] = [];
    assert(icon_css::expand(raw, expanded));
    assert(expanded[..] == "<?xml version='1.0'?><svg><!-- <style>.a{fill:red}</style> --><title>图标</title><g class=\"a\" style=\"fill:url(#color-1);\"><desc>kept</desc><path class='abc'/></g><defs></defs></svg>");
    reject("<svg><style>.a{fill:blue}</style><g class='a'></svg>");
    reject("<svg><style>.a{fill:red}</svg>");
    reject("<svg><style media='print'>.a{fill:blue}</style></svg>");
    reject("<svg><style>@import 'theme.css';</style></svg>");
    reject("<svg><style>.a{fill:url(https://invalid.test/a)}</style></svg>");
    reject("<svg><style>.a{fill:url(#local) url(other)}</style></svg>");
    reject("<svg><style>.a{fill:red\" onload=\"x}</style></svg>");
    reject("<svg><style>.a{stroke:;}</style></svg>");
    reject("<svg><style>.a:hover{fill:red}</style></svg>");
    reject("<svg><style>.a{fill:red!important}</style></svg>");
    reject("<svg><style>.a{fill:red}</style><g class='a' style='fill:\"red\"'/></svg>");
    write_stdout("PASS XML structure, comments, local references, malformed styles and external requests rejected\n");
}

fn test_limits() {
    assert(icon_css::rule_fits(31, 1024) && !icon_css::rule_fits(0, 1025));
    assert(icon_css::expansion_fits(262144, 0) && !icon_css::expansion_fits(262144, 1));
    var many: u8[>..] = [];
    many.append("<svg><style>");
    for i in 33 { many.append(".a{fill:#c00}"); }
    many.append("</style></svg>");
    reject(many[..]);
    // Small input, with many matches that would expand beyond 256 KiB.
    many.clear();
    many.append("<svg><style>.a{fill:");
    for i in 1000 { many.push(' '); }
    many.append("red}</style>");
    for i in 270 { many.append("<g class='a'/>"); }
    many.append("</svg>");
    reject(many[..]);
    write_stdout("PASS selector, declaration and expanded byte budgets\n");
}

fn main() {
    test_cascade();
    test_structure();
    test_limits();
}
