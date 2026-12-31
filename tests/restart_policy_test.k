import std;
import kstudio from "..";
import kstudio.src.domain.window_lifecycle;

fn main() {
    for flags in 64 {
        let request = (flags & 1) != 0;
        let current = (flags & 2) != 0;
        let dirty = (flags & 4) != 0;
        let blocked = (flags & 8) != 0;
        let busy = (flags & 16) != 0;
        let quiet = (flags & 32) != 0;
        let action = window_lifecycle::restart_action(request, current, dirty, blocked, busy, quiet);
        if !request || !current || dirty || blocked { assert(action == window_lifecycle::RESTART_CANCEL); }
        else if !busy && quiet { assert(action == window_lifecycle::RESTART_START); }
        else { assert(action == window_lifecycle::RESTART_WAIT); }
    }
    assert(!window_lifecycle::idle_elapsed(-1, 99999));
    assert(!window_lifecycle::idle_elapsed(200, 199));
    assert(!window_lifecycle::idle_elapsed(200, 5199));
    assert(window_lifecycle::idle_elapsed(200, 5200));
    assert(window_lifecycle::idle_elapsed(0, 9223372036854775807));
    assert(!window_lifecycle::idle_elapsed(9223372036854775807, 0));
    print("PASS 64 restart combinations, unset, rollback, exact threshold and integer limits\n");
}
