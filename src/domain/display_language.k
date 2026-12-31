// Data-only display language policies. English and Simplified Chinese are
// built in, regardless of which user extensions are available.
namespace display_language;

import std;

const MAX_PACKS: i64 = 32;
const MAX_LABELS: i64 = 32768;
const MAX_BYTES: i64 = 8388608;

fn allow_manifest(enabled: bool, project: bool, runtime: bool) -> bool
    ensures user_only: !result || (enabled && !project)
    ensures exact: result == (enabled && !project && runtime)
{
    return enabled && !project && runtime;
}

fn can_read(size: i64) -> bool
    ensures exact: result == (size > 0 && size <= MAX_BYTES)
{
    return size > 0 && size <= MAX_BYTES;
}

fn label_fits(count: i64, key: i64, value: i64) -> bool
    ensures space: !result || (count >= 0 && count < MAX_LABELS)
    ensures exact: result == (count >= 0 && count < MAX_LABELS && key > 0 && key <= 256 && value > 0 && value <= 512)
{
    return count >= 0 && count < MAX_LABELS && key > 0 && key <= 256 && value > 0 && value <= 512;
}

// -2 = English, -1 = Chinese. Installed language packs follow Chinese.
fn next_index(current: i64, count: i64) -> i64
    requires capacity: count >= 0 && count <= MAX_PACKS
    requires selected: current >= -2 && current < count
    ensures valid: result >= -2 && result < count
    ensures wrap: (result == -2) == (current == count - 1)
    ensures step: result == -2 || result == current + 1
{
    return if current == count - 1 { -2 } else { current + 1 };
}

fn safe_label(text: const u8[:]) -> bool {
    if trim(text).len == 0 { return false; }
    for c in text { if c < 32 || c == 127 { return false; } }
    return true;
}

fn locale_id(value: const u8[:], out: u8[..32]&) -> bool {
    out.clear();
    if value.len < 2 || value.len > 32 { return false; }
    var part: i64 = 0;
    var primary = true;
    for c in value {
        if c == '-' || c == '_' {
            if part == 0 || (primary && part < 2) { return false; }
            primary = false;
            part = 0;
        } else {
            let alpha = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
            if !alpha && (primary || c < '0' || c > '9') { return false; }
            if part >= 8 { return false; }
            part += 1;
        }
    }
    if part == 0 { return false; }
    for c in value { out.push(if c == '_' { '-' } else { c }); }
    to_lower(out[..]);
    return true;
}


// Lower bound lookup gives precedence to the first occurrence of a label.
fn midpoint(first: i64, last: i64) -> i64
    requires active: first >= 0 && first < last && last <= MAX_LABELS
    ensures inside: result >= first && result < last
{
    return first + (last - first) / 2;
}
