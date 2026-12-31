namespace user_profiles;

import std;
import os;
import src.domain.profile_policy;
import src.infrastructure.local_fs;

struct Profile {
    id: u8[..16] = "",
    name: u8[..80] = "",
}

// Finder and Launch Services normally start the application at /.
// Keep the portable profile for ordinary CLI working directories.
fn use_application_support(macos: bool, at_root: bool, absolute_home: bool) -> bool
    ensures portable: result == (macos && at_root && absolute_home)
{
    return macos && at_root && absolute_home;
}

fn base_dir(out: u8[>..]&) {
    out.clear();
    if env("KSTUDIO_DATA_DIR", out) && out.len > 0 { return; }
    out.clear();
    var launch: u8[>..] = [];
    var platform: u8[>..] = [];
    var home: u8[>..] = [];
    if cwd(launch) && launch.len == 1 {
        let macos = host_os(platform) && (platform[..] == "macos" || platform[..] == "darwin");
        let absolute_home = env("HOME", home) && home.len > 1 && home[0] == '/';
        if use_application_support(macos, launch[..] == "/", absolute_home) {
            out.append(home[..]);
            out.append("/Library/Application Support/KStudio");
            return;
        }
    }
    out.append("./kstudio");
}

fn read_small(path: const u8[:], max_len: i64, bytes: u8[>..]&) -> bool {
    bytes.clear();
    if stat_kind(path, false) != 1 { return false; }
    let size = stat_size(path, false);
    return size > 0 && size <= max_len && os::read_file(path, bytes) && bytes.len == size;
}

fn get(base: const u8[:], id: const u8[:], item: Profile&) -> bool {
    if !profile_policy::path_fits(base.len, id.len > 0) { return false; }
    if id.len == 0 { item = Profile { name: "Default", .. }; return true; }
    if !profile_policy::slot_valid(id) || stat_kind(str(base, "/profiles"), false) != 2 { return false; }
    let dir = str(base, "/profiles/", id);
    var name: u8[>..] = [];
    if stat_kind(dir, false) != 2 || !read_small(str(dir, "/name"), 80, name) ||
       !profile_policy::valid_name(name[..]) { return false; }
    item = Profile { .. };
    item.id.append(id);
    item.name.append(name[..]);
    return true;
}

fn enumerate(base: const u8[:], out: Profile[>..]&) -> bool {
    out.clear();
    var item = Profile { .. };
    if !get(base, "", item) { return false; }
    out.push(item);
    let dir = str(base, "/profiles");
    if stat_kind(dir, false) == 0 { return true; }
    var entries: os::DirEntry[>..] = [];
    if stat_kind(dir, false) != 2 || !os::read_dir(dir, entries) { return false; }
    for i in entries.len {
        if entries[i].kind != 2 || !get(base, entries[i].name[..], item) { continue; }
        if out.len > profile_policy::LIMIT { return false; }
        var j = out.len;
        out.push(item);
        while j > 1 && local_fs::ci_cmp_slice(item.name[..], out[j - 1].name[..]) < 0 {
            out[j] = out[j - 1];
            j -= 1;
        }
        out[j] = item;
    }
    return true;
}

fn write_name(base: const u8[:], id: const u8[:], name: const u8[:], saved: Profile&) -> bool {
    if !profile_policy::path_fits(base.len, true) || !profile_policy::valid_name(name) { return false; }
    var entries: Profile[>..] = [];
    if !enumerate(base, entries) { return false; }
    for i in entries.len {
        if entries[i].id[..] != id && local_fs::ci_cmp_slice(entries[i].name[..], name) == 0 { return false; }
    }
    var key: u8[..16] = "";
    let parent = str(base, "/profiles");
    if id.len == 0 {
        if !profile_policy::can_create(entries.len - 1, name.len, false) ||
           !os::make_dir_all(parent) || stat_kind(parent, false) != 2 { return false; }
        var bytes: u8[8] = [0; 8];
        if !random_bytes(bytes[..]) { return false; }
        let hex = "0123456789abcdef";
        for b in bytes {
            key.push(hex[b >> 4]);
            key.push(hex[b & 15]);
        }
        if !os_detail::make_dir_exclusive(str(parent, "/", key[..])) { return false; }
    } else {
        var old = Profile { .. };
        if !get(base, id, old) { return false; }
        key.append(id);
    }
    let file = str(parent, "/", key[..], "/name");
    return os::write_file_atomic(file, name) && get(base, key[..], saved) && saved.name[..] == name;
}

fn choose(base: const u8[:], id: const u8[:]) -> bool {
    var item = Profile { .. };
    if !get(base, id, item) { return false; }
    let parent = str(base, "/profiles");
    if !os::make_dir_all(parent) || stat_kind(parent, false) != 2 { return false; }
    let file = str(parent, "/current");
    let kind = stat_kind(file, false);
    if kind != 0 && kind != 1 { return false; }
    return os::write_file_atomic(file, if id.len == 0 { "default" } else { id });
}

fn selected(active: Profile&) -> bool {
    var base: u8[>..] = [];
    base_dir(base);
    if !get(base[..], "", active) { return false; }
    let dir = str(base[..], "/profiles");
    let current = str(dir, "/current");
    var id: u8[>..] = [];
    var valid = true;
    if stat_kind(dir, false) != 0 && (stat_kind(dir, false) != 2 ||
       (stat_kind(current, false) != 0 && (!read_small(current, 16, id) ||
        (id[..] != "default" && !get(base[..], id[..], active))))) { valid = false; }
    return valid;
}

// Pin a session before starting workers. A selection from another process
// must not redirect this session's backups, trust checks or extension host.
fn begin_session(active: Profile&) -> bool {
    let valid = selected(active);
    if !setenv("KSTUDIO_SESSION_PROFILE", active.id[..]) { return false; }
    return valid;
}

fn session_dir(out: u8[>..]&) -> bool {
    base_dir(out);
    var slot: u8[>..] = [];
    if !env("KSTUDIO_SESSION_PROFILE", slot) || slot.len == 0 { return profile_policy::path_fits(out.len, false); }
    var item = Profile { .. };
    if !get(out[..], slot[..], item) { out.clear(); return false; }
    out.append("/profiles/");
    out.append(slot[..]);
    return true;
}
