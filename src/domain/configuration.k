// Pure-K configuration registry shared by the IDE settings surface and
// persistence adapters. Values are intentionally bounded and typed so a
// malformed settings update cannot alter unrelated application state.
namespace configuration;

import std;

const MAX_CONFIG_KEYS: i64 = 64;
const MAX_CONFIG_VALUES: i64 = 64;
const CONFIG_BOOL: i32 = 1;
const CONFIG_INT: i32 = 2;
const CONFIG_STRING: i32 = 3;

struct ConfigKey {
    name: u8[..96] = "",
    kind: i32 = 0,
    min_value: i64 = 0,
    max_value: i64 = 0,
    default_int: i64 = 0,
    default_bool: bool = false,
}

struct ConfigValue {
    name: u8[..96] = "",
    kind: i32 = 0,
    int_value: i64 = 0,
    bool_value: bool = false,
    string_value: u8[..256] = "",
    dirty: bool = false,
}

fn valid_name(name: const u8[:]) -> bool
    ensures bounded: result == (name.len > 0 && name.len <= 96)
{
    return name.len > 0 && name.len <= 96;
}

fn find_key(keys: const ConfigKey[:], name: const u8[:]) -> i64 {
    for i in keys.len { if keys[i].name[..] == name { return i; } }
    return -1;
}

fn register_key(keys: ConfigKey[>..]&, name: const u8[:], kind: i32,
                min_value: i64 = 0, max_value: i64 = 0,
                default_int: i64 = 0, default_bool: bool = false) -> bool {
    if !valid_name(name) || keys.len >= MAX_CONFIG_KEYS ||
       (kind != CONFIG_BOOL && kind != CONFIG_INT && kind != CONFIG_STRING) { return false; }
    if find_key(keys[..], name) >= 0 { return false; }
    if kind == CONFIG_INT && (min_value > max_value || default_int < min_value || default_int > max_value) { return false; }
    var key = ConfigKey { kind: kind, min_value: min_value, max_value: max_value,
                          default_int: default_int, default_bool: default_bool, .. };
    key.name.append(name);
    keys.push(key);
    return true;
}

fn find_value(values: const ConfigValue[:], name: const u8[:]) -> i64 {
    for i in values.len { if values[i].name[..] == name { return i; } }
    return -1;
}

fn ensure_value(keys: const ConfigKey[:], values: ConfigValue[>..]&, key_idx: i64) -> i64 {
    if key_idx < 0 || key_idx >= keys.len || values.len >= MAX_CONFIG_VALUES { return -1; }
    let key = keys[key_idx];
    var value = ConfigValue { kind: key.kind, int_value: key.default_int, bool_value: key.default_bool, .. };
    value.name.append(key.name[..]);
    values.push(value);
    return values.len - 1;
}

fn set_int(keys: const ConfigKey[:], values: ConfigValue[>..]&, name: const u8[:], value: i64) -> bool {
    let key_idx = find_key(keys[..], name);
    if key_idx < 0 || keys[key_idx].kind != CONFIG_INT || value < keys[key_idx].min_value || value > keys[key_idx].max_value { return false; }
    var value_idx = find_value(values[..], name);
    if value_idx < 0 { value_idx = ensure_value(keys[..], values, key_idx); }
    if value_idx < 0 { return false; }
    values[value_idx].int_value = value;
    values[value_idx].dirty = true;
    return true;
}

fn set_bool(keys: const ConfigKey[:], values: ConfigValue[>..]&, name: const u8[:], value: bool) -> bool {
    let key_idx = find_key(keys[..], name);
    if key_idx < 0 || keys[key_idx].kind != CONFIG_BOOL { return false; }
    var value_idx = find_value(values[..], name);
    if value_idx < 0 { value_idx = ensure_value(keys[..], values, key_idx); }
    if value_idx < 0 { return false; }
    values[value_idx].bool_value = value;
    values[value_idx].dirty = true;
    return true;
}

fn set_string(keys: const ConfigKey[:], values: ConfigValue[>..]&, name: const u8[:], value: const u8[:]) -> bool {
    let key_idx = find_key(keys[..], name);
    if key_idx < 0 || keys[key_idx].kind != CONFIG_STRING || value.len > 256 { return false; }
    var value_idx = find_value(values[..], name);
    if value_idx < 0 { value_idx = ensure_value(keys[..], values, key_idx); }
    if value_idx < 0 { return false; }
    values[value_idx].string_value.clear();
    if value.len > 0 { values[value_idx].string_value.append(value); }
    values[value_idx].dirty = true;
    return true;
}

fn read_int(keys: const ConfigKey[:], values: const ConfigValue[:], name: const u8[:], fallback: i64) -> i64 {
    let key_idx = find_key(keys[..], name);
    if key_idx < 0 || keys[key_idx].kind != CONFIG_INT { return fallback; }
    let value_idx = find_value(values[..], name);
    return if value_idx >= 0 { values[value_idx].int_value } else { keys[key_idx].default_int };
}

fn read_bool(keys: const ConfigKey[:], values: const ConfigValue[:], name: const u8[:], fallback: bool) -> bool {
    let key_idx = find_key(keys[..], name);
    if key_idx < 0 || keys[key_idx].kind != CONFIG_BOOL { return fallback; }
    let value_idx = find_value(values[..], name);
    return if value_idx >= 0 { values[value_idx].bool_value } else { keys[key_idx].default_bool };
}

fn read_string(keys: const ConfigKey[:], values: const ConfigValue[:], name: const u8[:], fallback: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    let key_idx = find_key(keys[..], name);
    if key_idx < 0 || keys[key_idx].kind != CONFIG_STRING || fallback.len > 256 { return false; }
    let value_idx = find_value(values[..], name);
    if value_idx >= 0 {
        out.append(values[value_idx].string_value[..]);
    } else if fallback.len > 0 {
        out.append(fallback);
    }
    return true;
}
