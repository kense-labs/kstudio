import std;
import kstudio from "..";
import kstudio.src.infrastructure.language_glob;

fn expect(p: const u8[:], name: const u8[:], wanted: bool) {
    if language_glob::matches(p, name) != wanted {
        print("pattern=", p, " target=", name, " expected=", wanted, "");
        assert(false);
    }
}

fn language_patterns() {
    // Rust v0.3.32 languages.rs file_patterns_take_the_whole_glob_dialect.
    expect("*docker*compose*.yml", "my-Docker-compose.yml", true);
    expect("**/user/snippets/*.json", "/x/user/snippets/a.json", true);
    expect("**/user/snippets/*.json", "/x/user/snippets/a/b.json", false);
    expect("build.{gradle,kts}", "Build.KTS", true);
    expect("data?.[ct]sv", "data1.tsv", true);
    expect("data?.[ct]sv", "data12.tsv", false);
    expect("**/user/snippets/*.json", "USER\\Snippets\\x.JSON", true);
    expect("**\\user\\snippets\\*.json", "d:/user/Snippets/X.json", true);
    expect("**/user/snippets/*.json", "/x/enduser/snippets/x.json", false);
    expect("**/Makefile", "a/MAKEFILE", true);
    expect("**/Makefile", "a/fakeMakefile", false);
    expect("**/*.k", "A.K", true);
    expect("**/*.k", "a/b/c.K", true);
    expect("*.k", "a/c.k", false);
    expect("*.d.ts", ".D.TS", true);
    expect("*.d.ts", "foo.ts", false);
    expect("a/**/b/**/file", "A/b/File", true);
    expect("a/**/b/**/file", "a/x/y/b/c/File", true);
    expect("a/**/b/**/file", "a/x/yb/c/File", false);
    expect("lib/**", "lib", true);
    expect("lib/**", "lib/nested/main.k", true);
    expect("lib/**", "lib2", false);
    expect("lib**.k", "lib/sub/x.k", false);
    expect("**", "/any/path", true);
    expect("*", "/any/path", false);
    expect("user/Config", "user\\config", true);
    expect("readme", "README", true);
    expect("readme", "README.txt", false);
    print("PASS Rust language fixtures, case folding, directory and single-segment wildcard rules");
}

fn alternatives() {
    expect("{**/*.ts,**/*.js}", "a/demo.ts", true);
    expect("{**/*.ts,**/*.js}", "demo.js", true);
    expect("{**/*.ts,**/*.js}", "a/test.k", false);
    expect("{src,test}/**/*.{ts,tsx}", "Test/widget.tsx", true);
    expect("{src,test}/**/*.{ts,tsx}", "/test/widget.tsx", false);
    expect("*{file,spec}?.{a,ab}[!0-9]", "otherfile1.abC", true);
    expect("*{file,spec}?.{a,ab}[!0-9]", "otherspec1.a9", false);
    expect("[a-cA-C][^X-Z][0-9]", "BO8", true);
    expect("[a-cA-C][^X-Z][0-9]", "Bx8", false);
    expect("[a-cA-C][^X-Z][0-9]", "B/8", false);
    expect("part[[]10[]]", "part[10]", true);
    expect("[?]*[*]", "?name*", true);
    expect("[a-z-]x", "-x", true);
    expect("a,b.*", "a,b.csv", true);
    expect("**/示例/?[红绿].{K,kt}", "/文档/示例/😀绿.kt", true);
    expect("**/示例/?[红绿].{K,kt}", "/文档/示例/双字绿.kt", false);
    expect("a?b", "a/b", false);
    print("PASS adjacent and path alternatives, brackets, ranges, negation and UTF-8 scalars");
}

fn limits() {
    for pattern in ["", "[", "[]", "[!]", "[Z-a]", "[/]", "a]", "{a,b", "a,b}", "{}", "{x,}", "{,x}", "{a,,b}", "{x,{y,z}}", "{x,[}", "\xff", "*\x00"] {
        assert(!language_glob::valid_pattern(pattern));
        expect(pattern, "x", false);
    }
    expect("*", "", false);
    expect("*", "\x80", false);
    expect("*", "a\x00b", false);
    expect("?*", "\xed\xa0\x80", false);
    assert(!language_glob::fits(9223372036854775807, 1) && !language_glob::fits(1, -1));
    var pat: u8[>..] = [];
    var path: u8[>..] = [];
    for _ in 256 { pat.append("*x"); }
    for _ in 4096 { path.push('x'); }
    assert(language_glob::valid_pattern(pat[..]));
    expect(pat[..], path[..], true);
    path[4095] = 'y';
    expect(pat[..], path[..], false);
    path[4095] = 'x';
    path.push('x');
    expect(pat[..], path[..], false);
    pat.push('*');
    assert(!language_glob::valid_pattern(pat[..]));
    expect(pat[..], path[..4096], false);
    pat.clear();
    for _ in 100 { pat.append("{a,b}"); }
    path.clear();
    for _ in 100 { path.push('b'); }
    expect(pat[..], path[..], true);
    path[99] = 'z';
    expect(pat[..], path[..], false);
    print("PASS malformed input, 512/4096 byte limits and 100 adjacent alternatives without expansion");
}

fn main() {
    language_patterns();
    alternatives();
    limits();
}

