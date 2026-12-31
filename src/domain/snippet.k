// Numeric tab stops use UTF-8 byte columns, like TextBuffer.
namespace snippet;
import std;

struct Stop {
    number: i64 = 0,
    line: i64 = 0,
    start: i64 = 0,
    end: i64 = 0,
}

fn precedes(a: i64, b: i64) -> bool
    ensures final_last: a != 0 || !result
    ensures positive_first: !(a > 0 && b == 0) || result
    ensures ascending: !(a > 0 && b > 0) || result == (a < b)
{
    return a > 0 && (b == 0 || a < b);
}

fn step(index: i64, backwards: bool, count: i64) -> i64
    requires current: index >= 0 && index < count
    ensures range: result >= 0 && result < count
    ensures previous: !backwards || index == 0 || result == index - 1
    ensures next: backwards || index == count - 1 || result == index + 1
    ensures first: !backwards || index != 0 || result == 0
{
    if backwards { return if index > 0 { index - 1 } else { 0 }; }
    return if index < count - 1 { index + 1 } else { index };
}

// Parse the entire template before touching the editor. Reject unsupported
// nested defaults and transforms, so a malformed marker cannot consume text.
fn expand(src: const u8[:], out: u8[>..]&, stops: Stop[>..]&) -> bool {
    out.clear();
    stops.clear();
    if src.len == 0 || src.len > 512 { return false; }
    var i: i64 = 0;
    var line: i64 = 0;
    var base: i64 = 0;
    var final_stop = false;
    while i < src.len {
        let c = src[i];
        i += 1;
        if c == '\r' { continue; }
        if c == '\n' { out.push(c); line += 1; base = out.len; continue; }
        if c < 32 && c != '\t' { return false; }
        if c == '\\' && i < src.len && (src[i] == '$' || src[i] == '\\' || src[i] == '}') {
            out.push(src[i]); i += 1; continue;
        }
        if c != '$' || i == src.len { out.push(c); continue; }
        let braces = src[i] == '{';
        if braces { i += 1; }
        if i == src.len || src[i] < '0' || src[i] > '9' {
            if braces { return false; }
            out.push(c); continue;
        }
        var n: i64 = 0;
        while i < src.len && src[i] >= '0' && src[i] <= '9'
            invariant i >= 0 && i <= src.len && n >= 0 && n <= 9999
            decreases src.len - i
        {
            if n > 999 { return false; }
            n = n * 10 + (src[i] - '0');
            i += 1;
        }
        let start = out.len - base;
        if braces {
            if i < src.len && (src[i] == ':' || src[i] == '|') {
                let choice = src[i] == '|';
                i += 1;
                var first = true;
                var closed = !choice;
                while i < src.len && src[i] != '}' {
                    let b = src[i];
                    i += 1;
                    if b == '\\' && i < src.len && (src[i] == '$' || src[i] == '}' || src[i] == '\\' ||
                       (choice && (src[i] == ',' || src[i] == '|'))) {
                        if first { out.push(src[i]); }
                        i += 1;
                    } else if choice && b == ',' { first = false; }
                    else if choice && b == '|' && i < src.len && src[i] == '}' { closed = true; break; }
                    else if b == '$' || (b < 32 && b != '\t') { return false; }
                    else if first { out.push(b); }
                }
                if !closed { return false; }
            }
            if i == src.len || src[i] != '}' { return false; }
            i += 1;
        }
        if n == 0 { final_stop = true; }
        stops.push(Stop { number: n, line: line, start: start, end: out.len - base });
    }
    if !final_stop {
        stops.push(Stop { number: 0, line: line, start: out.len - base, end: out.len - base });
    }
    stable_sort(stops[..]) { a,b => precedes(a.number, b.number) };
    return out.len > 0;
}
