// Named workbench layouts persist with the workspace state and restore safely.
import std;
import os;
import kstudio from "..";
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.domain.named_layouts;
import kstudio.src.domain.ide_state;

fn main() {
    assert(kense_workspace::primary_sidebar_destination(false, false));
    assert(!kense_workspace::primary_sidebar_destination(true, false));
    assert(!kense_workspace::primary_sidebar_destination(true, true));
    assert(!kense_workspace::primary_sidebar_destination(false, true));
    assert(kense_workspace::status_bar_height(false) == 0);
    assert(kense_workspace::status_bar_height(true) == 28);
    var align = ide_state::PANEL_ALIGN_CENTER;
    for i in 4 {
        assert(align == i);
        assert(ide_state::panel_spans_sidebar(align, false) == (i == 1 || i == 3));
        assert(ide_state::panel_spans_sidebar(align, true) == (i == 2 || i == 3));
        assert(ide_state::stored_panel_align(i) == align);
        align = ide_state::next_panel_align(align);
    }
    assert(align == ide_state::PANEL_ALIGN_CENTER);
    assert(ide_state::stored_panel_align(-1) == 0 && ide_state::stored_panel_align(4294967297) == 0);
    assert(ide_state::next_panel_align(2147483647) == 0);
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-layouts-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };

    var ws = kense_storage::PersistedWorkspace { .. };
    var layout = named_layouts::NamedLayout {
        name: "review",
        mode: 1,
        density: named_layouts::LAYOUT_DENSITY_COMPACT,
        primary_sidebar: false,
        secondary_sidebar: true,
        bottom_panel: true,
        sidebar_on_right: true,
        primary_width: 280,
        secondary_width: 360,
        bottom_height: 260,
        panel_align: ide_state::PANEL_ALIGN_RIGHT,
        status_bar_visible: false,
        ..
    };
    assert(kense_storage::upsert_named_layout(ws, layout));
    assert(!kense_storage::upsert_named_layout(ws, named_layouts::NamedLayout { name: "", .. }));
    assert(kense_storage::apply_named_layout(ws, "review"));
    assert(!ws.ide_sidebar && ws.sidebar_on_right && !ws.ide_right_panel && ws.ide_bottom_panel);
    assert(ws.ide_sidebar_w == 280 && ws.ide_right_w == 360 && ws.ide_bottom_h == 260);
    assert(ws.layout_density == ide_state::DENSITY_COMPACT && ws.active_named_layout == 0);

    assert(!ws.status_bar_visible && ws.panel_align == ide_state::PANEL_ALIGN_RIGHT);
    assert(kense_storage::save_workspace_state(tmp[..], ws));
    var restored = kense_storage::PersistedWorkspace { .. };
    assert(kense_storage::load_workspace_state(tmp[..], restored));
    assert(restored.sidebar_on_right && !restored.ide_right_panel && !restored.status_bar_visible);
    assert(restored.panel_align == ide_state::PANEL_ALIGN_RIGHT);
    assert(restored.named_layouts[0].panel_align == ide_state::PANEL_ALIGN_RIGHT);
    assert(!restored.named_layouts[0].status_bar_visible && restored.named_layouts[0].secondary_sidebar);
    assert(restored.named_layouts.len == 1 && restored.named_layouts[0].name[..] == "review");
    assert(restored.named_layouts[0].sidebar_on_right && restored.named_layouts[0].bottom_height == 260);
    assert(restored.active_named_layout == 0 && restored.layout_density == ide_state::DENSITY_COMPACT);
    assert(kense_storage::delete_named_layout(restored, "review"));
    assert(restored.named_layouts.len == 0 && restored.active_named_layout == -1);
    assert(!kense_storage::delete_named_layout(restored, "missing"));
    assert(os::write_file_atomic(str(tmp[..], "/workspace_state.json"), "{\"version\":1,\"ide_right_panel\":true}"));
    assert(kense_storage::load_workspace_state(tmp[..], restored));
    assert(!restored.sidebar_on_right && restored.status_bar_visible && restored.ide_right_panel);
    assert(restored.panel_align == ide_state::PANEL_ALIGN_CENTER);
    assert(os::write_file_atomic(str(tmp[..], "/workspace_state.json"), "{\"version\":1,\"panel_align\":4294967297}"));
    assert(kense_storage::load_workspace_state(tmp[..], restored));
    assert(restored.panel_align == ide_state::PANEL_ALIGN_CENTER);
    print("PASS alignment matrix, legacy and malformed workspace fallbacks\n");
    print("PASS named layout create, apply, persistence and delete\n");
}
