import std;
import kstudio from "..";
import kstudio.src.infrastructure.first_line_rules;

fn register_samples() {
    first_line_rules::clear();
    // Exercise syntax used by KStudio 0.3.32 extension manifests.
    assert(first_line_rules::register("^#!\\s*/?.*\\bpython[0-9.-]*\\b", "python"));
    assert(first_line_rules::register("^#!.*\\b(bash|fish|zsh|sh|ksh).*|^#\\s*-\\*-[^*]*mode:\\s*shell-script[^*]*-\\*-", "shellscript"));
    assert(first_line_rules::register("^#!.*\\bnode", "javascript"));
    assert(first_line_rules::register("^#!.*\\b(deno|bun|ts-node)\\b", "typescript"));
    assert(first_line_rules::register("(\\<\\?xml.*)|(\\<svg)|(\\<\\!doctype\\s+svg)", "xml"));
    assert(first_line_rules::register("(^#!.*\\bperl6\\b)|use\\s+v6|raku|=begin\\spod|my\\sclass", "raku"));
    assert(first_line_rules::lookup("#!/usr/bin/env python3") == "python");
    assert(first_line_rules::lookup("#!/usr/bin/python3.14 -O") == "python");
    assert(first_line_rules::lookup("#!/bin/bash -e") == "shellscript");
    assert(first_line_rules::lookup("# -*- mode: shell-script -*-") == "shellscript");
    assert(first_line_rules::lookup("#!/usr/bin/env node") == "javascript");
    assert(first_line_rules::lookup("#!/usr/bin/env -S deno run") == "typescript");
    assert(first_line_rules::lookup("<?xml version=\"1.0\"?>") == "xml");
    assert(first_line_rules::lookup("<svg>") == "xml");
    assert(first_line_rules::lookup("<!doctype  svg>") == "xml");
    assert(first_line_rules::lookup("my class Foo {}") == "raku");
    assert(first_line_rules::lookup("hello") == "");
    assert(first_line_rules::lookup("#!/bin/notpython") == "");
    assert(first_line_rules::lookup("#!/bin/pythonista") == "");
    assert(first_line_rules::lookup(" xx <svg>") == "");
    assert(first_line_rules::lookup("x my class") == "");
    assert(first_line_rules::lookup("") == "");
    assert(first_line_rules::register("^#!.*python\\d+\\b", "override"));
    assert(first_line_rules::lookup("#!/bin/python3") == "override");
    assert(first_line_rules::lookup("#!/bin/python") == "python");
    first_line_rules::clear();
    assert(first_line_rules::lookup("#!/bin/python3") == "");
    print("PASS Rust first-line samples, always anchored, reverse registration priority and clear");
}

fn test_classes() {
    assert(first_line_rules::register("^(?i)abc[H-J]\\s+\\w+[./:-]\\d+\\S$", "mixed"));
    assert(first_line_rules::lookup("aBci\t_X.0a") == "mixed");
    assert(first_line_rules::lookup("aBci\t_X.0 ") == "");
    assert(first_line_rules::lookup("aBck\t_X.0a") == "");
    assert(first_line_rules::register("^(?:(?i:tag)|标题):[丹-书]+.\\s*\\D\\W$", "unicode"));
    assert(first_line_rules::lookup("TAG:主😀A-") == "unicode");
    assert(first_line_rules::lookup("标题:主主😀\t中!") == "unicode");
    assert(first_line_rules::lookup("TAG:主😀😀A-") == "");
    assert(first_line_rules::register("\\b(foo|bar)\\B\\w+?\\b$", "long"));
    assert(first_line_rules::lookup("bar99") == "long");
    assert(first_line_rules::lookup("bar") == "");
    assert(first_line_rules::lookup("fooz!") == "");
    assert(first_line_rules::register("start[-\\d\\s]+(?:yes|no)?$", "end"));
    assert(first_line_rules::lookup("start3- 09yes") == "end");
    assert(first_line_rules::lookup("start-") == "end");
    assert(first_line_rules::lookup("start-nope") == "");
    assert(first_line_rules::register("^\\[([^\\]#]|\\d)+\\]$", "brackets"));
    assert(first_line_rules::lookup("[123 a]") == "brackets");
    assert(first_line_rules::lookup("[#]") == "");
    assert(first_line_rules::lookup("[]]") == "");
    print("PASS Unicode scalar traversal, character ranges, shorthand classes, case flags and end assertions");
}

fn test_limits() {
    first_line_rules::clear();
    for p in ["", "()", "[]", "[]a", "(a", "a)", "|a", "a|", "(|bad)", "[z-a]", "[a-\\s]", "\\1",
              "\\p{L}", "(?=foo)", "(?!foo)", "(?<=x)", "\\", "a**", "^+", "{1}", "a{2,3}", "[[:digit:]]",
              "(?i)", "[a&&b]", "line\n", "\x00", "\xff"] {
        assert(!first_line_rules::register(p, "bad"));
    }
    assert(!first_line_rules::register("a", ""));
    assert(!first_line_rules::register("a", "lang\n"));
    assert(!first_line_rules::register("a", "\x80"));
    var pattern: u8[>..] = [];
    for _ in 33 { pattern.push('('); }
    pattern.push('x');
    for _ in 33 { pattern.push(')'); }
    assert(!first_line_rules::register(pattern[..], "nested"));
    assert(first_line_rules::register(pattern[1..pattern.len - 1], "nested"));
    assert(first_line_rules::lookup("x") == "nested");

    var line: u8[>..] = [];
    for _ in 1000 { line.append("😀"); }
    assert(first_line_rules::register("^😀+$", "emoji"));
    assert(first_line_rules::lookup(line[..]) == "emoji");
    line.push('x');
    assert(first_line_rules::lookup(line[..]) == "");
    assert(first_line_rules::register("^(a?|a+|aa)*b$", "ambiguous"));
    line.clear();
    for _ in 999 { line.push('a'); }
    assert(first_line_rules::lookup(line[..]) == "");
    line.push('b');
    assert(first_line_rules::lookup(line[..]) == "ambiguous");
    line.push('b');
    assert(first_line_rules::lookup(line[..]) == "");

    var key: u8[>..] = [];
    for _ in 513 { key.push('x'); }
    assert(!first_line_rules::register(key[..], "bad"));
    assert(!first_line_rules::register("pending", key[..257]));
    assert(first_line_rules::register(key[..512], key[..256]));
    key[0] = 'z';
    assert(first_line_rules::lookup(key[1..]) == key[1..257]);
    first_line_rules::clear();
    for i in 128 { assert(first_line_rules::register("test", str("rule", i))); }
    assert(!first_line_rules::register("test", "excess"));
    assert(first_line_rules::lookup("test") == "rule127");
    assert(first_line_rules::lookup("test\xff") == "");
    assert(first_line_rules::lookup("test\n") == "");
    assert(first_line_rules::lookup("test\x00") == "");
    assert(first_line_rules::lookup("test\r") == "");
    print("PASS malformed syntax, bounded nesting, nullable loops, program ownership, 128 rules and byte limits");
}

fn main() {
    register_samples();
    test_classes();
    test_limits();
}
