// P2 workbench slice: output scroll lock freezes a captured prefix.
import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;

fn main() {
    assert(ide_state::output_lock_end(false, 4, 10) == 10);
    assert(ide_state::output_lock_end(true, 4, 10) == 4);
    assert(ide_state::output_lock_end(true, 0, 10) == 10);
    assert(ide_state::output_lock_end(true, 12, 10) == 10);
    assert(ide_state::output_lock_end(true, 4, 0) == 0);
    print("PASS output scroll lock prefix contract\n");
}
