// KStudio Infrastructure Layer: Workspace Tasks Runner (`.kstudio/tasks.json`, `.vscode/tasks.json`, `k.kcl`, `Makefile`).
// Discovers runnable project build/test/lint tasks without external dependencies.

namespace tasks_runner;

import std;
import os;
import json;
import src.infrastructure.storage;
import src.domain.workspace_policy;

const MAX_TASKS: i64 = 32;

struct WorkspaceTask {
    label:   u8[..64]  = "",
    command: u8[..256] = "",
    command_too_long: bool = false,
    cwd: u8[..256] = "",
    invalid_options: bool = false,
    source:  u8[..24]  = "",
}

fn cpy24(dst: u8[..24]&, s: const u8[:]) { dst.clear(); let n = if s.len > 24 { 24 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy64(dst: u8[..64]&, s: const u8[:]) { dst.clear(); let n = if s.len > 64 { 64 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }

fn task_selection_current(same_source: bool, same_label: bool, same_command: bool, same_directory: bool) -> bool
    ensures identity: !result || (same_source && same_label)
    ensures unchanged: !result || (same_command && same_directory)
    ensures exact: result == (same_source && same_label && same_command && same_directory)
{
    return same_source && same_label && same_command && same_directory;
}

fn task_directory_allowed(size: i64, is_directory: bool, within_project: bool) -> bool
    ensures bounded: !result || (size > 0 && size <= 256)
    ensures contained: !result || (is_directory && within_project)
    ensures eligible: result == (size > 0 && size <= 256 && is_directory && within_project)
{
    return size > 0 && size <= 256 && is_directory && within_project;
}

fn resolve_task_directory(root: const u8[:], cwd: const u8[:], dst: u8[>..]&) -> bool {
    dst.clear();
    if root.len == 0 || cwd.len > 256 { return false; }
    for i in cwd.len { if cwd[i] == 0 { return false; } }
    let token = "${workspaceFolder}";
    if starts_with(cwd, token) {
        if cwd.len > token.len && cwd[token.len] != '/' { return false; }
        dst.append(root);
        dst.append(cwd[token.len..]);
    } else if cwd.len > 0 && cwd[0] == '/' {
        dst.append(cwd);
    } else {
        dst.append(root);
        if cwd.len > 0 { dst.push('/'); dst.append(cwd); }
    }
    return dst.len <= 256 && find(dst[..], "${") < 0;
}

fn push_task_unique(out: WorkspaceTask[>..]&, label: const u8[:], cmd: const u8[:], src: const u8[:],
                    options: json::Node? = null, defaults: json::Node? = null) {
    if out.len >= MAX_TASKS || label.len == 0 || label.len > 64 || cmd.len == 0 { return; }
    for i in out.len {
        if out[i].label[..] == label { return; }
    }
    var t = WorkspaceTask { .. };
    cpy64(t.label, label);
    // Keep an oversized task visible so the UI can explain why it cannot run.
    t.command_too_long = cmd.len > 256;
    if !t.command_too_long { t.command.append(cmd); }
    var cwd = json::member(options, "cwd");
    if !cwd { cwd .= json::member(defaults, "cwd"); }
    if cwd {
        let value, ok = json::as_string(cwd);
        if !ok || value.len == 0 || value.len > 256 { t.invalid_options = true; }
        else { t.cwd.append(value); }
    }
    cpy24(t.source, src);
    out.push(t);
}

// The command is shell syntax, but each JSON argument denotes one literal word.
fn append_task_argument(command: u8[>..]&, arg: const u8[:]) {
    command.append(" '");
    for i in arg.len {
        if arg[i] == '\'' { command.append("'\\''"); }
        else { command.push(arg[i]); }
    }
    command.push('\'');
}

fn parse_tasks_json_file(abs_path: const u8[:], src_lbl: const u8[:], out: WorkspaceTask[>..]&) {
    if stat_kind(abs_path, false) != 1 || stat_size(abs_path, false) > workspace_policy::MAX_SETTINGS_BYTES { return; }
    var raw: u8[>..] = [];
    var clean: u8[>..] = [];
    if !os::read_file(abs_path, raw) || !kense_storage::settings_json(raw[..], clean) { return; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(clean[..], doc, dec);
    if perr.len > 0 || !root { return; }
    let arr = json::member(root, "tasks");
    if !arr { return; }
    var c = arr.first;
    while c && out.len < MAX_TASKS {
        let lbl, okl = json::as_string(json::member(c, "label"));
        let cmd, okc = json::as_string(json::member(c, "command"));
        if okl && okc && lbl.len > 0 && cmd.len > 0 {
            var full_cmd: u8[>..] = [];
            full_cmd.append(cmd);
            let args_n = json::member(c, "args");
            if args_n {
                var a = args_n.first;
                while a {
                    let as_s, oka = json::as_string(a);
                    if oka { append_task_argument(full_cmd, as_s); }
                    a .= a.next;
                }
            }
            push_task_unique(out, lbl, full_cmd[..], src_lbl, json::member(c, "options"), json::member(root, "options"));
        }
        c .= c.next;
    }
}

fn parse_package_json_file(abs_path: const u8[:], out: WorkspaceTask[>..]&) {
    if stat_kind(abs_path, false) != 1 || stat_size(abs_path, false) > workspace_policy::MAX_SETTINGS_BYTES { return; }
    var raw: u8[>..] = [];
    var clean: u8[>..] = [];
    if !os::read_file(abs_path, raw) || !kense_storage::settings_json(raw[..], clean) { return; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(clean[..], doc, dec);
    if perr.len > 0 || !root { return; }
    let scripts = json::member(root, "scripts");
    if !scripts { return; }
    match scripts.val { Obj => {}, _ => { return; }, }
    var item = scripts.first;
    while item && out.len < MAX_TASKS {
        let body, ok = json::as_string(item);
        if ok && item.key.len > 0 && body.len > 0 {
            var cmd: u8[>..] = "npm run";
            append_task_argument(cmd, item.key[..]);
            push_task_unique(out, str("npm:", item.key[..]), cmd[..], "npm");
        }
        item .= item.next;
    }
}

fn parse_makefile_targets(abs_path: const u8[:], out: WorkspaceTask[>..]&) {
    if stat_kind(abs_path, false) != 1 || stat_size(abs_path, false) > workspace_policy::MAX_SETTINGS_BYTES { return; }
    var raw: u8[>..] = [];
    if !os::read_file(abs_path, raw) || raw.len == 0 { return; }
    var i: i64 = 0;
    while i < raw.len && out.len < MAX_TASKS {
        var e = i;
        while e < raw.len && raw[e] != '\n' && raw[e] != '\r' { e += 1; }
        let line = raw[i..e];
        if line.len > 1 && line[0] != '#' && line[0] != '.' && line[0] != '\t' && line[0] != ' ' {
            var colon: i64 = -1;
            for k in line.len {
                if line[k] == ':' {
                    if k + 1 < line.len && line[k + 1] == '=' { colon = -1; break; }
                    colon = k;
                    break;
                }
                if line[k] == '=' || line[k] == ' ' || line[k] == '/' { colon = -1; break; }
            }
            if colon > 0 {
                let tgt = line[0..colon];
                var cmd: u8[>..] = [];
                cmd.append("make ");
                cmd.append(tgt);
                push_task_unique(out, tgt, cmd[..], "Makefile");
            }
        }
        while e < raw.len && (raw[e] == '\n' || raw[e] == '\r') { e += 1; }
        i = e;
    }
}

fn discover_tasks(workspace_root: const u8[:], out: WorkspaceTask[>..]&) {
    out.clear();
    if workspace_root.len == 0 { return; }
    var p1: u8[>..] = []; p1.append(workspace_root); p1.append("/.kstudio/tasks.json");
    parse_tasks_json_file(p1[..], "kstudio", out);
    var p2: u8[>..] = []; p2.append(workspace_root); p2.append("/.vscode/tasks.json");
    parse_tasks_json_file(p2[..], "vscode", out);
    var p3: u8[>..] = []; p3.append(workspace_root); p3.append("/Makefile");
    parse_makefile_targets(p3[..], out);
    var p4: u8[>..] = []; p4.append(workspace_root); p4.append("/package.json");
    parse_package_json_file(p4[..], out);
    var p5: u8[>..] = []; p5.append(workspace_root); p5.append("/Gruntfile.js");
    if stat_kind(p5[..], false) == 1 { push_task_unique(out, "grunt", "npx grunt", "grunt"); }
    var p6: u8[>..] = []; p6.append(workspace_root); p6.append("/gulpfile.js");
    if stat_kind(p6[..], false) == 1 { push_task_unique(out, "gulp", "npx gulp", "gulp"); }
    var p7: u8[>..] = []; p7.append(workspace_root); p7.append("/Jakefile");
    if stat_kind(p7[..], false) == 1 { push_task_unique(out, "jake", "npx jake", "jake"); }
}
