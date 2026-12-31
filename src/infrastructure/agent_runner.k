// KStudio Infrastructure Layer: Streaming Multi-Harness CLI Runner (All 12 Harnesses),
// NDJSON Event Parser (Claude stream-json + Codex jsonl + Generic), Automations & Wiki Scanner.
// Reuses non-blocking `stdio_proc` (`posix_spawn` + `poll` + `terminate`). Zero non-K code.

namespace agent_runner;

import std;
import sync;
import src.infrastructure.worker_lifetime;
import os;
import json;
import time;
import src.domain.json_codec;
import src.domain.skills_catalog;
import src.domain.agent_state;
import src.infrastructure.stdio_proc;

fn map_claude_perm_mode(access_mode: i32) -> const u8[:] {
    if access_mode == skills_catalog::ACCESS_SUPERVISED { return "default"; }
    if access_mode == skills_catalog::ACCESS_AUTO_ACCEPT_EDITS { return "acceptEdits"; }
    if access_mode == skills_catalog::ACCESS_FULL { return "bypassPermissions"; }
    return "plan";
}

fn map_codex_sandbox(sandbox_level: i32) -> const u8[:] {
    if sandbox_level == skills_catalog::SANDBOX_READ_ONLY { return "read-only"; }
    if sandbox_level == skills_catalog::SANDBOX_DANGER_FULL { return "danger-full-access"; }
    return "workspace-write";
}

// Parse one Claude `--output-format stream-json` NDJSON line.
// Emits text deltas, tool_use cards, or CLI session_id for multi-turn `--resume`.
fn parse_claude_ndjson_line<OnEvent>(line: const u8[:]) -> bool {
    let s = trim(line);
    if s.len == 0 || s[0] != '{' { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(s, nodes, dec);
    if perr.len > 0 || !root { return false; }

    var sid: u8[>..] = [];
    if json_codec::j_str(root, "session_id", sid) && sid.len > 0 {
        OnEvent(2, sid[..], "", 0);
    }
    var typ: u8[>..] = [];
    let _ = json_codec::j_str(root, "type", typ);

    // 1. Streaming content_block_delta (`stream_event` wrapper or bare event)
    if typ[..] == "stream_event" {
        let ev = json::member(root, "event");
        if ev {
            var et: u8[>..] = [];
            let _ = json_codec::j_str(ev, "type", et);
            if et[..] == "content_block_delta" {
                let d = json::member(ev, "delta");
                if d {
                    var txt: u8[>..] = [];
                    if json_codec::j_str(d, "text", txt) && txt.len > 0 {
                        OnEvent(0, txt[..], "", 0);
                        return true;
                    }
                }
            } else if et[..] == "content_block_start" {
                let cb = json::member(ev, "content_block");
                if cb {
                    var ct: u8[>..] = [];
                    let _ = json_codec::j_str(cb, "type", ct);
                    if ct[..] == "tool_use" {
                        var tname: u8[>..] = [];
                        let _ = json_codec::j_str(cb, "name", tname);
                        if tname.len > 0 {
                            OnEvent(1, tname[..], "", agent_state::TOOL_RUNNING);
                            return true;
                        }
                    }
                }
            }
        }
        return false;
    }

    // 2. Assistant message blocks (tool_use inputs)
    if typ[..] == "assistant" {
        let msg = json::member(root, "message");
        if msg {
            let content = json::member(msg, "content");
            if content {
                var emitted = false;
                json::each(content) { blk =>
                    var bt: u8[>..] = [];
                    let _ = json_codec::j_str(blk, "type", bt);
                    if bt[..] == "tool_use" {
                        var tn: u8[>..] = [];
                        let _ = json_codec::j_str(blk, "name", tn);
                        var tgt: u8[>..] = [];
                        let inp = json::member(blk, "input");
                        if inp {
                            if !json_codec::j_str(inp, "file_path", tgt) {
                                if !json_codec::j_str(inp, "path", tgt) {
                                    let _ = json_codec::j_str(inp, "command", tgt);
                                }
                            }
                        }
                        if tn.len > 0 {
                            OnEvent(1, tn[..], tgt[..], agent_state::TOOL_DONE);
                            emitted = true;
                        }
                    }
                };
                return emitted;
            }
        }
    }

    // 3. Final result fallback
    if typ[..] == "result" {
        var res_txt: u8[>..] = [];
        if json_codec::j_str(root, "result", res_txt) && res_txt.len > 0 {
            OnEvent(0, res_txt[..], "", 0);
            return true;
        }
    }
    return false;
}

// Parse one Codex `exec --json` JSONL line.
fn parse_codex_jsonl_line<OnEvent>(line: const u8[:]) -> bool {
    let s = trim(line);
    if s.len == 0 || s[0] != '{' { return false; }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(s, nodes, dec);
    if perr.len > 0 || !root { return false; }

    var tid: u8[>..] = [];
    if json_codec::j_str(root, "thread_id", tid) && tid.len > 0 {
        OnEvent(2, tid[..], "", 0);
    }
    let item = json::member(root, "item");
    if item {
        var itype: u8[>..] = [];
        let _ = json_codec::j_str(item, "type", itype);
        if itype[..] == "agent_message" || itype[..] == "message" {
            var txt: u8[>..] = [];
            if json_codec::j_str(item, "text", txt) && txt.len > 0 {
                OnEvent(0, txt[..], "", 0);
                return true;
            }
        } else if itype[..] == "command_execution" || itype[..] == "file_change" {
            var cmd: u8[>..] = [];
            if !json_codec::j_str(item, "command", cmd) {
                let _ = json_codec::j_str(item, "path", cmd);
            }
            OnEvent(1, itype[..], cmd[..], agent_state::TOOL_DONE);
            return true;
        }
    }
    var msg_txt: u8[>..] = [];
    if json_codec::j_str(root, "delta", msg_txt) && msg_txt.len > 0 {
        OnEvent(0, msg_txt[..], "", 0);
        return true;
    }
    return false;
}

// Stream a live CLI harness turn using non-blocking `stdio_proc` with instant cancellation!
// Supports ALL 12 harnesses in `skills_catalog.k`.
fn stream_harness_turn<OnEvent>(
    harness_idx: i32,
    access_mode: i32,
    sandbox_level: i32,
    cli_session_id: const u8[:],
    prompt: const u8[:],
    cwd: const u8[:],
    cancel_seq: sync::AtomicI64,
    my_seq: i64,
    err: u8[>..]&,
) -> bool {
    err.clear();
    let bin_name = skills_catalog::harness_binary(harness_idx);
    var resolved: u8[..256] = "";
    if !stdio_proc::resolve_executable(bin_name, resolved) {
        err.append("Harness binary not found in PATH: ");
        err.append(bin_name);
        return false;
    }

    var args: u8[..256][>..] = [];
    var a: u8[..256] = "";
    let is_claude = harness_idx == 0;
    let is_codex = harness_idx == 1;

    if is_claude {
        a.clear(); a.append("--print"); args.push(a);
        a.clear(); a.append("--output-format"); args.push(a);
        a.clear(); a.append("stream-json"); args.push(a);
        a.clear(); a.append("--verbose"); args.push(a);
        a.clear(); a.append("--include-partial-messages"); args.push(a);
        a.clear(); a.append("--permission-mode"); args.push(a);
        a.clear(); a.append(map_claude_perm_mode(access_mode)); args.push(a);
        if cli_session_id.len > 0 {
            a.clear(); a.append("--resume"); args.push(a);
            a.clear(); let sn = if cli_session_id.len > 128 { 128 } else { cli_session_id.len };
            a.append(cli_session_id[0..sn]); args.push(a);
        }
        // Pass prompt via stdin for long prompts (>240B) or positional arg when short
        if prompt.len <= 240 {
            a.clear(); a.append(prompt); args.push(a);
        }
    } else if is_codex {
        a.clear(); a.append("exec"); args.push(a);
        if cli_session_id.len > 0 {
            a.clear(); a.append("resume"); args.push(a);
            a.clear(); let sn = if cli_session_id.len > 128 { 128 } else { cli_session_id.len };
            a.append(cli_session_id[0..sn]); args.push(a);
        }
        a.clear(); a.append("--json"); args.push(a);
        a.clear(); a.append("--sandbox"); args.push(a);
        a.clear(); a.append(map_codex_sandbox(sandbox_level)); args.push(a);
        if prompt.len <= 240 {
            a.clear(); a.append(prompt); args.push(a);
        }
    } else {
        // Generic streaming CLI adapter for opencode, cursor-agent, devin, grok, hermes, pi, omp, muse, fx, antigravity
        if prompt.len <= 240 {
            a.clear(); a.append("-p"); args.push(a);
            a.clear(); a.append(prompt); args.push(a);
        }
    }

    var proc = stdio_proc::StdioProc { .. };
    if !stdio_proc::spawn_argv(proc, resolved[..], args[..], cwd) {
        err.append("Failed to spawn harness process: ");
        err.append(resolved[..]);
        return false;
    }
    defer stdio_proc::terminate(proc);

    // If prompt exceeded 240 bytes, feed full untruncated prompt via stdin then close EOF
    if prompt.len > 240 {
        let _ = stdio_proc::write_all(proc, prompt);
        let _ = stdio_proc::write_all(proc, "\n");
    }
    stdio_proc::close_stdin(proc);

    var raw_out: u8[>..] = [];
    var raw_err: u8[>..] = [];
    var line_carry: u8[>..] = [];
    var saw_stream_delta = false;
    let deadline_ns = time::monotonic_ns() + 180000000000; // 180s max turn

    while proc.alive {
        if worker_lifetime::cancelled() || sync::atomic_i64_load(cancel_seq) >= my_seq {
            err.append("cancelled");
            return false;
        }
        if time::monotonic_ns() > deadline_ns {
            err.append("Agent turn timed out (180s)");
            return false;
        }
        let _ = stdio_proc::wait_readable(proc, 40);
        raw_out.clear();
        let n = stdio_proc::read_stdout_nonblock(proc, raw_out);
        if n > 0 {
            if is_claude || is_codex {
                line_carry.append(raw_out[..]);
                var ls: i64 = 0;
                for i in line_carry.len {
                    if line_carry[i] == '\n' {
                        let ln = line_carry[ls..i];
                        if is_claude {
                            // Suppress duplicate `result` text if streaming deltas already arrived
                            let tr = trim(ln);
                            let is_res = find(tr, "\"type\":\"result\"") >= 0 || find(tr, "\"type\": \"result\"") >= 0;
                            if !(is_res && saw_stream_delta) {
                                let got_ev = parse_claude_ndjson_line(ln) { k, a, b, code => OnEvent(k, a, b, code); };
                                if got_ev { saw_stream_delta = true; }
                            }
                        } else {
                            let got_ev = parse_codex_jsonl_line(ln) { k, a, b, code => OnEvent(k, a, b, code); };
                            if got_ev { saw_stream_delta = true; }
                        }
                        ls = i + 1;
                    }
                }
                if ls > 0 {
                    var rem: u8[>..] = [];
                    if ls < line_carry.len { rem.append(line_carry[ls..line_carry.len]); }
                    line_carry.clear(); line_carry.append(rem[..]);
                }
            } else {
                OnEvent(0, raw_out[..], "", 0);
                saw_stream_delta = true;
            }
        }
        let _ = stdio_proc::read_stderr_nonblock(proc, raw_err);
        if n < 0 { break; }
    }
    if line_carry.len > 0 && (is_claude || is_codex) {
        if is_claude {
            let tr = trim(line_carry[..]);
            let is_res = find(tr, "\"type\":\"result\"") >= 0 || find(tr, "\"type\": \"result\"") >= 0;
            if !(is_res && saw_stream_delta) {
                let _ = parse_claude_ndjson_line(line_carry[..]) { k, a, b, code => OnEvent(k, a, b, code); };
            }
        } else {
            let _ = parse_codex_jsonl_line(line_carry[..]) { k, a, b, code => OnEvent(k, a, b, code); };
        }
    }
    if !saw_stream_delta && raw_err.len > 0 {
        let take = if raw_err.len > 240 { 240 } else { raw_err.len };
        err.append(raw_err[0..take]);
        return false;
    }
    return true;
}

// Discover workspace automations from `.kstudio/automations.json`, `k.kcl` tasks, and `Makefile` targets!
fn discover_automations(root: const u8[:], out: agent_state::AutomationRecipe[>..]&) {
    out.clear();
    if root.len == 0 { return; }

    // 1. `.kstudio/automations.json`
    let ap = str(root, "/.kstudio/automations.json");
    if os::file_exists(ap) {
        var raw: u8[>..] = [];
        if read_file(ap, raw) {
            var nodes: json::Node[>..] = [];
            var dec: u8[>..] = [];
            let jroot, perr = json::parse(raw[..], nodes, dec);
            if perr.len == 0 && jroot {
                let arr = json::member(jroot, "automations");
                if arr {
                    json::each(arr) { item =>
                        if out.len < 24 {
                            var nm: u8[>..] = [];
                            var cmd: u8[>..] = [];
                            var kd: u8[>..] = [];
                            let _ = json_codec::j_str(item, "name", nm);
                            let _ = json_codec::j_str(item, "command", cmd);
                            let _ = json_codec::j_str(item, "kind", kd);
                            if nm.len > 0 && cmd.len > 0 {
                                var r = agent_state::AutomationRecipe {
                                    kind: if kd[..] == "prompt" { agent_state::AUTO_KIND_PROMPT } else { agent_state::AUTO_KIND_SHELL },
                                    ..
                                };
                                let n1 = if nm.len > 64 { 64 } else { nm.len };
                                let n2 = if cmd.len > 256 { 256 } else { cmd.len };
                                r.name.append(nm[0..n1]);
                                r.command.append(cmd[0..n2]);
                                out.push(r);
                            }
                        }
                    };
                }
            }
        }
    }

    // 2. Auto-discover `k.kcl` `tasks { name = { ... } }`
    let kcl_p = str(root, "/k.kcl");
    if os::file_exists(kcl_p) {
        var raw: u8[>..] = [];
        if read_file(kcl_p, raw) {
            var in_tasks = false;
            var ls: i64 = 0;
            for i in (raw.len + 1) {
                if i == raw.len || raw[i] == '\n' {
                    let ln = trim(raw[ls..i]);
                    if starts_with(ln, "tasks") && find(ln, "{") >= 0 {
                        in_tasks = true;
                    } else if in_tasks {
                        if ln == "}" { in_tasks = false; }
                        let eq = find(ln, "=");
                        if eq > 0 && find(ln, "{") > eq && out.len < 24 {
                            let tname = trim(ln[0..eq]);
                            if tname.len > 0 && tname.len <= 40 && find(tname, " ") < 0 {
                                var r = agent_state::AutomationRecipe { kind: agent_state::AUTO_KIND_KTASK, .. };
                                r.name.append("k task ");
                                r.name.append(tname);
                                r.command.append("k task ");
                                r.command.append(tname);
                                out.push(r);
                            }
                        }
                    }
                    ls = i + 1;
                }
            }
        }
    }

    // 3. Auto-discover `Makefile` `.PHONY:` targets
    let mk_p = str(root, "/Makefile");
    if os::file_exists(mk_p) {
        var raw: u8[>..] = [];
        if read_file(mk_p, raw) {
            var ls: i64 = 0;
            for i in (raw.len + 1) {
                if i == raw.len || raw[i] == '\n' {
                    let ln = trim(raw[ls..i]);
                    if starts_with(ln, ".PHONY:") {
                        let rest = trim(ln[7..ln.len]);
                        var ws: i64 = 0;
                        for j in (rest.len + 1) {
                            if j == rest.len || rest[j] == ' ' || rest[j] == '\t' {
                                let tgt = rest[ws..j];
                                if tgt.len > 0 && tgt.len <= 32 && tgt != "clean" && out.len < 24 {
                                    var r = agent_state::AutomationRecipe { kind: agent_state::AUTO_KIND_MAKE, .. };
                                    r.name.append("make "); r.name.append(tgt);
                                    r.command.append("make "); r.command.append(tgt);
                                    out.push(r);
                                }
                                ws = j + 1;
                            }
                        }
                    }
                    ls = i + 1;
                }
            }
        }
    }
}

// Scan workspace Markdown docs (`README.md`, `AGENTS.md`, `ARCHITECTURE.md`, `docs/*.md`) for Wiki view
fn scan_wiki_docs(root: const u8[:], out: agent_state::WikiDocItem[>..]&) {
    out.clear();
    if root.len == 0 { return; }
    let roots = ["README.md", "AGENTS.md", "ARCHITECTURE.md", "CHANGELOG.md", "CONTRIBUTING.md"];
    for ri in 5 {
        let rel = roots[ri];
        let full = str(root, "/", rel);
        if os::file_exists(full) {
            var it = agent_state::WikiDocItem { size_bytes: stat_size(full, false), .. };
            it.title.append(rel);
            it.rel_path.append(rel);
            out.push(it);
        }
    }
    let docs_dir = str(root, "/docs");
    if os::is_dir(docs_dir) {
        var raw_list: u8[>..] = [];
        if os::list_dir(docs_dir, raw_list) {
            var ls: i64 = 0;
            for i in (raw_list.len + 1) {
                if i == raw_list.len || raw_list[i] == '\n' {
                    if out.len >= 32 { break; }
                    let nm = trim(raw_list[ls..i]);
                    if nm.len > 3 && ends_with(nm, ".md") {
                        let rel = str("docs/", nm);
                        let full = str(root, "/", rel);
                        if os::file_exists(full) {
                            var it = agent_state::WikiDocItem { size_bytes: stat_size(full, false), .. };
                            let n1 = if nm.len > 96 { 96 } else { nm.len };
                            let n2 = if rel.len > 256 { 256 } else { rel.len };
                            it.title.append(nm[0..n1]);
                            it.rel_path.append(rel[0..n2]);
                            out.push(it);
                        }
                    }
                    ls = i + 1;
                }
            }
        }
    }
}
