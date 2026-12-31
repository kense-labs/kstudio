// Pure domain model for named workbench layouts.
// Persistence and rendering layers consume these bounded presets.
namespace named_layouts;

import std;

const MAX_NAMED_LAYOUTS: i64 = 16;
const MAX_LAYOUT_NAME_BYTES: i64 = 64;
const LAYOUT_DENSITY_COMFORTABLE: i32 = 0;
const LAYOUT_DENSITY_COMPACT: i32 = 1;

struct NamedLayout {
    name: u8[..64] = "",
    mode: i32 = 0,
    density: i32 = LAYOUT_DENSITY_COMFORTABLE,
    primary_sidebar: bool = true,
    secondary_sidebar: bool = false,
    bottom_panel: bool = false,
    sidebar_on_right: bool = false,
    primary_width: i64 = 256,
    secondary_width: i64 = 348,
    bottom_height: i64 = 210,
    panel_align: i32 = 0,
    status_bar_visible: bool = true,
}

fn name_fits(name: const u8[:]) -> bool
    ensures exact: result == (name.len > 0 && name.len <= MAX_LAYOUT_NAME_BYTES)
{
    return name.len > 0 && name.len <= MAX_LAYOUT_NAME_BYTES;
}

fn dimensions_valid(primary_width: i64, secondary_width: i64, bottom_height: i64) -> bool
    ensures primary: !result || (primary_width >= 180 && primary_width <= 360)
    ensures secondary: !result || (secondary_width >= 260 && secondary_width <= 440)
    ensures bottom: !result || (bottom_height >= 110 && bottom_height <= 420)
{
    return primary_width >= 180 && primary_width <= 360 &&
           secondary_width >= 260 && secondary_width <= 440 &&
           bottom_height >= 110 && bottom_height <= 420;
}

fn layout_valid(layout: const NamedLayout&) -> bool {
    return name_fits(layout.name[..]) && (layout.mode == 0 || layout.mode == 1) &&
           (layout.density == LAYOUT_DENSITY_COMFORTABLE || layout.density == LAYOUT_DENSITY_COMPACT) &&
           layout.panel_align >= 0 && layout.panel_align <= 3 &&
           dimensions_valid(layout.primary_width, layout.secondary_width, layout.bottom_height);
}

fn find_layout(layouts: const NamedLayout[:], name: const u8[:]) -> i64 {
    for i in layouts.len { if layouts[i].name[..] == name { return i; } }
    return -1;
}

fn can_store(layouts: const NamedLayout[:], layout: const NamedLayout&) -> bool {
    if !layout_valid(layout) { return false; }
    let existing = find_layout(layouts[..], layout.name[..]);
    return existing >= 0 || layouts.len < MAX_NAMED_LAYOUTS;
}

fn store(layouts: NamedLayout[>..]&, layout: const NamedLayout&) -> bool {
    if !can_store(layouts[..], layout) { return false; }
    let existing = find_layout(layouts[..], layout.name[..]);
    if existing >= 0 { layouts[existing] = layout; return true; }
    layouts.push(layout);
    return true;
}

fn remove(layouts: NamedLayout[>..]&, name: const u8[:]) -> bool {
    let idx = find_layout(layouts[..], name);
    if idx < 0 { return false; }
    for i in (idx + 1)..layouts.len { layouts[i - 1] = layouts[i]; }
    layouts.resize(layouts.len - 1);
    return true;
}
