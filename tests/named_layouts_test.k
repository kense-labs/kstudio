import std;
import kstudio from "..";
import kstudio.src.domain.named_layouts;

fn main() {
    var layouts: named_layouts::NamedLayout[>..] = [];
    var compact = named_layouts::NamedLayout {
        name: "coding",
        mode: 1,
        density: named_layouts::LAYOUT_DENSITY_COMPACT,
        primary_width: 280,
        secondary_width: 360,
        bottom_height: 220,
        ..
    };
    assert(named_layouts::name_fits("coding"));
    assert(!named_layouts::name_fits(""));
    assert(named_layouts::layout_valid(compact));
    assert(named_layouts::store(layouts, compact));
    assert(named_layouts::find_layout(layouts[..], "coding") == 0);
    compact.bottom_height = 300;
    assert(named_layouts::store(layouts, compact) && layouts.len == 1);
    assert(layouts[0].bottom_height == 300);
    var invalid = compact;
    invalid.primary_width = 1;
    assert(!named_layouts::store(layouts, invalid));
    assert(named_layouts::remove(layouts, "coding") && layouts.len == 0);
    assert(!named_layouts::remove(layouts, "missing"));
    print("PASS bounded named layout registry and replacement semantics\n");
}
