import std;
import kstudio from "..";
import kstudio.src.infrastructure.first_line_builtin;

fn expect(line: const u8[:], id: const u8[:]) {
    let actual = first_line_builtin::lookup(line);
    if actual != id {
        print("line=", line, " expected=", id, " found=", actual);
        assert(false);
    }
}

fn rust_fixtures() {
    // languages.rs and the 14 built-in manifests in KStudio 0.3.32.
    // The document layer applies path priority and strips the initial BOM.
    expect("#!/usr/bin/env python3", "python");
    expect("#!/bin/bash -e", "shellscript");
    expect("#!/usr/bin/env node", "javascript");
    expect("#!/usr/bin/env -S deno run", "typescript");
    expect("<?xml version=\"1.0\"?>", "xml");
    expect("my class Foo {}", "raku");
    expect("hello", "");
    expect("#!/usr/bin/env groovy", "groovy");
    expect("#!/opt/bin/julia-1.11.2", "julia");
    expect("#!/usr/bin/make -f", "makefile");
    expect("#!/bin/perl -w", "perl");
    expect("#!/usr/bin/php", "php");
    expect("#!/usr/bin/env pwsh", "powershell");
    expect("#!/usr/bin/env ruby", "ruby");
    expect("#cloud-config", "yaml");
    print("PASS Rust language fixtures and positive cases for 14 built-in firstLine declarations");
}

fn interpreter_options() {
    expect("#! \t/bin/zsh -eu", "shellscript");
    expect("#!python3.13 -u", "python");
    expect("#!/usr/local/bin/pypy3", "python");
    expect("#!/usr/bin/env\t-i -u node --chdir /bin/bash X=php /bin/ruby3.3 -w", "ruby");
    expect("#!/bin/env --unset=SHELL --argv0=perl --chdir=/var -- php8.2", "php");
    expect("#!/usr/bin/env -C /tmp -a ruby -S PYTHON_ENV=test python3.12 -u", "python");
    expect("#!/usr/bin/env --split-string=ts-node --esm", "typescript");
    expect("#!/usr/bin/env --split-string bun run", "typescript");
    expect("#!/usr/bin/env -Snode --no-warnings", "javascript");
    expect("#!/usr/bin/env NAME2=anything A_B= B=./bin/bash nodejs", "javascript");
    expect("#!/bin/sh -c python3", "shellscript");
    expect("#!/usr/bin/perl5.38", "perl");
    expect("#!/usr/bin/perl6", "raku");
    expect("#!/usr/bin/env raku", "raku");
    expect("#!/opt/本地/bin/fish", "shellscript");
    expect("#!/usr/bin/env pwsh -File", "powershell");
    print("PASS actual interpreter selection, version suffixes and env options, assignments and argument boundaries");
}

fn markers() {
    expect("<?xml", "xml");
    expect("<svg xmlns=\"http://www.w3.org/2000/svg\">", "xml");
    expect("<svg/>", "xml");
    expect("<!doctype\t svg>", "xml");
    expect("<!DOCTYPE svg PUBLIC", "xml");
    expect("#cloud-config   # user data", "yaml");
    expect("use v6;", "raku");
    expect("use\tv6.d;", "raku");
    expect("=begin pod", "raku");
    expect("raku", "raku");
    expect("# -*- mode: shell-script -*-", "shellscript");
    expect("#-*- storage: utf-8;mode:\tshell-script; -*-", "shellscript");
    print("PASS XML, SVG, cloud config, Raku and shell modelines");
}

fn negative_cases() {
    for line in ["", "#", "#!", "#! ", " #!/bin/sh", "#!/usr/bin/env", "#!echo python3",
                 "#!/usr/bin/env echo python3", "#!/usr/bin/env -u python", "#!/usr/bin/env -- rubyfoo",
                 "#!/usr/bin/env --unsupported node", "#!/usr/bin/env --split-string= ruby",
                 "#!/bin/shard", "#!bashrc", "#!/usr/bin/env node_modules", "#!/usr/bin/env node-runner",
                 "#!/usr/bin/env PYTHON=/bin/python3", "#!prefix=/bin/python", "#!/usr/python3/",
                 "#!/bin/python-config", "#!python.3", "#!python3..4", "#!python3.", "#!python3x",
                 "#!python-", "#!\n/bin/python", "#!/bin/bash\t\x00", "#!perl600",
                 "my classes", "uses v6", "use v60", "use v6old", "rakuish", "=begin podcast",
                 "text my class Foo", "<!DOCTYPE html>", "<?xml-stylesheet", "<svgx>", " <svg>",
                 "#cloud-config-backup", "# -*- mode: shell-scripting -*-", "# -*- mode: shell-script",
                 "# -*- submode: shell-script -*-", "# some comment -*- mode: shell-script -*-"] {
        expect(line, "");
    }
    assert(first_line_builtin::basename_start("") == 0);
    assert(first_line_builtin::basename_start("/a/b/") == 5);
    assert(first_line_builtin::word_end("foo bar", 0) == 3);
    assert(first_line_builtin::word_end("foo bar", 6) == 7);
    var huge: u8[>..] = [];
    huge.append("#!python ");
    huge.resize(4000, 'x');
    expect(huge[..], "python");
    huge.push('x');
    expect(huge[..], "");
    print("PASS malformed input, unsupported syntax, false positives, word/filename bounds and 4000-byte limit");
}

fn main() {
    rust_fixtures();
    interpreter_options();
    markers();
    negative_cases();
}
