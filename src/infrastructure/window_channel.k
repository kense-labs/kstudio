namespace window_channel;

import std;
import os;
import src.domain.resource_opener;
import src.domain.window_routing;
import src.domain.profile_policy;
import src.domain.workspace_roots;
import src.infrastructure.stdio_proc;
import src.infrastructure.user_profiles;

const NO_WINDOW: i32 = 0;
const ACCEPTED: i32 = 1;
const REFUSED: i32 = 2;
const UNCERTAIN: i32 = 3;

struct Inbox {
    dir: u8[..1024] = "",
    folder: u8[..256] = "",
    next_poll: i64 = 0,
}

fn unique_key(key: u8[..16]&) -> bool {
    var bytes: u8[8] = [0; 8];
    if !random_bytes(bytes[..]) { return false; }
    key.clear();
    let hex = "0123456789abcdef";
    for b in bytes {
        key.push(hex[b >> 4]);
        key.push(hex[b & 15]);
    }
    return true;
}

// Keep the channel out of projects, including the relative default data directory.
fn registry(out: u8[>..]&) -> bool {
    out.clear();
    if !env("HOME", out) || out.len < 2 || out[0] != '/' || out.len > 960 { return false; }
    out.append("/.kstudio-windows");
    if stat_kind(out[..], false) == 0 && os_detail::make_dir_exclusive(out[..]) {
        if !chmod(out[..], 448) { return false; }
    }
    return stat_kind(out[..], false) == 2 && stat_mode(out[..], false) == 448;
}

fn publish(box: Inbox&, folder: const u8[:]) -> bool
    requires bounded: folder.len <= 256
{
    if box.dir.len == 0 || folder.len > 256 { return false; }
    if box.folder[..] == folder { return true; }
    if !os::write_file_atomic(str(box.dir[..], "/folder"), folder) { return false; }
    box.folder.clear();
    box.folder.append(folder);
    return true;
}

fn stop(box: Inbox&) {
    if box.dir.len == 0 { return; }
    let dir = box.dir[..];
    let _ = os::delete_file(str(dir, "/profile"));
    let _ = os::delete_file(str(dir, "/folder"));
    let _ = os::delete_file(str(dir, "/pid"));
    let _ = os::delete_dir(dir);
    box.dir.clear();
    box.folder.clear();
}

fn start(box: Inbox&, profile: const u8[:], folder: const u8[:]) -> bool {
    var root: u8[>..] = [];
    var canonical: u8[>..] = [];
    var key: u8[..16] = "";
    if box.dir.len != 0 || profile.len == 0 || !registry(root) || !os::make_dir_all(profile) || !realpath(profile, canonical) ||
       canonical.len == 0 || canonical.len > 4096 || !unique_key(key) { return false; }
    let dir = str(root[..], "/", key[..]);
    if !os_detail::make_dir_exclusive(dir) { return false; }
    box.dir.append(dir);
    if !chmod(dir, 448) || !publish(box, folder) ||
       !os::write_file_atomic(str(dir, "/pid"), str(getpid())) ||
       !os::write_file_atomic(str(dir, "/profile"), canonical[..]) {
        stop(box);
        return false;
    }
    return true;
}

fn append_target(out: u8[>..]&, item: const resource_opener::LaunchTarget&, kind: u8) {
    out.push(kind);
    out.append(item.path[..]); out.push(0);
    out.append(str(item.line)); out.push(0);
    out.append(str(item.col)); out.push(0);
}

fn encode(plan: const resource_opener::LaunchPlan&, out: u8[>..]&) -> bool
    requires bounded: plan.files.len + plan.folders.len <= 1024
{
    out.clear();
    out.push('1');
    for i in plan.folders.len {
        append_target(out, plan.folders[i], 'd');
        if !window_routing::request_fits(out.len) { return false; }
    }
    for i in plan.files.len {
        append_target(out, plan.files[i], 'f');
        if !window_routing::request_fits(out.len) { return false; }
    }
    return !plan.rejected;
}

fn decode(bytes: const u8[:], plan: resource_opener::LaunchPlan&) -> bool
    requires bounded: bytes.len <= window_routing::MAX_REQUEST
{
    plan.files.clear();
    plan.folders.clear();
    plan.rejected = true;
    if !window_routing::request_fits(bytes.len) || bytes[0] != '1' { return false; }
    var i: i64 = 1;
    while i < bytes.len {
        let tag = bytes[i];
        i += 1;
        if tag != 'd' && tag != 'f' { return false; }
        let end = window_routing::field_end(bytes, i);
        if end == bytes.len || end == i || end - i > 512 || bytes[i] != '/' { return false; }
        let path = bytes[i..end];
        i = end + 1;
        let row_end = window_routing::field_end(bytes, i);
        if row_end == bytes.len { return false; }
        let line = resource_opener::position(bytes[i..row_end]);
        i = row_end + 1;
        let col_end = window_routing::field_end(bytes, i);
        if col_end == bytes.len { return false; }
        let col = resource_opener::position(bytes[i..col_end]);
        i = col_end + 1;
        let kind = stat_kind(path, true);
        if (tag == 'd') != (kind == 2) || col < 0 || (line == 0 && col != 0) ||
           !resource_opener::launch_target_valid(path.len, kind == 2, kind == 1, line) { return false; }
        var item = resource_opener::LaunchTarget { line: line, col: col, .. };
        item.path.append(path);
        if tag == 'd' { plan.folders.push(item); }
        else { plan.files.push(item); }
    }
    plan.rejected = false;
    return true;
}

fn matches_folder(plan: const resource_opener::LaunchPlan&, folder: const u8[:]) -> bool
    requires bounded: folder.len <= 256
{
    if folder.len == 0 { return false; }
    if plan.folders.len > 0 { return plan.folders[0].path[..] == folder; }
    return plan.files.len > 0 && workspace_roots::root_contains_path(folder, plan.files[0].path[..]);
}

fn find_window(profile: const u8[:], plan: const resource_opener::LaunchPlan&, mode: i32, out: u8[>..]&) -> bool {
    var root: u8[>..] = [];
    var canonical: u8[>..] = [];
    var entries: os::DirEntry[>..] = [];
    out.clear();
    if !realpath(profile, canonical) || !registry(root) || !os::read_dir(root[..], entries) { return false; }
    var best: i32 = 0;
    var latest: i64 = 0;
    for i in entries.len {
        if entries[i].kind != 2 || !profile_policy::slot_valid(entries[i].name[..]) { continue; }
        let dir = str(root[..], "/", entries[i].name[..]);
        var active: u8[>..] = [];
        var pid: u8[>..] = [];
        var folder: u8[>..] = [];
        if stat_kind(dir, false) != 2 || stat_mode(dir, false) != 448 ||
           !user_profiles::read_small(str(dir, "/profile"), 4096, active) || canonical[..] != active[..] ||
           !user_profiles::read_small(str(dir, "/pid"), 9, pid) { continue; }
        let owner = resource_opener::position(pid[..]);
        if owner <= 0 || owner == getpid() || !stdio_proc::process_exists(owner as! i32) { continue; }
        let _ = user_profiles::read_small(str(dir, "/folder"), 256, folder);
        let score = window_routing::route_score(mode, canonical[..] == active[..], matches_folder(plan, folder[..]));
        let updated = stat_mtime(str(dir, "/profile"), false);
        if score > best || (score == best && score > 0 && updated > latest) {
            best = score;
            latest = updated;
            out.clear();
            out.append(dir);
        }
    }
    return best > 0;
}

fn forward(profile: const u8[:], plan: const resource_opener::LaunchPlan&, mode: i32) -> i32 {
    if mode == window_routing::NEW || plan.rejected ||
       (mode == window_routing::AUTO && plan.folders.len == 0 && plan.files.len == 0) { return NO_WINDOW; }
    var dir: u8[>..] = [];
    if !find_window(profile, plan, mode, dir) { return NO_WINDOW; }
    var payload: u8[>..] = [];
    var key: u8[..16] = "";
    if !encode(plan, payload) || !unique_key(key) { return REFUSED; }
    let pending = str(dir[..], "/in-", key[..]);
    let reply = str(dir[..], "/out-", key[..]);
    if !os::write_file_atomic(pending, payload[..]) { return NO_WINDOW; }
    let start_ns = clock_ns();
    var status: u8[>..] = [];
    while clock_ns() - start_ns < 5000000000 {
        if user_profiles::read_small(reply, 8, status) {
            let _ = os::delete_file(reply);
            return if status[..] == "ok" { ACCEPTED } else { REFUSED };
        }
        stdio_proc::sleep_ms(25);
    }
    // Only an unclaimed request can be retried in a new process.
    if os::rename_file(pending, str(dir[..], "/cancel-", key[..])) {
        let _ = os::delete_file(str(dir[..], "/cancel-", key[..]));
        return NO_WINDOW;
    }
    return UNCERTAIN;
}

fn receive(box: Inbox&, plan: resource_opener::LaunchPlan&, key: u8[..16]&) -> bool {
    if box.dir.len == 0 { return false; }
    let now = clock_ns();
    if now < box.next_poll { return false; }
    box.next_poll = now + 125000000;
    var entries: os::DirEntry[>..] = [];
    if !os::read_dir(box.dir[..], entries) { return false; }
    for i in entries.len {
        let name = entries[i].name[..];
        if entries[i].kind != 1 || name.len != 19 || !starts_with(name, "in-") || !profile_policy::slot_valid(name[3..]) { continue; }
        let claimed = str(box.dir[..], "/busy-", name[3..]);
        if !os::rename_file(str(box.dir[..], "/", name), claimed) { continue; }
        var bytes: u8[>..] = [];
        plan.rejected = true;
        if user_profiles::read_small(claimed, window_routing::MAX_REQUEST, bytes) {
            let _ = decode(bytes[..], plan);
        }
        let _ = os::delete_file(claimed);
        key.clear();
        key.append(name[3..]);
        return true;
    }
    return false;
}

fn reply_to(box: const Inbox&, key: const u8[:], ok: bool) {
    if !profile_policy::slot_valid(key) || box.dir.len == 0 { return; }
    let _ = os::write_file_atomic(str(box.dir[..], "/out-", key), if ok { "ok" } else { "failed" });
}

