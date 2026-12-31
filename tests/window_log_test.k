import std;
import os;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.infrastructure.storage;

fn main() {
    for level in 0..6 {
        for severity in 0..6 {
            assert(ide_state::log_enabled(level as! i32, severity as! i32) == (level <= severity && severity < 5));
        }
    }
    assert(!ide_state::log_enabled(-1, 2) && !ide_state::log_enabled(2, 10));
    var log = ide_state::WindowLog { .. };
    ide_state::record_log(log, ide_state::LOG_INFO, "First", -1);
    assert(log.text[..] == "[0 ms] [Info] First\n");
    ide_state::record_log(log, ide_state::LOG_ERROR, "No\ninjection", 1);
    assert(log.rows == 1);
    for i in 200 { ide_state::record_log(log, ide_state::LOG_WARN, "Next", i); }
    assert(log.rows == 200 && find(log.text[..], "First") < 0 && starts_with(log.text[..], "[0 ms] [Warning] Next\n"));
    assert(find(log.text[..], "[199 ms] [Warning] Next\n") > 0);
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("ks-log-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    assert(kense_storage::load_log_level(dir[..]) == ide_state::LOG_INFO);
    for i in 0..6 {
        assert(kense_storage::save_log_level(dir[..], i as! i32));
        assert(kense_storage::load_log_level(dir[..]) == i as! i32);
    }
    assert(!kense_storage::save_log_level(dir[..], 6));
    assert(kense_storage::load_log_level(dir[..]) == ide_state::LOG_OFF);
    assert(os::write_file_atomic(str(dir[..], "/log-level.txt"), "unexpected"));
    assert(kense_storage::load_log_level(dir[..]) == ide_state::LOG_INFO);
    var saved: u8[>..] = [];
    assert(kense_storage::save_window_log(dir[..], log.text[..]));
    assert(kense_storage::read_window_log(dir[..], saved) && saved[..] == log.text[..]);
    assert(os::write_file_atomic(str(dir[..], "/window.log"), "broken"));
    assert(!kense_storage::read_window_log(dir[..], saved) && saved.len == 0);
    print("PASS 36 thresholds, bounded eviction, persistent levels and damaged log recovery\n");
}
