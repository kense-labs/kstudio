namespace history_policy;

import std;

const LOCAL_VERSION_MAX_BYTES: i64 = 1048576;
const LOCAL_VERSION_LIMIT: i64 = 10;

fn capture(named: bool, size: i64, changed: bool, text: bool) -> bool
    ensures bounded: !result || (size >= 0 && size <= LOCAL_VERSION_MAX_BYTES)
    ensures purpose: !result || (named && changed && text)
    ensures accepted: !named || !text || !changed || size < 0 || size > LOCAL_VERSION_MAX_BYTES || result
{
    return named && size >= 0 && size <= LOCAL_VERSION_MAX_BYTES && changed && text;
}

fn restore(same: bool, clean: bool, writable: bool, unchanged: bool, intact: bool) -> bool
    ensures stable: !result || (same && clean && unchanged)
    ensures usable: !result || (writable && intact)
    ensures accepted: !same || !clean || !writable || !unchanged || !intact || result
{
    return same && clean && writable && unchanged && intact;
}

fn keep(rank: i64) -> bool
    ensures exact: result == (rank >= 0 && rank < LOCAL_VERSION_LIMIT)
{
    return rank >= 0 && rank < LOCAL_VERSION_LIMIT;
}

fn filename(name: const u8[:]) -> bool {
    if name.len != 84 || name[19] != '-' { return false; }
    for i in name.len {
        if i == 19 { continue; }
        let c = name[i];
        if c >= '0' && c <= '9' { continue; }
        if i < 20 || c < 'a' || c > 'f' { return false; }
    }
    return true;
}
