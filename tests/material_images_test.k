import std;
import kstudio from "..";
import kstudio.src.infrastructure.material_images;

fn main() {
    // All representable premultiplied byte pairs survive PNG rounding.
    for alpha in 256 {
        for component in alpha + 1 {
            let encoded = if alpha == 0 { 0 } else { (component * 255 + alpha / 2) / alpha };
            assert(encoded >= 0 && encoded <= 255 && alpha >= 0 && alpha <= 255);
            let decoded = material_images::atlas_channel(encoded, alpha);
            assert(decoded == (if alpha == 0 { 0 } else { component * 255 / alpha }));
        }
    }
    assert(material_images::atlas_channel(255, 0) == 0);
    assert(!material_images::valid_region(-1, 2, 3));
    assert(!material_images::valid_region(1, 3, 3));
    assert(material_images::pixels("missing-icon").len == 0);
    assert(material_images::load_index());
    assert(material_images::g_entries.len == 1263);
    for i in material_images::g_entries.len {
        let entry = material_images::g_entries[i];
        let id = material_images::INDEX[entry.name_at..entry.name_end];
        assert(material_images::icon_index(id) == i);
        let pixels = material_images::pixels(id);
        if pixels.len != 64 * 64 * 4 { print("Could not decode ", id, "\n"); }
        assert(pixels.len == 64 * 64 * 4);
        var visible = false;
        for j in 4096 { if pixels[j * 4 + 3] > 0 { visible = true; break; } }
        if !visible { print("Invisible icon ", id, "\n"); }
        assert(visible);
    }
    let cached = material_images::g_pixels.len;
    assert(material_images::pixels("folder-src") != material_images::pixels("folder-src-open"));
    assert(material_images::pixels("klang") != material_images::pixels("klang-light"));
    assert(material_images::g_pixels.len == cached);
    print("PASS 1263 embedded Material icons, distinct open folders and light/dark K artwork\n");
}
