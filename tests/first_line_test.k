import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.first_line;

fn main() {
    first_line::clear();
    assert(first_line::lookup("") == "");
    assert(first_line::lookup("\xef\xbb\xbf") == "");
    assert(first_line::lookup("hello\r#!/usr/bin/python3") == "");
    assert(first_line::lookup("\n#!/bin/bash") == "");
    assert(first_line::lookup("\xef\xbb\xbf#!/usr/bin/env python3\r\npass") == "python");
    assert(first_line::lookup("<?xml version=\"1.0\"?>") == "xml");
    assert(first_line::lookup("my class Foo {}") == "raku");
    assert(first_line::lookup("#!/usr/bin/env node") == "javascript");
    assert(first_line::lookup("#!/usr/bin/env -S deno run") == "typescript");
    assert(first_line::lookup("#!/bin/bash -e") == "shellscript");
    assert(first_line::lookup("#!/usr/bin/python\x00") == "");
    assert(first_line::lookup("#!/usr/bin/python\xff") == "");
    write_stdout("PASS Rust first-line cases, CR, BOM, empty, invalid input and hidden snapshot lines\n");

    var wide: u8[>..] = [];
    for _ in 999 { wide.append("🪐"); }
    wide.append("界");
    assert(first_line::prefix(wide[..]).len == 3999);
    wide.append("!");
    assert(first_line::prefix(wide[..]).len == 3999);
    let with_bom = str("\xef\xbb\xbf", wide[..]);
    assert(first_line::prefix(with_bom[..]).len == 3996);
    var padded: u8[>..] = [];
    padded.resize(999, ' ');
    padded.append("x!");
    assert(first_line::register("^ +x$", "long"));
    assert(first_line::lookup(padded[..]) == "long");
    assert(first_line::lookup(str("\xef\xbb\xbf", padded[..])) == "");
    assert(first_line::scan_limit(-1) == 0 && first_line::scan_limit(9223372036854775807) == 4000);
    write_stdout("PASS 1000 Unicode scalars including the BOM, 4000-byte cap and overflow row\n");

    assert(first_line::lookup("magic") == "");
    assert(first_line::register("magic", "old"));
    assert(first_line::lookup("magic") == "old");
    assert(first_line::register("^magic$", "new"));
    assert(first_line::lookup("magic\r\nx") == "new");
    assert(!first_line::register("[", "broken"));
    assert(first_line::lookup("magic") == "new");
    assert(first_line::register("^#!.*python", "project"));
    assert(first_line::lookup("#!/usr/bin/python3") == "project");
    for i in 24 { assert(first_line::lookup(str("other ", i)) == ""); }
    assert(first_line::lookup("magic") == "new");
    first_line::clear();
    assert(first_line::lookup("magic") == "");
    assert(first_line::lookup("#!/usr/bin/python3") == "python");
    write_stdout("PASS cached misses, replacement, eviction, built-in fallback and revocation\n");
}
