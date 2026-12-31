// Bounded network metadata capture for Kense OS release and marketplace
// diagnostics. Payloads and authorization headers are never retained.
namespace network_capture;

import std;

const MAX_EVENTS: i64 = 256;

struct Event {
    method: u8[..16] = "",
    host: u8[..256] = "",
    route: u8[..512] = "",
    status: i32 = 0,
    bytes: i64 = 0,
}

var g_events: Event[>..] = [];
fn clear() { g_events.clear(); }
fn count() -> i64 { return g_events.len; }
fn event(i: i64) -> const Event& { return g_events[i]; }

fn fits_route(start: i64, end: i64) -> bool
    requires valid: start >= 0 && start <= end
    ensures bounded: result == (end - start <= 512)
{
    return end - start <= 512;
}

fn record(method: const u8[:], url: const u8[:], status: i32, bytes: i64) -> bool {
    if g_events.len >= MAX_EVENTS || method.len == 0 || method.len > 16 || url.len == 0 || url.len > 2048 ||
       status < 0 || bytes < 0 { return false; }
    var ev = Event { status: status, bytes: bytes, .. };
    ev.method.append(method);
    var start: i64 = 0;
    if starts_with(url, "https://") { start = 8; }
    else if starts_with(url, "http://") { start = 7; }
    else { return false; }
    var slash = start;
    while slash < url.len && url[slash] != '/' && url[slash] != '?' && url[slash] != '#' { slash += 1; }
    if slash <= start || slash - start > 256 { return false; }
    ev.host.append(url[start..slash]);
    var route_end = url.len;
    // Signed redirects carry long, sensitive query strings. Keep only the path.
    for i in slash..url.len {
        if url[i] == '?' || url[i] == '#' { route_end = i; break; }
    }
    if slash < 0 || route_end < slash || route_end > url.len { return false; }
    if !fits_route(slash, route_end) { return false; }
    if route_end > slash { ev.route.append(url[slash..route_end]); }
    else { ev.route.append("/"); }
    g_events.push(ev);
    return true;
}
