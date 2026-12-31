// The default profile stays in the original data directory. Named profiles
// use a generated slot, never user text as a path component.
namespace profile_policy;

import std;

const LIMIT: i64 = 32;
const NAME_BYTES: i64 = 80;
const SLOT_BYTES: i64 = 16;

fn can_create(count: i64, length: i64, duplicate: bool) -> bool
    ensures capacity: !result || (count >= 0 && count < LIMIT)
    ensures exact: result == (count >= 0 && count < LIMIT && length > 0 && length <= NAME_BYTES && !duplicate)
{
    return count >= 0 && count < LIMIT && length > 0 && length <= NAME_BYTES && !duplicate;
}

fn path_fits(base: i64, named: bool) -> bool
    ensures bounded: !result || (base > 0 && base <= 256)
    ensures exact: result == (base > 0 && base <= 256 && (!named || base <= 230))
{
    return base > 0 && base <= (if named { 230 } else { 256 });
}

fn can_switch(known: bool, different: bool, dirty: bool, busy: bool) -> bool
    ensures data_safe: !result || (!dirty && !busy)
    ensures exact: result == (known && different && !dirty && !busy)
{
    return known && different && !dirty && !busy;
}

fn valid_name(name: const u8[:]) -> bool {
    if name.len == 0 || name.len > NAME_BYTES || trim(name).len != name.len ||
       name == "." || name == ".." || name == "默认" { return false; }
    var lower: u8[..80] = "";
    for c in name {
        if c < 32 || c == 127 || c == '/' || c == '\\' { return false; }
        lower.push(c);
    }
    to_lower(lower[..]);
    return lower[..] != "default";
}

fn slot_valid(slot: const u8[:]) -> bool {
    if slot.len != SLOT_BYTES { return false; }
    for c in slot {
        if !(c >= '0' && c <= '9') && !(c >= 'a' && c <= 'f') { return false; }
    }
    return true;
}
