import std;
import kstudio from "..";
import kstudio.src.infrastructure.coretext_text;

fn main() {
    assert(coretext_text::ui_weight(0) == 400.0);
    assert(coretext_text::ui_weight(1) == 400.0);
    assert(coretext_text::ui_weight(2) == 600.0);
    assert(coretext_text::ui_weight(3) == 700.0);
    assert(coretext_text::sprite_bitmap_width(35, 0) == 35);
    assert(coretext_text::sprite_bitmap_width(35, 2) == 36);
    assert(coretext_text::atlas_side() == 2048);
    assert(coretext_text::fits_atlas_axis(1, 2046));
    assert(!coretext_text::fits_atlas_axis(1, 2047));
    assert(!coretext_text::fits_atlas_axis(2047, 1));
    assert(!coretext_text::fits_atlas_axis(-1, 1));
    assert(!coretext_text::fits_atlas_axis(12, 0));

    let d204 = coretext_text::dilation_for_rgb(204, 204, 204);
    let d157 = coretext_text::dilation_for_rgb(157, 157, 157);
    assert(d204 >= 0 && d204 <= 4);
    assert(d157 >= 0 && d157 <= 4);
    assert(d204 == 3);
    assert(coretext_text::clamp_dilation(-3) == 0);
    assert(coretext_text::clamp_dilation(9) == 4);
    assert(coretext_text::clamp_dilation(2) == 2);
    assert(coretext_text::preview_tab_italic("欢迎"));
    assert(coretext_text::preview_tab_italic("Welcome"));
    assert(!coretext_text::preview_tab_italic("启动"));

    let qx, qv = coretext_text::quantize_axis(10.25, 4);
    assert(qv >= 0 && qv < 4);
    assert(qx == 10.0 || qx == 11.0);

    let base = coretext_text::chromium_baseline(24.0, 13.0, 3.0, 2.0);
    assert(base > 0.0 && base < 24.0);

    if !coretext_text::ensure_init() {
        print("PASS coretext_text contracts; CoreText unavailable on this host\n");
        return;
    }
    assert(coretext_text::available());
    assert(coretext_text::layout_line("启", 19.5, 0, false));
    assert(coretext_text::shaped_count() >= 1);
    let g0 = coretext_text::shaped_glyph(0);
    assert(g0.gid > 0);
    let dil = coretext_text::dilation_for_rgb(204, 204, 204);
    let sid = coretext_text::raster_sprite(g0.face, g0.gid, 19.5, dil, 2, false);
    assert(sid >= 0);
    let sp = coretext_text::sprite_at(sid);
    assert(sp.bw > 0 && sp.bh > 0);
    assert(sp.bw == coretext_text::sprite_bitmap_width(sp.bw - 1, 2) || sp.bw >= 2);
    let small = coretext_text::raster_sprite_scaled(g0.face, g0.gid, 19.5, dil, 2, false, 1.0);
    assert(small >= 0 && coretext_text::sprite_at(small).bh < sp.bh);
    assert(coretext_text::layout_line("KStudio", 35.1, 0, false));
    assert(coretext_text::shaped_count() >= 7);
    assert(coretext_text::layout_ascent() > 30.0);
    assert(coretext_text::layout_descent() > 0.0);
    let heading_base = coretext_text::chromium_baseline(42.0, coretext_text::layout_ascent(), coretext_text::layout_descent(), 2.0);
    assert(heading_base > 33.0 && heading_base < 35.0);
    assert(coretext_text::layout_line("欢迎", 13.0, 0, true));
    assert(coretext_text::shaped_count() >= 2);
    print("PASS coretext_text contracts, dilation, layout and sprite raster\n");
}
