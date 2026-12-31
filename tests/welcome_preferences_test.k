import std;
import os;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.walkthrough;
import kstudio.src.infrastructure.storage;

fn main() {
    for mask in 512 {
        var progress = walkthrough::Progress { .. };
        var legacy: bool[5] = [false, true, true, false, true];
        for category in 2 {
            var done: i64 = 0;
            var first: i64 = -1;
            let begin: i64 = if category == 0 { 0 } else { 2 };
            let limit: i64 = if category == 0 { 2 } else { 9 };
            for step in 9 {
                let belongs = step >= begin && step < limit;
                assert(walkthrough::contains(category, step) == belongs);
                if !belongs { continue; }
                let marked = ((mask >> step) & 1) == 1;
                if marked { done += 1; } else if first < 0 { first = step; }
                walkthrough::set_complete(progress, legacy[..], category, step, marked);
                walkthrough::set_complete(progress, legacy[..], 1 - category, step, !marked);
                assert(walkthrough::completed(progress, legacy[..], step) == marked);
            }
            assert(walkthrough::count(progress, legacy[..], category) == done);
            assert(progress.hidden[category] == (done == limit - begin));
            var page = walkthrough::Page { .. };
            walkthrough::select_category(page, progress, legacy[..], category);
            assert(page.category == category);
            let expected_step = if first < 0 { begin } else { first };
            assert(page.selected == expected_step);
        }
        assert(legacy[1] && legacy[2] && legacy[4]);
    }
    assert(!walkthrough::contains(-1, 0) && !walkthrough::contains(2, 2));
    assert(walkthrough::extra_index(-1) == -1 && walkthrough::extra_index(9) == -1);
    print("PASS 512 progress combinations, independent categories, invalid steps and first unfinished step\n");
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-welcome-prefs-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    var prefs = kense_storage::DesktopPrefs { .. };
    var loaded = kense_storage::DesktopPrefs { .. };
    for mask in 32 {
        var expected: i64 = 0;
        for step in 5 {
            prefs.walkthrough_done[step] = ((mask >> step) & 1) == 1;
            if prefs.walkthrough_done[step] { expected += 1; }
        }
        prefs.walkthrough_open_idx = (mask % 5) as! i32;
        for step in 7 { prefs.walkthrough_progress.extra[step] = ((mask >> (step % 5)) & 1) == 1; }
        prefs.walkthrough_progress.hidden[0] = mask % 2 == 0;
        prefs.walkthrough_progress.hidden[1] = mask % 4 < 2;
        prefs.show_welcome_startup = mask % 2 == 1;
        assert(kense_storage::save_prefs(dir[..], prefs));
        assert(kense_storage::load_prefs(dir[..], loaded));
        assert(loaded.show_welcome_startup == prefs.show_welcome_startup);
        assert(loaded.walkthrough_open_idx == prefs.walkthrough_open_idx);
        for step in 7 { assert(loaded.walkthrough_progress.extra[step] == prefs.walkthrough_progress.extra[step]); }
        for index in 2 { assert(loaded.walkthrough_progress.hidden[index] == prefs.walkthrough_progress.hidden[index]); }
        for step in 5 { assert(loaded.walkthrough_done[step] == prefs.walkthrough_done[step]); }
        assert(ide_state::walkthrough_count(loaded.walkthrough_done[..]) == expected);
    }
    let path = str(dir[..], "/desktop.json");
    assert(os::write_file_atomic(path, "{\"walkthrough_open_idx\":4294967297}"));
    assert(!kense_storage::load_prefs(dir[..], loaded));
    assert(os::write_file_atomic(path, "{\"version\":1,\"walkthrough_open_idx\":4294967297}"));
    assert(kense_storage::load_prefs(dir[..], loaded));
    assert(loaded.walkthrough_open_idx == 0 && loaded.show_welcome_startup);
    for step in 7 { assert(!loaded.walkthrough_progress.extra[step]); }
    assert(!loaded.walkthrough_progress.hidden[0] && !loaded.walkthrough_progress.hidden[1]);
    assert(loaded.walkthrough_done[0] && ide_state::walkthrough_count(loaded.walkthrough_done[..]) == 1);
    assert(ide_state::restore_walkthrough_step(-1) == 0 && ide_state::restore_walkthrough_step(5) == 0);
    print("PASS 32 walkthrough combinations, desktop preference round trip, legacy defaults, invalid indices\n");
}
