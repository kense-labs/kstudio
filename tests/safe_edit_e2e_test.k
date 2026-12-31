// Standalone regression coverage: real files in a private temporary workspace.
import std;
import os;
import kstudio from "..";
import kstudio.src.domain.text_buffer;
import kstudio.src.infrastructure.k_tools;

fn assert_text(b: const text_buffer::TextBuffer&, expected: const u8[:]) {
    var saved: u8[>..] = [];
    assert(text_buffer::can_save(b));
    text_buffer::serialize_text(b, saved);
    assert(saved[..] == expected);
}

fn assert_disk(file: const u8[:], expected: const u8[:]) {
    var actual: u8[>..] = [];
    assert(os::read_file(file, actual));
    assert(actual[..] == expected);
}

fn test_large_buffers() {
    var b = text_buffer::TextBuffer { .. };
    var original: u8[>..] = [];
    for _ in 300000 { original.append("x\n"); }
    original.append("TAIL");
    text_buffer::load_text(b, original[..]);
    assert(b.lines.len == 300001 && b.large_file_mode);
    assert_text(b, original[..]);
    b.cursor_line = 300000;
    text_buffer::insert_codepoint(b, '!');
    var saved: u8[>..] = [];
    text_buffer::serialize_text(b, saved);
    assert(saved.len == original.len + 1 && ends_with(saved[..], "!TAIL"));
    assert(text_buffer::undo(b));
    assert_text(b, original[..]);
    var too_many: u8[>..] = [];
    for _ in text_buffer::MAX_BUF_LINES { too_many.push('\n'); }
    too_many.append("TAIL");
    text_buffer::load_text(b, "keep");
    text_buffer::select_all(b);
    text_buffer::paste_text(b, too_many[..]);
    assert(b.undo_len == 0 && !b.dirty && b.has_sel);
    assert_text(b, "keep");
    text_buffer::load_text(b, too_many[..]);
    assert(!text_buffer::can_save(b));
    text_buffer::insert_codepoint(b, 'x');
    assert(!b.dirty && !text_buffer::can_save(b));
}

fn test_full_line_edits_and_history() {
    var b = text_buffer::TextBuffer { .. };
    var copy_b = text_buffer::TextBuffer { arena_slot: 2, .. };
    var other = text_buffer::TextBuffer { arena_slot: 3, .. };
    var scratch = text_buffer::TextBuffer { arena_slot: 4, .. };
    var original: u8[>..] = [];
    for _ in 600 { original.push('a'); }
    original.append("TAIL");
    text_buffer::load_text(b, original[..]);
    assert(text_buffer::replace_all_in_buffer_ex(b, "a", "b", true, false, true, false, false) == 600);
    assert(text_buffer::clone_buffer(b, copy_b));
    assert(copy_b.arena_slot == 2);
    text_buffer::load_text(scratch, "temporary");
    text_buffer::load_text(other, "fourth");
    text_buffer::load_text(b, "unrelated");
    assert(text_buffer::undo(copy_b));
    assert_text(copy_b, original[..]);
    assert(text_buffer::redo(copy_b));
    var after: u8[>..] = [];
    for _ in 600 { after.push('b'); }
    after.append("TAIL");
    assert_text(copy_b, after[..]);
    copy_b.cursor_col = 3;
    text_buffer::insert_newline(copy_b);
    assert(copy_b.lines.len == 2 && copy_b.lines[1].overflow_len == after.len - 3);
    assert(text_buffer::undo(copy_b));
    assert_text(copy_b, after[..]);
    text_buffer::duplicate_current_line(copy_b);
    assert_text(copy_b, str(after[..], "\n", after[..]));
    text_buffer::move_line_vertical(copy_b, -1);
    text_buffer::toggle_line_comment(copy_b, "//");
    assert_text(copy_b, str("// ", after[..], "\n", after[..]));
    assert(text_buffer::delete_current_line(copy_b));
    assert_text(copy_b, after[..]);
    assert(text_buffer::undo(copy_b));
    assert_text(copy_b, str("// ", after[..], "\n", after[..]));
    var copied: u8[>..] = [];
    text_buffer::select_all(copy_b);
    text_buffer::copy_selection(copy_b, copied);
    assert(copied[..] == str("// ", after[..], "\n", after[..]));
    assert(text_buffer::delete_selection(copy_b));
    assert_text(copy_b, "");
    assert(text_buffer::undo(copy_b));
    assert_text(copy_b, copied[..]);
    var wide: u8[>..] = [];
    for _ in 511 { wide.push('y'); }
    wide.append("中TAIL");
    text_buffer::load_text(b, wide[..]);
    assert(b.lines[0].text.len == 511);
    b.cursor_col = 511;
    text_buffer::delete_forward(b);
    assert_text(b, str(wide[..511], "TAIL"));
    assert(text_buffer::undo(b));
    assert_text(b, wide[..]);
    assert_text(other, "fourth");
    assert_text(scratch, "temporary");
}

fn test_workspace(root: const u8[:]) {
    let file = str(root, "/sample:k");
    let second = str(root, "/second.k");
    var hits: k_tools::SearchHit[>..] = [];
    var original: u8[>..] = [];
    var expected: u8[>..] = [];
    for _ in 300 { original.push('a'); expected.push('b'); }
    original.append("TAIL\r\n");
    expected.append("TAIL\r\n");
    assert(os::write_file_atomic(file, original[..]));
    var request = k_tools::SearchHit { line: 1, .. };
    request.file.append("sample:k");
    hits.push(request);
    let legacy_files, legacy_count = k_tools::replace_in_workspace_ex(root, hits[..], "a", "b", true, false, false, true);
    assert(legacy_files == 1 && legacy_count == 300);
    assert_disk(file, expected[..]);
    assert(os::write_file_atomic(file, original[..]));
    assert(k_tools::search_workspace_ex(root, "a", true, false, true, "", "", hits));
    assert(hits.len == 300);
    let files, count = k_tools::replace_confirmed_hits(root, hits[..], "a", "b", true, false, false, true);
    assert(files == 1 && count == 300);
    assert_disk(file, expected[..]);

    // Same-line exclusion, two matching lines, Unicode and grouped regex.
    let pattern = "(foo|bar)[0-9]{2}";
    assert(os::write_file_atomic(file, "中文foo12 foo33\r\nbar23 END\n"));
    assert(k_tools::search_workspace_ex(root, pattern, true, false, true, "", "", hits));
    assert(hits.len == 3);
    let changed, n = k_tools::replace_confirmed_hits(root, hits[1..2], pattern, "ok", true, false, false, true, true);
    assert(changed == 1 && n == 1);
    assert_disk(file, "中文foo12 ok\r\nbar23 END\n");
    let stale, _ = k_tools::replace_confirmed_hits(root, hits[..], pattern, "x", true, false, false, true);
    assert(stale == -1);
    assert_disk(file, "中文foo12 ok\r\nbar23 END\n");

    assert(os::write_file_atomic(file, "alpha alpha\nalpha"));
    assert(os::write_file_atomic(second, "alpha"));
    assert(k_tools::search_workspace_ex(root, "alpha", true, false, false, "", "", hits));
    assert(hits.len == 4);
    let bad_query, _ = k_tools::replace_confirmed_hits(root, hits[..], "other", "beta", true, false, false, false);
    assert(bad_query == -1);
    assert(os::write_file_atomic(second, "bravo"));
    let rejected, _ = k_tools::replace_confirmed_hits(root, hits[..], "alpha", "beta", true, false, false, false);
    assert(rejected == -1);
    assert_disk(file, "alpha alpha\nalpha");
    assert_disk(second, "bravo");
    assert(os::write_file_atomic(second, "alpha"));
    assert(chmod(second, 292));
    let readonly, _ = k_tools::replace_confirmed_hits(root, hits[..], "alpha", "beta", true, false, false, false);
    assert(readonly == -1);
    assert_disk(file, "alpha alpha\nalpha");
    assert(chmod(second, 420));
    let old_files, old_n = k_tools::replace_in_workspace(root, hits[..], "alpha", "bar", true);
    assert(old_files == 2 && old_n == 4);
    assert_disk(file, "bar bar\nbar");

    assert(k_tools::search_workspace_pure_k(root, "bar", true, false, hits));
    assert(hits.len == 3);
    var keep: k_tools::SearchHit[>..] = [];
    for i in hits.len { if hits[i].file[..] == "sample:k" && hits[i].line == 1 { keep.push(hits[i]); } }
    assert(keep.len == 1 && keep[0].match_count == 2);
    let changed_rows, matches = k_tools::replace_confirmed_hits(root, keep[..], "bar", "", true, false, false, false);
    assert(changed_rows == 1 && matches == 2);
    assert_disk(file, " \nbar");
    assert_disk(second, "bar");
    assert(k_tools::replace_single_hit(root, "sample:k", 2, "b.r", "foo", true, false, false, true));
    assert_disk(file, " \nfoo");
    assert(!k_tools::replace_single_hit(root, "../file", 1, "foo", "bad", true, false, false));
    assert(k_tools::search_workspace(root, "foo", hits));
    let strict_files, strict_n = k_tools::replace_in_workspace(root, hits[..], "foo", "x", true);
    assert(strict_files == 1 && strict_n == 1);
    assert_disk(file, " \nx");
}

fn test_more_than_128_files(root: const u8[:]) {
    for i in 130 {
        var name: u8[>..] = [];
        name.append(root);
        name.append("/batch_");
        format(name, i);
        assert(os::write_file_atomic(name[..], "match-all-130"));
    }
    var hits: k_tools::SearchHit[>..] = [];
    assert(k_tools::search_workspace_ex(root, "match-all-130", true, false, false, "", "", hits));
    assert(hits.len == 130);
    let n, total = k_tools::replace_confirmed_hits(root, hits[..], "match-all-130", "done", true, false, false, false);
    assert(n == 130 && total == 130);
    for i in hits.len { assert_disk(str(root, "/", hits[i].file[..]), "done"); }
}

fn test_search_completion(root: const u8[:]) {
    var name: u8[>..] = [];
    for _ in 56 { name.append("长"); }
    let file = str(root, "/", name[..], ".txt");
    var before: u8[>..] = [];
    var after: u8[>..] = [];
    for _ in 520 { before.append("OLD_MARK\n"); after.append("NEW_MARK\n"); }
    assert(os::write_file_atomic(file, before[..]));
    var hits: k_tools::SearchHit[>..] = [];
    assert(k_tools::search_workspace_pure_k(root, "OLD_MARK", true, false, hits));
    assert(hits.len == 520);
    assert(k_tools::search_workspace_ex(root, "OLD_MARK", true, false, false, "*.txt", "", hits));
    assert(hits.len == 520 && hits[519].line == 520 && hits[519].file.len > 160);
    var journal: k_tools::PlannedFile[>..] = [];
    var old: u8[>..] = [];
    var updated: u8[>..] = [];
    let n, count = k_tools::replace_recorded(root, hits[..], "OLD_MARK", "NEW_MARK", true, false, false, false, false, journal, old, updated);
    assert(n == 1 && count == 520);
    assert_disk(file, after[..]);
    assert(k_tools::replay_recorded(root, journal[..], old[..], updated[..], false) == 1);
    assert_disk(file, before[..]);
    assert(k_tools::replay_recorded(root, journal[..], old[..], updated[..], true) == 1);
    assert_disk(file, after[..]);
    write_stdout("PASS 520 matches with long UTF-8 paths, exact replace all, undo and redo\n");

    // Unsupported patterns, malformed responses and over-budget scans must never
    // expose a writable prefix or masquerade as a successful empty search.
    assert(k_tools::search_workspace_status(root, "[", true, false, true, "", "", hits) == k_tools::SEARCH_FAILED);
    assert(hits.len == 0);
    assert(k_tools::parse_search_matches(root, "incomplete", k_tools::query_digest(root, "a", true, false, false), hits) == k_tools::SEARCH_FAILED);
    var over: u8[>..] = [];
    for _ in (k_tools::MAX_SEARCH_RECORDS + 1) { over.append("zz\n"); }
    assert(os::write_file_atomic(file, over[..]));
    assert(k_tools::search_workspace_status(root, "zz", true, false, false, "*.txt", "", hits) == k_tools::SEARCH_LIMIT);
    assert(hits.len == 0 && !k_tools::can_replace_search(k_tools::SEARCH_LIMIT, false, 1));
    assert(!k_tools::search_workspace_pure_k(root, "zz", true, false, hits) && hits.len == 0);
    assert_disk(file, over[..]);
    assert(k_tools::search_record_fits(k_tools::MAX_SEARCH_RECORDS - 1, k_tools::MAX_SEARCH_OUTPUT));
    assert(!k_tools::search_record_fits(k_tools::MAX_SEARCH_RECORDS, 0));
    assert(!k_tools::search_record_fits(0, k_tools::MAX_SEARCH_OUTPUT + 1));
    write_stdout("PASS overflow, malformed output and invalid expressions reject incomplete results\n");
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-safe-edit-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    test_workspace(dir[..]);
    test_more_than_128_files(dir[..]);
    test_search_completion(dir[..]);
    test_full_line_edits_and_history();
    test_large_buffers();
    print("PASS: safe edits, real rg scopes, preflight, long lines, independent history and large documents\n");
}
