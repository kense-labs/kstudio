import std;
import os;
import json;
import kstudio from "..";
import kstudio.src.infrastructure.file_languages;
import kstudio.src.infrastructure.file_icons;

fn contribute(id: const u8[:], spec: const u8[:]) {
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(spec, nodes, decoded);
    assert(root && err.len == 0);
    file_languages::register(root, id);
}

fn test_theme_associations() {
    file_languages::begin_settings("/tmp/Demo");
    assert(file_languages::configure("**\\src\\*.pat", "Alpha"));
    contribute("beta", "{\"extensions\":[\".pat\"]}");
    let spec = str("{\"iconDefinitions\":{\"fallback\":{},\"a\":{},\"b\":{},\"suffix\":{},\"special\":{}},",
                   "\"file\":\"fallback\",\"languageIds\":{\"alpha\":\"a\",\"beta\":\"b\"},",
                   "\"fileExtensions\":{\"test.pat\":\"suffix\"},\"fileNames\":{\"unit.test.pat\":\"special\"}}");
    var nodes: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(spec[..], nodes, decoded);
    assert(root && err.len == 0 && file_icons::load_custom_rules(root));
    assert(file_languages::lookup("sRc\\unit.pat") == "Alpha");
    assert(file_icons::custom_file_id("/tmp/Demo/src/unit.pat", false) == "a");
    assert(file_icons::custom_file_id("another/unit.pat", false) == "b");
    assert(file_icons::custom_file_id("src/other.test.pat", true) == "suffix");
    assert(file_icons::custom_file_id("src/unit.test.pat", true) == "special");
    file_languages::clear_extensions();
    assert(file_icons::custom_file_id("another/unit.pat", false) == "fallback");
    assert(file_icons::custom_file_id("src/unit.pat", false) == "a");
    file_icons::clear_custom_rules();
}

fn test_limits_and_cache() {
    file_languages::begin_settings("");
    var key: u8[..513] = "";
    for _ in 513 { key.push('x'); }
    assert(!file_languages::configure(key[..], "long"));
    assert(!file_languages::configure("*.bad", key[..257]));
    assert(!file_languages::configure("*.bad", "id\n"));
    assert(!file_languages::configure("[abc", "bad"));
    assert(file_languages::configure(key[..512], key[..256]));
    assert(file_languages::lookup(key[..512]) == key[..256]);
    assert(file_languages::lookup(key[..]) == "");
    assert(file_languages::rooted_fits(4094, 1, 1));
    assert(!file_languages::rooted_fits(4095, 1, 1));
    assert(!file_languages::rooted_fits(-1, 0, 1));
    assert(!file_languages::rooted_fits(1, 2, 1));
    file_languages::begin_settings("/tmp/Demo/");
    assert(file_languages::configure("**/demo/src/*.xyz", "project"));
    for i in 300 {
        let hit = str("src/", i, ".xyz");
        let miss = str("lib/", i, ".xyz");
        assert(file_languages::lookup(hit[..]) == "project");
        assert(file_languages::lookup(miss[..]) == "");
    }
    assert(file_languages::lookup("src/0.xyz") == "project");
    assert(file_languages::lookup("lib/299.xyz") == "");
    assert(file_languages::configure("*.xyz", "fallback"));
    assert(file_languages::lookup("lib/299.xyz") == "fallback");
    for i in 510 { assert(file_languages::configure(str("*.lang", i), "another")); }
    assert(!file_languages::configure("*.overflow", "lost"));
    assert(file_languages::lookup("file.lang509") == "another");
    assert(file_languages::lookup("file.overflow") == "");
    file_languages::begin_settings("/tmp/other");
    assert(file_languages::lookup("src/0.xyz") == "");
}

fn main() {
    file_languages::begin_settings("/tmp/Demo");
    assert(file_languages::lookup("file.xyz").len == 0);
    contribute("one", "{\"extensions\":[\".xyz\", \".long.xyz\"],\"filenames\":[\"pick.xyz\"]}");
    assert(file_languages::lookup("file.xyz") == "one");
    contribute("two", "{\"extensions\":[\".xyz\"],\"filenamePatterns\":[\"*.auto.*\", \"**/demo/src/*.xyz\"]}");
    assert(file_languages::lookup("file.xyz") == "two");
    assert(file_languages::lookup("src/file.xyz") == "two");
    assert(file_languages::lookup("FiLe.Long.XyZ") == "one");
    assert(file_languages::lookup("C:\\a\\PICK.XYZ") == "one");
    assert(file_languages::lookup("file.auto.long.xyz") == "two");
    assert(file_languages::lookup("dir/file.none") == "");
    contribute("three", "{\"filenamePatterns\":[\"**/src/*.xyz\", \"*.xyz\"]}");
    assert(file_languages::lookup("src/file.xyz") == "two");
    assert(file_languages::lookup("/tmp/Demo/src/file.xyz") == "two");
    assert(file_languages::lookup("other/file.xyz") == "three");
    assert(file_languages::lookup("pick.xyz") == "one");
    contribute("four", "{\"filenames\":[\"pick.xyz\"], \"extensions\":[\".none\"]}");
    assert(file_languages::lookup("pick.xyz") == "four");
    assert(file_languages::lookup("dir/file.none") == "four");
    assert(file_languages::configure("*.xyz", "user"));
    assert(file_languages::configure("**/demo/src/*.xyz", "project"));
    assert(file_languages::configure("**/demo/src/?.xyz", "equal"));
    assert(file_languages::lookup("src/a.xyz") == "project");
    assert(file_languages::lookup("PICK.XYZ") == "user");
    assert(file_languages::lookup("more/pick.xyz") == "user");
    file_languages::clear_extensions();
    assert(file_languages::lookup("PICK.XYZ") == "user" && file_languages::lookup("dir/file.none") == "");
    file_languages::begin_settings("/tmp/other");
    assert(file_languages::lookup("PICK.XYZ") == "");
    write_stdout("PASS language registration, longest suffix and pattern, filename, later ties, settings and folder isolation\n");
    test_theme_associations();
    test_limits_and_cache();
    write_stdout("PASS full paths, icon precedence, length limits, 512 rules, cache wrap and lookup invalidation\n");
}
