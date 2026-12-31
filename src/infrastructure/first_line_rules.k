// A bounded first-line matcher for contributes.languages. Patterns are
// compiled at registration. The VM starts only at position zero, advances
// by Unicode scalar, and visits each instruction at most once per position.
// No backtracking, dynamic code, capture storage or on-disk input.
namespace first_line_rules;

import std;
import text.unicode;

const MAX_RULES: i64 = 128;
const MAX_PATTERN: i64 = 512;
const MAX_DEPTH: i64 = 32;
const MAX_LINE: i64 = 1000;
// Each source scalar adds at most two states. The final accept adds one.
const HEADER_MAX_STATES: i64 = 1025;

const CHAR: i32 = 1;
const ANY: i32 = 2;
const BEGIN: i32 = 3;
const END: i32 = 4;
const BOUNDARY: i32 = 5;
const FORK: i32 = 6;
const JUMP: i32 = 7;
const ACCEPT: i32 = 8;

struct Span {
    lo: u32 = 0,
    hi: u32 = 0,
    shorthand: u32 = 0,
}

struct State {
    kind: i32 = 0,
    next: i64 = -1,
    branch: i64 = -1,
    first: i64 = 0,
    stop: i64 = 0,
    invert: bool = false,
    insensitive: bool = false,
}

root struct Program {
    code: State[>..] = [],
    spans: Span[>..] = [],
    pos: i64 = 0,
}

// A fragment has one open outgoing edge, stored in code[tail].next.
struct Fragment {
    entry: i64 = -1,
    tail: i64 = -1,
}

struct Rule {
    language: u8[..256] = "",
    entry: i64 = 0,
    start: i64 = 0,
    stop: i64 = 0,
    span_base: i64 = 0,
}

var g_rules: Rule[>..] = [];
var g_code: State[>..] = [];
var g_spans: Span[>..] = [];

fn clear() {
    g_rules.clear();
    g_code.clear();
    g_spans.clear();
}

fn can_register(size: i64, lang: i64, count: i64) -> bool
    ensures header_pattern: !result || (size > 0 && size <= MAX_PATTERN)
    ensures header_id: !result || (lang > 0 && lang <= 256)
    ensures header_room: !result || (count >= 0 && count + 1 <= MAX_RULES)
    ensures header_accept: !(size >= 1 && size <= MAX_PATTERN && lang >= 1 && lang <= 256 && count >= 0 && count < MAX_RULES) || result
{
    return size > 0 && size <= MAX_PATTERN && lang > 0 && lang <= 256 && count >= 0 && count < MAX_RULES;
}

fn can_step(index: i64, size: i64, used: i64) -> bool
    ensures header_index: !result || (index >= 0 && index < size && size <= HEADER_MAX_STATES)
    ensures header_queue: !result || (used >= 0 && used + 1 <= size)
    ensures header_admit: !(index >= 0 && index < size && size <= HEADER_MAX_STATES && used >= 0 && used < size) || result
{
    return index >= 0 && index < size && size <= HEADER_MAX_STATES && used >= 0 && used < size;
}

fn boundary(left: bool, right: bool, invert: bool) -> bool
    ensures header_word: invert || result == (left != right)
    ensures header_not_word: !invert || result == (left == right)
{
    return (left != right) != invert;
}

fn word(c: u32) -> bool {
    return c == '_' || (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z');
}

fn emit(pr: Program&, state: State) -> i64 {
    let at = pr.code.len;
    pr.code.push(state);
    return at;
}

fn alternate(pr: Program&, a: Fragment, b: Fragment) -> Fragment {
    if a.entry < 0 { return b; }
    let join = emit(pr, State { kind: JUMP, .. });
    pr.code[a.tail].next = join;
    pr.code[b.tail].next = join;
    return Fragment { entry: emit(pr, State { kind: FORK, next: a.entry, branch: b.entry, .. }), tail: join };
}

fn repeat(pr: Program&, atom: Fragment, op: u32) -> Fragment {
    let loop_at = emit(pr, State { kind: FORK, branch: atom.entry, .. });
    if op == '?' {
        let join = emit(pr, State { kind: JUMP, .. });
        pr.code[loop_at].next = join;
        pr.code[atom.tail].next = join;
        return Fragment { entry: loop_at, tail: join };
    }
    pr.code[atom.tail].next = loop_at;
    return Fragment { entry: if op == '+' { atom.entry } else { loop_at }, tail: loop_at };
}

// An unsupported escape must not accidentally become a literal or a wildcard.
fn read_span(pr: Program&, p: const u32[:]) -> Span {
    if pr.pos >= p.len { return Span { .. }; }
    var c = p[pr.pos];
    pr.pos += 1;
    if c == '\\' {
        if pr.pos >= p.len { return Span { .. }; }
        c = p[pr.pos];
        pr.pos += 1;
        if c == 's' || c == 'S' || c == 'w' || c == 'W' || c == 'd' || c == 'D' {
            return Span { shorthand: c, .. };
        }
        if c == 't' { c = '\t'; }
        else if c == 'n' { c = '\n'; }
        else if c == 'r' { c = '\r'; }
        else if word(c) && c != '_' { return Span { .. }; }
    }
    return Span { lo: c, hi: c, .. };
}

fn read_class(pr: Program&, p: const u32[:]) -> bool {
    let first = pr.spans.len;
    while pr.pos < p.len {
        if p[pr.pos] == ']' && pr.spans.len > first {
            pr.pos += 1;
            return true;
        }
        if p[pr.pos] == '[' || (p[pr.pos] == '&' && pr.pos + 1 < p.len && p[pr.pos + 1] == '&') { return false; }
        var item = read_span(pr, p);
        if item.lo == 0 && item.shorthand == 0 { return false; }
        if pr.pos + 1 < p.len && p[pr.pos] == '-' && p[pr.pos + 1] != ']' {
            pr.pos += 1;
            let last = read_span(pr, p);
            if item.lo == 0 || last.lo < item.lo { return false; }
            item.hi = last.lo;
        }
        pr.spans.push(item);
    }
    return false;
}

fn read_atom(pr: Program&, p: const u32[:], insensitive: bool) -> Fragment {
    let c = p[pr.pos];
    var state = State { kind: CHAR, first: pr.spans.len, insensitive: insensitive, .. };
    if c == '^' || c == '$' || c == '.' {
        state.kind = if c == '^' { BEGIN } else if c == '$' { END } else { ANY };
        pr.pos += 1;
    } else if c == '\\' && pr.pos + 1 < p.len && (p[pr.pos + 1] == 'b' || p[pr.pos + 1] == 'B') {
        state.kind = BOUNDARY;
        state.invert = p[pr.pos + 1] == 'B';
        pr.pos += 2;
    } else if c == '[' {
        pr.pos += 1;
        if pr.pos < p.len && p[pr.pos] == '^' { state.invert = true; pr.pos += 1; }
        if !read_class(pr, p) { return Fragment { .. }; }
    } else {
        if c == '*' || c == '+' || c == '?' || c == '{' || c == '}' || c == ']' { return Fragment { .. }; }
        let item = read_span(pr, p);
        if item.lo == 0 && item.shorthand == 0 { return Fragment { .. }; }
        pr.spans.push(item);
    }
    state.stop = pr.spans.len;
    let index = emit(pr, state);
    return Fragment { entry: index, tail: index };
}

recursive fn expression(pr: Program&, p: const u32[:], depth: i64, insensitive: bool) -> Fragment {
    var branches = Fragment { .. };
    var chain = Fragment { .. };
    while pr.pos < p.len && p[pr.pos] != ')' {
        let c = p[pr.pos];
        if c == '|' {
            if chain.entry < 0 { return Fragment { .. }; }
            branches = alternate(pr, branches, chain);
            chain = Fragment { .. };
            pr.pos += 1;
            continue;
        }
        var atom = Fragment { .. };
        if c == '(' {
            if depth >= MAX_DEPTH { return Fragment { .. }; }
            pr.pos += 1;
            var mode = insensitive;
            if pr.pos < p.len && p[pr.pos] == '?' {
                pr.pos += 1;
                if pr.pos < p.len && p[pr.pos] == 'i' { mode = true; pr.pos += 1; }
                if pr.pos >= p.len || p[pr.pos] != ':' { return Fragment { .. }; }
                pr.pos += 1;
            }
            atom = expression(pr, p, depth + 1, mode);
            if pr.pos >= p.len || p[pr.pos] != ')' { return Fragment { .. }; }
            pr.pos += 1;
        } else {
            atom = read_atom(pr, p, insensitive);
        }
        if atom.entry < 0 { return Fragment { .. }; }
        if pr.pos < p.len && (p[pr.pos] == '*' || p[pr.pos] == '+' || p[pr.pos] == '?') {
            let kind = pr.code[atom.entry].kind;
            if c != '(' && (kind == BEGIN || kind == END || kind == BOUNDARY) { return Fragment { .. }; }
            atom = repeat(pr, atom, p[pr.pos]);
            pr.pos += 1;
            // A lazy quantifier recognizes the same language; no captures are exposed.
            if pr.pos < p.len && p[pr.pos] == '?' { pr.pos += 1; }
        }
        if chain.entry < 0 { chain = atom; }
        else {
            pr.code[chain.tail].next = atom.entry;
            chain.tail = atom.tail;
        }
    }
    if chain.entry < 0 { return Fragment { .. }; }
    return alternate(pr, branches, chain);
}

fn decode(input: const u8[:], out: u32[..MAX_LINE]&) -> bool {
    var offset: i64 = 0;
    var cp: u32 = 0;
    var width: i64 = 0;
    for i in input.len {
        if i < offset { continue; }
        if out.len >= MAX_LINE || !unicode::decode_rune(input, offset, cp, width) || width < 1 || width > input.len - offset ||
           cp == 0 || cp == '\n' || cp == '\r' { return false; }
        out.push(cp);
        offset += width;
    }
    return out.len > 0;
}

fn register(pattern: const u8[:], language: const u8[:]) -> bool {
    if !can_register(pattern.len, language.len, g_rules.len) || !unicode::valid_utf8(language) { return false; }
    var i: i64 = 0;
    while i < language.len
        invariant 0 <= i && i <= language.len
        decreases language.len - i
    {
        if language[i] < 32 || language[i] == 127 { return false; }
        i += 1;
    }
    var p: u32[..MAX_LINE] = [];
    if !decode(pattern, p) { return false; }
    var pr = Program { .. };
    let insensitive = starts_with(pattern, "(?i)") || starts_with(pattern, "^(?i)");
    if insensitive { pr.pos = if pattern[0] == '^' { 5 } else { 4 }; }
    let root = expression(pr, p[..], 0, insensitive);
    if root.entry < 0 || pr.pos != p.len || pr.code.len >= HEADER_MAX_STATES { return false; }
    let final_state = emit(pr, State { kind: ACCEPT, .. });
    pr.code[root.tail].next = final_state;

    // Publish only a complete program. All offsets are local to one rule.
    var rule = Rule { entry: root.entry, start: g_code.len, span_base: g_spans.len, .. };
    rule.language.append(language);
    g_code.append(pr.code[..]);
    g_spans.append(pr.spans[..]);
    rule.stop = g_code.len;
    g_rules.push(rule);
    return true;
}

fn in_span(item: Span, c: u32, insensitive: bool) -> bool {
    let k = item.shorthand;
    if k == 'd' || k == 'D' { return (c >= '0' && c <= '9') != (k == 'D'); }
    if k == 's' || k == 'S' { return (c == ' ' || (c >= '\t' && c <= '\r')) != (k == 'S'); }
    if k == 'w' || k == 'W' { return word(c) != (k == 'W'); }
    if c >= item.lo && c <= item.hi { return true; }
    if !insensitive { return false; }
    let other = if c >= 'A' && c <= 'Z' { c + 32 } else if c >= 'a' && c <= 'z' { c - 32 } else { c };
    return other >= item.lo && other <= item.hi;
}

fn accepts(state: State, base: i64, cp: u32) -> bool {
    if state.kind == ANY { return true; }
    for i in state.first..state.stop {
        if in_span(g_spans[base + i], cp, state.insensitive) { return !state.invert; }
    }
    return state.invert;
}

struct Frontier {
    items: i64[..HEADER_MAX_STATES] = [],
    seen: bool[HEADER_MAX_STATES] = [false; HEADER_MAX_STATES],
}

fn schedule(f: Frontier&, index: i64, size: i64) {
    if can_step(index, size, f.items.len) && !f.seen[index] {
        f.seen[index] = true;
        f.items.push(index);
    }
}

// Zero-width transitions add to the current frontier. Consuming transitions
// add to the next. Marking states when enqueued also breaks nullable loops.
fn step(pr: const State[:], base: i64, now: Frontier&, next: Frontier&, prev: u32, cp: u32) -> bool {
    for i in pr.len {
        if i >= now.items.len { break; }
        let index = now.items[i];
        let state = pr[index];
        if state.kind == ACCEPT { return true; }
        if state.kind == FORK { schedule(now, state.branch, pr.len); }
        if state.kind == FORK || state.kind == JUMP ||
           (state.kind == BEGIN && prev == 0) || (state.kind == END && cp == 0) ||
           (state.kind == BOUNDARY && boundary(word(prev), word(cp), state.invert)) {
            schedule(now, state.next, pr.len);
        } else if cp != 0 && (state.kind == CHAR || state.kind == ANY) && accepts(state, base, cp) {
            schedule(next, state.next, pr.len);
        }
    }
    for index in now.items { now.seen[index] = false; }
    now.items.clear();
    return false;
}

fn matches(rule: const Rule&, line: const u32[:]) -> bool {
    let pr = g_code[rule.start..rule.stop];
    var a = Frontier { .. };
    var b = Frontier { .. };
    schedule(a, rule.entry, pr.len);
    var prev: u32 = 0;
    for i in 0..line.len + 1 {
        let cp: u32 = if i < line.len { line[i] } else { 0 };
        if i % 2 == 0 {
            if step(pr, rule.span_base, a, b, prev, cp) { return true; }
            if b.items.len == 0 { return false; }
        } else {
            if step(pr, rule.span_base, b, a, prev, cp) { return true; }
            if a.items.len == 0 { return false; }
        }
        prev = cp;
    }
    return false;
}

fn lookup(line: const u8[:]) -> const u8[:] {
    if g_rules.len == 0 || line.len == 0 || line.len > MAX_LINE * 4 { return ""; }
    var decoded: u32[..MAX_LINE] = [];
    if !decode(line, decoded) { return ""; }
    for i in g_rules.len {
        let n = g_rules.len - 1 - i;
        if matches(g_rules[n], decoded[..]) { return g_rules[n].language[..]; }
    }
    return "";
}
