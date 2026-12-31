namespace window_routing;

import std;

const AUTO: i32 = 0;
const REUSE: i32 = 1;
const NEW: i32 = 2;
const MAX_REQUEST: i64 = 1048576;

fn route_score(mode: i32, same_profile: bool, matches: bool) -> i32
    ensures range: result >= 0 && result <= 2
    ensures selected: (result == 2) == (same_profile && matches && (mode == AUTO || mode == REUSE))
    ensures fallback: (result == 1) == (same_profile && !matches && mode == REUSE)
    ensures isolated: (same_profile && mode != NEW) || result == 0
{
    if !same_profile || (mode != AUTO && mode != REUSE) { return 0; }
    if matches { return 2; }
    if mode == REUSE { return 1; }
    return 0;
}

fn can_accept(blocking: bool, replacing: bool, dirty: bool, busy: bool) -> bool
    ensures exact: result == (!blocking && (!replacing || (!dirty && !busy)))
    ensures protect: !replacing || !dirty || !result
    ensures active: !replacing || !busy || !result
{
    return !blocking && (!replacing || (!dirty && !busy));
}

fn request_fits(size: i64) -> bool
    ensures bounded: result == (size > 0 && size <= MAX_REQUEST)
{
    return size > 0 && size <= MAX_REQUEST;
}

fn field_end(bytes: const u8[:], start: i64) -> i64
    requires in_range: start >= 0 && start <= bytes.len
    ensures bound: result >= start && result <= bytes.len
{
    var i = start;
    while i < bytes.len && bytes[i] != 0
        invariant i >= start && i <= bytes.len
        decreases bytes.len - i
    {
        i += 1;
    }
    return i;
}

// A legacy snapshot has no explicit owner. Only use it for its original
// profile selection, never as a fallback for another requested folder.
fn can_restore(scoped: bool, tagged: bool, same: bool, original: bool) -> bool
    ensures identified: !tagged || result == same
    ensures legacy: tagged || result == (!scoped && original)
    ensures isolation: !scoped || !result || (tagged && same)
{
    if tagged { return same; }
    return !scoped && original;
}

// Translate the original active tab to the surviving list while filtering
// deleted files. If it disappeared, use the first surviving source index.
fn choose_tab(source: i64, active: i64, retained: i64) -> bool
    requires valid: source >= 0 && retained >= 0 && retained <= source
    ensures initial: retained != 0 || result
    ensures active_kept: source != active || result
    ensures stable: retained == 0 || source == active || !result
{
    return retained == 0 || source == active;
}

fn snapshot_due(failed_at: i64, now: i64) -> bool
    ensures first: failed_at >= 0 || result
    ensures rollback: now >= failed_at || result
    ensures cooldown: failed_at < 0 || now < failed_at || result == (now - failed_at >= 5000)
{
    if failed_at < 0 || now < failed_at { return true; }
    return now - failed_at >= 5000;
}
