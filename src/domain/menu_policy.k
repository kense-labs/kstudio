namespace menu_policy;

import std;

// KGPUI reserves action zero for disabled items. The IDE command table starts at zero.
fn command(action: i64) -> i32
    ensures bounds: result >= -1 && result < 16
    ensures reject: (result == -1) == (action < 1 || action > 16)
    ensures inverse: result < 0 || result + 1 == action
{
    if action < 1 || action > 16 { return -1; }
    return (action - 1) as! i32;
}

fn available(id: i32, ready: bool, document: bool, editable: bool, previous: bool) -> bool
    ensures valid: !result || (ready && id >= 0 && id < 16)
    ensures edit: !(id == 4 || id == 5 || id == 7 || id == 8) || result == (ready && document && editable)
    ensures read: !(id == 2 || id == 6 || id == 9) || result == (ready && document)
    ensures history: id != 13 || result == (ready && previous)
    ensures general: !(id == 0 || id == 1 || id == 3 || id == 10 || id == 11 || id == 12 || id == 14 || id == 15) || result == ready
{
    if !ready || id < 0 || id >= 16 { return false; }
    if id == 4 || id == 5 || id == 7 || id == 8 { return document && editable; }
    if id == 2 || id == 6 || id == 9 { return document; }
    if id == 13 { return previous; }
    return true;
}
