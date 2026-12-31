import std;
import os;
import json;
import kstudio from "..";
import kstudio.src.domain.display_language;

import kstudio.src.infrastructure.language_packs;

fn main() {
    var code: u8[..32] = "";
    assert(display_language::locale_id("zh_Hant-TW", code) && code[..] == "zh-hant-tw");
    assert(display_language::locale_id("es-419", code) && code[..] == "es-419");
    assert(!display_language::locale_id("en--US", code) && code.len == 0);
    assert(!display_language::locale_id("../fr", code) && !display_language::locale_id("en-", code));
    assert(display_language::next_index(-2, 0) == -1 && display_language::next_index(-1, 0) == -2);
    assert(display_language::next_index(-1, 2) == 0 && display_language::next_index(1, 2) == -2);
    assert(!display_language::allow_manifest(true, true, true));
    assert(!display_language::allow_manifest(false, false, true));
    assert(display_language::allow_manifest(true, false, true));
    assert(!display_language::can_read(8388609) && display_language::can_read(8388608));
    assert(display_language::label_fits(32767, 256, 512) && !display_language::label_fits(32768, 1, 1));
    assert(!display_language::safe_label("line\nbreak") && !display_language::safe_label("  "));
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-l10n-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let contrib, err = json::parse("{\"localizations\":[{\"languageId\":\"FR_ca\",\"translations\":[{\"id\":\"vscode\",\"path\":\"./fr.json\"}]},{\"languageId\":\"bad\",\"translations\":[{\"id\":\"vscode\",\"path\":\"../outside.json\"}]}]}", nodes, dec);
    assert(err.len == 0);
    language_packs::reset();
    language_packs::register(root[..], contrib);
    assert(language_packs::g_packs.len == 1 && language_packs::index("fr-ca") == 0);
    let file = str(root[..], "/fr.json");
    assert(!language_packs::select("fr-ca"));
    assert(os::write_file_atomic(file, "{\"contents\":{\"module\":{\"workbench.view.explorer\":\"Fichiers\",\"Search\":\"a\\nb\",\"bad\":1}}}"));
    assert(language_packs::select("fr-ca"));
    assert(language_packs::translate("EXPLORER") == "Fichiers");
    assert(language_packs::translate("Search") == "Search");
    var large: u8[>..] = [];
    large.push('{');
    for i in 5000 {
        large.append("\"message");
        format(large, i);
        large.append("\":\"text\",");
    }
    large.append("\"Terminal\":\"Première\",\"TERMINAL\":\"Deuxième\"}");
    assert(os::write_file_atomic(file, large[..]));
    assert(language_packs::select("fr-ca") && language_packs::translate("terminal") == "Première");
    assert(language_packs::translate("message4999") == "text" && language_packs::translate("message5000") == "message5000");
    print("PASS 5002 language entries, deterministic duplicate handling and lower-bound lookup");
    assert(os::write_file_atomic(file, "{"));
    assert(!language_packs::select("fr-ca") && language_packs::translate("Explorer") == "Explorer");
    assert(os::delete_file(file));
    assert(os::write_file_atomic(str(root[..], "/other"), "{\"Search\":\"Autre\"}"));
    assert(symlink("other", file));
    assert(!language_packs::select("fr-ca"));
    print("PASS extension manifest, nested labels, missing or broken file, control characters and symlink rejection");
    print("PASS locale IDs, bounds, built-in fallback order and trusted source policy");
}
