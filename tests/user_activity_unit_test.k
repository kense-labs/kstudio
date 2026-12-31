import std;
import kstudio from "..";
import kstudio.src.infrastructure.user_activity;

fn main() {
    var t = user_activity::Tracker { .. };
    assert(user_activity::valid_kind(user_activity::ACT_INPUT) && !user_activity::valid_kind(0));
    assert(user_activity::record(t, user_activity::ACT_INPUT, 100, "keyboard"));
    assert(user_activity::record(t, user_activity::ACT_EDIT, 250, "editor"));
    assert(user_activity::record(t, user_activity::ACT_SAVE, 200, "save"));
    assert(t.events.len == 3 && t.last_activity_ms == 250);
    assert(user_activity::idle_for(t, 249) == 0 && user_activity::idle_for(t, 500) == 250);
    user_activity::clear(t);
    assert(t.events.len == 0 && t.last_activity_ms == 0 && user_activity::idle_for(t, 10) == 10);
    print("PASS bounded user activity tracker records monotonic activity and idle duration\n");
}
