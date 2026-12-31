// Bounded terminal completion for the Kense OS terminal panel.
// Suggestions are pure data and can be rendered by any terminal front end.
namespace terminal_suggest;

import std;

const MAX_SUGGESTIONS: i64 = 32;

struct Suggestion {
    label: u8[..64] = "",
    insert_text: u8[..64] = "",
    kind: i32 = 0, // 1 command, 2 builtin
}

fn prefix_matches(candidate: const u8[:], prefix: const u8[:]) -> bool {
    if prefix.len > candidate.len { return false; }
    return candidate[0..prefix.len] == prefix;
}

fn append_match(prefix: const u8[:], value: const u8[:], kind: i32, out: Suggestion[>..]&) {
    if out.len >= MAX_SUGGESTIONS || !prefix_matches(value, prefix) { return; }
    var s = Suggestion { kind: kind, .. };
    s.label.append(value);
    s.insert_text.append(value);
    out.push(s);
}

fn append_command_matches(prefix: const u8[:], out: Suggestion[>..]&) {
    append_match(prefix, "k", 1, out); append_match(prefix, "make", 1, out);
    append_match(prefix, "git", 1, out); append_match(prefix, "cd", 1, out);
    append_match(prefix, "ls", 1, out); append_match(prefix, "pwd", 1, out);
    append_match(prefix, "grep", 1, out); append_match(prefix, "find", 1, out);
    append_match(prefix, "cat", 1, out); append_match(prefix, "echo", 1, out);
    append_match(prefix, "exit", 1, out); append_match(prefix, "clear", 1, out);
    append_match(prefix, "help", 2, out); append_match(prefix, "history", 2, out);
    append_match(prefix, "jobs", 2, out); append_match(prefix, "fg", 2, out);
    append_match(prefix, "bg", 2, out); append_match(prefix, "export", 2, out);
    append_match(prefix, "source", 2, out); append_match(prefix, "set", 2, out);
    append_match(prefix, "unset", 2, out);
}

fn current_token(line: const u8[:], cursor: i64, out: u8[>..]&) -> bool
    requires cursor_bounded: cursor >= 0 && cursor <= line.len
{
    out.clear();
    var start = cursor;
    while start > 0 && line[start - 1] != ' ' && line[start - 1] != '\t' { start -= 1; }
    if cursor > start { out.append(line[start..cursor]); }
    return out.len > 0;
}

fn suggest(line: const u8[:], cursor: i64, out: Suggestion[>..]&) -> i64
    requires cursor_bounded: cursor >= 0 && cursor <= line.len
{
    out.clear();
    var token: u8[>..] = [];
    if !current_token(line, cursor, token) { return 0; }
    var first = true;
    for i in cursor {
        if line[i] == ' ' || line[i] == '\t' { first = false; break; }
    }
    if first { append_command_matches(token[..], out); }
    return out.len;
}
