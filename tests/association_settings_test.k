// Real temporary settings. Never read or modify the launch profile.
import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.storage;

fn test_layers(home: const u8[:], project: const u8[:]) {
    let desktop = str(home, "/desktop.json");
    let original = str("{\"*.a\":\"user-a\",\"*.b\":\"user-b\",\"*.user\":\"custom\",",
                       "\"*.future\":{\"nested\":[1e+030,18446744073709551616]},\"*.\\u4e2d\":\"\\u6587\"}");
    assert(os::write_file_atomic(desktop, str("{\"version\":1,\"files\\u002eassociations\":", original, "}")));
    let names = ["/.vscode", "/.vsrustium", "/.rscode", "/.kstudio"];
    for sub in names { assert(os::make_dir_all(str(project, sub))); }
    assert(os::write_file_atomic(str(project, "/.vscode/settings.json"),
           "{\"files.associations\":{\"*.a\":\"vscode\",\"*.d\":\"four\",\"*.x\":\"legacy\"}}"));
    assert(os::write_file_atomic(str(project, "/.vsrustium/settings.json"),
           "{\"files.associations\":{\"*.a\":\"vsrustium\",\"*.c\":\"three\"}}"));
    assert(os::write_file_atomic(str(project, "/.rscode/settings.json"),
           "{\"files.associations\":{\"*.a\":\"rscode\",\"*.y\":\"two\",\"*.X\":null}}"));
    let top = str(project, "/.kstudio/settings.json");
    let rules = str("{\"*.A\":\"first\",/* keep */\"*.B\":null,\"**/src/*.inc\":\"cpp\",",
                    "\"*.a\":\"later\",\"*.user\":false,\"*.bad\\nkey\":\"bad\",\"*.empty\":\"\",\"*.broken\":\"a\\tb\",}");
    assert(os::write_file_atomic(top, str("\xef\xbb\xbf{// top\r\n\"files.associations\":", rules, ",}\n")));
    var out: kense_storage::FileAssociation[>..] = [];
    assert(kense_storage::load_file_associations(home, project, out) && out.len == 7);
    let patterns = ["*.A", "**/src/*.inc", "*.y", "*.c", "*.d", "*.user", "*.中"];
    let ids = ["first", "cpp", "two", "three", "four", "custom", "文"];
    for i in patterns.len { assert(out[i].pattern[..] == patterns[i] && out[i].language[..] == ids[i]); }

    // Unknown values and escaped keys survive an unrelated automatic save.
    let prefs = kense_storage::DesktopPrefs { dark: true, .. };
    assert(kense_storage::save_prefs(home, prefs));
    assert(kense_storage::save_workspace_settings(project, prefs, true));
    assert(kense_storage::save_workspace_settings(project, prefs));
    var raw: u8[>..] = [];
    assert(os::read_file(desktop, raw) && find(raw[..], original) >= 0 && find(raw[..], "first") < 0);
    raw.clear();
    assert(os::read_file(top, raw) && find(raw[..], rules) >= 0);
    var saved = kense_storage::DesktopPrefs { .. };
    assert(kense_storage::load_prefs(home, saved) && saved.dark);
    assert(kense_storage::load_file_associations(home, "", out) && out.len == 4);
    assert(out[0].pattern[..] == "*.a" && out[0].language[..] == "user-a");
    assert(out[1].pattern[..] == "*.b" && out[3].language[..] == "文");
    assert(!kense_storage::load_file_associations("", "", out) && out.len == 0);
    assert(os::write_file_atomic(top, "{\"files.associations\":{\"*.a\":\"broken\"}, bad}"));
    assert(kense_storage::load_file_associations("", project, out) && out[0].language[..] == "rscode");
    assert(os::delete_file(top) && symlink(desktop, top));
    assert(kense_storage::load_file_associations("", project, out) && out[0].language[..] == "rscode");
    assert(os::delete_file(top));
    write_stdout("PASS all settings layers, null masking, first match, escaped keys, JSONC, profile isolation and reload\n");
}

fn test_bounds(home: const u8[:], project: const u8[:]) {
    let top = str(project, "/.kstudio/settings.json");
    var rules: u8[>..] = [];
    rules.append("{\"files.associations\":{");
    var key: u8[>..] = [];
    var lang: u8[>..] = [];
    key.resize(512, 'x');
    lang.resize(256, 'y');
    rules.append(str("\"", key[..], "z\":\"oversize\",\"*.lang\":\"", lang[..], "z\","));
    rules.append(str("\"", key[..], "\":\"", lang[..], "\""));
    for i in 515 { rules.append(str(",\"*.", i, "\":\"rule\"")); }
    rules.append("}}");
    assert(os::write_file_atomic(top, rules[..]));
    var out: kense_storage::FileAssociation[>..] = [];
    assert(kense_storage::load_file_associations(home, project, out) && out.len == 512);
    assert(out[0].pattern[..] == key[..] && out[0].language[..] == lang[..]);
    assert(out[511].pattern[..] == "*.510");
    assert(!kense_storage::association_fits(9223372036854775807, 1, 1, false));
    assert(!kense_storage::association_fits(0, 512, 0, false));
    assert(kense_storage::association_fits(511, 512, 0, true));
    assert(!kense_storage::association_span(1, 0, 3));
    assert(!kense_storage::association_span(0, 1, 65537));
    rules.resize(1048577, ' ');
    assert(os::write_file_atomic(top, rules[..]));
    assert(kense_storage::load_file_associations("", project, out) && out.len == 4);
    assert(out[0].language[..] == "rscode" && out[3].language[..] == "four");
    write_stdout("PASS 512 rule cap, exact byte limits, no truncated aliases, oversized workspace layer ignored\n");
}

fn test_preserve(home: const u8[:]) {
    let desktop = str(home, "/desktop.json");
    let prefs = kense_storage::DesktopPrefs { .. };
    var huge: u8[>..] = [];
    huge.append("{\"version\":1,\"files.associations\":{\"*.future\":\"");
    huge.resize(65530, 'u');
    huge.append("\"}}");
    var raw: u8[>..] = [];
    assert(os::write_file_atomic(desktop, huge[..]));
    assert(!kense_storage::save_prefs(home, prefs));
    assert(os::read_file(desktop, raw) && raw[..] == huge[..]);
    huge.resize(65537, ' ');
    assert(os::write_file_atomic(desktop, huge[..]));
    assert(!kense_storage::save_prefs(home, prefs));
    raw.clear();
    assert(os::read_file(desktop, raw) && raw[..] == huge[..]);
    let invalid = "{\"version\":1,\"files.associations\":{";
    assert(os::write_file_atomic(desktop, invalid));
    assert(!kense_storage::save_prefs(home, prefs));
    raw.clear();
    assert(os::read_file(desktop, raw) && raw[..] == invalid);
    let link = str(home, "/other.json");
    assert(os::write_file_atomic(link, "{\"version\":1,\"files.associations\":{\"*.x\":\"private\"}}"));
    assert(os::delete_file(desktop) && symlink(link, desktop));
    assert(!kense_storage::save_prefs(home, prefs));
    var out: kense_storage::FileAssociation[>..] = [];
    assert(!kense_storage::load_file_associations(home, "", out) && out.len == 0);
    assert(os::delete_file(desktop) && kense_storage::save_prefs(home, prefs));
    assert(kense_storage::load_file_associations(home, "", out) && out.len == 0);
    write_stdout("PASS profile overflow, malformed data and symlinks leave the original settings untouched\n");
}

fn main() {
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-associations-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };
    let home = str(tmp[..], "/kstudio");
    let project = str(tmp[..], "/project");
    assert(os::make_dir_all(home));
    test_layers(home, project);
    test_bounds(home, project);
    test_preserve(home);
}
