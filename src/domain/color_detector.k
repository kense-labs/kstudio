namespace color_detector;

import std;

struct ColorValue {
    r: i32 = 0,
    g: i32 = 0,
    b: i32 = 0,
    a: i32 = 255,
    start: i64 = 0,
    end: i64 = 0,
}

fn hex_digit(c: u8) -> i32 {
    if c >= '0' && c <= '9' { return (c - '0') as! i32; }
    if c >= 'a' && c <= 'f' { return (c - 'a' + 10) as! i32; }
    if c >= 'A' && c <= 'F' { return (c - 'A' + 10) as! i32; }
    return -1;
}

fn byte_pair(text: const u8[:], at: i64) -> i32
    requires valid: at >= 0 && at + 1 < text.len
{
    let hi = hex_digit(text[at]);
    let lo = hex_digit(text[at + 1]);
    if hi < 0 || lo < 0 { return -1; }
    return hi * 16 + lo;
}

fn parse_hex(text: const u8[:], start: i64, out: ColorValue&) -> bool
    requires bounded: text.len <= 100000 && start >= 0 && start < text.len
{
    if text[start] != '#' || start + 7 > text.len { return false; }
    let six = start + 7;
    let eight = start + 9;
    let has_alpha = eight <= text.len && hex_digit(text[start + 7]) >= 0 && hex_digit(text[start + 8]) >= 0;
    let n = if has_alpha { eight } else { six };
    if n == eight {
        for i in start + 1..eight { if hex_digit(text[i]) < 0 { return false; } }
    } else {
        for i in start + 1..six { if hex_digit(text[i]) < 0 { return false; } }
    }
    let r = byte_pair(text, start + 1);
    let g = byte_pair(text, start + 3);
    let b = byte_pair(text, start + 5);
    if r < 0 || g < 0 || b < 0 { return false; }
    out.r = r; out.g = g; out.b = b; out.a = 255; out.start = start; out.end = six;
    if n == eight { let a = byte_pair(text, start + 7); if a < 0 { return false; }; out.a = a; out.end = eight; }
    return true;
}

fn find_at(text: const u8[:], cursor: i64, out: ColorValue&) -> bool
    requires bounded: text.len <= 100000 && cursor >= 0 && cursor <= text.len
{
    if text.len == 0 { return false; }
    var i = if cursor >= text.len { text.len - 1 } else { cursor };
    while i >= 0 && text[i] != '#' && text[i] != ' ' && text[i] != '\t' && text[i] != '(' && text[i] != ',' { i -= 1; }
    if i < 0 || text[i] != '#' { return false; }
    return parse_hex(text, i, out) && cursor >= out.start && cursor <= out.end;
}
