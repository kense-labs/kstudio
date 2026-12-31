import std;
import os;
import kstudio from "..";
import kstudio.src.domain.history_policy;
import kstudio.src.infrastructure.local_history;

fn main() {
    assert(history_policy::capture(true, 0, true, true));
    assert(history_policy::capture(true, 1048576, true, true));
    assert(!history_policy::capture(true, 1048577, true, true));
    assert(!history_policy::capture(true, -1, true, true));
    for i in 32 {
        assert(history_policy::restore((i & 1) != 0, (i & 2) != 0, (i & 4) != 0, (i & 8) != 0, (i & 16) != 0) == (i == 31));
    }
    var profile: u8[>..] = [];
    assert(os::create_temp_dir("ks-history-", profile));
    defer { let _ = os::remove_dir_all(profile[..]); };
    let path = "/root/one/a.txt";
    let other = "/root/two/a.txt";
    var rows: local_history::Version[>..] = [];
    var out: u8[>..] = [];
    assert(local_history::record(profile[..], path, "same", "same"));
    assert(local_history::record(profile[..], path, "a\x00b", "ok"));
    local_history::list_versions(profile[..], path, rows);
    assert(rows.len == 0);
    for i in 14 {
        assert(local_history::record(profile[..], path, str("text-", i), "next"));
    }
    local_history::list_versions(profile[..], path, rows);
    assert(rows.len == 10);
    for i in rows.len {
        assert(local_history::read_version(profile[..], path, rows[i].name[..], out));
        assert(out[..] == str("text-", 13 - i));
    }
    let last = rows[0];
    assert(!local_history::read_version(profile[..], path, "../bad", out));
    assert(local_history::record(profile[..], other, "", "x"));
    local_history::list_versions(profile[..], other, rows);
    assert(rows.len == 1 && local_history::read_version(profile[..], other, rows[0].name[..], out) && out.len == 0);
    var dir: u8[>..] = [];
    assert(local_history::directory(profile[..], other, false, dir));
    assert(os::write_file_atomic(str(dir[..], "/", last.name[..]), "text-13"));
    assert(!local_history::read_version(profile[..], other, last.name[..], out));
    assert(local_history::directory(profile[..], path, false, dir));
    assert(os::write_file_atomic(str(dir[..], "/", last.name[..]), "tampered"));
    assert(!local_history::read_version(profile[..], path, last.name[..], out) && out.len == 0);
    print("PASS 32 guards, byte bounds, retention, empty file, unchanged and binary skip, swapped and corrupt versions\n");
}
