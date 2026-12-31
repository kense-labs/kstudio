// Kense Infrastructure Layer: Real Local Workspace Tools, K Language Runner,
// Global Search (`rg` + pure-K fallback), and Local Coding Agent Harness Probing/Execution.
// Zero shell injection: every child process uses explicit NUL-delimited argv via `os::proc_spawn_ex`.

namespace k_tools;

import std;
import src.infrastructure.worker_lifetime;
import os;
import time;
import crypto;
import regex;
import path;
import dictionary;
import src.domain.text_buffer;
import src.domain.skills_catalog;

const KTOOL_CHECK:  i32 = 0;
const KTOOL_VERIFY: i32 = 1;
const KTOOL_RUN:    i32 = 2;

struct DiagnosticItem {
    source_line: u8[..512] = "",
    start_col: i64 = 0,
    end_col: i64 = 0,
    file:     u8[..128] = "",
    line:     i64       = 1,
    severity: i32       = 1, // 0 = info, 1 = warning, 2 = error
    message:  u8[..256] = "",
}

struct SearchHit {
    document_id: i64 = 0,
    preview_only: bool = false,
    file:     u8[..512] = "",
    line:     i64       = 1,
    preview:  u8[..160] = "",
    // Half-open offsets into exactly the bytes searched; the preview is display-only.
    byte_start: i64 = -1,
    byte_end: i64 = -1,
    match_count: i64 = 1,
    whole_line: bool = false,
    source_digest: u8[32] = [0; 32],
    query_digest: u8[32] = [0; 32],
}

fn push_arg(argv: u8[>..]&, s: const u8[:]) {
    argv.append(s);
    argv.push(0);
}

fn cpy128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 128 { 128 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy160(dst: u8[..160]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 160 { 160 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy256(dst: u8[..256]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 256 { 256 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

// Resolve an executable on PATH (plus common Homebrew / ~/.local/bin / ~/.klang locations)
fn resolve_binary(name: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if name.len == 0 { return false; }
    var path_env: u8[>..] = [];
    let _ = env("PATH", path_env);
    var home_env: u8[>..] = [];
    let _ = env("HOME", home_env);

    var search_dirs: u8[>..] = [];
    if path_env.len > 0 { search_dirs.append(path_env[..]); search_dirs.push(':'); }
    search_dirs.append("/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin");
    if home_env.len > 0 {
        search_dirs.push(':'); search_dirs.append(home_env[..]); search_dirs.append("/.local/bin");
        search_dirs.push(':'); search_dirs.append(home_env[..]); search_dirs.append("/.klang/current");
    }

    var pos: i64 = 0;
    while pos <= search_dirs.len {
        var end = pos;
        while end < search_dirs.len && search_dirs[end] != ':' { end += 1; }
        if end > pos {
            var cand: u8[>..] = [];
            cand.append(search_dirs[pos..end]);
            if cand[cand.len - 1] != '/' { cand.push('/'); }
            cand.append(name);
            if os::file_exists(cand[..]) {
                out.append(cand[..]);
                return true;
            }
        }
        pos = end + 1;
    }
    return false;
}

// Probe which of the 12 built-in coding agent harnesses are installed locally (bitmask)
fn detect_installed_harnesses() -> u32 {
    var mask: u32 = 0;
    var resolved: u8[>..] = [];
    for i in 0..skills_catalog::HARNESS_COUNT {
        if resolve_binary(skills_catalog::harness_binary(i), resolved) {
            mask |= (1 as u32) << (i as u32);
        }
    }
    return mask;
}

// Run a child process with explicit argv, capturing stdout + stderr up to `max_out` bytes with timeout.
fn run_capture(argv: const u8[:], cwd: const u8[:], timeout_ms: i64, max_out: i64,
               out: u8[>..]&, exit_code_out: i32&) -> bool {
    out.clear();
    exit_code_out = -1;
    if worker_lifetime::cancelled() { return false; }
    let id = proc_spawn_ex(argv, cwd, "", true, "", true, true);
    if id < 0 { return false; }
    defer proc_close(id);

    let t0_ns = time::monotonic_ns();
    let deadline_ns = if timeout_ms > 0 { t0_ns + timeout_ms * 1000000 } else { 0 };
    var chunk: u8[>..] = [];
    var finished = false;
    loop {
        chunk.clear();
        let n_out = proc_read_out(id, chunk, 8192);
        if n_out > 0 && out.len < max_out {
            let take = if out.len + chunk.len > max_out { max_out - out.len } else { chunk.len };
            if take > 0 { out.append(chunk[0..take]); }
        }
        chunk.clear();
        let n_err = proc_read_err(id, chunk, 8192);
        if n_err > 0 && out.len < max_out {
            let take = if out.len + chunk.len > max_out { max_out - out.len } else { chunk.len };
            if take > 0 { out.append(chunk[0..take]); }
        }

        let st = proc_poll(id, 40);
        if st < 0 || (st & 4) != 0 {
            finished = true;
            break;
        }
        if worker_lifetime::cancelled() {
            let _ = proc_kill(id, 9);
            out.append("\n[cancelled]");
            break;
        }
        if deadline_ns > 0 && time::monotonic_ns() > deadline_ns {
            let _ = proc_kill(id, 9);
            out.append("\n[timed out]");
            break;
        }
    }
    // Drain any trailing output
    while out.len < max_out {
        chunk.clear();
        let n1 = proc_read_out(id, chunk, 8192);
        if n1 > 0 && out.len < max_out {
            let take = if out.len + chunk.len > max_out { max_out - out.len } else { chunk.len };
            if take > 0 { out.append(chunk[0..take]); }
        }
        chunk.clear();
        let n2 = proc_read_err(id, chunk, 8192);
        if n2 > 0 && out.len < max_out {
            let take = if out.len + chunk.len > max_out { max_out - out.len } else { chunk.len };
            if take > 0 { out.append(chunk[0..take]); }
        }
        if n1 <= 0 && n2 <= 0 { break; }
    }
    exit_code_out = proc_wait(id);
    return finished;
}

// Parse compiler diagnostic lines (`path.k:12: error: ...` or `path.k:12: warning: ...`)
fn diagnostic_range_valid(start: i64, end: i64, size: i64) -> bool
    ensures bounded: !result || (start >= 0 && start < end && end <= size && size <= 512)
    ensures complete: !(start >= 0 && start < end && end <= size && size <= 512) || result
{
    return start >= 0 && start < end && end <= size && size <= 512;
}

// Compiler carets are display columns. Only use them as byte offsets when
// the prefix and marked text are printable ASCII, and keep the source for
// a second comparison against the actual buffer at navigation time.
fn read_diagnostic_range(output: const u8[:], pos: i64, d: DiagnosticItem&) {
    if pos < 0 || pos >= output.len { return; }
    var e = pos;
    while e < output.len && output[e] != '\n' { e += 1; }
    if e == output.len { return; }
    let limit = if e > pos && output[e-1] == '\r' { e-1 } else { e };
    let row = output[pos..limit];
    if row.len == 0 || row.len > 512 { return; }
    let base = e + 1;
    var i = base;
    while i < output.len && output[i] == ' ' { i += 1; }
    if i >= output.len || output[i] != '^' { return; }
    let start = i - base;
    i += 1;
    while i < output.len && output[i] == '~' { i += 1; }
    if i < output.len && output[i] != '\n' && output[i] != '\r' { return; }
    let end = i - base;
    if !diagnostic_range_valid(start, end, row.len) { return; }
    for j in end { if row[j] < 32 || row[j] >= 127 { return; } }
    d.source_line.append(row);
    d.start_col = start;
    d.end_col = end;
}

fn parse_diagnostics(output: const u8[:], diags: DiagnosticItem[>..]&) {
    diags.clear();
    var pos: i64 = 0;
    while pos < output.len && diags.len < 64 {
        var end = pos;
        while end < output.len && output[end] != '\n' { end += 1; }
        var le = end;
        if le > pos && output[le - 1] == '\r' { le -= 1; }
        let line = trim(output[pos..le]);
        let is_err = find(line, ": error:") >= 0;
        let is_warn = find(line, ": warning:") >= 0;
        if is_err || is_warn {
            let c1 = find(line, ":");
            if c1 > 0 && c1 <= 128 && c1 + 1 < line.len {
                var d = DiagnosticItem {
                    severity: if is_err { 2 } else { 1 },
                    line: 1,
                    ..
                };
                cpy128(d.file, line[0..c1]);
                let rest = line[c1 + 1..line.len];
                let c2 = find(rest, ":");
                if c2 > 0 {
                    let ln, lok = parse_int(rest[0..c2]);
                    if lok && ln > 0 {
                        d.line = ln;
                        if end < output.len { read_diagnostic_range(output, end + 1, d); }
                    }
                    if c2 + 1 < rest.len { cpy256(d.message, trim(rest[c2 + 1..rest.len])); }
                } else {
                    cpy256(d.message, trim(rest));
                }
                diags.push(d);
            }
        }
        pos = end + 1;
    }
}

// Run real `k check`, `k verify --solver builtin --stats`, or `k --jit` on a file
fn run_k_tool(kind: i32, file_path: const u8[:], cwd: const u8[:],
              out_text: u8[>..]&, diags: DiagnosticItem[>..]&, exit_code: i32&) -> bool {
    out_text.clear();
    diags.clear();
    exit_code = -1;
    if file_path.len == 0 {
        out_text.append("No active file selected.");
        return false;
    }
    var k_bin: u8[>..] = [];
    if !resolve_binary("k", k_bin) {
        out_text.append("Could not locate `k` compiler on PATH or ~/.klang/current.");
        return false;
    }
    var argv: u8[>..] = [];
    push_arg(argv, k_bin[..]);
    if kind == KTOOL_VERIFY {
        push_arg(argv, "verify");
        push_arg(argv, file_path);
        push_arg(argv, "--solver");
        push_arg(argv, "builtin");
        push_arg(argv, "--stats");
    } else if kind == KTOOL_RUN {
        push_arg(argv, "--jit");
        push_arg(argv, file_path);
    } else {
        push_arg(argv, "check");
        push_arg(argv, file_path);
    }
    argv.push(0);
    let ok = run_capture(argv[..], cwd, 20000, 16384, out_text, exit_code);
    parse_diagnostics(out_text[..], diags);
    return ok && exit_code == 0;
}

fn push_split_globs(argv: u8[>..]&, raw: const u8[:], negate: bool) {
    var i: i64 = 0;
    while i < raw.len {
        var j = i;
        while j < raw.len && raw[j] != ',' && raw[j] != ';' { j += 1; }
        let tok = trim(raw[i..j]);
        if tok.len > 0 {
            push_arg(argv, "-g");
            if negate && tok[0] != '!' {
                var neg: u8[>..] = [];
                neg.push('!');
                neg.append(tok);
                push_arg(argv, neg[..]);
            } else {
                push_arg(argv, tok);
            }
        }
        i = j + 1;
    }
}

// Bounded staging protects the IDE's data stack. Refuse the entire edit if it
// would exceed the budget instead of applying a prefix of the requested work.
const MAX_REPLACE_BYTES: i64 = 134217728;

fn fits_stage(used: i64, adding: i64) -> bool
    requires valid_used: used >= 0 && used <= MAX_REPLACE_BYTES
    ensures exact: result == (adding >= 0 && adding <= MAX_REPLACE_BYTES - used)
{
    return adding >= 0 && adding <= MAX_REPLACE_BYTES - used;
}

fn valid_match_span(previous_end: i64, start: i64, stop: i64, size: i64) -> bool
    ensures disjoint: result == (previous_end >= 0 && previous_end <= start && start < stop && stop <= size)
{
    return previous_end >= 0 && previous_end <= start && start < stop && stop <= size;
}

fn query_digest(root: const u8[:], query: const u8[:], match_case: bool, whole_word: bool, use_regex: bool) -> u8[32] {
    var flags: u8[>..] = [];
    flags.push(if match_case { 1 } else { 0 });
    flags.push(if whole_word { 1 } else { 0 });
    flags.push(if use_regex { 1 } else { 0 });
    flags.append(root);
    flags.push(0);
    flags.append(query);
    return crypto::sha256(flags[..]);
}

// Reject paths that would be truncated or interpreted through a symlink.
fn search_file_path(root: const u8[:], rel: const u8[:], full: u8[>..]&) -> bool {
    full.clear();
    if root.len == 0 || rel.len == 0 || rel.len > 512 || rel[0] == '/' { return false; }
    full.append(root);
    var start: i64 = 0;
    for i in (rel.len + 1) {
        if i < rel.len && (rel[i] == 0 || rel[i] == '\\' || rel[i] == '\n' || rel[i] == '\r') { return false; }
        if i == rel.len || rel[i] == '/' {
            let part = rel[start..i];
            if part.len == 0 || part == "." || part == ".." { return false; }
            if full[full.len - 1] != '/' { full.push('/'); }
            full.append(part);
            let expected = if i == rel.len { 1 } else { 2 };
            if stat_kind(full[..], false) != expected { return false; }
            start = i + 1;
        }
    }
    return true;
}

// Search budgets bound allocation, never the set of edits we silently apply.
// Read one extra byte to distinguish an exact fit from truncated child output.
const MAX_SEARCH_RECORDS: i64 = 32768;
const MAX_SEARCH_OUTPUT: i64 = 16777216;
const SEARCH_OK: i32 = 0;
const SEARCH_LIMIT: i32 = 1;
const SEARCH_FAILED: i32 = 2;
const SEARCH_RUNNING: i32 = 3;

fn search_record_fits(count: i64, bytes: i64) -> bool
    ensures bounded: !result || (count >= 0 && count < MAX_SEARCH_RECORDS && bytes >= 0 && bytes <= MAX_SEARCH_OUTPUT)
    ensures no_prefix: (count < MAX_SEARCH_RECORDS && bytes <= MAX_SEARCH_OUTPUT) || !result
    ensures exact: result == (count >= 0 && count < MAX_SEARCH_RECORDS && bytes >= 0 && bytes <= MAX_SEARCH_OUTPUT)
{
    return count >= 0 && count < MAX_SEARCH_RECORDS && bytes >= 0 && bytes <= MAX_SEARCH_OUTPUT;
}

fn can_replace_search(status: i32, pending: bool, count: i64) -> bool
    ensures complete: !result || (status == SEARCH_OK && !pending)
    ensures nonempty: !result || (count > 0 && count <= MAX_SEARCH_RECORDS)
    ensures exact: result == (status == SEARCH_OK && !pending && count > 0 && count <= MAX_SEARCH_RECORDS)
{
    return status == SEARCH_OK && !pending && count > 0 && count <= MAX_SEARCH_RECORDS;
}

// rg emits filename NUL line:byte_offset:matched_bytes LF. Use its real match
// boundaries for replacements, including regex syntax not supported by the editor.
fn parse_search_matches(root: const u8[:], data: const u8[:], signature: u8[32], hits: SearchHit[>..]&) -> i32 {
    var pos: i64 = 0;
    var previous: u8[..512] = "";
    var full: u8[>..] = [];
    var raw: u8[>..] = [];
    var digest: u8[32] = [0; 32];
    while pos < data.len {
        if !search_record_fits(hits.len, data.len) { return SEARCH_LIMIT; }
        var end = pos;
        while end < data.len && data[end] != '\n' { end += 1; }
        if end == data.len { return SEARCH_FAILED; } // a partial output record is never selectable
        let row = data[pos..end];
        pos = end + 1;
        var sep: i64 = 0;
        while sep < row.len && row[sep] != 0 { sep += 1; }
        if sep == row.len { return SEARCH_FAILED; }
        let fp = if starts_with(row, "./") { 2 } else { 0 };
        if sep <= fp { return SEARCH_FAILED; }
        if sep - fp > 512 { return SEARCH_LIMIT; }
        let rel = row[fp..sep];
        let suffix = row[sep + 1..];
        let a = find(suffix, ":");
        if a <= 0 { return SEARCH_FAILED; }
        let rest = suffix[a + 1..];
        let b = find(rest, ":");
        if b <= 0 { return SEARCH_FAILED; }
        let line, line_ok = parse_int(suffix[..a]);
        let off, off_ok = parse_int(rest[..b]);
        let matched = rest[b + 1..];
        if !line_ok || !off_ok || line <= 0 || off < 0 || matched.len == 0 { return SEARCH_FAILED; }
        if previous[..] != rel {
            previous.clear();
            raw.clear();
            if !search_file_path(root, rel, full) { return SEARCH_FAILED; }
            if full.len > 512 || !fits_stage(0, stat_size(full[..], false)) { return SEARCH_LIMIT; }
            if !os::read_file(full[..], raw) { return SEARCH_FAILED; }
            previous.append(rel);
            digest = crypto::sha256(raw[..]);
        }
        if off > raw.len || matched.len > raw.len - off || raw[off..off + matched.len] != matched { return SEARCH_FAILED; }
        var from = off;
        while from > 0 && raw[from - 1] != '\n' && off - from < 60 { from -= 1; }
        while from < off && (raw[from] & 0xC0) == 0x80 { from += 1; }
        var to = from;
        while to < raw.len && raw[to] != '\n' && to - from < 160 { to += 1; }
        to = text_buffer::snap_utf8_boundary(raw[..], to);
        if from > to { return SEARCH_FAILED; }
        var hit = SearchHit { line: line, byte_start: off, byte_end: off + matched.len,
                              source_digest: digest, query_digest: signature, .. };
        hit.file.append(rel);
        cpy160(hit.preview, trim(raw[from..to]));
        hits.push(hit);
    }
    return SEARCH_OK;
}

// Global workspace text search via `rg` with Match Case, Whole Word, Regex, Use Excludes & multi Include/Exclude globs
fn search_workspace_ex(root_dir: const u8[:], query: const u8[:],
                       match_case: bool, whole_word: bool, use_regex: bool,
                       include_glob: const u8[:], exclude_glob: const u8[:],
                       hits: SearchHit[>..]&, use_excludes: bool = true) -> bool {
    return search_workspace_status(root_dir, query, match_case, whole_word, use_regex, include_glob, exclude_glob, hits, use_excludes) == SEARCH_OK;
}

fn search_workspace_status(root_dir: const u8[:], query: const u8[:],
                       match_case: bool, whole_word: bool, use_regex: bool,
                       include_glob: const u8[:], exclude_glob: const u8[:],
                       hits: SearchHit[>..]&, use_excludes: bool = true) -> i32 {
    hits.clear();
    if root_dir.len == 0 || query.len == 0 { return SEARCH_FAILED; }

    var rg_bin: u8[>..] = [];
    if resolve_binary("rg", rg_bin) {
        var argv: u8[>..] = [];
        push_arg(argv, rg_bin[..]);
        push_arg(argv, "--no-config");
        push_arg(argv, "--with-filename");
        push_arg(argv, "--null");
        push_arg(argv, "--byte-offset");
        push_arg(argv, "--only-matching");
        push_arg(argv, "--encoding");
        push_arg(argv, "none");
        push_arg(argv, "--line-number");
        push_arg(argv, "--no-heading");
        push_arg(argv, "--color");
        push_arg(argv, "never");
        if !use_excludes { push_arg(argv, "--no-ignore"); }
        if !use_regex { push_arg(argv, "--fixed-strings"); }
        if !match_case { push_arg(argv, "--ignore-case"); }
        if whole_word { push_arg(argv, "--word-regexp"); }
        if include_glob.len > 0 { push_split_globs(argv, include_glob, false); }
        if exclude_glob.len > 0 { push_split_globs(argv, exclude_glob, true); }
        push_arg(argv, "--");
        push_arg(argv, query);
        push_arg(argv, ".");
        argv.push(0);

        var out: u8[>..] = [];
        var rc: i32 = 0;
        if !run_capture(argv[..], root_dir, 10000, MAX_SEARCH_OUTPUT + 1, out, rc) || rc > 1 || rc < 0 { return SEARCH_FAILED; }
        if out.len > MAX_SEARCH_OUTPUT { return SEARCH_LIMIT; }
        let status = parse_search_matches(root_dir, out[..], query_digest(root_dir, query, match_case, whole_word, use_regex), hits);
        if status != SEARCH_OK { hits.clear(); }
        return status;
    }
    // Never silently broaden the search scope or interpret a regex as a literal.
    if use_regex || include_glob.len > 0 || exclude_glob.len > 0 { return SEARCH_FAILED; }
    let status = search_pure_status(root_dir, query, match_case, whole_word, hits, use_excludes);
    if status != SEARCH_OK { hits.clear(); }
    return status;
}

fn is_wbyte(b: u8) -> bool {
    return (b >= 'A' && b <= 'Z') || (b >= 'a' && b <= 'z') || (b >= '0' && b <= '9') || b == '_';
}

struct PureWalkDir {
    full:  u8[..512] = "",
    rel:   u8[..512] = "",
}

// Pure-K fallback for literal searches when rg is unavailable.
fn search_workspace_pure_k(root_dir: const u8[:], query: const u8[:],
                           match_case: bool, whole_word: bool, hits: SearchHit[>..]&) -> bool {
    let status = search_pure_status(root_dir, query, match_case, whole_word, hits);
    if status != SEARCH_OK { hits.clear(); }
    return status == SEARCH_OK;
}

// Ask Git for both tracked and untracked excluded names. A partial list
// must not permit editing files outside the requested fallback scope.
fn ignored_paths(root: const u8[:], out: u8[>..]&) -> bool {
    var git: u8[>..] = [];
    if !resolve_binary("git", git) {
        return !os::file_exists(str(root, "/.gitignore")) && !os::is_dir(str(root, "/.git"));
    }
    var args: u8[>..] = [];
    push_arg(args, git[..]);
    push_arg(args, "rev-parse"); push_arg(args, "--is-inside-work-tree"); args.push(0);
    var rc: i32 = -1;
    if !run_capture(args[..], root, 3000, 4096, out, rc) { return false; }
    if rc != 0 || trim(out[..]) != "true" {
        out.clear();
        return !os::file_exists(str(root, "/.gitignore")) && !os::is_dir(str(root, "/.git"));
    }
    args.clear();
    push_arg(args, git[..]); push_arg(args, "ls-files");
    push_arg(args, "-z"); push_arg(args, "--cached"); push_arg(args, "--others");
    push_arg(args, "--ignored"); push_arg(args, "--exclude-standard"); push_arg(args, "--directory");
    push_arg(args, "--"); push_arg(args, "."); args.push(0);
    return run_capture(args[..], root, 10000, MAX_SEARCH_OUTPUT + 1, out, rc) && rc == 0 &&
           out.len <= MAX_SEARCH_OUTPUT && (out.len == 0 || out[out.len - 1] == 0);
}

fn search_pure_status(root_dir: const u8[:], query: const u8[:], match_case: bool,
                      whole_word: bool, hits: SearchHit[>..]&, use_excludes: bool = true) -> i32 {
    hits.clear();
    if root_dir.len == 0 || query.len == 0 { return SEARCH_FAILED; }
    if root_dir.len > 512 { return SEARCH_LIMIT; }
    let signature = query_digest(root_dir, query, match_case, whole_word, false);
    var excluded: u8[>..] = [];
    if use_excludes && !ignored_paths(root_dir, excluded) { return SEARCH_FAILED; }
    var ignored = dictionary<const u8[:], bool> { .. };
    var from: i64 = 0;
    for j in excluded.len {
        if excluded[j] != 0 { continue; }
        let end = if j > from && excluded[j - 1] == '/' { j - 1 } else { j };
        if end > from { let _ = insert(ignored, excluded[from..end], true); }
        from = j + 1;
    }
    var q: PureWalkDir[>..] = [];
    var d0 = PureWalkDir { .. };
    d0.full.append(root_dir);
    q.push(d0);
    var head: i64 = 0;
    var raw: u8[>..] = [];
    var items: os::DirEntry[>..] = [];
    var full: u8[>..] = [];
    var rel: u8[>..] = [];
    while head < q.len {
        let cur = q[head];
        head += 1;
        items.clear();
        if !os::read_dir(cur.full[..], items) { return SEARCH_FAILED; }
        for i in items.len {
            if worker_lifetime::cancelled() { return SEARCH_FAILED; }
            let name = items[i].name[..];
            if name.len == 0 || name[0] == '.' || name == "build" || name == "target" || name == "node_modules" { continue; }
            if items[i].kind != 1 && items[i].kind != 2 { continue; }
            full.clear();
            full.append(cur.full[..]);
            if full[full.len - 1] != '/' { full.push('/'); }
            full.append(name);
            if full.len > 512 { return SEARCH_LIMIT; }
            rel.clear();
            if cur.rel.len > 0 { rel.append(cur.rel[..]); rel.push('/'); }
            rel.append(name);
            if ignored.count > 0 && contains(ignored, rel[..]) { continue; }
            if items[i].kind == 2 {
                if q.len >= MAX_SEARCH_RECORDS { return SEARCH_LIMIT; }
                var nxt = PureWalkDir { .. };
                nxt.full.append(full[..]);
                nxt.rel.append(rel[..]);
                q.push(nxt);
                continue;
            }
            if !fits_stage(0, stat_size(full[..], false)) { return SEARCH_LIMIT; }
            raw.clear();
            if !os::read_file(full[..], raw) { return SEARCH_FAILED; }
            var binary = false;
            for b in raw.len { if raw[b] == 0 { binary = true; break; } }
            if binary { continue; }
            let digest = crypto::sha256(raw[..]);
            var lp: i64 = 0;
            var ln: i64 = 1;
            while lp < raw.len {
                var le = lp;
                while le < raw.len && raw[le] != '\n' { le += 1; }
                let row = raw[lp..le];
                var pos_in_line: i64 = 0;
                var count: i64 = 0;
                while pos_in_line < row.len {
                    let ms, me = text_buffer::find_span_in_line_ex(row, query, pos_in_line, match_case, whole_word, false);
                    if ms < 0 || me <= ms { break; }
                    count += 1;
                    pos_in_line = me;
                }
                if count > 0 {
                    if !search_record_fits(hits.len, 0) { return SEARCH_LIMIT; }
                    var h = SearchHit { line: ln, byte_start: lp, byte_end: le, whole_line: true,
                                        match_count: count, source_digest: digest, query_digest: signature, .. };
                    h.file.append(rel[..]);
                    cpy160(h.preview, trim(row));
                    hits.push(h);
                }
                ln += 1;
                lp = le + 1;
            }
        }
    }
    return SEARCH_OK;
}

struct OpenDocument {
    id: i64,
    name: u8[..512] = "",
    start: i64 = 0,
    stop: i64 = 0,
    preview_only: bool = false,
}

fn open_filter_matches(patterns: const u8[:], rel: const u8[:]) -> bool {
    var first: i64 = 0;
    var base: i64 = 0;
    for i in rel.len { if rel[i] == '/' { base = i + 1; } }
    while first < patterns.len {
        var end = first;
        while end < patterns.len && patterns[end] != ',' && patterns[end] != ';' { end += 1; }
        let pat = trim(patterns[first..end]);
        first = end + 1;
        if pat.len == 0 { continue; }
        if ends_with(pat, "/**") && starts_with(rel, pat[..pat.len - 2]) { return true; }
        if starts_with(pat, "**/") && path::match_glob(pat[3..], rel[base..]) { return true; }
        if path::match_glob(pat, if find(pat, "/") < 0 { rel[base..] } else { rel }) { return true; }
    }
    return false;
}

fn open_document_range(start: i64, stop: i64, size: i64) -> bool
    ensures inside: !result || (start >= 0 && start <= stop && stop <= size)
    ensures budget: !result || size <= MAX_REPLACE_BYTES
    ensures exact: result == (start >= 0 && start <= stop && stop <= size && size <= MAX_REPLACE_BYTES)
{
    return start >= 0 && start <= stop && stop <= size && size <= MAX_REPLACE_BYTES;
}

// Snapshot offsets refer only to bytes sent in this same request. No filesystem
// traversal is needed, even with a large number of matches in unrelated files.
fn search_open_documents(root: const u8[:], query: const u8[:], match_case: bool, whole_word: bool,
                         use_regex: bool, docs: const OpenDocument[:], bytes: const u8[:],
                         hits: SearchHit[>..]&) -> i32 {
    hits.clear();
    if query.len == 0 { return SEARCH_FAILED; }
    let signature = query_digest(root, query, match_case, whole_word, use_regex);
    var err: u8[>..] = [];
    var re = if use_regex { compile_search_regex(query, match_case, err) } else { regex::nothing() };
    if err.len > 0 { return SEARCH_FAILED; }
    var row_buf: u8[>..] = [];
    for i in docs.len {
        let doc = docs[i];
        if !open_document_range(doc.start, doc.stop, bytes.len) { hits.clear(); return SEARCH_LIMIT; }
        let text = bytes[doc.start..doc.stop];
        let digest = crypto::sha256(text);
        var pos: i64 = 0;
        var line: i64 = 1;
        while pos < text.len {
            if worker_lifetime::cancelled() { hits.clear(); return SEARCH_FAILED; }
            var end = pos;
            while end < text.len && text[end] != '\n' { end += 1; }
            let row = text[pos..end];
            if use_regex { row_buf.clear(); row_buf.append(row); }
            var cursor: i64 = 0;
            while cursor < row.len {
                var start: i64 = -1;
                var stop: i64 = -1;
                if use_regex {
                    stop = regex::find_end(re, row_buf[..], cursor);
                    if stop < 0 { break; }
                    start = regex::find_start(re, row_buf[..], cursor, stop);
                } else {
                    let left, right = text_buffer::find_span_in_line_ex(row, query, cursor, match_case, whole_word, false);
                    start = left; stop = right;
                }
                if start < 0 { break; }
                if !valid_match_span(cursor, start, stop, row.len) { hits.clear(); return SEARCH_FAILED; }
                cursor = stop;
                if use_regex && whole_word && ((start > 0 && is_wbyte(row[start-1])) ||
                   (stop < row.len && is_wbyte(row[stop]))) { continue; }
                if text_buffer::snap_utf8_boundary(row, start) != start || text_buffer::snap_utf8_boundary(row, stop) != stop {
                    hits.clear(); return SEARCH_FAILED;
                }
                if !search_record_fits(hits.len, 0) { hits.clear(); return SEARCH_LIMIT; }
                var h = SearchHit { document_id: doc.id, preview_only: doc.preview_only, file: doc.name, line: line,
                    byte_start: pos + start, byte_end: pos + stop, source_digest: digest, query_digest: signature, .. };
                let from = if start > 60 { text_buffer::snap_utf8_boundary(row, start - 60) } else { 0 };
                let to = if from + 160 < row.len { text_buffer::snap_utf8_boundary(row, from + 160) } else { row.len };
                cpy160(h.preview, trim(row[from..to]));
                hits.push(h);
            }
            pos = end + 1;
            line += 1;
        }
    }
    return SEARCH_OK;
}

fn search_workspace(root_dir: const u8[:], query: const u8[:], hits: SearchHit[>..]&) -> bool {
    return search_workspace_ex(root_dir, query, false, false, false, "", "", hits);
}

fn append_case_preserved(dst: u8[>..]&, matched: const u8[:], repl: const u8[:]) {
    if repl.len == 0 { return; }
    var all_upper = matched.len > 0;
    for i in matched.len {
        if matched[i] >= 'a' && matched[i] <= 'z' { all_upper = false; break; }
    }
    let first_upper = matched.len > 0 && matched[0] >= 'A' && matched[0] <= 'Z';
    for i in repl.len {
        let c = repl[i];
        if all_upper && c >= 'a' && c <= 'z' {
            dst.push(c - 32);
        } else if i == 0 && first_upper && c >= 'a' && c <= 'z' {
            dst.push(c - 32);
        } else {
            dst.push(c);
        }
    }
}

// Complete originals and proposed bytes live in separate append-only arenas
// until the entire operation has finished, including any compensating writes.
struct PlannedFile {
    file: u8[..512] = "",
    old_start: i64 = 0,
    old_end: i64 = 0,
    new_start: i64 = 0,
    new_end: i64 = 0,
    mode: i32 = 0,
}

fn append_checked(out: u8[>..]&, part: const u8[:]) -> bool {
    if !fits_stage(out.len, part.len) { return false; }
    out.append(part);
    return true;
}

fn append_replacement(out: u8[>..]&, matched: const u8[:], repl: const u8[:], preserve: bool) -> bool {
    if !fits_stage(out.len, repl.len) { return false; }
    if preserve { append_case_preserved(out, matched, repl); }
    else { out.append(repl); }
    return true;
}

fn capture_range_valid(start: i64, stop: i64, size: i64) -> bool
    ensures inside: !result || (start >= 0 && start <= stop && stop <= size)
    ensures accepts_empty: !(start == stop && start >= 0 && start <= size) || result
    ensures exact: result == (start >= 0 && start <= stop && stop <= size)
{
    return start >= 0 && start <= stop && stop <= size;
}

fn compile_search_regex(query: const u8[:], match_case: bool, err: u8[>..]&) -> regex::Regex {
    var pattern: u8[>..] = [];
    if !match_case { pattern.append("(?i)"); }
    pattern.append(query);
    return regex::compile(pattern[..], err);
}

// The engine used for capture extraction must reproduce the exact byte span
// selected by the search backend. Reject incompatible regex syntax before writing.
fn expand_captures(re: regex::Regex&, matched: u8[:], repl: const u8[:],
                   remaining: i64, out: u8[>..]&) -> bool {
    let start, end = regex::find(re, matched);
    if start != 0 || end != matched.len { return false; }
    var slots: i64[>..] = [];
    slots.resize(2 * re.groups, -1);
    var visited: u64[>..] = [];
    regex::captures(re, matched, 0, end, slots[..], visited);
    var i: i64 = 0;
    out.clear();
    while i < repl.len {
        let c = repl[i];
        i += 1;
        if c != '$' || i == repl.len || repl[i] == '$' {
            if c == '$' && i < repl.len { i += 1; }
            if out.len >= remaining { return false; }
            out.push(c);
            continue;
        }
        var group: i64 = 0;
        if repl[i] == '&' { i += 1; }
        else if repl[i] >= '0' && repl[i] <= '9' {
            group = (repl[i] - '0');
            i += 1;
            if i < repl.len && repl[i] >= '0' && repl[i] <= '9' {
                group = group * 10 + ((repl[i] - '0'));
                i += 1;
            }
        } else {
            if repl[i] == '{' || out.len >= remaining { return false; }
            out.push('$');
            continue;
        }
        if group >= re.groups { return false; }
        let left = slots[group * 2];
        let right = slots[group * 2 + 1];
        if left == -1 && right == -1 { continue; }
        if !capture_range_valid(left, right, matched.len) || right - left > remaining - out.len ||
           text_buffer::snap_utf8_boundary(matched, left) != left || text_buffer::snap_utf8_boundary(matched, right) != right { return false; }
        out.append(matched[left..right]);
    }
    return true;
}

// Literal fallback groups occurrences on one line. A nonempty match always
// consumes input, even if the replacement is empty or contains the query.
fn replace_line_bytes(line: const u8[:], query: const u8[:], repl: const u8[:],
                      match_case: bool, whole_word: bool, preserve_case: bool,
                      use_regex: bool, first_only: bool, out: u8[>..]&) -> i64 {
    var pos: i64 = 0;
    var count: i64 = 0;
    while pos < line.len {
        let ms, me = text_buffer::find_span_in_line_ex(line, query, pos, match_case, whole_word, use_regex);
        if ms < 0 { break; }
        if !valid_match_span(pos, ms, me, line.len) || text_buffer::snap_utf8_boundary(line, ms) != ms ||
           text_buffer::snap_utf8_boundary(line, me) != me { return -1; }
        if !append_checked(out, line[pos..ms]) || !append_replacement(out, line[ms..me], repl, preserve_case) { return -1; }
        pos = me;
        count += 1;
        if first_only { break; }
    }
    if !append_checked(out, line[pos..]) { return -1; }
    return count;
}

fn check_target(root: const u8[:], item: const PlannedFile&, expected: const u8[:], full: u8[>..]&) -> bool {
    if !search_file_path(root, item.file[..], full) || stat_mode(full[..], false) != item.mode ||
       stat_size(full[..], false) != expected.len { return false; }
    var raw: u8[>..] = [];
    return os::read_file(full[..], raw) && raw[..] == expected;
}

fn commit_replacements(root: const u8[:], files: const PlannedFile[:], before: const u8[:], after: const u8[:]) -> i64 {
    var full: u8[>..] = [];
    // Check every baseline before touching the first file.
    for i in files.len {
        let item = files[i];
        if !check_target(root, item, before[item.old_start..item.old_end], full) { return -1; }
    }
    for i in files.len {
        let item = files[i];
        if check_target(root, item, before[item.old_start..item.old_end], full) &&
           os::write_file_atomic(full[..], after[item.new_start..item.new_end]) { continue; }
        // Only roll back bytes we actually wrote. Never overwrite a subsequent external edit.
        var j = i;
        var restored = true;
        while j > 0 {
            j -= 1;
            let prev = files[j];
            if !check_target(root, prev, after[prev.new_start..prev.new_end], full) ||
               !os::write_file_atomic(full[..], before[prev.old_start..prev.old_end]) { restored = false; }
        }
        return if restored { -1 } else { -2 };
    }
    return files.len;
}

// The interactive path accepts only versioned search results. -1 means rejected
// or rolled back, -2 means a compensating write could not safely be completed.
// -3 indicates an unsupported capture or replacement pattern. No files were changed.
fn replace_confirmed_hits(root_dir: const u8[:], hits: const SearchHit[:],
                          query: const u8[:], repl: const u8[:],
                          match_case: bool, whole_word: bool, preserve_case: bool,
                          use_regex: bool, first_only: bool = false) -> i64, i64 {
    var journal: PlannedFile[>..] = [];
    var originals: u8[>..] = [];
    var replacements: u8[>..] = [];
    return replace_recorded(root_dir, hits, query, repl, match_case, whole_word, preserve_case, use_regex,
                            first_only, journal, originals, replacements);
}

struct ChangeSpan {
    hit_idx: i64 = -1,
    file_idx: i64 = -1,
    old_start: i64 = 0,
    old_end: i64 = 0,
    new_start: i64 = 0,
    new_end: i64 = 0,
}

// Both preview and direct replace plan the same byte ranges, including captures.
fn plan_replacements(root_dir: const u8[:], hits: const SearchHit[:],
                    query: const u8[:], repl: const u8[:],
                    match_case: bool, whole_word: bool, preserve_case: bool, use_regex: bool,
                    first_only: bool, files: PlannedFile[>..]&, before: u8[>..]&, after: u8[>..]&,
                    spans: ChangeSpan[>..]&) -> i64, i64 {
    files.clear();
    before.clear();
    after.clear();
    spans.clear();
    if hits.len == 0 { return 0, 0; }
    if root_dir.len == 0 || query.len == 0 || (first_only && hits.len != 1) { return -1, 0; }
    let signature = query_digest(root_dir, query, match_case, whole_word, use_regex);
    var full: u8[>..] = [];
    let expand = use_regex && find(repl, "$") >= 0;
    var err: u8[>..] = [];
    var re = if expand { compile_search_regex(query, match_case, err) } else { regex::nothing() };
    if err.len > 0 { return -3, 0; }
    var expanded: u8[>..] = [];
    // Group lightweight indices, preserving the original offset order in each file.
    var order: i64[>..] = [];
    for i in hits.len { order.push(i); }
    stable_sort(order[..]) { a, b => compare(hits[a].file[..], hits[b].file[..]) < 0 };
    var occurrences: i64 = 0;
    var cursor: i64 = 0;
    while cursor < order.len {
        let rel = hits[order[cursor]].file[..];
        if !search_file_path(root_dir, rel, full) || !fits_stage(before.len, stat_size(full[..], false)) { return -1, 0; }
        let mode = stat_mode(full[..], false);
        if mode < 0 || (mode & 146) == 0 { return -1, 0; } // POSIX write bits 0222
        var raw: u8[>..] = [];
        if !os::read_file(full[..], raw) { return -1, 0; }
        for b in raw.len { if raw[b] == 0 { return -1, 0; } }
        let digest = crypto::sha256(raw[..]);
        var item = PlannedFile { old_start: before.len, new_start: after.len, mode: mode, .. };
        item.file.append(rel);
        if !append_checked(before, raw[..]) { return -1, 0; }
        item.old_end = before.len;
        var pos: i64 = 0;
        while cursor < order.len {
            let hit .= hits[order[cursor]];
            if hit.file[..] != rel { break; }
            cursor += 1;
            let start = hit.byte_start;
            let stop = hit.byte_end;
            if hit.source_digest[..] != digest[..] || hit.query_digest[..] != signature[..] ||
               !valid_match_span(pos, start, stop, raw.len) || text_buffer::snap_utf8_boundary(raw[..], start) != start ||
               text_buffer::snap_utf8_boundary(raw[..], stop) != stop { return -1, 0; }
            if !append_checked(after, raw[pos..start]) { return -1, 0; }
            if hit.preview_only { return -1, 0; }
            let new_start = after.len;
            if hit.whole_line {
                if expand { return -3, 0; }
                let count = replace_line_bytes(raw[start..stop], query, repl, match_case, whole_word, preserve_case, use_regex, first_only, after);
                if count <= 0 || (!first_only && count != hit.match_count) { return -1, 0; }
                occurrences += count;
            } else {
                if expand {
                    if !expand_captures(re, raw[start..stop], repl, MAX_REPLACE_BYTES - after.len, expanded) { return -3, 0; }
                    if !append_replacement(after, raw[start..stop], expanded[..], preserve_case) { return -1, 0; }
                } else if !append_replacement(after, raw[start..stop], repl, preserve_case) { return -1, 0; }
                occurrences += 1;
            }
            spans.push(ChangeSpan { hit_idx: order[cursor - 1], file_idx: files.len,
                old_start: item.old_start + start, old_end: item.old_start + stop,
                new_start: new_start, new_end: after.len, .. });
            pos = stop;
        }
        if !append_checked(after, raw[pos..]) { return -1, 0; }
        item.new_end = after.len;
        files.push(item);
    }
    return files.len, occurrences;
}

fn replace_recorded(root_dir: const u8[:], hits: const SearchHit[:],
                    query: const u8[:], repl: const u8[:],
                    match_case: bool, whole_word: bool, preserve_case: bool, use_regex: bool,
                    first_only: bool, journal: PlannedFile[>..]&, originals: u8[>..]&, replacements: u8[>..]&) -> i64, i64 {
    var files: PlannedFile[>..] = [];
    var before: u8[>..] = [];
    var after: u8[>..] = [];
    var spans: ChangeSpan[>..] = [];
    let planned, occurrences = plan_replacements(root_dir, hits, query, repl, match_case, whole_word,
        preserve_case, use_regex, first_only, files, before, after, spans);
    if planned <= 0 { return planned, 0; }
    let n = commit_replacements(root_dir, files[..], before[..], after[..]);
    if n < 0 { return n, 0; }
    // Keep the prior transaction until every write has succeeded.
    journal.clear();
    journal.append(files[..]);
    originals.clear();
    originals.append(before[..]);
    replacements.clear();
    replacements.append(after[..]);
    return n, occurrences;
}

fn valid_journal_span(start: i64, end: i64, total: i64) -> bool
    ensures bounded: !result || (start >= 0 && start <= end && end <= total)
    ensures accepts_empty: !(start == end && start >= 0 && start <= total) || result
    ensures exact: result == (start >= 0 && start <= end && end <= total)
{
    return start >= 0 && start <= end && end <= total;
}

// Both directions go through the same all-files preflight and compensating writes.
fn replay_recorded(root: const u8[:], journal: const PlannedFile[:], originals: const u8[:],
                   replacements: const u8[:], redo: bool) -> i64 {
    if root.len == 0 || journal.len == 0 { return -1; }
    var reverse: PlannedFile[>..] = [];
    for i in journal.len {
        let item = journal[i];
        if !valid_journal_span(item.old_start, item.old_end, originals.len) ||
           !valid_journal_span(item.new_start, item.new_end, replacements.len) { return -1; }
        if !redo {
            var reversed = item;
            reversed.old_start = item.new_start;
            reversed.old_end = item.new_end;
            reversed.new_start = item.old_start;
            reversed.new_end = item.old_end;
            reverse.push(reversed);
        }
    }
    if redo { return commit_replacements(root, journal, originals, replacements); }
    return commit_replacements(root, reverse[..], replacements, originals);
}

// Snapshot legacy file requests at call time. These APIs have no earlier UI
// confirmation to validate. Interactive callers always use replace_confirmed_hits.
fn collect_line_targets(root: const u8[:], rel: const u8[:], target_line: i64,
                        query: const u8[:], match_case: bool, whole_word: bool, use_regex: bool,
                        hits: SearchHit[>..]&) -> bool {
    var full: u8[>..] = [];
    if !search_file_path(root, rel, full) || !fits_stage(0, stat_size(full[..], false)) { return false; }
    var raw: u8[>..] = [];
    if !os::read_file(full[..], raw) { return false; }
    let digest = crypto::sha256(raw[..]);
    let signature = query_digest(root, query, match_case, whole_word, use_regex);
    var line: i64 = 1;
    var start: i64 = 0;
    for i in (raw.len + 1) {
        if i < raw.len && raw[i] != '\n' { continue; }
        if target_line == 0 || line == target_line {
            let row = raw[start..i];
            var pos: i64 = 0;
            var count: i64 = 0;
            while pos < row.len {
                let ms, me = text_buffer::find_span_in_line_ex(row, query, pos, match_case, whole_word, use_regex);
                if ms < 0 || me <= ms { break; }
                pos = me;
                count += 1;
            }
            if count > 0 {
                var h = SearchHit { line: line, byte_start: start, byte_end: i, match_count: count, whole_line: true,
                                    source_digest: digest, query_digest: signature, .. };
                h.file.append(rel);
                hits.push(h);
            }
            if target_line > 0 { break; }
        }
        start = i + 1;
        line += 1;
    }
    return true;
}

fn replace_in_workspace_ex(root_dir: const u8[:], hits: const SearchHit[:],
                           query: const u8[:], repl: const u8[:],
                           match_case: bool, whole_word: bool, preserve_case: bool,
                           use_regex: bool = false) -> i64, i64 {
    if root_dir.len == 0 || query.len == 0 || hits.len == 0 { return 0, 0; }
    if hits[0].byte_start >= 0 {
        return replace_confirmed_hits(root_dir, hits, query, repl, match_case, whole_word, preserve_case, use_regex);
    }
    var targets: SearchHit[>..] = [];
    for i in hits.len {
        if hits[i].byte_start >= 0 { return -1, 0; }
        var seen = false;
        for j in i { if hits[j].file[..] == hits[i].file[..] { seen = true; break; } }
        if !seen && !collect_line_targets(root_dir, hits[i].file[..], 0, query, match_case, whole_word, use_regex, targets) { return -1, 0; }
    }
    return replace_confirmed_hits(root_dir, targets[..], query, repl, match_case, whole_word, preserve_case, use_regex);
}

fn replace_in_workspace(root_dir: const u8[:], hits: const SearchHit[:],
                        query: const u8[:], repl: const u8[:], match_case: bool) -> i64, i64 {
    if query.len == 0 { return 0, 0; }
    // search_workspace is case-insensitive. A stricter literal replace may
    // select only the original spans whose bytes match the stricter query.
    if !match_case || hits.len == 0 || hits[0].byte_start < 0 {
        return replace_in_workspace_ex(root_dir, hits, query, repl, match_case, false, false);
    }
    let insensitive = query_digest(root_dir, query, false, false, false);
    let strict = query_digest(root_dir, query, true, false, false);
    var targets: SearchHit[>..] = [];
    for i in hits.len {
        var hit = hits[i];
        if hit.query_digest[..] == insensitive[..] {
            var full: u8[>..] = [];
            var raw: u8[>..] = [];
            if !search_file_path(root_dir, hit.file[..], full) || !os::read_file(full[..], raw) ||
               !valid_match_span(0, hit.byte_start, hit.byte_end, raw.len) { return -1, 0; }
            let row = raw[hit.byte_start..hit.byte_end];
            if hit.whole_line {
                var count: i64 = 0;
                var pos: i64 = 0;
                while pos < row.len {
                    let found = text_buffer::find_col_in_line(row, query, pos, true);
                    if found < 0 { break; }
                    count += 1;
                    pos = found + query.len;
                }
                if count == 0 { continue; }
                hit.match_count = count;
            } else if row != query { continue; }
            hit.query_digest = strict;
        }
        targets.push(hit);
    }
    return replace_confirmed_hits(root_dir, targets[..], query, repl, true, false, false, false);
}

fn replace_single_hit(root_dir: const u8[:], rel_path: const u8[:], target_line: i64,
                      query: const u8[:], repl: const u8[:],
                      match_case: bool, whole_word: bool, preserve_case: bool,
                      use_regex: bool = false) -> bool {
    if target_line < 1 || query.len == 0 { return false; }
    var targets: SearchHit[>..] = [];
    if !collect_line_targets(root_dir, rel_path, target_line, query, match_case, whole_word, use_regex, targets) { return false; }
    let n, count = replace_confirmed_hits(root_dir, targets[..], query, repl, match_case, whole_word, preserve_case, use_regex, true);
    return n == 1 && count == 1;
}

// Run a coding prompt via an installed local agent harness CLI (`claude` / `codex`) or return
// a fast local workspace diagnostic summary when running in offline/uninstalled mode.
fn run_agent_prompt(harness_idx: i32, prompt: const u8[:], folder_path: const u8[:],
                    live_cli: bool, out_reply: u8[>..]&) -> bool {
    out_reply.clear();
    if prompt.len == 0 { return false; }

    var bin_path: u8[>..] = [];
    let bin_name = skills_catalog::harness_binary(harness_idx);
    if live_cli && resolve_binary(bin_name, bin_path) {
        var argv: u8[>..] = [];
        if harness_idx == 0 {
            // Claude Code non-interactive print mode
            push_arg(argv, bin_path[..]);
            push_arg(argv, "-p");
            push_arg(argv, prompt);
            argv.push(0);
        } else if harness_idx == 1 {
            // Codex exec mode
            push_arg(argv, bin_path[..]);
            push_arg(argv, "exec");
            push_arg(argv, prompt);
            argv.push(0);
        }
        if argv.len > 0 {
            var cap: u8[>..] = [];
            var rc: i32 = -1;
            let cwd = if folder_path.len > 0 { folder_path } else { "." };
            if run_capture(argv[..], cwd, 45000, 4096, cap, rc) && cap.len > 0 {
                let cleaned = trim(cap[..]);
                let n = if cleaned.len > 512 { 512 } else { cleaned.len };
                out_reply.append(cleaned[0..n]);
                return rc == 0;
            }
        }
    }
    return false;
}
