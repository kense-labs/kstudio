// Focused P2 undo/redo acceptance for the pure-K workspace replacement journal.
import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.k_tools;

fn disk_is(path: const u8[:], expected: const u8[:]) -> bool {
    var data: u8[>..] = [];
    return os::read_file(path, data) && data[..] == expected;
}

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-undo-redo-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let first = str(root[..], "/first.k");
    let second = str(root[..], "/second.k");
    let before_first = "id=12\nkeep\n";
    let before_second = "id=34\nkeep\n";
    let after_first = "12-id\nkeep\n";
    let after_second = "34-id\nkeep\n";
    assert(os::write_file_atomic(first, before_first));
    assert(os::write_file_atomic(second, before_second));

    var hits: k_tools::SearchHit[>..] = [];
    let query = "(id)=([0-9]+)";
    assert(k_tools::search_workspace_ex(root[..], query, true, false, true, "*.k", "", hits));
    assert(hits.len == 2);
    var journal: k_tools::PlannedFile[>..] = [];
    var originals: u8[>..] = [];
    var replacements: u8[>..] = [];
    let files, matches = k_tools::replace_recorded(root[..], hits[..], query, "$2-$1", true, false, false,
                                                   true, false, journal, originals, replacements);
    assert(files == 2 && matches == 2 && journal.len == 2);
    assert(disk_is(first, after_first) && disk_is(second, after_second));

    assert(k_tools::replay_recorded(root[..], journal[..], originals[..], replacements[..], false) == 2);
    assert(disk_is(first, before_first) && disk_is(second, before_second));
    assert(k_tools::replay_recorded(root[..], journal[..], originals[..], replacements[..], true) == 2);
    assert(disk_is(first, after_first) && disk_is(second, after_second));

    // A changed file rejects the whole transaction before the first write.
    assert(os::write_file_atomic(second, "outside\n"));
    assert(k_tools::replay_recorded(root[..], journal[..], originals[..], replacements[..], false) == -1);
    assert(disk_is(first, after_first) && disk_is(second, "outside\n"));
    assert(os::write_file_atomic(second, after_second));

    // Corrupt spans are rejected without touching disk.
    var corrupt: k_tools::PlannedFile[>..] = [];
    corrupt.append(journal[..]);
    corrupt[0].old_end = originals.len + 1;
    assert(!k_tools::valid_journal_span(corrupt[0].old_start, corrupt[0].old_end, originals.len));
    assert(k_tools::replay_recorded(root[..], corrupt[..], originals[..], replacements[..], false) == -1);
    assert(disk_is(first, after_first) && disk_is(second, after_second));
    write_stdout("PASS workspace journal replaces, replays and fails closed on stale or corrupt state\n");
}
