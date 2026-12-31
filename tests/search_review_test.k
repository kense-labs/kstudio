import std;
import os;
import kstudio from "..";
import kstudio.src.domain.search_review;
import kstudio.src.infrastructure.k_tools;

fn main() {
    for i in 32 {
        assert(search_review::can_apply((i & 1) != 0, (i & 2) != 0, (i & 4) != 0, (i & 8) != 0, (i & 16) != 0) == (i == 31));
    }
    for count in 130 {
        var first: i64 = 0;
        while first < count {
            let end = search_review::page_end(first, count);
            assert(end > first && end <= count && end - first <= 32);
            if end < count { assert(search_review::previous_page(end) == first); }
            first = end;
        }
        assert(first == count);
    }
    assert(search_review::page_end(9223372036854775800, 9223372036854775807) == 9223372036854775807);
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-review-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let a = str(root[..], "/a.txt");
    let b = str(root[..], "/b.txt");
    assert(os::write_file_atomic(a, "alpha:12\r\n") && os::write_file_atomic(b, "中文:34\n"));
    var hits: k_tools::SearchHit[>..] = [];
    let query = ":([0-9]+)";
    assert(k_tools::search_workspace_status(root[..], query, true, false, true, "", "", hits, true) == k_tools::SEARCH_OK);
    assert(hits.len == 2);
    var files: k_tools::PlannedFile[>..] = [];
    var before: u8[>..] = [];
    var after: u8[>..] = [];
    var spans: k_tools::ChangeSpan[>..] = [];
    let count, matches = k_tools::plan_replacements(root[..], hits[..], query, "[$1]", true, false, false, true, false, files, before, after, spans);
    assert(count == 2 && matches == 2 && spans.len == 2);
    assert(before[..] == "alpha:12\r\n中文:34\n" && after[..] == "alpha[12]\r\n中文[34]\n");
    let first = spans[0];
    assert(before[first.old_start..first.old_end] == ":12" && after[first.new_start..first.new_end] == "[12]");
    var raw: u8[>..] = [];
    assert(os::read_file(a, raw) && raw[..] == "alpha:12\r\n");
    assert(os::write_file_atomic(b, "external"));
    assert(k_tools::replay_recorded(root[..], files[..], before[..], after[..], true) < 0);
    raw.clear();
    assert(os::read_file(a, raw) && raw[..] == "alpha:12\r\n");
    print("PASS 32 decision cases, pagination, regex captures, UTF-8, CRLF, dry run and stale second file guard\n");
}
