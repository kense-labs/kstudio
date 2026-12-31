// Exercise actual Git, including bytes beyond both the UI and command-log limits.
import std;
import os;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.infrastructure.git_ops;

fn disk_is(path: const u8[:], expected: const u8[:]) -> bool {
    var data: u8[>..] = [];
    return os::read_file(path, data) && data[..] == expected;
}

fn git(root: const u8[:], cmd: const u8[:], a: const u8[:], b: const u8[:], out: u8[>..]&) {
    var rc: i32 = -1;
    assert(git_ops::run_git(root, cmd, a, b, "", "", out, rc) && rc == 0);
}

fn check_index(root: const u8[:], rel: const u8[:], expected: const u8[:]) {
    let path = str(root, "/expected");
    assert(os::write_file_atomic(path, expected));
    var actual_id: u8[>..] = [];
    var expected_id: u8[>..] = [];
    git(root, "hash-object", "--", "expected", expected_id);
    git(root, "rev-parse", "--verify", str(":", rel), actual_id);
    assert(actual_id.len > 0 && actual_id[..] == expected_id[..]);
}

fn test_hunks(root: const u8[:]) {
    let rel = "two hunks.txt";
    let path = str(root, "/", rel);
    // Above 64 KiB for a single diff. CRLF and the missing final newline are intentional.
    var text: u8[>..] = [];
    for _ in 12 { text.append("context\r\n"); }
    for _ in 35000 { text.push('A'); }
    let before = str("-- old\r\n", text[..], "old end");
    let both = str("++ new\r\n", text[..], "new end");
    let first = str("++ new\r\n", text[..], "old end");
    let second = str("-- old\r\n", text[..], "new end");
    let stale = str("++ new\r\n", text[..], "stale end");
    assert(os::write_file_atomic(path, before));
    var log: u8[>..] = [];
    assert(git_ops::git_stage(root, rel, log));
    assert(git_ops::git_commit(root, "baseline", log));
    assert(os::write_file_atomic(path, both));
    var preview: ide_state::DiffLine[>..] = [];
    assert(git_ops::git_diff_file(root, rel, false, preview));
    var next: i64 = -1;
    var count: i64 = 0;
    var clipped = false;
    for i in preview.len {
        if preview[i].kind == ide_state::DIFF_HUNK {
            next = i;
            count += 1;
        }
        if preview[i].kind == ide_state::DIFF_ADD && preview[i].text.len == 240 { clipped = true; }
    }
    assert(count == 2 && next > 0 && clipped);
    assert(preview[1].text[..] == "--- old" && preview[2].text[..] == "+++ new");
    let index_path = str(root, "/.git/index");
    var initial_index: u8[>..] = [];
    assert(os::read_file(index_path, initial_index));
    assert(os::write_file_atomic(path, stale));
    assert(!git_ops::git_apply_hunk(root, rel, preview[..], next, false, false, log));
    assert(!git_ops::git_apply_hunk(root, rel, preview[..], next, false, true, log));
    assert(disk_is(path, stale));
    check_index(root, rel, before);
    write_stdout("PASS stale hunk after hidden suffix change leaves worktree and index intact\n");

    assert(os::write_file_atomic(path, both));
    var filtered: ide_state::DiffLine[>..] = [];
    assert(git_ops::git_diff_file(root, rel, false, filtered, true) && filtered.len > 0);
    assert(!git_ops::git_apply_hunk(root, rel, filtered[..], 0, false, false, log));
    assert(!git_ops::git_apply_hunk(root, rel, preview[..], 1, false, false, log));
    assert(!git_ops::git_apply_hunk(root, rel, preview[..], 0, true, true, log));
    assert(!git_ops::git_apply_hunk(root, rel, preview[0..next], 0, false, false, log));
    preview[2].text.clear();
    assert(!git_ops::git_apply_hunk(root, rel, preview[..], 0, false, false, log));
    assert(disk_is(path, both));
    check_index(root, rel, before);
    assert(disk_is(index_path, initial_index[..]));
    write_stdout("PASS filtered, incomplete, modified and invalid hunk previews are read-only\n");

    assert(git_ops::git_diff_file(root, rel, false, preview));
    let lock = str(root, "/.git/index.lock");
    assert(os::write_file_atomic(lock, "index lock held by another writer"));
    assert(!git_ops::git_apply_hunk(root, rel, preview[..], next, false, false, log));
    assert(disk_is(index_path, initial_index[..]) && disk_is(path, both));
    assert(disk_is(lock, "index lock held by another writer"));
    assert(os::delete_file(lock));
    write_stdout("PASS Git index lock failure leaves both files and the writer's lock untouched\n");

    assert(git_ops::git_apply_hunk(root, rel, preview[..], next, false, false, log));
    check_index(root, rel, second);
    assert(disk_is(path, both));
    assert(!git_ops::git_apply_hunk(root, rel, preview[..], 0, false, false, log));
    check_index(root, rel, second);
    write_stdout("PASS stage only the second hunk, preserving 35000-byte lines and EOF\n");

    assert(git_ops::git_diff_file(root, rel, true, preview));
    assert(git_ops::git_apply_hunk(root, rel, preview[..], 0, true, false, log));
    check_index(root, rel, before);
    assert(disk_is(path, both));
    assert(git_ops::git_diff_file(root, rel, false, preview));
    assert(git_ops::git_apply_hunk(root, rel, preview[..], next, false, true, log));
    assert(disk_is(path, first));
    check_index(root, rel, before);
    assert(git_ops::git_diff_file(root, rel, false, preview));
    assert(git_ops::git_apply_hunk(root, rel, preview[..], 0, false, false, log));
    check_index(root, rel, first);
    assert(disk_is(path, first));
    write_stdout("PASS unstage, revert and stage only the selected raw hunk including CRLF and header-like lines\n");
}

fn test_row_cap(root: const u8[:]) {
    let rel = "overflow.txt";
    let path = str(root, "/", rel);
    assert(os::write_file_atomic(path, "original\n"));
    var log: u8[>..] = [];
    assert(git_ops::git_stage(root, rel, log));
    var content: u8[>..] = [];
    for _ in 2100 { content.append("added\n"); }
    assert(os::write_file_atomic(path, content[..]));
    var rows: ide_state::DiffLine[>..] = [];
    assert(git_ops::git_diff_file(root, rel, false, rows) && rows.len == 2000);
    assert(!git_ops::git_apply_hunk(root, rel, rows[..], 0, false, false, log));
    check_index(root, rel, "original\n");
    assert(disk_is(path, content[..]));
    write_stdout("PASS previews cut at the row cap cannot modify the index\n");
}

fn reject_path(root: const u8[:], rel: const u8[:]) {
    var log: u8[>..] = [];
    assert(!git_ops::git_stage(root, rel, log));
    assert(!git_ops::git_unstage(root, rel, log));
    assert(!git_ops::git_discard(root, rel, log));
    assert(!git_ops::git_discard_untracked(root, rel, log));
}

fn test_literal_paths(root: const u8[:]) {
    let special = ":(glob)*.k";
    let target = str(root, "/", special);
    let other = str(root, "/other.k");
    let folder = str(root, "/folder");
    let child = str(folder, "/child.k");
    var log: u8[>..] = [];
    assert(os::write_file_atomic(target, "base") && os::write_file_atomic(other, "other"));
    assert(os::make_dir_all(folder) && os::write_file_atomic(child, "child"));
    assert(git_ops::git_stage(root, special, log));
    assert(git_ops::git_stage(root, "other.k", log));
    assert(git_ops::git_stage(root, "folder/child.k", log));
    assert(git_ops::git_commit(root, "literal paths", log));
    assert(os::write_file_atomic(target, "changed") && os::write_file_atomic(other, "keep"));
    assert(git_ops::git_stage(root, special, log));
    check_index(root, special, "changed");
    check_index(root, "other.k", "other");
    assert(git_ops::git_stage(root, "other.k", log));
    assert(git_ops::git_unstage(root, special, log));
    check_index(root, special, "base");
    check_index(root, "other.k", "keep");
    assert(os::write_file_atomic(other, "keep on disk"));
    assert(git_ops::git_discard(root, special, log));
    assert(disk_is(target, "base") && disk_is(other, "keep on disk"));
    assert(os::delete_file(target) && git_ops::git_stage(root, special, log));
    assert(git_ops::git_unstage(root, special, log) && git_ops::git_discard(root, special, log));
    assert(disk_is(target, "base") && disk_is(other, "keep on disk"));
    write_stdout("PASS Git magic characters are literal during stage, unstage, discard and deletion recovery\n");

    let arrow = "a -> b.k";
    let arrow_path = str(root, "/", arrow);
    let wildcard = str(root, "/*.k");
    assert(os::write_file_atomic(arrow_path, "untouched") && os::write_file_atomic(wildcard, "remove"));
    var changes: ide_state::GitFileChange[>..] = [];
    var branch: u8[..64] = "";
    var repo = false;
    assert(git_ops::git_status(root, repo, branch, changes) && repo);
    var found = false;
    for i in changes.len {
        if changes[i].rel_path[..] == arrow && changes[i].status == ide_state::GIT_UNTRACKED { found = true; }
    }
    assert(found);
    assert(!git_ops::git_discard_untracked(root, "other.k", log));
    assert(git_ops::git_discard_untracked(root, "*.k", log));
    assert(!os::file_exists(wildcard) && disk_is(arrow_path, "untouched") && disk_is(other, "keep on disk"));
    write_stdout("PASS status preserves arrow names and untracked removal unlinks exactly one literal file\n");

    let untracked = str(root, "/loose");
    let nested = str(untracked, "/nested.k");
    assert(os::make_dir_all(untracked) && os::write_file_atomic(nested, "keep"));
    assert(symlink(untracked, str(root, "/linked")));
    reject_path(root, "");
    reject_path(root, ".");
    reject_path(root, "../other.k");
    reject_path(root, "folder/../other.k");
    reject_path(root, "linked/nested.k");
    reject_path(root, "loose");
    reject_path(root, "folder");
    assert(disk_is(nested, "keep") && disk_is(child, "child"));
    assert(os::delete_file(child) && os::delete_dir(folder));
    reject_path(root, "folder");
    assert(!os::is_dir(folder));
    check_index(root, "folder/child.k", "child");
    check_index(root, "other.k", "keep");
    assert(disk_is(other, "keep on disk"));
    write_stdout("PASS directory, missing subtree, symlink, empty and parent paths cannot trigger bulk Git changes\n");
}

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-git-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    var log: u8[>..] = [];
    assert(git_ops::git_init(root[..], log));
    git(root[..], "config", "user.name", "KStudio Test", log);
    git(root[..], "config", "user.email", "kstudio@example.invalid", log);
    git(root[..], "config", "core.autocrlf", "false", log);
    test_hunks(root[..]);
    test_literal_paths(root[..]);
    test_row_cap(root[..]);
}
