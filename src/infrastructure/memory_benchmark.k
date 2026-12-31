// Bounded RSS sampling used by the Kense OS performance ledger.
namespace memory_benchmark;

import std;
import os;
import src.infrastructure.open_vsx;

const MAX_RSS_TEXT: i64 = 64;

struct MemorySample {
    before_kb: i64 = 0,
    after_kb: i64 = 0,
    delta_kb: i64 = 0,
}

fn parse_rss_kb(raw: const u8[:]) -> i64
    requires bounded_input: raw.len <= MAX_RSS_TEXT
{
    var i: i64 = 0;
    while i < raw.len && (raw[i] == ' ' || raw[i] == '\n' || raw[i] == '\r' || raw[i] == '\t') { i += 1; }
    var value: i64 = 0;
    var digits: i64 = 0;
    while i < raw.len && raw[i] >= '0' && raw[i] <= '9' {
        if value > 922337203685477580 { return 0; }
        value = value * 10 + (raw[i] - '0');
        digits += 1;
        i += 1;
    }
    if digits == 0 { return 0; }
    return value;
}

fn sample_rss_kb(out_kb: i64&) -> bool
{
    out_kb = 0;
    let pid = getpid();
    if pid <= 0 { return false; }
    var pid_text: u8[..32] = "";
    format(pid_text, pid);
    var raw: u8[>..] = [];
    let rc = open_vsx::run_cmd_capture("/bin/ps", "-o", "rss=", "-p", pid_text[..], 3000, raw);
    if rc != 0 || raw.len == 0 || raw.len > MAX_RSS_TEXT { return false; }
    out_kb = parse_rss_kb(raw[..]);
    return out_kb > 0;
}

fn sample_pair(out: MemorySample&) -> bool
{
    out = MemorySample { .. };
    if !sample_rss_kb(out.before_kb) { return false; }
    var hold: u8[>..] = [];
    for _ in 1048576 { hold.push(0); }
    if !sample_rss_kb(out.after_kb) { return false; }
    out.delta_kb = out.after_kb - out.before_kb;
    return out.delta_kb >= -out.before_kb;
}
