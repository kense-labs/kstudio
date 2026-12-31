import std;
import os;
import json;
import kstudio from "..";
import kstudio.src.infrastructure.file_icons;

// Check every row, including both ends of the binary search and keys that
// are prefixes of other keys. The table is the same one embedded in the app.
fn test_rules(compare_installed: bool) {
    let rules = file_icons::RULES;
    var offset: i64 = 0;
    var rows: i64 = 0;
    while offset < rules.len {
        var key = offset;
        while key < rules.len && rules[key] != '\t' { key += 1; }
        assert(key > offset && key < rules.len && key - offset <= 32);
        key += 1;
        var id = key;
        while id < rules.len && rules[id] != '\t' { id += 1; }
        assert(id > key && id < rules.len && id - key <= file_icons::KEY_LIMIT);
        id += 1;
        var end = id;
        while end < rules.len && rules[end] != '\n' { end += 1; }
        assert(end > id && end < rules.len);
        let expected = rules[id..end];
        assert(file_icons::find_rule(rules[offset..id]) == expected);
        let section = rules[offset..key - 1];
        let name = rules[key..id - 1];
        let light = starts_with(section, "light.");
        if compare_installed {
            let group = if light { section[6..section.len] } else { section };
            assert(file_icons::lookup(group, name, "", light, true) == expected);
            assert(file_icons::custom_definition_index(expected) >= 0);
        }
        if section == "fileNames" || section == "light.fileNames" {
            assert(file_icons::file_id(name, light) == expected);
            if compare_installed { assert(file_icons::custom_file_id(name, light) == expected); }
        } else if section == "fileExtensions" || section == "light.fileExtensions" {
            assert(file_icons::file_id(str("probe.", name), light) == expected);
            if compare_installed { assert(file_icons::custom_file_id(str("probe.", name), light) == expected); }
        } else if section == "folderNames" || section == "light.folderNames" {
            assert(file_icons::folder_id(name, false, light) == expected);
            if compare_installed { assert(file_icons::custom_folder_id(name, false, light) == expected); }
        } else if section == "folderNamesExpanded" || section == "light.folderNamesExpanded" {
            assert(file_icons::folder_id(name, true, light) == expected);
            if compare_installed { assert(file_icons::custom_folder_id(name, true, light) == expected); }
        }
        offset = end + 1;
        rows += 1;
    }
    assert(rows > 13000);
    write_stdout(str("PASS Material association lookup for ", rows, " rules\n"));
}

fn test_files() {
    assert(file_icons::language("app.mxml") == "mxml");
    assert(file_icons::language("main.p6") == "perl6" && file_icons::language("module.pm6") == "perl6");
    assert(file_icons::language("app.pl6") == "perl6" && file_icons::language("app.p6.txt") != "perl6");
    assert(file_icons::file_id("src/MAIN.K", false) == "klang");
    assert(file_icons::file_id("src/MAIN.K", true) == "klang-light");
    assert(file_icons::file_id("k.kcl", false) == "klang");
    assert(file_icons::file_id("/项目/包.KCL", true) == "klang-light");
    assert(file_icons::file_id("foo.rs", true) == "rust");
    assert(file_icons::file_id("index.D.TS", false) == "typescript-def");
    assert(file_icons::file_id("index.spec.ts", true) == "test-ts");
    assert(file_icons::file_id("react.tsx", false) == "react_ts");
    assert(file_icons::file_id(".gitignore", false) == "git");
    assert(file_icons::file_id("README.MD", false) == "readme");
    assert(file_icons::file_id("package.json", true) == "nodejs");
    assert(file_icons::file_id("Dockerfile", true) == "docker");
    assert(file_icons::file_id("settings.jsonc", false) == "json");
    assert(file_icons::file_id(".config/graphqlrc.json", false) == "graphql");
    assert(file_icons::file_id("other/graphqlrc.json", false) == "json");
    assert(file_icons::file_id("a/.CONFIG/stylelintrc.json", true) == "stylelint_light");
    assert(file_icons::file_id("a/.config/stylelintrc.json", false) == "stylelint");
    assert(file_icons::file_id("abc.toml", true) == "toml_light");
    assert(file_icons::file_id("abc.toml", false) == "toml");
    assert(file_icons::file_id("vercel.json", true) == "vercel_light");
    assert(file_icons::file_id(".index.lock", true) == "lock");
    assert(file_icons::file_id("example.🔥", false) == "mojo");
    assert(file_icons::file_id("unknown.a_rare_type", true) == "document");
    var long: u8[>..] = [];
    for _ in 300 { long.push('x'); }
    assert(file_icons::file_id(str(long[..], ".d.ts"), true) == "typescript-def");
    assert(file_icons::file_id(str(long[..], ".kcl"), true) == "klang-light");
    assert(file_icons::file_id(str(long[..], ".package.json"), true) == "json");
}

fn test_folders() {
    assert(file_icons::folder_id("src", false, false) == "folder-src");
    assert(file_icons::folder_id("project/SRC/", true, true) == "folder-src-open");
    assert(file_icons::folder_id("src", true, true, true) == "folder-root-open");
    assert(file_icons::folder_id("node_modules", false, false, true) == "folder-root");
    assert(file_icons::folder_id("/.github/workflows", true, false) == "folder-gh-workflows-open");
    assert(file_icons::folder_id("C:\\repo\\.GITEA\\workflows", false, true) == "folder-gitea-workflows");
    assert(file_icons::folder_id("jinja", true, true) == "folder-jinja-open_light");
    assert(file_icons::folder_id("jinja", false, true) == "folder-jinja_light");
    assert(file_icons::folder_id("jinja", true, false) == "folder-jinja-open");
    assert(file_icons::folder_id("不存在的文件夹", false, true) == "folder");
    assert(file_icons::folder_id("不存在的文件夹", true, true) == "folder-open");
}

fn load_theme(text: const u8[:]) -> bool {
    var source: u8[>..] = [];
    source.append(text);
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(source[..], nodes, decoded);
    assert(root && err.len == 0);
    let loaded = file_icons::load_custom_rules(root);
    // Invalidate both borrowed representations before looking up any IDs.
    for i in source.len { source[i] = '?'; }
    for i in decoded.len { decoded[i] = '?'; }
    return loaded;
}

fn test_language_rules() {
    assert(file_icons::suffix_start("") == 0);
    assert(file_icons::suffix_start("swift") == 0);
    assert(file_icons::suffix_start(".gitignore") == 1);
    assert(file_icons::suffix_start("test.swift.") == 11);
    assert(file_icons::suffix_start("app.test.swift") == 9);
    let raw = str("{\"iconDefinitions\":{\"base\":{},\"lang\":{},\"alt\":{},\"ext\":{},\"exact\":{}},",
                  "\"file\":\"base\",\"languageIds\":{\"swift\":\"lang\",\"ignore\":\"lang\",",
                  "\"dockercompose\":\"lang\",\"yaml\":\"alt\",\"ruby\":\"lang\",\"powershell\":\"lang\"},",
                  "\"fileExtensions\":{\"rb\":\"ext\",\"test.swift\":\"ext\"},",
                  "\"fileNames\":{\"special.rb\":\"exact\"},\"light\":{\"languageIds\":{\"swift\":\"alt\"}}}");
    assert(load_theme(raw[..]));
    for file in ["swift", "a.swift.", ".gitignore.bak", "Gemfile.lock", "x.ps1.txt", "dir.rb/unknown"] {
        assert(file_icons::custom_file_id(file, false) == "base");
    }
    for file in ["src/Main.SWIFT", ".GITIGNORE", "Gemfile", "setup.PS1", "docker-compose.yml", "compose.dev.yaml"] {
        assert(file_icons::custom_file_id(file, false) == "lang");
    }
    assert(file_icons::custom_file_id("a.swift", true) == "alt");
    assert(file_icons::custom_file_id("other.yaml", false) == "alt");
    assert(file_icons::custom_file_id("composed.yml", false) == "alt");
    assert(file_icons::custom_file_id("test.rb", false) == "ext");
    assert(file_icons::custom_file_id("app.test.swift", true) == "ext");
    assert(file_icons::custom_file_id("special.rb", false) == "exact");
    file_icons::clear_custom_rules();
    write_stdout("PASS language-only icon mappings, dot files, Compose names, suffix bounds and selector precedence\n");
}

fn test_custom_rules() {
    let raw = str("{\"iconDefinitions\":{\"unused\":null,\"Default\":{},\"K\\u0049d\":{},\"Light\":{},",
                  "\"Exact\":{},\"Compound\":{},\"Parent\":{},\"Dir\":{},\"Open\":{},\"Root\":{},\"Json\":{}},",
                  "\"file\":\"Default\",\"languageIds\":{\"klang\":\"KId\",\"json\":\"Json\"},",
                  "\"fileExtensions\":{\"K\":\"KId\",\"d.TS\":\"Compound\",\"ts\":\"Default\",\"src/ts\":\"Parent\"},",
                  "\"fileNames\":{\"x.d.ts\":\"Exact\",\"src/x.d.ts\":\"Parent\",\"a.k\":\"missing\",\"other\":false},",
                  "\"folder\":\"Dir\",\"folderExpanded\":\"Open\",\"rootFolder\":\"Root\",",
                  "\"folderNames\":{\"Src\":\"Exact\",\"lib/src\":\"Parent\"},",
                  "\"folderNamesExpanded\":{\"lib/src\":\"Compound\"},\"rootFolderNames\":{\"src\":\"KId\"},",
                  "\"rootFolderNamesExpanded\":{\"src\":\"Json\"},",
                  "\"light\":{\"fileExtensions\":{\"k\":\"Light\",\"ts\":\"Light\"},\"folderNames\":{\"src\":\"Light\"}}}");
    assert(load_theme(raw[..]));
    assert(file_icons::custom_definition_index("KId") == 2);
    assert(file_icons::custom_definition_index("kid") == -1);
    assert(file_icons::custom_definition_index("unused") == -1);
    assert(file_icons::custom_file_id("a.k", false) == "KId");
    assert(file_icons::custom_file_id("a.K", true) == "Light");
    assert(file_icons::custom_file_id("k.kcl", false) == "KId");
    assert(file_icons::custom_file_id("foo.jsonc", true) == "Json");
    assert(file_icons::custom_file_id("name.md", false) == "Default");
    assert(file_icons::custom_file_id("file.d.ts", false) == "Compound");
    assert(file_icons::custom_file_id("file.d.ts", true) == "Light");
    assert(file_icons::custom_file_id("x.d.ts", true) == "Exact");
    assert(file_icons::custom_file_id("src/x.d.TS", true) == "Parent");
    assert(file_icons::custom_file_id("src/x.ts", false) == "Parent");
    assert(file_icons::custom_file_id("src/x.ts", true) == "Light");
    assert(file_icons::custom_folder_id("elsewhere", false, true) == "Dir");
    assert(file_icons::custom_folder_id("elsewhere", false, true, true) == "Root");
    assert(file_icons::custom_folder_id("elsewhere", true, true, true) == "Open");
    assert(file_icons::custom_folder_id("src", false, false) == "Exact");
    assert(file_icons::custom_folder_id("lib/src", false, false) == "Parent");
    assert(file_icons::custom_folder_id("lib/src", false, true) == "Light");
    assert(file_icons::custom_folder_id("lib/src", true, true) == "Compound");
    assert(file_icons::custom_folder_id("lib/src", false, true, true) == "KId");
    assert(file_icons::custom_folder_id("lib/src", true, true, true) == "Json");
    assert(file_icons::file_id("a.k", true) == "klang-light");
    assert(file_icons::folder_id("src", true, true) == "folder-src-open");
    assert(load_theme("{\"iconDefinitions\":{\"a\":{},\"b\":{}},\"fileNames\":{\"NAME\":\"a\",\"name\":\"b\"}}"));
    assert(file_icons::custom_file_id("NAME", false) == "b");
    assert(file_icons::custom_file_id("a.k", true) == "");
    assert(file_icons::custom_folder_id("src", true, true) == "");
    assert(!load_theme("{\"iconDefinitions\":{\"a\":{}},\"file\":\"Missing\"}"));
    assert(file_icons::custom_definition_index("a") == -1);
    assert(file_icons::custom_file_id("NAME", false) == "");
    assert(!load_theme("{}") && !load_theme("[]"));
    let languages = str("{\"iconDefinitions\":{\"script\":{},\"react\":{},\"html\":{}},",
                        "\"languageIds\":{\"javascript\":\"script\",\"typescriptreact\":\"react\",\"html\":\"html\"}}");
    assert(load_theme(languages[..]));
    assert(file_icons::custom_file_id("test.js", false) == "script");
    assert(file_icons::custom_file_id("test.TSX", true) == "react");
    assert(file_icons::custom_file_id("test.xml", true) == "");
    assert(file_icons::custom_file_id("test.html", true) == "html");
    assert(!file_icons::load_custom_rules(null));
    file_icons::clear_custom_rules();
    write_stdout("PASS installed theme precedence, owned strings, filtered definitions, reload and clear\n");
}

fn test_custom_limits() {
    var id: u8[>..] = [];
    for _ in 256 { id.push('i'); }
    let exact = str("{\"iconDefinitions\":{\"", id[..], "X\":{},\"", id[..], "\":{}},\"file\":\"", id[..], "\"}");
    assert(load_theme(exact[..]));
    assert(file_icons::custom_definition_index(id[..]) == 1);
    assert(file_icons::custom_definition_index(str(id[..], "X")) == -1);
    assert(file_icons::custom_file_id("test", false) == id[..]);
    assert(file_icons::custom_capacity(file_icons::MAX_CUSTOM_BYTES - 1, 1));
    assert(!file_icons::custom_capacity(file_icons::MAX_CUSTOM_BYTES, 1));
    assert(!file_icons::custom_capacity(1, 9223372036854775807));
    assert(!file_icons::valid_rule_lengths(file_icons::KEY_LIMIT + 1, 1));
    assert(!file_icons::valid_rule_lengths(1, 257));

    // The upper bound must work with real parsed input. A single extra entry
    // (including light overrides) must invalidate the entire table.
    var large: u8[>..] = [];
    large.append("{\"iconDefinitions\":{\"a\":{},\"b\":{}},\"fileNames\":{");
    for i in file_icons::MAX_CUSTOM_RULES {
        if i > 0 { large.push(','); }
        large.append(str("\"item", i, "\":\"", if i % 2 == 0 { "a" } else { "b" }, "\""));
    }
    large.append("}}");
    assert(load_theme(large[..]));
    for i in file_icons::MAX_CUSTOM_RULES {
        let name = str("ITEM", i);
        assert(file_icons::custom_file_id(name[..], false) == (if i % 2 == 0 { "a" } else { "b" }));
    }
    large.resize(large.len - 1);
    large.append(",\"light\":{\"file\":\"a\"}}");
    assert(!load_theme(large[..]));
    assert(file_icons::custom_file_id("item0", false) == "");
    assert(file_icons::custom_definition_index("a") == -1);
    write_stdout("PASS installed theme ID bounds, full rule table and overflow rejection\n");
}

fn main() {
    test_language_rules();
    test_custom_rules();
    test_custom_limits();
    // An optional path to the original Material JSON checks the installed
    // resolver against every association in the bundled theme.
    let argv = args();
    if argv.len == 2 {
        var raw: u8[>..] = [];
        assert(os::read_file(argv[1], raw) && load_theme(raw[..]));
    }
    test_rules(argv.len == 2);
    test_files();
    test_folders();
    write_stdout("PASS Material file, folder, root, parent, compound extension, language and light theme rules\n");
}
