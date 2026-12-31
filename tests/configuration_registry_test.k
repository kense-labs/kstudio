import std;
import kstudio from "..";
import kstudio.src.domain.configuration;

fn test_registry() {
    var keys: configuration::ConfigKey[>..] = [];
    var values: configuration::ConfigValue[>..] = [];
    assert(configuration::register_key(keys, "editor.fontSize", configuration::CONFIG_INT, 6, 100, 14));
    assert(configuration::register_key(keys, "editor.minimap.enabled", configuration::CONFIG_BOOL, 0, 0, 0, true));
    assert(configuration::register_key(keys, "terminal.shell", configuration::CONFIG_STRING));
    assert(!configuration::register_key(keys, "editor.fontSize", configuration::CONFIG_INT, 6, 100, 14));
    assert(!configuration::register_key(keys, "bad", 99));
    assert(configuration::read_int(keys[..], values[..], "editor.fontSize", 0) == 14);
    assert(configuration::set_int(keys[..], values, "editor.fontSize", 18));
    assert(configuration::read_int(keys[..], values[..], "editor.fontSize", 0) == 18);
    assert(!configuration::set_int(keys[..], values, "editor.fontSize", 101));
    assert(configuration::read_bool(keys[..], values[..], "editor.minimap.enabled", false));
    assert(configuration::set_bool(keys[..], values, "editor.minimap.enabled", false));
    assert(!configuration::set_bool(keys[..], values, "editor.fontSize", true));
    assert(configuration::read_bool(keys[..], values[..], "editor.minimap.enabled", true) == false);
    var shell: u8[>..] = [];
    assert(configuration::read_string(keys[..], values[..], "terminal.shell", "/bin/zsh", shell) && shell[..] == "/bin/zsh");
    assert(configuration::set_string(keys[..], values, "terminal.shell", "/bin/bash"));
    assert(configuration::read_string(keys[..], values[..], "terminal.shell", "/bin/zsh", shell) && shell[..] == "/bin/bash");
    var oversized: u8[>..] = [];
    for _ in 257 { oversized.push('x'); }
    assert(!configuration::set_string(keys[..], values, "terminal.shell", oversized[..]));
    print("PASS bounded configuration registry defaults, updates and type validation\n");
}

fn main() { test_registry(); }
