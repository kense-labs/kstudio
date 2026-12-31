// Bounded user activity tracking for Kense OS workbench services.
namespace user_activity;

import std;

const ACT_INPUT: i32 = 1;
const ACT_EDIT: i32 = 2;
const ACT_SAVE: i32 = 3;
const MAX_ACTIVITY_EVENTS: i64 = 128;

struct ActivityEvent {
    kind: i32 = 0,
    at_ms: i64 = 0,
    source: u8[..64] = "",
}

struct Tracker {
    last_activity_ms: i64 = 0,
    events: ActivityEvent[>..] = [],
}

fn valid_kind(kind: i32) -> bool
    ensures kind_range: result == (kind >= ACT_INPUT && kind <= ACT_SAVE)
{
    return kind >= ACT_INPUT && kind <= ACT_SAVE;
}

fn record(t: Tracker&, kind: i32, at_ms: i64, source: const u8[:]) -> bool
    requires nonnegative_time: at_ms >= 0
    requires bounded_source: source.len <= 64
{
    if !valid_kind(kind) || t.events.len >= MAX_ACTIVITY_EVENTS { return false; }
    var ev = ActivityEvent { kind: kind, at_ms: at_ms, .. };
    if source.len > 0 { ev.source.append(source); }
    t.events.push(ev);
    if at_ms > t.last_activity_ms { t.last_activity_ms = at_ms; }
    return true;
}

fn idle_for(t: const Tracker&, now_ms: i64) -> i64
    requires nonnegative_now: now_ms >= 0
{
    if now_ms <= t.last_activity_ms { return 0; }
    return now_ms - t.last_activity_ms;
}

fn clear(t: Tracker&) {
    t.events.clear();
    t.last_activity_ms = 0;
}
