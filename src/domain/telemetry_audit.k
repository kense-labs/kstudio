// Deterministic telemetry audit helpers used by Kense OS release checks.
// Source search is byte-safe and network capture stores bounded metadata only.
namespace telemetry_audit;

import std;

const MAX_HITS: i64 = 256;
const MAX_EVENTS: i64 = 256;

struct NetworkEvent {
    host: u8[..256] = "",
    route: u8[..512] = "",
    method: u8[..16] = "",
    status: i32 = 0,
    bytes: i64 = 0,
}

fn source_search(source: const u8[:], needle: const u8[:], offsets: i64[>..]&) -> i64
    requires needle_present: needle.len > 0 && needle.len <= 256
{
    offsets.clear();
    if source.len < needle.len { return 0; }
    var at: i64 = 0;
    while at + needle.len <= source.len && offsets.len < MAX_HITS {
        var found = false;
        var i = at;
        while i + needle.len <= source.len {
            if source[i..i + needle.len] == needle { offsets.push(i); found = true; break; }
            i += 1;
        }
        if !found { break; }
        at = offsets[offsets.len - 1] + needle.len;
    }
    return offsets.len;
}

fn capture_event(events: NetworkEvent[>..]&, host: const u8[:], route: const u8[:], method: const u8[:], status: i32, bytes: i64) -> bool
    requires bounded: host.len <= 256 && route.len <= 512 && method.len <= 16 && status >= 0 && bytes >= 0
{
    if events.len >= MAX_EVENTS || host.len == 0 || route.len == 0 || method.len == 0 { return false; }
    var ev = NetworkEvent { status: status, bytes: bytes, .. };
    ev.host.append(host); ev.route.append(route); ev.method.append(method);
    events.push(ev);
    return true;
}
