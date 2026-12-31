import std;
import os;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.infrastructure.git_ops;

fn run(root: const u8[:], a1: const u8[:], a2: const u8[:], a3: const u8[:], a4: const u8[:], out: u8[>..]&, expected: i32 = 0) -> bool {
    var rc: i32 = -1;
    let ok = git_ops::run_git(root, a1, a2, a3, a4, "", out, rc);
    return ok && rc == expected;
}

fn main() {
    var base: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-scm-", base));
    defer { let _ = os::remove_dir_all(base[..]); };
    let root = str(base[..], "/one");
    let second = str(base[..], "/two");
    let remote = str(base[..], "/remote.git");
    assert(os::make_dir_all(root) && os::make_dir_all(second));

    var log: u8[>..] = [];
    assert(run(base[..], "init", "--bare", remote, "", log));
    assert(run(root, "init", "-b", "main", "", log));
    assert(run(root, "config", "user.name", "KStudio SCM", "", log));
    assert(run(root, "config", "user.email", "scm@example.invalid", "", log));
    assert(os::write_file_atomic(str(root, "/README.k"), "base\n"));
    assert(run(root, "add", "--", "README.k", "", log));
    assert(run(root, "commit", "-m", "base", "", log));
    assert(run(root, "remote", "add", "origin", remote, log));
    assert(run(root, "push", "-u", "origin", "main", log));
    let pushed = git_ops::git_push(root, log);
    write_stdout(str("push=", pushed, " log=", log[..], "\n"));
    assert(pushed);
    let fetched = git_ops::git_fetch(root, log);
    write_stdout(str("fetch=", fetched, " log=", log[..], "\n"));
    assert(fetched);
    write_stdout("PASS SCM remote push and fetch round trip\n");

    assert(run(second, "init", "-b", "main", "", log));
    assert(run(second, "config", "user.name", "KStudio SCM", "", log));
    assert(run(second, "config", "user.email", "scm@example.invalid", "", log));
    assert(os::write_file_atomic(str(second, "/SECOND.k"), "second\n"));
    assert(run(second, "add", "--", "SECOND.k", "", log));
    assert(run(second, "commit", "-m", "second", "", log));
    assert(os::write_file_atomic(str(second, "/UNTRACKED.k"), "pending\n"));
    var repo_one = false;
    var repo_two = false;
    var branch_one: u8[..64] = "";
    var branch_two: u8[..64] = "";
    var changes_one: ide_state::GitFileChange[>..] = [];
    var changes_two: ide_state::GitFileChange[>..] = [];
    assert(git_ops::git_status(root, repo_one, branch_one, changes_one));
    assert(git_ops::git_status(second, repo_two, branch_two, changes_two));
    assert(repo_one && repo_two && branch_one[..] == "main" && branch_two[..] == "main");
    assert(changes_two.len == 1 && changes_two[0].rel_path[..] == "UNTRACKED.k");
    write_stdout("PASS SCM multi-root repositories keep independent status and branch state\n");

    assert(run(root, "checkout", "-b", "feature", "", log));
    assert(os::write_file_atomic(str(root, "/README.k"), "feature\n"));
    assert(run(root, "add", "--", "README.k", "", log));
    assert(run(root, "commit", "-m", "feature", "", log));
    assert(run(root, "checkout", "main", "", "", log));
    assert(os::write_file_atomic(str(root, "/README.k"), "main\n"));
    assert(run(root, "add", "--", "README.k", "", log));
    assert(run(root, "commit", "-m", "main", "", log));
    assert(run(root, "merge", "feature", "", "", log, 1));
    var repo_conflict = false;
    var branch_conflict: u8[..64] = "";
    var conflicts: ide_state::GitFileChange[>..] = [];
    assert(git_ops::git_status(root, repo_conflict, branch_conflict, conflicts));
    var found_conflict = false;
    for i in conflicts.len {
        if conflicts[i].status == ide_state::GIT_CONFLICT && conflicts[i].rel_path[..] == "README.k" { found_conflict = true; }
    }
    assert(found_conflict);
    assert(run(root, "merge", "--abort", "", "", log));
    write_stdout("PASS SCM merge conflict is surfaced and abort restores repository state\n");
}
