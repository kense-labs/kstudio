// Pure-K accessibility signal adapter. Native Kense OS frontends can drain the
// bounded queue without exposing platform-specific calls to the workbench.
namespace accessibility_signals;

import std;

const SIGNAL_INFO: i32 = 1;
const SIGNAL_WARNING: i32 = 2;
const SIGNAL_ERROR: i32 = 3;
const SIGNAL_SUCCESS: i32 = 4;
const MAX_PENDING_SIGNALS: i64 = 64;
const MAX_SIGNAL_TEXT: i64 = 256;

struct Signal {
    kind: i32 = 0,
    text: u8[..MAX_SIGNAL_TEXT] = "",
}

struct SignalQueue {
    enabled: bool = true,
    pending: Signal[>..] = [],
}

fn valid_kind(kind: i32) -> bool
    ensures kind_range: result == (kind >= SIGNAL_INFO && kind <= SIGNAL_SUCCESS)
{
    return kind >= SIGNAL_INFO && kind <= SIGNAL_SUCCESS;
}

fn publish(q: SignalQueue&, kind: i32, text: const u8[:]) -> bool
    requires valid_text_size: text.len <= MAX_SIGNAL_TEXT
{
    if !q.enabled || !valid_kind(kind) || q.pending.len >= MAX_PENDING_SIGNALS { return false; }
    var item = Signal { kind: kind, .. };
    if text.len > 0 { item.text.append(text); }
    q.pending.push(item);
    return true;
}

fn take(q: SignalQueue&, out: Signal&) -> bool
{
    out = Signal { .. };
    if q.pending.len == 0 { return false; }
    out = q.pending[0];
    var rest: Signal[>..] = [];
    for i in 1..q.pending.len { rest.push(q.pending[i]); }
    q.pending = copy(rest);
    return true;
}
