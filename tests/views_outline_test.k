import std;
import kstudio from "..";
import kstudio.src.domain.workspace;
import kstudio.src.domain.ide_state;

fn test_primary_transitions() {
    for a in kense_workspace::IDE_NAV_COUNT {
        for b in kense_workspace::IDE_NAV_COUNT {
            let current = a;
            let target = b;
            assert(kense_workspace::primary_view_visible(current, target, true, true) == (current != target));
            assert(kense_workspace::primary_view_visible(current, target, false, true));
            assert(kense_workspace::primary_view_visible(current, target, true, false));
            assert(kense_workspace::primary_view_visible(current, target, false, false));
            assert(kense_workspace::displayed_view(current, target, true, true) == current);
            assert(kense_workspace::displayed_view(current, target, false, false) == current);
            assert(kense_workspace::displayed_view(current, target, false, true) == target);
            assert(kense_workspace::displayed_view(current, -1, false, true) == current);
            assert(kense_workspace::displayed_view(current, kense_workspace::IDE_NAV_COUNT, false, true) == current);
        }
    }
}

fn test_outline_kinds() {
    assert(ide_state::outline_label(ide_state::outline_kind(5)) == "struct");
    assert(ide_state::outline_label(ide_state::outline_kind(11)) == "struct");
    assert(ide_state::outline_label(ide_state::outline_kind(23)) == "struct");
    assert(ide_state::outline_label(ide_state::outline_kind(6)) == "fn");
    assert(ide_state::outline_label(ide_state::outline_kind(9)) == "fn");
    assert(ide_state::outline_label(ide_state::outline_kind(12)) == "fn");
    assert(ide_state::outline_label(ide_state::outline_kind(10)) == "enum");
    assert(ide_state::outline_label(ide_state::outline_kind(22)) == "enum");
    assert(ide_state::outline_label(ide_state::outline_kind(14)) == "const");
    assert(ide_state::outline_label(ide_state::outline_kind(999)) == "symbol");
    assert(ide_state::outline_label(ide_state::SYM_HEADING) == "#");
    assert(!ide_state::valid_outline_line(-1, 4));
    assert(!ide_state::valid_outline_line(0, 0));
    assert(ide_state::valid_outline_line(0, 4));
    assert(ide_state::valid_outline_line(3, 4));
    assert(!ide_state::valid_outline_line(4, 4));
}

fn test_palette_actions() {
    assert(ide_state::palette_command(0) == ide_state::KCMD_OPEN_SETTINGS);
    assert(ide_state::palette_command(3) == ide_state::KCMD_TOGGLE_TERMINAL);
    assert(ide_state::palette_command(4) == ide_state::KCMD_SPLIT_EDITOR);
    assert(ide_state::palette_command(7) == ide_state::KCMD_SAVE_FILE);
    assert(ide_state::palette_command(10) == ide_state::KCMD_TOGGLE_THEME);
    assert(ide_state::palette_command(5) == -1);
    for row in 0..36 {
        assert(ide_state::palette_available(row, true, true, true));
        let independent = (row < 4 || row > 7) && (row < 22 || row > 24) && row != 27 && row != 28 && row != 32;
        assert(ide_state::palette_available(row, false, false, false) == independent);
    }
    assert(!ide_state::palette_available(-1, true, true, true));
    assert(!ide_state::palette_available(36, true, true, true));
    assert(ide_state::show_terminal_after_toggle(true, ide_state::BOTTOM_TAB_OUTPUT));
    assert(ide_state::show_terminal_after_toggle(false, ide_state::BOTTOM_TAB_TERMINAL));
    assert(!ide_state::show_terminal_after_toggle(true, ide_state::BOTTOM_TAB_TERMINAL));
}

fn test_editor_navigation() {
    assert(ide_state::middle_step(-9223372036854775807) == -6);
    assert(ide_state::middle_step(-160) == -6);
    assert(ide_state::middle_step(-80) == -3);
    assert(ide_state::middle_step(-9) == -1);
    assert(ide_state::middle_step(-8) == 0 && ide_state::middle_step(8) == 0);
    assert(ide_state::middle_step(9) == 1);
    assert(ide_state::middle_step(80) == 3);
    assert(ide_state::middle_step(160) == 6);
    assert(ide_state::middle_step(9223372036854775807) == 6);
    assert(!ide_state::middle_tick_due(99, 100));
    assert(!ide_state::middle_tick_due(131, 100));
    assert(ide_state::middle_tick_due(132, 100));
    assert(ide_state::tab_leaves_editor(true, true, true, false));
    assert(!ide_state::tab_leaves_editor(false, true, true, false));
    assert(!ide_state::tab_leaves_editor(true, false, true, false));
    assert(!ide_state::tab_leaves_editor(true, true, false, false));
    assert(!ide_state::tab_leaves_editor(true, true, true, true));
}

fn test_restored_chrome() {
    assert(ide_state::clamp_status_theme(false, false) == ide_state::SB_NO_FOLDER);
    assert(ide_state::clamp_status_theme(true, false) == ide_state::SB_NORMAL);
    assert(ide_state::clamp_status_theme(true, true) == ide_state::SB_DEBUGGING);
    assert(ide_state::clamp_status_theme(false, true) == ide_state::SB_DEBUGGING);
    assert(kense_workspace::clamp_sidebar_width(312, 1280) == 312);
    assert(kense_workspace::clamp_bottom_panel_height(260, 800) == 260);
}

fn main() {
    test_restored_chrome();
    test_editor_navigation();
    test_palette_actions();
    test_primary_transitions();
    test_outline_kinds();
    print("PASS restored dimensions, status themes, middle scroll, Tab focus, palette command/context matrix, terminal visibility, six-view transition matrix, transient preview, symbol kinds and line bounds\n");
}
