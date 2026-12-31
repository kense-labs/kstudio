// KStudio Infrastructure Layer: Real Pure-K Git Source Control & Timeline Adapter.
// Zero shell injection: all commands use explicit NUL-delimited argv via `k_tools::run_capture`.

namespace git_ops;

import std;
import os;
import crypto;
import src.domain.ide_state;
import src.infrastructure.k_tools;

fn cpy256(dst: u8[..256]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 256 { 256 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy240(dst: u8[..240]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 240 { 240 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 64 { 64 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy16(dst: u8[..16]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 16 { 16 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 32 { 32 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 128 { 128 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn map_status_char(c: u8) -> i32 {
    if c == 'A' { return ide_state::GIT_ADDED; }
    if c == 'D' { return ide_state::GIT_DELETED; }
    if c == 'R' || c == 'C' { return ide_state::GIT_RENAMED; }
    if c == '?' { return ide_state::GIT_UNTRACKED; }
    return ide_state::GIT_MODIFIED;
}

fn run_git(root: const u8[:], a1: const u8[:], a2: const u8[:], a3: const u8[:], a4: const u8[:],
           a5: const u8[:], out: u8[>..]&, rc: i32&, literal_paths: bool = false) -> bool {
    out.clear();
    rc = -1;
    if root.len == 0 { return false; }
    var git_bin: u8[>..] = [];
    if !k_tools::resolve_binary("git", git_bin) {
        out.append("git binary not found");
        return false;
    }
    var argv: u8[>..] = [];
    k_tools::push_arg(argv, git_bin[..]);
    if literal_paths { k_tools::push_arg(argv, "--literal-pathspecs"); }
    k_tools::push_arg(argv, a1);
    if a2.len > 0 { k_tools::push_arg(argv, a2); }
    if a3.len > 0 { k_tools::push_arg(argv, a3); }
    if a4.len > 0 { k_tools::push_arg(argv, a4); }
    if a5.len > 0 { k_tools::push_arg(argv, a5); }
    argv.push(0);
    return k_tools::run_capture(argv[..], root, 8000, 65536, out, rc);
}

// Fetch real `git status --porcelain=v1 -b` branch + ahead/behind counts + staged/unstaged changes
fn git_status_ex(root: const u8[:], is_repo_out: bool&, branch_out: u8[..64]&,
                 ahead_out: i64&, behind_out: i64&, changes: ide_state::GitFileChange[>..]&) -> bool {
    changes.clear();
    is_repo_out = false;
    ahead_out = 0;
    behind_out = 0;
    var out: u8[>..] = [];
    var rc: i32 = -1;
    let ok = run_git(root, "status", "--porcelain=v1", "-z", "-b", "--untracked-files=all", out, rc);
    if !ok || rc != 0 { return false; }
    is_repo_out = true;

    var pos: i64 = 0;
    while pos < out.len && changes.len < 120 {
        var end = pos;
        while end < out.len && out[end] != 0 { end += 1; }
        if end == out.len { break; } // Never expose a partial pathname from the capture limit.
        let line = out[pos..end];
        if starts_with(line, "## ") {
            let rest = line[3..line.len];
            let dots = find(rest, "...");
            let sp = find(rest, " ");
            var br_end = rest.len;
            if dots >= 0 && dots < br_end { br_end = dots; }
            if sp >= 0 && sp < br_end { br_end = sp; }
            if br_end > 0 {
                let br = rest[0..br_end];
                if !starts_with(br, "No") {
                    cpy64(branch_out, br);
                }
            }
            let ah = find(rest, "ahead ");
            if ah >= 0 && ah + 6 < rest.len {
                var e = ah + 6;
                while e < rest.len && rest[e] >= '0' && rest[e] <= '9' { e += 1; }
                let n, ok1 = parse_int(rest[ah + 6..e]);
                if ok1 { ahead_out = n; }
            }
            let bh = find(rest, "behind ");
            if bh >= 0 && bh + 7 < rest.len {
                var e = bh + 7;
                while e < rest.len && rest[e] >= '0' && rest[e] <= '9' { e += 1; }
                let n, ok2 = parse_int(rest[bh + 7..e]);
                if ok2 { behind_out = n; }
            }
        } else if line.len >= 4 && line[2] == ' ' {
            let x = line[0];
            let y = line[1];
            let rel = line[3..line.len];
            // With -z the destination comes first, followed by a separate original name.
            if x == 'R' || x == 'C' || y == 'R' || y == 'C' {
                end += 1;
                while end < out.len && out[end] != 0 { end += 1; }
                if end == out.len { break; }
            }
            if rel.len > 256 { pos = end + 1; continue; }
            if x == '?' && y == '?' {
                var ch = ide_state::GitFileChange { staged: false, status: ide_state::GIT_UNTRACKED, .. };
                cpy256(ch.rel_path, rel);
                changes.push(ch);
            } else if x == 'U' || y == 'U' || (x == 'A' && y == 'A') || (x == 'D' && y == 'D') {
                var ch = ide_state::GitFileChange { staged: false, status: ide_state::GIT_CONFLICT, .. };
                cpy256(ch.rel_path, rel);
                changes.push(ch);
            } else {
                if x != ' ' && x != '?' {
                    var ch_s = ide_state::GitFileChange { staged: true, status: map_status_char(x), .. };
                    cpy256(ch_s.rel_path, rel);
                    changes.push(ch_s);
                }
                if y != ' ' && y != '?' && changes.len < 120 {
                    var ch_u = ide_state::GitFileChange { staged: false, status: map_status_char(y), .. };
                    cpy256(ch_u.rel_path, rel);
                    changes.push(ch_u);
                }
            }
        }
        pos = end + 1;
    }
    return true;
}

fn git_status(root: const u8[:], is_repo_out: bool&, branch_out: u8[..64]&, changes: ide_state::GitFileChange[>..]&) -> bool {
    var ah: i64 = 0;
    var bh: i64 = 0;
    return git_status_ex(root, is_repo_out, branch_out, ah, bh, changes);
}

// Compute real per-line Quick-Diff gutter markers (`0=none, 1=added, 2=modified, 3=deleted`)
fn git_gutter_marks(root: const u8[:], rel_path: const u8[:], max_lines: i64, out_marks: u8[>..]&) -> bool {
    out_marks.clear();
    if root.len == 0 || rel_path.len == 0 || max_lines <= 0 { return false; }
    let lim = if max_lines > 8000 { 8000 } else { max_lines };
    for _ in lim { out_marks.push(0); }

    var raw: u8[>..] = [];
    var rc: i32 = -1;
    if !run_git(root, "diff", "-U0", "--no-color", "--", rel_path, raw, rc) || rc != 0 {
        return false;
    }
    var pos: i64 = 0;
    while pos < raw.len {
        var end = pos;
        while end < raw.len && raw[end] != '\n' { end += 1; }
        let row = raw[pos..end];
        if starts_with(row, "@@ ") {
            // `@@ -old_s[,old_c] +new_s[,new_c] @@`
            var old_c: i64 = 1;
            var new_s: i64 = 1;
            var new_c: i64 = 1;
            let mpos = find(row, "-");
            let ppos = find(row, "+");
            if mpos >= 0 && ppos > mpos {
                let mseg = row[mpos + 1..ppos];
                let mc = find(mseg, ",");
                if mc >= 0 {
                    var e = mc + 1;
                    while e < mseg.len && mseg[e] >= '0' && mseg[e] <= '9' { e += 1; }
                    let n, ok = parse_int(mseg[mc + 1..e]);
                    if ok { old_c = n; }
                }
            }
            if ppos >= 0 && ppos + 1 < row.len {
                let pseg = row[ppos + 1..row.len];
                var e1: i64 = 0;
                while e1 < pseg.len && pseg[e1] >= '0' && pseg[e1] <= '9' { e1 += 1; }
                let ns, ok1 = parse_int(pseg[0..e1]);
                if ok1 { new_s = ns; }
                if e1 < pseg.len && pseg[e1] == ',' {
                    var e2 = e1 + 1;
                    while e2 < pseg.len && pseg[e2] >= '0' && pseg[e2] <= '9' { e2 += 1; }
                    let nc, ok2 = parse_int(pseg[e1 + 1..e2]);
                    if ok2 { new_c = nc; }
                }
            }
            if new_c == 0 {
                let idx = if new_s > 0 { new_s - 1 } else { 0 };
                if idx >= 0 && idx < lim { out_marks[idx] = 3; } // deleted
            } else {
                let mark: u8 = if old_c == 0 { 1 } else { 2 }; // 1=added, 2=modified
                let s0 = if new_s > 0 { new_s - 1 } else { 0 };
                for k in new_c {
                    let idx = s0 + k;
                    if idx >= 0 && idx < lim { out_marks[idx] = mark; }
                }
            }
        }
        pos = end + 1;
    }
    return true;
}

fn git_branches(root: const u8[:], out_branches: u8[..64][>..]&) -> bool {
    out_branches.clear();
    var raw: u8[>..] = [];
    var rc: i32 = -1;
    if !run_git(root, "branch", "--format=%(refname:short)", "", "", "", raw, rc) || rc != 0 {
        return false;
    }
    var pos: i64 = 0;
    while pos < raw.len && out_branches.len < 32 {
        var end = pos;
        while end < raw.len && raw[end] != '\n' { end += 1; }
        let name = trim(raw[pos..end]);
        if name.len > 0 {
            var b: u8[..64] = "";
            cpy64(b, name);
            out_branches.push(b);
        }
        pos = end + 1;
    }
    return true;
}

fn git_checkout(root: const u8[:], branch: const u8[:], create_new: bool, log_out: u8[>..]&) -> bool {
    let clean = trim(branch);
    if clean.len == 0 || clean[0] == '-' { return false; }
    var rc: i32 = -1;
    let ok = if create_new {
        run_git(root, "checkout", "-b", clean, "", "", log_out, rc)
    } else {
        run_git(root, "checkout", clean, "", "", "", log_out, rc)
    };
    return ok && rc == 0;
}

fn git_repo_log(root: const u8[:], commits: ide_state::GitCommitItem[>..]&) -> bool {
    commits.clear();
    var raw: u8[>..] = [];
    var rc: i32 = -1;
    if !run_git(root, "log", "-n", "18", "--pretty=format:%h|%ar|%s", "", raw, rc) || rc != 0 {
        return false;
    }
    var pos: i64 = 0;
    while pos < raw.len && commits.len < 18 {
        var end = pos;
        while end < raw.len && raw[end] != '\n' { end += 1; }
        var le = end;
        if le > pos && raw[le - 1] == '\r' { le -= 1; }
        let row = raw[pos..le];
        let p1 = find(row, "|");
        if p1 > 0 && p1 + 1 < row.len {
            let rest = row[p1 + 1..row.len];
            let p2 = find(rest, "|");
            if p2 > 0 && p2 + 1 <= rest.len {
                var c = ide_state::GitCommitItem { .. };
                cpy16(c.hash, row[0..p1]);
                cpy32(c.when, rest[0..p2]);
                if p2 + 1 < rest.len { cpy128(c.subject, rest[p2 + 1..rest.len]); }
                commits.push(c);
            }
        }
        pos = end + 1;
    }
    return true;
}

const MAX_DIFF_BYTES: i64 = 16777216;
const MAX_DIFF_ROWS: i64 = 2000;
const HUNK_BLOCK: i32 = 0;
const HUNK_STAGE: i32 = 1;
const HUNK_UNSTAGE: i32 = 2;
const HUNK_REVERT: i32 = 3;

struct HunkSpan {
    row: i64 = 0,
    begin: i64 = 0,
    end: i64 = 0,
}

fn hunk_action(staged: bool, revert: bool, ready: bool, fresh: bool) -> i32
    ensures blocked: (result == HUNK_BLOCK) == (!ready || !fresh || (staged && revert))
    ensures stage_only: (result == HUNK_STAGE) == (ready && fresh && !staged && !revert)
    ensures unstage_only: (result == HUNK_UNSTAGE) == (ready && fresh && staged && !revert)
    ensures worktree_only: (result == HUNK_REVERT) == (ready && fresh && !staged && revert)
{
    if !ready || !fresh || (staged && revert) { return HUNK_BLOCK; }
    if staged { return HUNK_UNSTAGE; }
    if revert { return HUNK_REVERT; }
    return HUNK_STAGE;
}

fn diff_line_end(raw: const u8[:], pos: i64) -> i64
    requires start: pos >= 0 && pos <= raw.len
    ensures within: result >= pos && result <= raw.len
{
    var end = pos;
    while end < raw.len && raw[end] != '\n'
        invariant pos <= end && end <= raw.len
        decreases raw.len - end
    { end += 1; }
    return end;
}

fn valid_hunk_span(size: i64, header: i64, first: i64, begin: i64, end: i64) -> bool
    requires bounded: size >= 0 && size <= MAX_DIFF_BYTES
    ensures complete_header: !result || (header >= 0 && header < first && first <= begin)
    ensures complete_hunk: !result || (begin >= 0 && begin < end && end <= size)
    ensures disjoint: !result || ((first - header) + (end - begin) <= size)
    ensures accepts_ordered: !(0 <= header && header < first && first <= begin && begin < end && end <= size) || result
{
    return header >= 0 && header < first && first <= begin && begin < end && end <= size;
}

fn valid_diff_path(root: const u8[:], rel: const u8[:]) -> bool {
    if root.len == 0 || rel.len == 0 || rel.len > 256 { return false; }
    for i in root.len { if root[i] == 0 { return false; } }
    var start: i64 = 0;
    for i in (rel.len + 1) {
        if i < rel.len && (rel[i] == 0 || rel[i] == '\\' || rel[i] == '\r' || rel[i] == '\n') { return false; }
        if i == rel.len || rel[i] == '/' {
            let part = rel[start..i];
            if part.len == 0 || part == "." || part == ".." { return false; }
            let kind = stat_kind(str(root, "/", rel[0..i]), false);
            if kind != 0 && kind != (if i == rel.len { 1 } else { 2 }) { return false; }
            start = i + 1;
        }
    }
    return true;
}

// Keep Git's raw output separate from stderr and the capped process log.
fn read_diff(root: const u8[:], rel: const u8[:], staged: bool, ignore_ws: bool,
             dir: const u8[:], raw: u8[>..]&, log_out: u8[>..]&) -> bool {
    raw.clear();
    var bin: u8[>..] = [];
    if !valid_diff_path(root, rel) || !k_tools::resolve_binary("git", bin) { return false; }
    let path = str(dir, "/diff.patch");
    var args: u8[>..] = [];
    k_tools::push_arg(args, bin[..]);
    k_tools::push_arg(args, "--no-optional-locks");
    k_tools::push_arg(args, "--literal-pathspecs");
    k_tools::push_arg(args, "diff");
    k_tools::push_arg(args, "--no-ext-diff");
    k_tools::push_arg(args, "--no-textconv");
    k_tools::push_arg(args, "--no-color");
    k_tools::push_arg(args, "--no-renames");
    k_tools::push_arg(args, "--full-index");
    k_tools::push_arg(args, "--src-prefix=a/");
    k_tools::push_arg(args, "--dst-prefix=b/");
    k_tools::push_arg(args, "--unified=3");
    k_tools::push_arg(args, str("--output=", path));
    if staged { k_tools::push_arg(args, "--cached"); }
    if ignore_ws { k_tools::push_arg(args, "-w"); }
    k_tools::push_arg(args, "--");
    k_tools::push_arg(args, rel);
    args.push(0);
    var rc: i32 = -1;
    if !k_tools::run_capture(args[..], root, 8000, 65536, log_out, rc) || rc != 0 { return false; }
    let size = stat_size(path, false);
    return size >= 0 && size <= MAX_DIFF_BYTES && os::read_file(path, raw) && raw.len == size;
}

// Bind the preview to this repository, literal path, index/worktree side and every raw byte.
fn diff_digest(root: const u8[:], rel: const u8[:], staged: bool, raw: const u8[:]) -> u8[32] {
    var source: u8[>..] = [];
    source.append(root);
    source.push(0);
    source.append(rel);
    source.push(0);
    source.push(if staged { 1 } else { 0 });
    source.append(raw);
    return crypto::sha256(source[..]);
}

fn git_diff_file(root: const u8[:], rel_path: const u8[:], staged: bool, out_lines: ide_state::DiffLine[>..]&, ignore_ws: bool = false) -> bool {
    out_lines.clear();
    var dir: u8[>..] = [];
    if !os::create_temp_dir("kstudio-diff-", dir) { return false; }
    defer { let _ = os::remove_dir_all(dir[..]); };
    var raw: u8[>..] = [];
    var log_out: u8[>..] = [];
    if !read_diff(root, rel_path, staged, ignore_ws, dir[..], raw, log_out) { return false; }
    var spans: HunkSpan[>..] = [];
    let _, complete = decode_diff(raw[..], out_lines, spans);
    if complete && !ignore_ws {
        let digest = diff_digest(root, rel_path, staged, raw[..]);
        for i in spans.len {
            out_lines[spans[i].row].source_digest = digest;
            out_lines[spans[i].row].patch_ready = true;
        }
    }
    return true;
}

// Fetch real `git log` history for a file (drives Explorer Timeline)
fn git_file_timeline(root: const u8[:], rel_path: const u8[:], commits: ide_state::GitCommitItem[>..]&) -> bool {
    commits.clear();
    if root.len == 0 || rel_path.len == 0 { return false; }
    var raw: u8[>..] = [];
    var rc: i32 = -1;
    let ok = run_git(root, "log", "-n16", "--pretty=format:%h|%ar|%s", "--", rel_path, raw, rc);
    if !ok || rc != 0 { return false; }
    var pos: i64 = 0;
    while pos < raw.len && commits.len < 16 {
        var end = pos;
        while end < raw.len && raw[end] != '\n' { end += 1; }
        var le = end;
        if le > pos && raw[le - 1] == '\r' { le -= 1; }
        let row = raw[pos..le];
        let p1 = find(row, "|");
        if p1 > 0 && p1 + 1 < row.len {
            let rest = row[p1 + 1..row.len];
            let p2 = find(rest, "|");
            if p2 > 0 && p2 + 1 <= rest.len {
                var c = ide_state::GitCommitItem { .. };
                cpy16(c.hash, row[0..p1]);
                cpy32(c.when, rest[0..p2]);
                if p2 + 1 < rest.len { cpy128(c.subject, rest[p2 + 1..rest.len]); }
                commits.push(c);
            }
        }
        pos = end + 1;
    }
    return true;
}

// A literal Git pathspec can still select a whole directory, including one
// missing from disk. Require exactly one matching regular file in the index
// or HEAD before restoring a path or acting on a deletion.
fn tracked_kind(root: const u8[:], rel: const u8[:], head: bool) -> i32 {
    var raw: u8[>..] = [];
    var rc: i32 = -1;
    let ok = if head {
        run_git(root, "ls-tree", "-z", "HEAD", "--", rel, raw, rc, true)
    } else {
        run_git(root, "ls-files", "-z", "--stage", "--", rel, raw, rc, true)
    };
    if !ok || rc != 0 { return -1; }
    if raw.len == 0 { return 0; }
    if raw.len < rel.len + 2 || raw[raw.len - 1] != 0 { return -1; }
    if !starts_with(raw[..], "100644 ") && !starts_with(raw[..], "100755 ") { return -1; }
    let tab = find(raw[..], "\t");
    if tab < 2 || tab >= raw.len - 1 || (!head && raw[tab - 1] != '0') { return -1; }
    return if raw[tab + 1..raw.len - 1] == rel { 1 } else { -1 };
}

// Both sides must be absent (0) or a single regular file (1). This excludes
// directory/file swaps, where even a literal path would affect multiple files.
fn single_file_change(left: i32, right: i32) -> bool
    ensures safe: !result || (left >= 0 && left <= 1 && right >= 0 && right <= 1)
    ensures exists: !result || left == 1 || right == 1
    ensures supported: !((left == 1 && right == 1) || (left == 0 && right == 1) || (left == 1 && right == 0)) || result
{
    return (left == 1 && (right == 0 || right == 1)) || (left == 0 && right == 1);
}

fn git_stage(root: const u8[:], rel_path: const u8[:], log_out: u8[>..]&) -> bool {
    log_out.clear();
    if !valid_diff_path(root, rel_path) || !single_file_change(tracked_kind(root, rel_path, false),
       stat_kind(str(root, "/", rel_path), false)) { return false; }
    var rc: i32 = -1;
    let ok = run_git(root, "add", "--", rel_path, "", "", log_out, rc, true);
    return ok && rc == 0;
}

fn git_stage_all(root: const u8[:], log_out: u8[>..]&) -> bool {
    var rc: i32 = -1;
    let ok = run_git(root, "add", "-A", "", "", "", log_out, rc);
    return ok && rc == 0;
}

fn git_unstage(root: const u8[:], rel_path: const u8[:], log_out: u8[>..]&) -> bool {
    log_out.clear();
    if !valid_diff_path(root, rel_path) || !single_file_change(tracked_kind(root, rel_path, false),
       tracked_kind(root, rel_path, true)) { return false; }
    var rc: i32 = -1;
    let ok = run_git(root, "reset", "HEAD", "--", rel_path, "", log_out, rc, true);
    return ok && rc == 0;
}

fn git_discard(root: const u8[:], rel_path: const u8[:], log_out: u8[>..]&) -> bool {
    log_out.clear();
    if !valid_diff_path(root, rel_path) || tracked_kind(root, rel_path, false) != 1 { return false; }
    var rc: i32 = -1;
    let ok = run_git(root, "checkout", "--", rel_path, "", "", log_out, rc, true);
    return ok && rc == 0;
}

fn git_commit(root: const u8[:], message: const u8[:], log_out: u8[>..]&) -> bool {
    if trim(message).len == 0 {
        log_out.clear();
        log_out.append("Commit message cannot be empty.");
        return false;
    }
    var rc: i32 = -1;
    let ok = run_git(root, "commit", "-m", message, "", "", log_out, rc);
    return ok && rc == 0;
}

fn git_pull(root: const u8[:], log_out: u8[>..]&) -> bool {
    var rc: i32 = -1;
    let ok = run_git(root, "pull", "--ff-only", "", "", "", log_out, rc);
    return ok && rc == 0;
}

fn git_push(root: const u8[:], log_out: u8[>..]&) -> bool {
    var rc: i32 = -1;
    let ok = run_git(root, "push", "", "", "", "", log_out, rc);
    return ok && rc == 0;
}

fn git_init(root: const u8[:], log_out: u8[>..]&) -> bool {
    var rc: i32 = -1;
    let ok = run_git(root, "init", "", "", "", "", log_out, rc);
    return ok && rc == 0;
}

fn git_fetch(root: const u8[:], log_out: u8[>..]&) -> bool {
    var rc: i32 = -1;
    let ok = run_git(root, "fetch", "--all", "--prune", "", "", log_out, rc);
    return ok && rc == 0;
}

fn git_commit_amend(root: const u8[:], message: const u8[:], log_out: u8[>..]&) -> bool {
    var rc: i32 = -1;
    let ok = if trim(message).len > 0 {
        run_git(root, "commit", "--amend", "-m", message, "", log_out, rc)
    } else {
        run_git(root, "commit", "--amend", "--no-edit", "", "", log_out, rc)
    };
    return ok && rc == 0;
}

fn git_stash_push(root: const u8[:], message: const u8[:], log_out: u8[>..]&) -> bool {
    var rc: i32 = -1;
    let ok = if trim(message).len > 0 {
        run_git(root, "stash", "push", "-u", "-m", message, log_out, rc)
    } else {
        run_git(root, "stash", "push", "-u", "", "", log_out, rc)
    };
    return ok && rc == 0;
}

fn git_stash_pop(root: const u8[:], log_out: u8[>..]&) -> bool {
    var rc: i32 = -1;
    let ok = run_git(root, "stash", "pop", "", "", "", log_out, rc);
    return ok && rc == 0;
}

fn git_discard_untracked(root: const u8[:], rel_path: const u8[:], log_out: u8[>..]&) -> bool {
    log_out.clear();
    if !valid_diff_path(root, rel_path) { return false; }
    let path = str(root, "/", rel_path);
    if stat_kind(path, false) != 1 { return false; }
    var raw: u8[>..] = [];
    var rc: i32 = -1;
    if !run_git(root, "ls-files", "-zo", "--exclude-standard", "--", rel_path, raw, rc, true) ||
       rc != 0 || raw.len != rel_path.len + 1 || raw[rel_path.len] != 0 || raw[0..rel_path.len] != rel_path {
        log_out.append("Expected one untracked file. Refresh source control.");
        return false;
    }
    // Even with -d omitted, git clean with a pathspec can recurse. Unlink only a file.
    return valid_diff_path(root, rel_path) && stat_kind(path, false) == 1 && os::delete_file(path);
}

// List changed files in a commit (`git show --name-only --pretty=format: <hash>`)
fn git_commit_files(root: const u8[:], commit_hash: const u8[:], out_files: u8[..256][>..]&) -> bool {
    out_files.clear();
    if root.len == 0 || commit_hash.len == 0 || commit_hash[0] == '-' { return false; }
    var raw: u8[>..] = [];
    var rc: i32 = -1;
    if !run_git(root, "show", "--name-only", "--pretty=format:", commit_hash, "--", raw, rc) || rc != 0 {
        return false;
    }
    var pos: i64 = 0;
    while pos < raw.len && out_files.len < 64 {
        var end = pos;
        while end < raw.len && raw[end] != '\n' { end += 1; }
        let line = trim(raw[pos..end]);
        if line.len > 0 {
            var p: u8[..256] = "";
            cpy256(p, line);
            out_files.push(p);
        }
        pos = end + 1;
    }
    return true;
}

// Track byte offsets alongside the lossy UI rows. Commit history, binary patches,
// multi-file diffs and any preview cut short by MAX_DIFF_ROWS remain read-only.
fn decode_diff(raw: const u8[:], out_lines: ide_state::DiffLine[>..]&, spans: HunkSpan[>..]&) -> i64, bool {
    out_lines.clear();
    spans.clear();
    var files: i64 = 0;
    var header: i64 = -1;
    var in_hunk = false;
    var old_ln: i64 = 0;
    var new_ln: i64 = 0;
    var pos: i64 = 0;
    while pos < raw.len && out_lines.len < MAX_DIFF_ROWS {
        let end = diff_line_end(raw, pos);
        let le = if end > pos && raw[end - 1] == '\r' { end - 1 } else { end };
        let row = raw[pos..le];
        if starts_with(row, "diff ") {
            files += 1;
            in_hunk = false;
        } else if starts_with(row, "@@ -") {
            in_hunk = true;
            if spans.len > 0 { spans[spans.len - 1].end = pos; }
            spans.push(HunkSpan { row: out_lines.len, begin: pos, end: raw.len });
            let ppos = find(row, "+");
            var e1: i64 = 4;
            while e1 < row.len && row[e1] >= '0' && row[e1] <= '9' { e1 += 1; }
            let n1, ok1 = parse_int(row[4..e1]);
            if ok1 { old_ln = n1; }
            if ppos >= 0 && ppos + 1 < row.len {
                var e2 = ppos + 1;
                while e2 < row.len && row[e2] >= '0' && row[e2] <= '9' { e2 += 1; }
                let n2, ok2 = parse_int(row[ppos + 1..e2]);
                if ok2 { new_ln = n2; }
            }
            var dl = ide_state::DiffLine { kind: ide_state::DIFF_HUNK, old_line: old_ln, new_line: new_ln, .. };
            cpy240(dl.text, row);
            out_lines.push(dl);
        } else if !in_hunk {
            if starts_with(row, "--- ") {
                header = pos;
            } else if starts_with(row, "Binary files ") || starts_with(row, "old mode ") ||
                      starts_with(row, "new mode ") || starts_with(row, "new file mode ") ||
                      starts_with(row, "deleted file mode ") {
                var dl = ide_state::DiffLine { .. };
                cpy240(dl.text, row);
                out_lines.push(dl);
            }
        } else {
            var dl = ide_state::DiffLine { kind: ide_state::DIFF_CTX, old_line: old_ln, new_line: new_ln, .. };
            if row.len > 0 && row[0] == '+' {
                dl.kind = ide_state::DIFF_ADD;
                dl.old_line = 0;
                new_ln += 1;
            } else if row.len > 0 && row[0] == '-' {
                dl.kind = ide_state::DIFF_DEL;
                dl.new_line = 0;
                old_ln += 1;
            } else if row.len > 0 && row[0] == '\\' {
                // Git's missing-final-newline marker consumes neither source line.
                dl.old_line = 0;
                dl.new_line = 0;
            } else {
                old_ln += 1;
                new_ln += 1;
            }
            cpy240(dl.text, row);
            out_lines.push(dl);
        }
        pos = end + 1;
    }
    return header, files == 1 && header >= 0 && spans.len > 0 && pos == raw.len;
}

fn parse_unified_diff_lines(raw: const u8[:], out_lines: ide_state::DiffLine[>..]&) {
    var spans: HunkSpan[>..] = [];
    let header, complete = decode_diff(raw, out_lines, spans);
}

fn git_show_file_diff(root: const u8[:], commit_hash: const u8[:], rel_path: const u8[:],
                      out_lines: ide_state::DiffLine[>..]&) -> bool {
    out_lines.clear();
    if root.len == 0 || commit_hash.len == 0 { return false; }
    var raw: u8[>..] = [];
    var rc: i32 = -1;
    let ok = if rel_path.len > 0 {
        run_git(root, "show", "--no-color", commit_hash, "--", rel_path, raw, rc)
    } else {
        run_git(root, "show", "--no-color", commit_hash, "", "", raw, rc)
    };
    if !ok || rc != 0 { return false; }
    parse_unified_diff_lines(raw[..], out_lines);
    return true;
}

fn run_hunk_apply(root: const u8[:], path: const u8[:], action: i32,
                  check_only: bool, log_out: u8[>..]&) -> bool {
    var bin: u8[>..] = [];
    if action < HUNK_STAGE || action > HUNK_REVERT || !k_tools::resolve_binary("git", bin) { return false; }
    var args: u8[>..] = [];
    k_tools::push_arg(args, bin[..]);
    k_tools::push_arg(args, "apply");
    if check_only { k_tools::push_arg(args, "--check"); }
    if action != HUNK_REVERT { k_tools::push_arg(args, "--cached"); }
    if action != HUNK_STAGE { k_tools::push_arg(args, "-R"); }
    k_tools::push_arg(args, "--whitespace=nowarn");
    k_tools::push_arg(args, "--");
    k_tools::push_arg(args, path);
    args.push(0);
    var rc: i32 = -1;
    return k_tools::run_capture(args[..], root, 8000, 65536, log_out, rc) && rc == 0;
}

// Stage, unstage or revert only the original Git bytes belonging to a confirmed hunk.
fn git_apply_hunk(root: const u8[:], rel_path: const u8[:], lines: const ide_state::DiffLine[:],
                  hunk_idx: i64, staged: bool, revert: bool, log_out: u8[>..]&) -> bool {
    log_out.clear();
    if hunk_idx < 0 || hunk_idx >= lines.len || lines[hunk_idx].kind != ide_state::DIFF_HUNK ||
       !lines[hunk_idx].patch_ready || (staged && revert) {
        log_out.append("Select a complete, unfiltered working tree or index hunk.");
        return false;
    }
    var dir: u8[>..] = [];
    if !os::create_temp_dir("kstudio-hunk-", dir) { return false; }
    defer { let _ = os::remove_dir_all(dir[..]); };
    var raw: u8[>..] = [];
    if !read_diff(root, rel_path, staged, false, dir[..], raw, log_out) { return false; }
    let digest = diff_digest(root, rel_path, staged, raw[..]);
    var current: ide_state::DiffLine[>..] = [];
    var spans: HunkSpan[>..] = [];
    let header, complete = decode_diff(raw[..], current, spans);
    let action = hunk_action(staged, revert, complete && lines.len == current.len,
                             lines[hunk_idx].source_digest[..] == digest[..]);
    if action == HUNK_BLOCK {
        log_out.append("Diff changed. Refresh the preview before applying a hunk.");
        return false;
    }
    for i in current.len {
        if lines[i].kind != current[i].kind || lines[i].text[..] != current[i].text[..] ||
           lines[i].old_line != current[i].old_line || lines[i].new_line != current[i].new_line {
            log_out.append("Diff preview no longer matches the selected file.");
            return false;
        }
    }
    for i in spans.len {
        let span = spans[i];
        if span.row != hunk_idx { continue; }
        // Exclude unrelated Git metadata such as file-mode changes.
        if raw.len > MAX_DIFF_BYTES || !valid_hunk_span(raw.len, header, spans[0].begin, span.begin, span.end) {
            log_out.append("Incomplete patch data. Refresh the preview.");
            return false;
        }
        var patch: u8[>..] = [];
        patch.append(raw[header..spans[0].begin]);
        patch.append(raw[span.begin..span.end]);
        let path = str(dir[..], "/hunk.patch");
        if !os::write_file(path, patch[..]) || !run_hunk_apply(root, path, action, true, log_out) { return false; }
        // Revalidate after --check; the final apply retains Git's default atomic behaviour.
        if !read_diff(root, rel_path, staged, false, dir[..], raw, log_out) ||
            diff_digest(root, rel_path, staged, raw[..])[..] != digest[..] {
            log_out.append("Diff changed during preflight. Refresh the preview.");
            return false;
        }
        return run_hunk_apply(root, path, action, false, log_out);
    }
    return false;
}
