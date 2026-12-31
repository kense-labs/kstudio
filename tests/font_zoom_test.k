// P2 editor slice: editor font zoom keeps the Rust-compatible bounded range.
import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;

fn main() {
    assert(ide_state::clamp_editor_font_size(-1000) == 11);
    assert(ide_state::clamp_editor_font_size(11) == 11);
    assert(ide_state::clamp_editor_font_size(14) == 14);
    assert(ide_state::clamp_editor_font_size(22) == 22);
    assert(ide_state::clamp_editor_font_size(1000) == 22);
    assert(ide_state::clamp_tab_size(-100) == 2);
    assert(ide_state::clamp_tab_size(4) == 4);
    assert(ide_state::clamp_tab_size(100) == 8);
    assert(ide_state::clamp_ui_scale(-1000) == 80 && ide_state::clamp_ui_scale(900) == 150);
    for i in 71 {
        let percent = 80 + i;
        assert(ide_state::scale_step(percent, 0) == 100);
        assert(ide_state::scale_step(percent, 1) == ide_state::clamp_ui_scale(percent + 10));
        assert(ide_state::scale_step(percent, -1) == ide_state::clamp_ui_scale(percent - 10));
    }
    print("PASS editor font zoom and tab size clamp contracts\n");
}
