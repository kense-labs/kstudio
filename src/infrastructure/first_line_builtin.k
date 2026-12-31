// Built-in first-line hints for documents without a path association.
// Inspect text only. No shell expansion, environment access or path lookup.
namespace first_line_builtin;

import std;

fn line_fits(size: i64) -> bool
    ensures hint_bytes: !result || (size >= 2 && size <= 4000)
    ensures hint_accepts: !(size >= 2 && size <= 4000) || result
{
    return size >= 2 && size <= 4000;
}

fn space(c: u8) -> bool {
    return c == ' ' || c == '\t';
}

fn word_end(line: const u8[:], start: i64) -> i64
    requires word_start: start >= 0 && start < line.len
    ensures word_progress: result > start && result <= line.len
{
    var i = start + 1;
    while i < line.len
        invariant start < i && i <= line.len
        decreases line.len - i
    {
        if line[i] == ' ' || line[i] == '\t' { break; }
        i += 1;
    }
    return i;
}

fn basename_start(word: const u8[:]) -> i64
    ensures interpreter_bounds: result >= 0 && result <= word.len
    ensures empty_interpreter: word.len != 0 || result == 0
{
    var i = word.len;
    while i > 0
        invariant 0 <= i && i <= word.len
        decreases i
    {
        if word[i - 1] == '/' { break; }
        i -= 1;
    }
    return i;
}

fn version_byte(c: u8, first: bool, after_digit: bool) -> bool
    ensures version_digits: !(c >= 48 && c <= 57) || result
    ensures version_dot: c != 46 || result == after_digit
    ensures version_dash: c != 45 || result == first
    ensures version_alphabet: !result || (c >= 48 && c <= 57) || c == 46 || c == 45
{
    return (c >= '0' && c <= '9') || (c == '.' && after_digit) || (c == '-' && first);
}

// Require whole components in a numeric suffix. "python3.12" is an
// interpreter, while "python3.", "python-config" and "python3tool" are not.
fn versioned(name: const u8[:], stem: const u8[:]) -> bool {
    if !starts_with(name, stem) { return false; }
    if name.len == stem.len { return true; }
    var digit = false;
    for i in stem.len..name.len {
        let c = name[i];
        if !version_byte(c, i == stem.len, digit) { return false; }
        digit = c >= '0' && c <= '9';
    }
    return digit;
}

fn interpreter(name: const u8[:]) -> const u8[:] {
    if versioned(name, "python") || versioned(name, "pypy") { return "python"; }
    if versioned(name, "node") || name == "nodejs" { return "javascript"; }
    if name == "deno" || name == "bun" || name == "ts-node" || name == "ts-node-esm" { return "typescript"; }
    if name == "sh" || name == "bash" || name == "fish" || name == "zsh" ||
       name == "ksh" || name == "dtksh" || name == "pdksh" || name == "mksh" ||
       name == "ash" || name == "dash" || name == "yash" || name == "csh" ||
       name == "jcsh" || name == "tcsh" || name == "itcsh" { return "shellscript"; }
    if name == "raku" || name == "perl6" { return "raku"; }
    if name == "perl" || (starts_with(name, "perl5") && versioned(name, "perl")) { return "perl"; }
    if name == "make" || name == "gmake" { return "makefile"; }
    if name == "groovy" { return "groovy"; }
    if versioned(name, "julia") { return "julia"; }
    if versioned(name, "ruby") { return "ruby"; }
    if versioned(name, "php") { return "php"; }
    if versioned(name, "pwsh") || name == "powershell" { return "powershell"; }
    return "";
}

fn assignment(word: const u8[:]) -> bool {
    for i in word.len {
        let c = word[i];
        if c == '=' { return i > 0; }
        if c == '_' || (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') { continue; }
        if i == 0 || c < '0' || c > '9' { return false; }
    }
    return false;
}

// Match only the interpreter, never an argument to a different command.
// Support common env options, a split-string prefix and unquoted assignments.
// Decline unfamiliar option syntax rather than guessing where its operands end.
fn shebang(line: const u8[:]) -> const u8[:] {
    var end: i64 = 2;
    var env = false;
    var options = true;
    var operand = false;
    for i in 2..line.len {
        if i < end || space(line[i]) { continue; }
        end = word_end(line, i);
        var word = line[i..end];
        if env {
            if operand { operand = false; continue; }
            if options && word[0] == '-' {
                if word == "--" { options = false; continue; }
                if word == "-u" || word == "--unset" || word == "-C" || word == "--chdir" ||
                   word == "-a" || word == "--argv0" { operand = true; continue; }
                if word == "-i" || word == "--ignore-environment" || word == "-" ||
                   word == "-S" || word == "--split-string" { continue; }
                if (starts_with(word, "--unset=") && word.len > 8) ||
                   (starts_with(word, "--chdir=") && word.len > 8) ||
                   (starts_with(word, "--argv0=") && word.len > 8) { continue; }
                if starts_with(word, "--split-string=") { word = word[15..]; }
                else if starts_with(word, "-S") { word = word[2..]; }
                else { return ""; }
            }
            if assignment(word) { options = false; continue; }
        }
        if word.len == 0 || find(word, "=") >= 0 { return ""; }
        let name = word[basename_start(word)..];
        if !env && name == "env" { env = true; continue; }
        return interpreter(name);
    }
    return "";
}

fn after_spaces(text: const u8[:]) -> const u8[:] {
    for i in text.len {
        if !space(text[i]) { return text[i..]; }
    }
    return "";
}

fn marker(line: const u8[:], prefix: const u8[:]) -> bool {
    return starts_with(line, prefix) && (line.len == prefix.len || space(line[prefix.len]));
}

fn shell_modeline(line: const u8[:]) -> bool {
    let text = after_spaces(line[1..]);
    if !starts_with(text, "-*-") { return false; }
    let body = text[3..];
    let stop = find(body, "-*-");
    if stop < 0 { return false; }
    let options = body[..stop];
    let mode = find(options, "mode:");
    if mode < 0 || (mode > 0 && !space(options[mode - 1]) && options[mode - 1] != ';') { return false; }
    let value = after_spaces(options[mode + 5..]);
    return marker(value, "shell-script") || starts_with(value, "shell-script;");
}

fn lookup(line: const u8[:]) -> const u8[:] {
    if !line_fits(line.len) { return ""; }
    for c in line {
        if (c < 32 && c != '\t') || c == 127 { return ""; }
    }
    if starts_with(line, "#!") { return shebang(line); }
    if line[0] == '#' {
        if marker(line, "#cloud-config") { return "yaml"; }
        if shell_modeline(line) { return "shellscript"; }
    } else if line[0] == '<' {
        if marker(line, "<?xml") || starts_with(line, "<?xml?>") ||
           marker(line, "<svg") || starts_with(line, "<svg>") || starts_with(line, "<svg/>") { return "xml"; }
        if marker(line, "<!doctype") || marker(line, "<!DOCTYPE") {
            let kind = after_spaces(line[9..]);
            if marker(kind, "svg") || starts_with(kind, "svg>") { return "xml"; }
        }
    } else if marker(line, "use") {
        let version = after_spaces(line[3..]);
        if marker(version, "v6") || starts_with(version, "v6;") || starts_with(version, "v6.") { return "raku"; }
    } else if marker(line, "my") {
        if marker(after_spaces(line[2..]), "class") { return "raku"; }
    } else if marker(line, "=begin") {
        if marker(after_spaces(line[6..]), "pod") { return "raku"; }
    } else if marker(line, "raku") { return "raku"; }
    return "";
}
