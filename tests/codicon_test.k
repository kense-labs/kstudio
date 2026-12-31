import std;
import gfx;
import kui;
import kstudio from "..";
import kstudio.src.interfaces.codicon;
import kstudio.src.interfaces.codicon_mask;

fn test_planes() {
    var pixels: u8[>..<] = [];
    assert(!codicon_mask::load_plane(pixels, -1, 32));
    assert(!codicon_mask::load_plane(pixels, 24, 32));
    assert(!codicon_mask::load_plane(pixels, 0, 36));
    assert(codicon_mask::PLANES.len == 24 * codicon_mask::BLOCK_BYTES);
    let sizes: i64[7] = [24, 32, 40, 48, 64, 80, 96];
    for id in 24 {
        var offset = 0;
        for dim in sizes {
            assert(codicon_mask::plane_offset(dim) == offset);
            assert(codicon_mask::load_plane(pixels, id, dim));
            assert(pixels.len == 4 * dim * dim);
            var partial = false;
            for i in dim * dim {
                let alpha = pixels[4 * i + 3];
                if alpha > 0 && alpha < 255 { partial = true; }
                assert(alpha == codicon_mask::PLANES[id * codicon_mask::BLOCK_BYTES + offset + i]);
            }
            assert(partial);
            offset += dim * dim;
        }
        assert(offset == codicon_mask::BLOCK_BYTES);
    }
}

fn test_mask() {
    assert(codicon_mask::coverage_alpha(0, false) == 0);
    assert(codicon_mask::coverage_alpha(16, true) == 255);
    assert(codicon_mask::coverage_alpha(8, true) == 127);
    assert(codicon_mask::coverage_alpha(8, false) == 128);
    assert(codicon_mask::chord_count(0) == 2);
    assert(codicon_mask::chord_count(32) == 16);
    assert(codicon_mask::chord_count(512) == 64);
    var pixels: u8[>..<] = [];
    let rect = "<svg viewBox=\"0 0 16 16\"><path d=\"M0 0H16V4H0Z\"/></svg>";
    assert(codicon_mask::raster(pixels, rect, 2));
    assert(pixels.len == 16 && pixels[3] == 128 && pixels[7] == 128 && pixels[11] == 0 && pixels[15] == 0);
    let lower = "<svg viewBox=\"0 0 16 16\"><path d=\"M0 4H16V8H0Z\"/></svg>";
    assert(codicon_mask::raster(pixels, lower, 2));
    assert(pixels[3] == 127 && pixels[7] == 127 && pixels[11] == 0 && pixels[15] == 0);
    assert(!codicon_mask::raster(pixels, rect, 1));
    assert(!codicon_mask::raster(pixels, rect, 257));
    assert(!codicon_mask::raster(pixels, "<svg viewBox=\"0 0 16 16\"><path opacity=\"0.5\" d=\"M0 0H16V4H0Z\"/></svg>", 16));
    assert(!codicon_mask::raster(pixels, codicon::SVG_LAYOUT, 64));
    assert(codicon_mask::raster(pixels, codicon::SVG_NEW_FILE, 80));
    assert(pixels.len == 25600);
    assert(codicon_mask::raster(pixels, codicon::SVG_FILES, 96));
    assert(pixels.len == 36864);
    assert(!codicon_mask::raster(pixels, "<svg viewBox=\"0 0 16 16\"><path d=\"M0 0C5Z\"/></svg>", 16));
}

fn main() {
    test_planes();
    test_mask();
    assert(codicon::supersample_dim(32) == 64);
    assert(codicon::supersample_dim(48) == 96);
    assert(codicon::supersample_dim(16) == 32);
    assert(codicon::supersample_dim(36) == 72);
    assert(codicon::supersample_dim(0) == 2);

    let key_a = codicon::cache_key(0, 64, 204, 204, 204);
    let key_b = codicon::cache_key(1, 64, 204, 204, 204);
    let key_c = codicon::cache_key(0, 96, 204, 204, 204);
    let key_d = codicon::cache_key(0, 64, 134, 134, 134);
    assert(key_a > 0 && key_a != key_b && key_a != key_c && key_a != key_d);
    assert(codicon::cache_key(0, 64, 255, 255, 255) % 16777216 == 16777215);
    assert(codicon::cache_byte_len(2) == 16 && codicon::cache_byte_len(64) == 16384 && codicon::cache_byte_len(4096) == 67108864);

    assert(codicon::kind_id(codicon::Codicon.Layout) == 0);
    assert(codicon::kind_id(codicon::Codicon.Ellipsis) == 15);
    assert(codicon::kind_id(codicon::Codicon.NewFile) == 16);
    assert(codicon::kind_id(codicon::Codicon.CloseSmall) == 23);

    codicon::clear_cache();
    assert(codicon::cache_entry_count() == 0);

    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    ui.begin_frame(200.0, 100.0, 2.0);

    var phys = round(16.0 * gfx::pixel_density()) as! i64;
    if phys < 1 { phys = 1; }
    let expected_dim = codicon::supersample_dim(phys);
    let col = kui_ui::rgb(0xCCCCCC);
    let root = kui_ui::div(ui).size_full()
        .child(codicon::icon_el(ui, codicon::Codicon.Layout, 16.0, col))
        .child(codicon::icon_el(ui, codicon::Codicon.Layout, 16.0, col))
        .child(codicon::icon_el(ui, codicon::Codicon.Layout, 16.0, col.with_alpha(0.5)))
        .child(codicon::icon_el(ui, codicon::Codicon.Bell, 16.0, col))
        .child(codicon::icon_el(ui, codicon::Codicon.Layout, 16.0, kui_ui::rgb(0x868686)));

    var dl = kui_ui::DrawList { .. };
    kui_ui::finish_frame(ui, dl, root.idx);

    assert(dl.rasters.len == 5);
    assert(codicon::cache_entry_count() == 3);

    let r0 = dl.rasters[0];
    assert(r0.width == expected_dim && r0.height == expected_dim);
    assert(abs(r0.rect.size.width - 16.0) < 0.001 && abs(r0.rect.size.height - 16.0) < 0.001);

    var nonzero_alpha: i64 = 0;
    var zero_alpha: i64 = 0;
    let base = r0.offset;
    let count = expected_dim * expected_dim;
    for i in 0..count {
        let at = base + i * 4;
        assert(dl.pixels[at] == 204 && dl.pixels[at + 1] == 204 && dl.pixels[at + 2] == 204);
        if dl.pixels[at + 3] > 0 { nonzero_alpha += 1; } else { zero_alpha += 1; }
    }
    assert(nonzero_alpha > 0 && zero_alpha > 0);

    // Second raster is an identical cached texture with full opacity; third has opacity 0.5.
    assert(dl.rasters[1].offset != r0.offset);
    assert(dl.rasters[2].opacity > 0.49 && dl.rasters[2].opacity < 0.51);
    assert(dl.rasters[0].opacity > 0.99);

    codicon::clear_cache();
    assert(codicon::cache_entry_count() == 0);
    print("PASS codicon supersampled raster, monochrome RGB normalization, alpha and cache contracts\n");
}
