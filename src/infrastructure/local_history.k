namespace local_history;

import std;
import os;
import time;
import crypto;
import hex;
import text.unicode;
import src.domain.history_policy;

struct Version {
    stamp: i64 = 0,
    name: u8[..84] = "",
    label: u8[..32] = "",
}

fn digest(path: const u8[:], content: const u8[:], out: u8[>..]&) {
    var bytes: u8[>..] = [];
    bytes.append(path);
    bytes.push(0);
    bytes.append(content);
    let hash = crypto::sha256(bytes[..]);
    out.clear();
    hex::encode(out, hash[..]);
}

fn directory(profile: const u8[:], path: const u8[:], create: bool, out: u8[>..]&) -> bool {
    out.clear();
    if profile.len == 0 || path.len == 0 || path.len > 512 { return false; }
    out.append(profile);
    out.append("/local-history");
    if create && stat_kind(out[..], false) == 0 {
        if !os::make_dir(out[..]) || !chmod(out[..], 448) { return false; }
    }
    if stat_kind(out[..], false) != 2 || stat_mode(out[..], false) != 448 { return false; }
    out.push('/');
    let hash = crypto::sha256(path);
    hex::encode(out, hash[..]);
    if create && stat_kind(out[..], false) == 0 && !os::make_dir(out[..]) { return false; }
    return stat_kind(out[..], false) == 2;
}

fn collect(dir: const u8[:], versions: Version[>..]&, prune: bool) -> bool {
    versions.clear();
    var raw: u8[>..] = [];
    if !os::list_dir(dir, raw) { return false; }
    var start: i64 = 0;
    for i in raw.len + 1 {
        if i < raw.len && raw[i] != '\n' { continue; }
        let name = raw[start..i];
        start = i + 1;
        if !history_policy::filename(name) { continue; }
        let stamp, valid = parse_int(name[0..19]);
        if !valid || stamp <= 0 || stat_kind(str(dir, "/", name), false) != 1 { continue; }
        var version = Version { stamp: stamp, .. };
        version.name.append(name);
        var date: u8[>..] = [];
        if !time::format_rfc3339(stamp / 1000000000, date) { continue; }
        version.label.append(date[..]);
        var at = versions.len;
        versions.push(version);
        while at > 0 && versions[at - 1].stamp < stamp {
            versions[at] = versions[at - 1];
            at -= 1;
        }
        versions[at] = version;
        if !history_policy::keep(versions.len - 1) {
            let last = versions.len - 1;
            if prune && !os::delete_file(str(dir, "/", versions[last].name[..])) { return false; }
            versions.resize(last);
        }
    }
    return true;
}

fn list_versions(profile: const u8[:], path: const u8[:], versions: Version[>..]&) {
    versions.clear();
    var dir: u8[>..] = [];
    if directory(profile, path, false, dir) { let _ = collect(dir[..], versions, false); }
}

fn record(profile: const u8[:], path: const u8[:], old: const u8[:], saved: const u8[:]) -> bool {
    if !history_policy::capture(path.len > 0, old.len, old != saved, true) { return true; }
    if !unicode::valid_utf8(old) || find(old, "\x00") >= 0 { return true; }
    var dir: u8[>..] = [];
    if !directory(profile, path, true, dir) { return false; }
    var hash: u8[>..] = [];
    digest(path, old, hash);
    let name = str(time::wall_ns(), "-", hash[..]);
    if !history_policy::filename(name) { return false; }
    if !os::write_file_atomic(str(dir[..], "/", name), old) { return false; }
    var versions: Version[>..] = [];
    return collect(dir[..], versions, true);
}

fn read_version(profile: const u8[:], path: const u8[:], name: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var dir: u8[>..] = [];
    if !history_policy::filename(name) || !directory(profile, path, false, dir) { return false; }
    let file = str(dir[..], "/", name);
    if stat_kind(file, false) != 1 || !history_policy::capture(true, stat_size(file, false), true, true) { return false; }
    var bytes: u8[>..] = [];
    if !os::read_file(file, bytes) || bytes.len > history_policy::LOCAL_VERSION_MAX_BYTES ||
       !unicode::valid_utf8(bytes[..]) || find(bytes[..], "\x00") >= 0 { return false; }
    var hash: u8[>..] = [];
    digest(path, bytes[..], hash);
    if hash[..] != name[20..] { return false; }
    out.append(bytes[..]);
    return true;
}
