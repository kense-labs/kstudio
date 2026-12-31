import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;

fn main() {
    for i in 96 {
        let visible = i + 1;
        let zone = ide_state::zone_rows(visible);
        let room = visible - zone;
        assert(zone >= 0 && zone <= 8 && room >= 1);
        assert(zone == 8 || room == 1);
        for a in 100 {
            let top = ide_state::zone_reveal_top(7, a, room);
            assert(top <= a && a < top + room);
            if a >= 7 && a < 7 + room { assert(top == 7); }
            assert(ide_state::zone_reveal_top(top, a, room) == top);
        }
    }
    assert(ide_state::zone_reveal_top(0, 999999, 1) == 999999);
    assert(ide_state::zone_at(4, 4, 1, 1, false));
    assert(!ide_state::zone_at(4, 4, 1, 1, true));
    assert(!ide_state::zone_at(4, 4, 0, 1, false));
    assert(!ide_state::zone_at(4, 5, 1, 1, false));
    assert(!ide_state::zone_at(-1, -1, 0, 0, false));
    print("PASS view zone viewport matrix, reveal stability, folds and pane isolation\n");
}
