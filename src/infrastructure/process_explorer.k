// Bounded process listing for the Kense OS workbench process explorer.
namespace process_explorer;

import std;
import src.infrastructure.open_vsx;

const MAX_PROCESS_ROWS: i64 = 256;
const MAX_PROCESS_NAME: i64 = 128;
const MAX_PROCESS_TEXT: i64 = 262144;

struct ProcessInfo {
    pid: i64 = 0,
    name: u8[..MAX_PROCESS_NAME] = "",
}

fn parse_line(line: const u8[:], out: ProcessInfo&) -> bool
    requires bounded_line: line.len <= 512
{
    out = ProcessInfo { .. };
    var i: i64 = 0;
    while i < line.len && (line[i] == ' ' || line[i] == '\t') { i += 1; }
    var pid: i64 = 0;
    var digits: i64 = 0;
    while i < line.len && line[i] >= '0' && line[i] <= '9' {
        if pid > 214748364 { return false; }
        pid = pid * 10 + (line[i] - '0');
        digits += 1;
        i += 1;
    }
    if digits == 0 || pid <= 0 { return false; }
    while i < line.len && (line[i] == ' ' || line[i] == '\t') { i += 1; }
    if i == line.len { return false; }
    let start = i;
    while i < line.len && line[i] != '\r' && line[i] != '\n' { i += 1; }
    if i == start { return false; }
    out.pid = pid;
    let n = if i - start > MAX_PROCESS_NAME { MAX_PROCESS_NAME } else { i - start };
    out.name.append(line[start..start + n]);
    return out.name.len > 0;
}

fn parse(raw: const u8[:], out: ProcessInfo[>..]&) -> i64
    requires bounded_text: raw.len <= MAX_PROCESS_TEXT
{
    out.clear();
    var start: i64 = 0;
    var i: i64 = 0;
    while i <= raw.len && out.len < MAX_PROCESS_ROWS {
        if i == raw.len || raw[i] == '\n' {
            if i > start {
                var item = ProcessInfo { .. };
                if parse_line(raw[start..i], item) { out.push(item); }
            }
            start = i + 1;
        }
        i += 1;
    }
    return out.len;
}

fn list(out: ProcessInfo[>..]&) -> bool {
    var raw: u8[>..] = [];
    let rc = open_vsx::run_cmd_capture("/bin/ps", "-axo", "pid=,comm=", "", "", 3000, raw);
    if rc != 0 || raw.len > MAX_PROCESS_TEXT { out.clear(); return false; }
    return parse(raw[..], out) > 0;
}
