namespace floating_menu;

import std;

// Keep -1 for a newly opened menu. Only enabled rows have a logical index.
fn selection(index: i64, count: i64) -> i64
    requires nonnegative: count >= 0
    ensures empty: count != 0 || result == -1
    ensures unset: index >= 0 || result == -1
    ensures bound: result >= -1 && result < count
    ensures retain: index < 0 || index >= count || result == index
    ensures last: count == 0 || index < count || result == count - 1
{
    if count == 0 || index < 0 { return -1; }
    if index >= count { return count - 1; }
    return index;
}

fn step(index: i64, down: bool) -> i64
    ensures nonnegative: result >= 0
    ensures first: index >= 0 || result == 0
    ensures previous: down || index <= 0 || result == index - 1
    ensures floor: down || index > 0 || result == 0
    ensures next: !down || index < 0 || index == 9223372036854775807 || result == index + 1
    ensures saturated: !down || index != 9223372036854775807 || result == index
{
    if index < 0 { return 0; }
    if !down { return if index > 0 { index - 1 } else { 0 }; }
    if index == 9223372036854775807 { return index; }
    return index + 1;
}
