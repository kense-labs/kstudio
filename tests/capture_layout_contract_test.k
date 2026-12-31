import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.workspace;

fn main() {
    // 1024px command center spans [342.5, 733.5), history starts at 282.5.
    assert(kense_workspace::point_in_drag_zones(120, 18, 35, 108, 282, 734, 962));
    assert(kense_workspace::point_in_drag_zones(800, 18, 35, 108, 282, 734, 962));
    assert(!kense_workspace::point_in_drag_zones(90, 4, 35, 108, 282, 734, 962));
    assert(!kense_workspace::point_in_drag_zones(290, 18, 35, 108, 282, 734, 962));
    assert(!kense_workspace::point_in_drag_zones(733, 18, 35, 108, 282, 734, 962));
    assert(!kense_workspace::point_in_drag_zones(962, 18, 35, 108, 282, 734, 962));
    assert(!kense_workspace::point_in_drag_zones(180, 35, 35, 108, 282, 734, 962));
    assert(ide_state::command_center_width_px(0) == 2);
    assert(ide_state::command_center_width_px(65535) == 24905);
    for width in 1..4097 {
        let current = ide_state::command_center_width_px(width as! i32);
        let previous = ide_state::command_center_width_px((width - 1) as! i32);
        assert(current == previous || current == previous + 1);
    }
    assert(ide_state::command_center_width_px(800) == 306);
    assert(ide_state::command_center_width_px(960) == 367);
    assert(ide_state::command_center_width_px(1024) == 391);
    assert(ide_state::command_center_width_px(1025) == 392);
    assert(ide_state::command_center_width_px(1280) == 488);
    assert(ide_state::workbench_inset_px(true) == 0);
    assert(ide_state::workbench_inset_px(false) == 4);
    assert(!ide_state::activity_selected(false, 0, 0));
    assert(ide_state::activity_selected(true, 0, 0));
    assert(!ide_state::activity_selected(true, 0, 1));
    assert(!ide_state::testing_activity_visible(false, false, false));
    assert(ide_state::testing_activity_visible(true, false, false));
    assert(ide_state::testing_activity_visible(false, true, false));
    assert(ide_state::testing_activity_visible(false, false, true));
    assert(ide_state::welcome_stacked(400));
    assert(!ide_state::welcome_stacked(401));
    assert(!ide_state::welcome_heading_visible(400, 601));
    assert(!ide_state::welcome_heading_visible(401, 600));
    assert(ide_state::welcome_heading_visible(401, 601));
    assert(ide_state::capture_welcome_visibility(true, false));
    assert(ide_state::capture_welcome_visibility(true, true));
    assert(!ide_state::capture_welcome_visibility(false, false));
    assert(ide_state::capture_welcome_visibility(false, true));
    assert(ide_state::capture_welcome_startup_visibility(true, false));
    assert(ide_state::capture_welcome_startup_visibility(true, true));
    assert(!ide_state::capture_welcome_startup_visibility(false, false));
    assert(ide_state::capture_welcome_startup_visibility(false, true));
    print("PASS capture layout geometry contract\n");
}
