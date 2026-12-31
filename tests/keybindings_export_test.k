import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.storage;
import kstudio.src.domain.ide_state;

import kstudio.src.domain.shortcut_export;
import kstudio.src.domain.shortcut_match;

fn chord_matrix() {
    for c in 256 {
        let delta = if c >= 65 && c <= 90 { 32 } else { 0 };
        assert(shortcut_match::fold_byte(c) == c + delta);
    }
    for i in 16 {
        for j in 16 {
            assert(shortcut_match::same_modifiers(i, j) == (i == j));
        }
    }
    assert(!shortcut_match::same_modifiers(-1, -1));
    assert(!shortcut_match::same_modifiers(16, 16));
    assert(shortcut_match::equivalent("Ctrl+Alt+K", "option+CONTROL+k"));
    assert(shortcut_match::equivalent("Cmd+Shift+P", "shift+meta+p"));
    assert(shortcut_match::equivalent("Ctrl++", "control++"));
    assert(!shortcut_match::equivalent("Ctrl+", "Ctrl++"));
    assert(!shortcut_match::equivalent("Ctrl+Ctrl+S", "Ctrl+S"));
    assert(!shortcut_match::equivalent("Cmd+S", "Ctrl+S"));
    assert(!shortcut_match::equivalent("Shift+A", "A"));
    assert(!shortcut_match::equivalent("Alt+Left", "Alt+Right"));
    assert(!shortcut_match::equivalent("", ""));
    assert(shortcut_match::default_label(ide_state::KCMD_TOGGLE_SIDEBAR, false) == "Cmd+B");
    assert(shortcut_match::default_label(ide_state::KCMD_TOGGLE_SIDEBAR) == "Cmd+1");
    assert(shortcut_match::default_label(ide_state::KCMD_GOTO_DEFINITION) == "Cmd+B");
    assert(shortcut_match::default_label(ide_state::KCMD_CMD_PALETTE, true, false) == "Ctrl+Shift+A");
    var saved: kense_storage::KeybindingOverride[>..] = [];
    assert(!kense_storage::assign_binding(saved, 3, "Opt+Cmd+F"));
    assert(kense_storage::assign_binding(saved, 8, "cmd+alt+f"));
    assert(saved.len == 1 && saved[0].cmd_id == 8 && saved[0].key_str[..] == "cmd+alt+f");
    print("PASS shortcut byte and modifier matrices, aliases, non-equivalence, reassignment and preserved spelling\n");
}

fn main() {
    chord_matrix();
    assert(shortcut_export::parent("/work/folder/keys.json") == "/work/folder");
    assert(shortcut_export::parent("/a") == "/" && shortcut_export::parent("/") == "/");
    assert(shortcut_export::parent("local") == "");
    assert(shortcut_export::page_start(0) == 0 && shortcut_export::page_start(4) == 0 && shortcut_export::page_start(5) == 5);
    assert(shortcut_export::edit_fits(512, 0) && !shortcut_export::edit_fits(510, 3));
    assert(!shortcut_export::edit_fits(-1, 1) && !shortcut_export::edit_fits(513, 0));
    assert(shortcut_export::decision(true, 0, false, false) == shortcut_export::CREATE);
    assert(shortcut_export::decision(true, 1, false, true) == shortcut_export::ASK);
    assert(shortcut_export::decision(true, 1, true, true) == shortcut_export::REPLACE);
    assert(shortcut_export::decision(true, 1, true, false) == shortcut_export::REJECT);
    assert(shortcut_export::decision(true, 0, true, true) == shortcut_export::REJECT);
    assert(shortcut_export::decision(true, 2, false, true) == shortcut_export::REJECT);
    assert(shortcut_export::decision(false, 0, false, true) == shortcut_export::REJECT);
    var name: u8[..512] = "/中.json";
    assert(!shortcut_export::edit(name, 2, 4, "a"));
    assert(!shortcut_export::edit(name, 1, 4, "bad\nname"));
    assert(name[..] == "/中.json" && shortcut_export::valid_path(name[..]));
    assert(shortcut_export::edit(name, 1, 4, "key") && name[..] == "/key.json");
    assert(!shortcut_export::valid_path("local") && !shortcut_export::valid_path("/foo/.."));
    print("PASS guarded overwrite, path bounds and UTF-8 edits");
    var entries: kense_storage::KeybindingOverride[>..] = [];
    entries.push(kense_storage::KeybindingOverride { cmd_id: 0, key_str: "Cmd+P", .. });
    entries.push(kense_storage::KeybindingOverride { cmd_id: 8, key_str: "Cmd+S", .. });

    var json_text: u8[>..] = [];
    assert(kense_storage::format_keybindings_json(entries[..], json_text));
    assert(json_text[..] == "{\"version\":1,\"bindings\":[{\"cmd_id\":0,\"key\":\"Cmd+P\"},{\"cmd_id\":8,\"key\":\"Cmd+S\"}]}\n");

    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-keybindings-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let path = str(dir[..], "/export.json");
    assert(kense_storage::export_keybindings_to(path[..], entries[..]));
    var raw: u8[>..] = [];
    assert(read_file(path[..], raw));
    assert(raw[..] == json_text[..]);
    assert(!kense_storage::export_keybindings_to("", entries[..]));
    assert(!kense_storage::create_export(path, "wrong"));
    assert(kense_storage::create_export(str(dir[..], "/new.json"), json_text[..]));
    assert(!kense_storage::create_export(dir[..], json_text[..]));
    raw.clear();
    assert(read_file(path[..], raw) && raw[..] == json_text[..]);
    assert(ide_state::binding_fits(15, 32) && !ide_state::binding_fits(16, 32));
    assert(!ide_state::binding_fits(-1, 1) && !ide_state::binding_fits(0, 33));
    assert(kense_storage::assign_binding(entries, 10, "Cmd+P"));
    assert(entries.len == 2 && entries[0].cmd_id == 8 && entries[1].cmd_id == 10);
    assert(!kense_storage::assign_binding(entries, 10, "Ctrl+F4"));
    assert(entries.len == 2 && entries[1].key_str[..] == "Ctrl+F4");
    let legacy = "{\"bindings\":[{\"cmd_id\":10,\"key\":\"Ctrl+A\"},{\"cmd_id\":11,\"key\":\"Ctrl+A\"},{\"cmd_id\":11,\"key\":\"Ctrl+B\"},{\"cmd_id\":99,\"key\":\"Ctrl+X\"},{\"key\":\"Ctrl+Y\"},{\"cmd_id\":1,\"key\":\"123456789012345678901234567890123\"}]}";
    assert(os::write_file_atomic(str(dir[..], "/keybindings.json"), legacy));
    assert(kense_storage::load_keybindings(dir[..], entries));
    assert(entries.len == 1 && entries[0].cmd_id == 11 && entries[0].key_str[..] == "Ctrl+B");
    print("PASS conflict replacement, legacy duplicates, invalid IDs and oversized chord rejection\n");
    print("PASS keybinding JSON export preserves command IDs, order and atomic file output\n");
}
