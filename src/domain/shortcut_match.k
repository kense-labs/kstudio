namespace shortcut_match;

import std;

fn fold_byte(code: i64) -> i64
    requires byte_range: code >= 0 && code <= 255
    ensures range: result >= 0 && result <= 255
    ensures lower: code < 65 || code > 90 || result == code + 32
    ensures preserve: (code >= 65 && code <= 90) || result == code
{
    if code >= 65 && code <= 90 { return code + 32; }
    return code;
}

fn same_modifiers(a: i64, b: i64) -> bool
    ensures exact: result == (a >= 0 && a <= 15 && a == b)
{
    return a >= 0 && a <= 15 && a == b;
}

// Parse one chord without changing the original spelling in keybindings.json.
// A trailing '+' is a key when written as Ctrl++.
fn modifiers(key: const u8[:], base: u8[..32]&) -> i64 {
    base.clear();
    if key.len == 0 || key.len > 32 { return -1; }
    var mask: i64 = 0;
    for i in key.len {
        if key[i] == '+' && i + 1 < key.len {
            let token = base[..];
            let bit: i64 = if token == "ctrl" || token == "control" { 1 }
                else if token == "alt" || token == "opt" || token == "option" { 2 }
                else if token == "shift" { 4 }
                else if token == "cmd" || token == "meta" || token == "command" { 8 }
                else { 0 };
            if bit == 0 || (mask & bit) != 0 { return -1; }
            mask = mask | bit;
            base.clear();
        } else {
            base.push(fold_byte(key[i]) as! u8);
        }
    }
    if base.len == 0 { return -1; }
    return mask;
}

fn equivalent(left: const u8[:], right: const u8[:]) -> bool {
    var a: u8[..32] = "";
    var b: u8[..32] = "";
    let first = modifiers(left, a);
    let second = modifiers(right, b);
    return same_modifiers(first, second) && a[..] == b[..];
}

fn double_shift(previous_ms: i64, now_ms: i64) -> bool
    ensures valid_taps: !result || (previous_ms >= 0 && now_ms >= previous_ms)
    ensures in_time: !result || now_ms - previous_ms <= 450
    ensures match_taps: previous_ms < 0 || now_ms < previous_ms || now_ms - previous_ms > 450 || result
{
    if previous_ms < 0 || now_ms < previous_ms { return false; }
    return now_ms - previous_ms <= 450;
}

fn default_label(ki: i64, idea: bool = true, mac: bool = true) -> const u8[:] {
    if ki < 0 || ki >= 16 { return ""; }
    if idea {
        if ki == 0 { return if mac { "Shift+Cmd+O" } else { "Ctrl+Shift+N" }; }
        if ki == 1 { return if mac { "Shift+Cmd+A" } else { "Ctrl+Shift+A" }; }
        if ki == 2 { return if mac { "Cmd+F / Cmd+R" } else { "Ctrl+F / Ctrl+R" }; }
        if ki == 5 { return "Alt+Shift+Up / Alt+Shift+Down"; }
        if ki == 6 { return if mac { "Cmd+B" } else { "Ctrl+B" }; }
        if ki == 10 { return if mac { "Cmd+1" } else { "Alt+1" }; }
        if ki == 12 { return "Alt+F12"; }
        if ki == 13 { return if mac { "Alt+Cmd+Left / Alt+Cmd+Right" } else { "Ctrl+Alt+Left / Ctrl+Alt+Right" }; }
        if ki == 14 && !mac { return "Ctrl+Alt+S"; }
    }
    if !mac {
        if ki == 0 { return "Ctrl+P"; }
        if ki == 1 { return "Ctrl+Shift+P"; }
        if ki == 2 { return "Ctrl+F / Ctrl+Alt+F"; }
        if ki == 3 { return "Ctrl+Shift+F"; }
        if ki == 4 { return "Ctrl+/"; }
        if ki == 7 { return "Ctrl+Z / Ctrl+Shift+Z"; }
        if ki == 8 { return "Ctrl+S"; }
        if ki == 9 { return "Ctrl+\\"; }
        if ki == 10 { return "Ctrl+B"; }
        if ki == 11 { return "Ctrl+J"; }
        if ki == 14 { return "Ctrl+,"; }
        if ki == 15 { return "Ctrl+Shift+T"; }
    }
    return if ki == 0 { "Cmd+P" }
        else if ki == 1 { "Shift+Cmd+P" }
        else if ki == 2 { "Cmd+F / Opt+Cmd+F" }
        else if ki == 3 { "Shift+Cmd+F" }
        else if ki == 4 { "Cmd+/" }
        else if ki == 5 { "Alt+Up / Alt+Down" }
        else if ki == 6 { "F12" }
        else if ki == 7 { "Cmd+Z / Shift+Cmd+Z" }
        else if ki == 8 { "Cmd+S" }
        else if ki == 9 { "Cmd+\\" }
        else if ki == 10 { "Cmd+B" }
        else if ki == 11 { "Cmd+J" }
        else if ki == 12 { "Ctrl+` / Ctrl+Shift+`" }
        else if ki == 13 { "Ctrl+- / Ctrl+Shift+-" }
        else if ki == 14 { "Cmd+," }
        else { "Shift+Cmd+T" };
}
