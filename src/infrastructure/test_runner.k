// KStudio Infrastructure Layer: Multi-Language Test Discovery & Runner
// Discovers and executes real test suites for K (`k test` / `tests/*_test.k`), Rust (`cargo test`),
// Python (`pytest`), and JS/TS (`bun test` / `npm test`), populating `testing_state::TestItem`.

namespace test_runner;

import std;
import src.infrastructure.worker_lifetime;
import os;
import time;
import src.domain.testing_state;
import src.infrastructure.stdio_proc;

const FRAMEWORK_NONE:   i32 = 0;
const FRAMEWORK_K:      i32 = 1;
const FRAMEWORK_RUST:   i32 = 2;
const FRAMEWORK_PYTHON: i32 = 3;
const FRAMEWORK_JS:     i32 = 4;

fn cpy96(dst: u8[..96]&, s: const u8[:])   { dst.clear(); let n = if s.len > 96  { 96  } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy128(dst: u8[..128]&, s: const u8[:]) { dst.clear(); let n = if s.len > 128 { 128 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy256(dst: u8[..256]&, s: const u8[:]) { dst.clear(); let n = if s.len > 256 { 256 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }

fn detect_framework(root: const u8[:]) -> i32 {
    if root.len == 0 { return FRAMEWORK_NONE; }
    var p: u8[>..] = [];
    p.append(root); p.append("/k.kcl");
    if os::file_exists(p[..]) { return FRAMEWORK_K; }
    p.clear(); p.append(root); p.append("/Cargo.toml");
    if os::file_exists(p[..]) { return FRAMEWORK_RUST; }
    p.clear(); p.append(root); p.append("/pyproject.toml");
    if os::file_exists(p[..]) { return FRAMEWORK_PYTHON; }
    p.clear(); p.append(root); p.append("/pytest.ini");
    if os::file_exists(p[..]) { return FRAMEWORK_PYTHON; }
    p.clear(); p.append(root); p.append("/package.json");
    if os::file_exists(p[..]) { return FRAMEWORK_JS; }
    return FRAMEWORK_NONE;
}

fn framework_name(fw: i32) -> const u8[:] {
    if fw == FRAMEWORK_K      { return "K Test"; }
    if fw == FRAMEWORK_RUST   { return "Cargo Test"; }
    if fw == FRAMEWORK_PYTHON { return "Pytest"; }
    if fw == FRAMEWORK_JS     { return "Bun/JS Test"; }
    return "Tests";
}

fn scan_file_for_tests(full_path: const u8[:], rel_path: const u8[:], fw: i32,
                       suite_idx: i32, out: testing_state::TestItem[>..]&) {
    var data: u8[>..] = [];
    if !os::read_file(full_path, data) || data.len == 0 { return; }
    var line_no: i64 = 1;
    var i: i64 = 0;
    var prev_attr = false;
    while i < data.len && out.len < 256 {
        var e = i;
        while e < data.len && data[e] != '\n' { e += 1; }
        let raw = data[i..e];
        i = if e < data.len { e + 1 } else { data.len };
        // Trim leading spaces
        var s: i64 = 0;
        while s < raw.len && (raw[s] == ' ' || raw[s] == '\t') { s += 1; }
        let ln = raw[s..raw.len];

        var matched_name: u8[..96] = "";
        if fw == FRAMEWORK_K {
            if starts_with(ln, "fn test_") {
                var end_n: i64 = 3;
                while end_n < ln.len && ln[end_n] != '(' && ln[end_n] != ' ' { end_n += 1; }
                cpy96(matched_name, ln[3..end_n]);
            }
        } else if fw == FRAMEWORK_RUST {
            if starts_with(ln, "#[test]") || starts_with(ln, "#[tokio::test]") {
                prev_attr = true;
            } else if prev_attr && (starts_with(ln, "fn ") || starts_with(ln, "async fn ")) {
                let off: i64 = if starts_with(ln, "async fn ") { 9 } else { 3 };
                var end_n = off;
                while end_n < ln.len && ln[end_n] != '(' && ln[end_n] != ' ' { end_n += 1; }
                cpy96(matched_name, ln[off..end_n]);
                prev_attr = false;
            } else if ln.len > 0 {
                prev_attr = false;
            }
        } else if fw == FRAMEWORK_PYTHON {
            if starts_with(ln, "def test_") || starts_with(ln, "async def test_") {
                let off: i64 = if starts_with(ln, "async def ") { 10 } else { 4 };
                var end_n = off;
                while end_n < ln.len && ln[end_n] != '(' && ln[end_n] != ' ' { end_n += 1; }
                cpy96(matched_name, ln[off..end_n]);
            }
        } else if fw == FRAMEWORK_JS {
            if starts_with(ln, "test(") || starts_with(ln, "it(") {
                var q0: i64 = -1;
                var qc: u8 = '"';
                for k in ln.len {
                    if ln[k] == '"' || ln[k] == '\'' || ln[k] == '`' { q0 = k + 1; qc = ln[k]; break; }
                }
                if q0 > 0 {
                    var q1 = q0;
                    while q1 < ln.len && ln[q1] != qc { q1 += 1; }
                    if q1 > q0 { cpy96(matched_name, ln[q0..q1]); }
                }
            }
        }

        if matched_name.len > 0 {
            var ti = testing_state::TestItem {
                line: line_no,
                kind: testing_state::TEST_KIND_CASE,
                parent_idx: suite_idx,
                status: testing_state::TEST_IDLE,
                ..
            };
            var tid: u8[>..] = [];
            tid.append(rel_path); tid.append("::"); tid.append(matched_name[..]);
            cpy96(ti.id, tid[..]);
            cpy96(ti.label, matched_name[..]);
            cpy256(ti.file_path, full_path);
            out.push(ti);
        }
        line_no += 1;
    }
}

fn discover_tests(root: const u8[:], out: testing_state::TestItem[>..]&) -> i32 {
    out.clear();
    let fw = detect_framework(root);
    if fw == FRAMEWORK_NONE || root.len == 0 { return fw; }

    var dirs: u8[..256][>..] = [];
    var d0: u8[..256] = ""; cpy256(d0, root); dirs.push(d0);
    var sub_tests: u8[>..] = []; sub_tests.append(root); sub_tests.append("/tests");
    if os::is_dir(sub_tests[..]) {
        var d1: u8[..256] = ""; cpy256(d1, sub_tests[..]); dirs.push(d1);
    }
    var sub_src: u8[>..] = []; sub_src.append(root); sub_src.append("/src");
    if os::is_dir(sub_src[..]) {
        var d2: u8[..256] = ""; cpy256(d2, sub_src[..]); dirs.push(d2);
    }

    for di in dirs.len {
        var raw_list: u8[>..] = [];
        let dir_s = dirs[di][..];
        if !os::list_dir(dir_s, raw_list) || raw_list.len == 0 { continue; }
        var pos: i64 = 0;
        while pos < raw_list.len && out.len < 240 {
            var ne = pos;
            while ne < raw_list.len && raw_list[ne] != '\n' { ne += 1; }
            let nm = raw_list[pos..ne];
            pos = if ne < raw_list.len { ne + 1 } else { raw_list.len };
            if nm.len == 0 || nm[0] == '.' { continue; }
            var full: u8[>..] = [];
            full.append(dir_s); full.push('/'); full.append(nm);
            if os::is_dir(full[..]) { continue; }
            let match_f = (fw == FRAMEWORK_K && ends_with(nm, "_test.k")) ||
                          (fw == FRAMEWORK_K && ends_with(nm, "_e2e.k")) ||
                          (fw == FRAMEWORK_RUST && ends_with(nm, ".rs")) ||
                          (fw == FRAMEWORK_PYTHON && (starts_with(nm, "test_") || ends_with(nm, "_test.py")) && ends_with(nm, ".py")) ||
                          (fw == FRAMEWORK_JS && (ends_with(nm, ".test.ts") || ends_with(nm, ".test.js") || ends_with(nm, ".spec.ts")));
            if !match_f { continue; }
            let suite_idx = out.len as! i32;
            var suite = testing_state::TestItem {
                line: 1,
                kind: testing_state::TEST_KIND_SUITE,
                parent_idx: -1,
                status: testing_state::TEST_IDLE,
                expanded: true,
                ..
            };
            cpy96(suite.id, nm);
            cpy96(suite.label, nm);
            cpy256(suite.file_path, full[..]);
            out.push(suite);
            let before = out.len;
            scan_file_for_tests(full[..], nm, fw, suite_idx, out);
            // For K `_test.k` files with `main()`, keep the file itself as a runnable test node even if no `fn test_*`
            if out.len == before && fw == FRAMEWORK_K {
                out[suite_idx].kind = testing_state::TEST_KIND_FILE;
            }
        }
    }
    return fw;
}

// Run one test file or whole workspace test command via POSIX subprocess and update item status
fn run_test_target(root: const u8[:], fw: i32, file_path: const u8[:],
                   out_log: u8[>..]&, elapsed_ms: i64&) -> bool {
    out_log.clear();
    let t0 = time::monotonic_ns() / 1000000;
    var cmd: u8[>..] = [];
    if fw == FRAMEWORK_K {
        if file_path.len > 0 && ends_with(file_path, ".k") {
            cmd.append("k run --locked --offline "); cmd.append(file_path);
        } else {
            cmd.append("make test");
        }
    } else if fw == FRAMEWORK_RUST {
        cmd.append("cargo test -- --nocapture");
    } else if fw == FRAMEWORK_PYTHON {
        if file_path.len > 0 { cmd.append("pytest -q "); cmd.append(file_path); }
        else { cmd.append("pytest -q"); }
    } else if fw == FRAMEWORK_JS {
        if file_path.len > 0 { cmd.append("bun test "); cmd.append(file_path); }
        else { cmd.append("bun test"); }
    } else {
        elapsed_ms = 0;
        out_log.append("No test framework detected in workspace");
        return false;
    }

    var wrapped: u8[>..] = [];
    wrapped.append(cmd[..]);
    wrapped.append(" 2>&1; echo \"__KS_TEST_RC=$?\"");
    var p = stdio_proc::StdioProc { .. };
    if !stdio_proc::spawn(p, "/bin/zsh", "-lc", wrapped[..], "", "", root) {
        elapsed_ms = (time::monotonic_ns() / 1000000) - t0;
        out_log.append("Failed to launch test runner process");
        return false;
    }
    let deadline = time::monotonic_ns() + 60000000000; // 60s timeout
    while time::monotonic_ns() < deadline {
        if worker_lifetime::cancelled() { stdio_proc::terminate(p); return false; }
        let _ = stdio_proc::read_stdout_nonblock(p, out_log);
        if !stdio_proc::check_alive(p) { break; }
        stdio_proc::sleep_ms(15);
    }
    let _ = stdio_proc::read_stdout_nonblock(p, out_log);
    stdio_proc::terminate(p);
    elapsed_ms = (time::monotonic_ns() / 1000000) - t0;
    let needle = "__KS_TEST_RC=0";
    if out_log.len < needle.len { return false; }
    for k in (out_log.len - needle.len + 1) {
        if out_log[k..(k + needle.len)] == needle { return true; }
    }
    return false;
}
