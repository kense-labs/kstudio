// Kense Infrastructure Layer: Local Filesystem & Git Workspace Adapter.
// Reads real directories, files, and `.git/HEAD` for the IDE code editor.

namespace local_fs;

import std;
import os;
import path;
import ffi;
import src.domain.workspace;

const MAX_EDITOR_LINES: i64 = 4000;
const MAX_LINE_BYTES:   i64 = 240;

struct CodeLine {
    text: u8[..240] = "",
}

fn copy_128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 128 { 128 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn copy_256(dst: u8[..256]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 256 { 256 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn copy_512(dst: u8[..512]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 512 { 512 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

var g_gitignore_rules: u8[..64][>..] = [];

fn load_root_gitignore(root_path: const u8[:]) {
    g_gitignore_rules.clear();
    if root_path.len == 0 { return; }
    var gp: u8[>..] = [];
    path::join(root_path, ".gitignore", gp);
    var raw: u8[>..] = [];
    if !os::read_file(gp[..], raw) || raw.len == 0 { return; }
    var pos: i64 = 0;
    while pos < raw.len && g_gitignore_rules.len < 96 {
        var end = pos;
        while end < raw.len && raw[end] != '\n' { end += 1; }
        let line = trim(raw[pos..end]);
        pos = end + 1;
        if line.len == 0 || line[0] == '#' || line[0] == '!' { continue; }
        var s: i64 = 0;
        var e = line.len;
        if s < e && line[s] == '/' { s += 1; }
        if e > s && line[e - 1] == '/' { e -= 1; }
        if e > s && (e - s) <= 64 {
            var pat: u8[..64] = "";
            pat.append(line[s..e]);
            g_gitignore_rules.push(pat);
        }
    }
}

fn is_ignored_name(name: const u8[:]) -> bool {
    if name.len == 0 { return true; }
    if name == ".git" || name == ".build" || name == ".dev" || name == ".kact" ||
       name == "node_modules" || name == "target" || name == ".DS_Store" ||
       name == "__pycache__" || name == "build" {
        return true;
    }
    for i in g_gitignore_rules.len {
        let pat = g_gitignore_rules[i][..];
        if pat.len == 0 { continue; }
        if pat == name { return true; }
        if pat.len >= 2 && pat[0] == '*' && ends_with(name, pat[1..pat.len]) { return true; }
    }
    return false;
}

fn folder_basename(p: const u8[:], out: u8[..128]&) {
    out.clear();
    var end = p.len;
    while end > 1 && (p[end - 1] == '/' || p[end - 1] == '\\') { end -= 1; }
    var start = end;
    while start > 0 && p[start - 1] != '/' && p[start - 1] != '\\' { start -= 1; }
    if end > start {
        copy_128(out, p[start..end]);
    } else {
        copy_128(out, p);
    }
}

fn ci_cmp_slice(a: const u8[:], b: const u8[:]) -> i32 {
    let lim = if a.len < b.len { a.len } else { b.len };
    for i in lim {
        let ca = if a[i] >= 'A' && a[i] <= 'Z' { a[i] + 32 } else { a[i] };
        let cb = if b[i] >= 'A' && b[i] <= 'Z' { b[i] + 32 } else { b[i] };
        if ca < cb { return -1; }
        if ca > cb { return 1; }
    }
    if a.len < b.len { return -1; }
    if a.len > b.len { return 1; }
    return 0;
}

// Never operate on a truncated path. FileEntry and the editor both store 512 bytes.
fn entry_path_fits(size: i64) -> bool
    ensures exact: result == (size > 0 && size <= 512)
    ensures reject_truncated: size <= 512 || !result
{
    return size > 0 && size <= 512;
}

fn can_insert_children(count: i64, parent: i64, children: i64) -> bool
    requires valid: count >= 0 && children >= 0
    ensures parent_exists: !result || (parent >= 0 && parent < count)
    ensures room: !result || children <= 9223372036854775807 - count
    ensures exact: result == (parent >= 0 && parent < count && children <= 9223372036854775807 - count)
{
    return parent >= 0 && parent < count && children <= 9223372036854775807 - count;
}

fn entry_before(a: const os::DirEntry&, b: const os::DirEntry&) -> bool {
    if (a.kind == 2) != (b.kind == 2) { return a.kind == 2; }
    let cmp = ci_cmp_slice(a.name[..], b.name[..]);
    if cmp != 0 { return cmp < 0; }
    let limit = if a.name.len < b.name.len { a.name.len } else { b.name.len };
    for i in limit {
        if a.name[i] != b.name[i] { return a.name[i] < b.name[i]; }
    }
    return a.name.len < b.name.len;
}

// Compare names and entry types independent of filesystem enumeration order.
// A same-second rename can leave both mtime and directory size unchanged.
fn listing_signature(items: const os::DirEntry[:]) -> u64 {
    var sig = hash(items.len);
    for i in items.len {
        sig ^= hash_combine(hash(items[i].name[..]), hash(items[i].kind));
    }
    return sig;
}

fn prefetch_fits(visible: i64, room: i64) -> bool
    requires count: visible >= 0
    ensures manual: room >= 0 || result
    ensures bounded: !result || room < 0 || visible <= room
    ensures exact: result == (room < 0 || visible <= room)
{
    return room < 0 || visible <= room;
}

// Read one complete directory. A collapsed child never consumes a sibling's space.
// Typed enumeration avoids stat calls for every row and does not recurse into links.
fn list_dir_level(dir_path: const u8[:], rel_prefix: const u8[:], depth: i32,
                  out: kense_workspace::FileEntry[>..]&, signature: u64&, prefetch_room: i64 = -1) -> bool {
    var items: os::DirEntry[>..] = [];
    if !os::read_dir(dir_path, items) { return false; }
    if depth == 0 { load_root_gitignore(dir_path); }
    let sig = listing_signature(items[..]);
    var kept: i64 = 0;
    for i in items.len {
        if is_ignored_name(items[i].name[..]) { continue; }
        if kept != i { items[kept] = items[i]; }
        kept += 1;
        if !prefetch_fits(kept, prefetch_room) { return false; }
    }
    signature = sig;
    items.resize(kept);
    sort(items[..]) { a, b => entry_before(a, b) };
    var full: u8[>..] = [];
    for i in items.len {
        let name = items[i].name[..];
        full.clear();
        full.append(dir_path);
        if full.len > 0 && full[full.len - 1] != '/' { full.push('/'); }
        full.append(name);
        var entry = kense_workspace::FileEntry { is_dir: items[i].kind == 2, depth: depth, .. };
        entry.name.append(name);
        if entry_path_fits(full.len) {
            entry.full_path.append(full[..]);
            if rel_prefix.len > 0 {
                entry.rel_path.append(rel_prefix);
                entry.rel_path.push('/');
            }
            entry.rel_path.append(name);
        }
        out.push(entry);
    }
    return true;
}

fn restore_expanded(previous: const kense_workspace::FileEntry[:], next: kense_workspace::FileEntry[>..]&) -> bool {
    var start: i64 = 0;
    var complete = true;
    for old in previous.len {
        if !previous[old].is_dir || !previous[old].expanded { continue; }
        for i in start..next.len {
            if next[i].is_dir && next[i].full_path[..] == previous[old].full_path[..] {
                let parent = next[i];
                var children: kense_workspace::FileEntry[>..] = [];
                var signature: u64 = 0;
                if parent.full_path.len == 0 || stat_kind(parent.full_path[..], false) != 2 ||
                   !list_dir_level(parent.full_path[..], parent.rel_path[..], parent.depth + 1, children, signature) ||
                   !splice_children(next, i, i + 1, children[..], signature) { complete = false; }
                start = i + 1;
                break;
            }
        }
    }
    return complete;
}

fn load_workspace_tree(root_path: const u8[:], out: kense_workspace::FileEntry[>..]&) -> bool {
    var sig: u64 = 0;
    var complete = true;
    return load_tree_snapshot(root_path, out, sig, complete);
}

fn load_tree_snapshot(root_path: const u8[:], out: kense_workspace::FileEntry[>..]&, signature: u64&, complete: bool&) -> bool {
    if root_path.len == 0 || !os::is_dir(root_path) { return false; }
    var next: kense_workspace::FileEntry[>..] = [];
    if !list_dir_level(root_path, "", 0, next, signature) { return false; }
    complete = true;
    if out.len > 0 {
        var first: u8[>..] = [];
        path::join(root_path, out[0].name[..], first);
        if first[..] == out[0].full_path[..] { complete = restore_expanded(out[..], next); }
    }
    out.clear();
    out.append(next[..]);
    return true;
}

fn read_code_lines(full_path: const u8[:], out: CodeLine[>..]&) -> i64 {
    out.clear();
    var raw: u8[>..] = [];
    if !read_file(full_path, raw) { return 0; }
    var total_lines: i64 = 0;
    var pos: i64 = 0;
    while pos < raw.len {
        var end = pos;
        while end < raw.len && raw[end] != '\n' { end += 1; }
        var line_end = end;
        if line_end > pos && raw[line_end - 1] == '\r' { line_end -= 1; }
        total_lines += 1;
        if out.len < MAX_EDITOR_LINES {
            var ln = CodeLine { .. };
            var i = pos;
            while i < line_end && ln.text.len < MAX_LINE_BYTES - 4 {
                let c = raw[i];
                if c == '\t' {
                    ln.text.append("    ");
                } else if c >= 32 || c >= 128 {
                    ln.text.push(c);
                }
                i += 1;
            }
            out.push(ln);
        }
        pos = end + 1;
    }
    return total_lines;
}

// Use the platform's no-replace primitive. Testing existence and then calling
// os::rename_file would still overwrite an entry created between those steps.
const RENAME_EXCL: u32 = 4;
extern ptr fn call_rename_exclusive(fp: u64, source: u64, target: u64, flags: u32) -> i32;

// Darwin getattrlist packs the requested attributes in bit order at 4-byte
// alignment. Capture device, type, birth time, change time and 64-bit file ID
// together. A path can refer to a different object while a dialog is open.
const IDENTITY_BYTES: i64 = 52;
struct EntryIdentity {
    data: u8[..52] = "",
}
extern ptr fn call_getattrlist(fp: u64, path: u64, attrs: u64, output: u64, size: u64, options: u64) -> i32;

fn entry_identity(path: const u8[:], follow_root: bool = false) -> EntryIdentity {
    var result_id = EntryIdentity { .. };
    if !entry_path_fits(path.len) { return result_id; }
    for b in path { if b == 0 { return result_id; } }
    let lib = ffi::dlopen("/usr/lib/libSystem.B.dylib");
    if lib == 0 { return result_id; }
    defer ffi::dlclose(lib);
    let get_attrs = ffi::dlsym(lib, "getattrlist");
    if get_attrs == 0 { return result_id; }
    var name: u8[>..] = [];
    name.append(path); name.push(0);
    var attrs: u8[24] = [0; 24];
    attrs[0] = 5; // ATTR_BIT_MAP_COUNT
    attrs[4] = 10; attrs[5] = 10; attrs[7] = 2; // commonattr = 0x02000a0a
    var raw: u8[64] = [0; 64];
    let options: u64 = if follow_root { 0 } else { 1 }; // FSOPT_NOFOLLOW
    if call_getattrlist(get_attrs, ffi::slice_ptr(name[..]), ffi::slice_ptr(attrs[..]),
                        ffi::slice_ptr(raw[..]), 64, options) != 0 { return result_id; }
    if raw[0] == 52 && raw[1] == 0 && raw[2] == 0 && raw[3] == 0 {
        result_id.data.append(raw[0..IDENTITY_BYTES]);
    }
    return result_id;
}

fn identity_matches(saved: i64, current: i64, same_object: bool, parent_only: bool, same_change: bool) -> bool
    ensures available: !result || (saved == IDENTITY_BYTES && current == IDENTITY_BYTES)
    ensures same: !result || same_object
    ensures unchanged: !result || parent_only || same_change
    ensures accept: !(saved == IDENTITY_BYTES && current == IDENTITY_BYTES && same_object && (parent_only || same_change)) || result
{
    return saved == IDENTITY_BYTES && current == IDENTITY_BYTES && same_object && (parent_only || same_change);
}

fn entry_matches(saved: const EntryIdentity&, path: const u8[:], parent_only: bool = false,
                 follow_root: bool = false) -> bool {
    let current = entry_identity(path, follow_root);
    if saved.data.len != IDENTITY_BYTES || current.data.len != IDENTITY_BYTES { return false; }
    // New siblings may change a creation parent's ctime without replacing it.
    return identity_matches(saved.data.len, current.data.len,
        saved.data[0..28] == current.data[0..28] && saved.data[44..] == current.data[44..],
        parent_only, saved.data[28..44] == current.data[28..44]);
}

fn move_exclusive(source: const u8[:], target: const u8[:]) -> bool {
    if source.len == 0 || target.len == 0 || source == target { return false; }
    for c in source { if c == 0 { return false; } }
    for c in target { if c == 0 { return false; } }
    let lib = ffi::dlopen("/usr/lib/libSystem.B.dylib");
    if lib == 0 { return false; }
    defer ffi::dlclose(lib);
    let rename = ffi::dlsym(lib, "renamex_np");
    if rename == 0 { return false; }
    var from_c: u8[>..] = [];
    var to_c: u8[>..] = [];
    from_c.append(source); from_c.push(0);
    to_c.append(target); to_c.push(0);
    return call_rename_exclusive(rename, ffi::slice_ptr(from_c[..]), ffi::slice_ptr(to_c[..]), RENAME_EXCL) == 0;
}

// A renamed directory can fit FileEntry while one of its open descendants
// no longer fits OpenFile. Check the complete projected path before moving.
fn relocated_path_fits(old_size: i64, new_size: i64, path_size: i64) -> bool
    ensures source: !result || (old_size > 0 && old_size <= path_size && path_size <= 512)
    ensures target: !result || (new_size > 0 && new_size <= 512 && path_size - old_size <= 512 - new_size)
    ensures complete: !(old_size > 0 && old_size <= path_size && path_size <= 512 && new_size > 0 && new_size <= 512 && path_size - old_size <= 512 - new_size) || result
{
    if old_size <= 0 || old_size > path_size || path_size > 512 || new_size <= 0 || new_size > 512 { return false; }
    return path_size - old_size <= 512 - new_size;
}

fn valid_leaf(name: const u8[:]) -> bool {
    if name.len == 0 || name.len > 255 || name == "." || name == ".." { return false; }
    for c in name { if c == '/' || c == '\\' || c == 0 || c == '\n' || c == '\r' { return false; } }
    return true;
}

fn child_parent_valid(root: const u8[:], parent: const u8[:]) -> bool {
    if !entry_path_fits(root.len) || !entry_path_fits(parent.len) || !starts_with(parent, root) { return false; }
    if !os::is_dir(root) { return false; }
    if root == parent { return true; }
    var off = root.len;
    if root[root.len - 1] != '/' {
        if parent[off] != '/' { return false; }
        off += 1;
    }
    var start = off;
    for i in off..parent.len {
        if parent[i] == '/' {
            if !valid_leaf(parent[start..i]) || stat_kind(parent[..i], false) != 2 { return false; }
            start = i + 1;
        }
    }
    return valid_leaf(parent[start..]) && stat_kind(parent, false) == 2;
}

fn accepts_workspace_selection(kind: i32, saving: bool, size_bytes: i64) -> bool
    ensures fits: !result || (size_bytes > 0 && size_bytes <= 512)
    ensures new_only: !saving || !result || kind == 0
    ensures existing: saving || !result || kind == 1 || (kind == 2 && size_bytes <= 256)
    ensures save: !saving || kind != 0 || size_bytes <= 0 || size_bytes > 512 || result
    ensures file: saving || kind != 1 || size_bytes <= 0 || size_bytes > 512 || result
    ensures folder: saving || kind != 2 || size_bytes <= 0 || size_bytes > 256 || result
{
    if size_bytes <= 0 || size_bytes > 512 { return false; }
    if saving { return kind == 0; }
    return kind == 1 || (kind == 2 && size_bytes <= 256);
}

fn workspace_selection(root: const u8[:], relative: const u8[:], saving: bool, out: u8[>..]&) -> bool {
    out.clear();
    if !entry_path_fits(root.len) || stat_kind(root, false) != 2 || relative.len > 512 { return false; }
    if !saving && (relative.len == 0 || relative == ".") {
        if !accepts_workspace_selection(2, false, root.len) { return false; }
        out.append(root);
        return true;
    }
    if relative.len == 0 || relative[0] == '/' || path::has_drive(relative) { return false; }
    var start: i64 = 0;
    for i in relative.len {
        if relative[i] == '/' { start = i + 1; }
    }
    let leaf = relative[start..];
    if !valid_leaf(leaf) || leaf.len > 128 { return false; }
    let slash = if root[root.len - 1] == '/' { "" } else { "/" };
    let selected = str(root, slash, relative);
    var parent: u8[..512] = "";
    if !selected_parent(root, selected, false, parent) { return false; }
    if !accepts_workspace_selection(stat_kind(selected, false), saving, selected.len) { return false; }
    out.append(selected);
    return true;
}

fn selected_parent(root: const u8[:], selected: const u8[:], directory: bool, out: u8[..512]&) -> bool {
    out.clear();
    if !entry_path_fits(selected.len) || selected.len <= root.len || !starts_with(selected, root) { return false; }
    var end = selected.len;
    if !directory {
        while end > root.len && selected[end - 1] != '/' { end -= 1; }
        if end == 0 || selected[end - 1] != '/' { return false; }
        if end > root.len { end -= 1; }
    }
    if !child_parent_valid(root, selected[..end]) { return false; }
    out.append(selected[..end]);
    return true;
}

fn creation_path_fits(root_size: i64, child_size: i64, separator: i64) -> bool
    requires slash: separator == 0 || separator == 1
    ensures nonempty: !result || (root_size > 0 && child_size > 0)
    ensures bounded: !result || root_size + separator + child_size <= 512
    ensures complete: !(root_size > 0 && root_size <= 512 && child_size > 0 && child_size <= 512 && root_size + separator + child_size <= 512) || result
{
    if root_size <= 0 || root_size > 512 || child_size <= 0 || child_size > 512 { return false; }
    return root_size + separator + child_size <= 512;
}

// Validate all components before creating any intermediate folders. In
// particular, an overlong path or an existing symlink must never redirect a
// new file into another folder. Only the selected root itself may be an alias.
fn prepare_new_entry(root: const u8[:], rel_name: const u8[:], full: u8[>..]&) -> bool {
    full.clear();
    let clean = trim(rel_name);
    if !entry_path_fits(root.len) || !entry_path_fits(clean.len) || !os::is_dir(root) { return false; }
    var start: i64 = 0;
    for i in clean.len {
        if clean[i] == '/' {
            if !valid_leaf(clean[start..i]) { return false; }
            start = i + 1;
        }
    }
    if !valid_leaf(clean[start..]) { return false; }
    let separator: i64 = if root[root.len - 1] == '/' { 0 } else { 1 };
    if !creation_path_fits(root.len, clean.len, separator) || path::has_drive(clean) { return false; }
    full.append(root);
    if separator == 1 { full.push('/'); }
    full.append(clean);
    if stat_kind(full[..], false) != 0 { return false; }
    for i in root.len..full.len {
        if full[i] != '/' || i == root.len { continue; }
        let kind = stat_kind(full[..i], false);
        if kind == 0 {
            if !os::make_dir(full[..i]) { return false; }
        }
        if stat_kind(full[..i], false) != 2 { return false; }
    }
    return true;
}

fn copied_mode_matches(requested: i32, actual: i32) -> bool
    ensures rights: !result || (requested >= 0 && requested <= 511 && actual == requested)
    ensures exact: !(requested >= 0 && requested <= 511 && actual == requested) || result
{
    return requested >= 0 && requested <= 511 && actual == requested;
}

// Publish a complete staged file in one operation. link() fails if the
// destination appeared after validation, including a dangling symlink.
extern ptr fn link_staged_file(fp: u64, source: u64, destination: u64) -> i32;

fn publish_staged_file(source: const u8[:], destination: const u8[:]) -> bool {
    if source.len == 0 || !entry_path_fits(destination.len) { return false; }
    for byte in source { if byte == 0 { return false; } }
    for byte in destination { if byte == 0 { return false; } }
    // Resolve the existing libc symbol without redeclaring its const char*
    // parameters as integers in the standalone translation unit.
    var lib = ffi::dlopen("libc.so.6");
    if lib == 0 { lib = ffi::dlopen("/usr/lib/libSystem.B.dylib"); }
    if lib == 0 { return false; }
    defer ffi::dlclose(lib);
    let publish = ffi::dlsym(lib, "link");
    if publish == 0 { return false; }
    var staged: u8[>..] = [];
    var target: u8[>..] = [];
    staged.append(source); staged.push(0);
    target.append(destination); target.push(0);
    return link_staged_file(publish, ffi::slice_ptr(staged[..]), ffi::slice_ptr(target[..])) == 0;
}

// Stage in an exclusively-created sibling directory on the same volume, so
// both empty files and duplicates are published without replacing a name.
fn publish_new_file(target: const u8[:], content: const u8[:], mode: i32 = -1) -> bool {
    if !entry_path_fits(target.len) || stat_kind(target, false) != 0 { return false; }
    var slash = target.len - 1;
    while slash > 0 && target[slash] != '/' { slash -= 1; }
    if target[slash] != '/' { return false; }
    var random: u8[12] = [0; 12];
    if !random_bytes(random[..]) { return false; }
    let digits = "0123456789abcdef";
    var temp_dir: u8[>..] = [];
    temp_dir.append(target[..slash + 1]); temp_dir.append(".kstudio-create-");
    for b in random {
        temp_dir.push(digits[(b >> 4) as i64]);
        temp_dir.push(digits[(b & 15) as i64]);
    }
    if !os_detail::make_dir_exclusive(temp_dir[..]) { return false; }
    defer { let _ = os::delete_dir(temp_dir[..]); };
    let tmp = str(temp_dir[..], "/new");
    if !os::write_file_atomic(tmp, content) { return false; }
    if mode >= 0 {
        let actual = if mode <= 511 && chmod(tmp, mode) { stat_mode(tmp, false) } else { -1 };
        if actual < 0 || !copied_mode_matches(mode, actual & 4095) {
            let _ = os::delete_file(tmp);
            return false;
        }
    }
    if publish_staged_file(tmp, target) {
        let _ = os::delete_file(tmp);
        return true;
    }
    if move_exclusive(tmp, target) { return true; }
    let _ = os::delete_file(tmp);
    return false;
}

fn create_workspace_file(root_dir: const u8[:], rel_name: const u8[:], out_full: u8[>..]&) -> bool {
    out_full.clear();
    var target: u8[>..] = [];
    if !prepare_new_entry(root_dir, rel_name, target) || !publish_new_file(target[..], "") { return false; }
    out_full.append(target[..]);
    return true;
}

fn duplicate_workspace_entry(full_path: const u8[:], out_new_full: u8[>..]&) -> bool {
    out_new_full.clear();
    if full_path.len == 0 || stat_kind(full_path, false) != 1 { return false; }
    let source = entry_identity(full_path);
    let mode = stat_mode(full_path, false);
    if source.data.len == 0 || mode < 0 { return false; }
    var raw: u8[>..] = [];
    if !os::read_file(full_path, raw) || !entry_matches(source, full_path) { return false; }
    var dot = full_path.len - 1;
    var slash = full_path.len - 1;
    while slash > 0 && full_path[slash] != '/' { slash -= 1; }
    while dot > slash && full_path[dot] != '.' { dot -= 1; }
    if dot > slash + 1 {
        out_new_full.append(full_path[0..dot]);
        out_new_full.append("_copy");
        out_new_full.append(full_path[dot..full_path.len]);
    } else {
        out_new_full.append(full_path);
        out_new_full.append("_copy");
    }
    // Keep only ordinary rwx bits. Never propagate setuid, setgid or sticky.
    if publish_new_file(out_new_full[..], raw[..], mode & 511) { return true; }
    out_new_full.clear();
    return false;
}

fn reveal_in_finder(full_path: const u8[:]) -> bool {
    if full_path.len == 0 { return false; }
    var argv: u8[>..] = [];
    argv.append("/usr/bin/open"); argv.push(0);
    argv.append("-R"); argv.push(0);
    argv.append(full_path); argv.push(0);
    argv.push(0);
    let pid = proc_spawn_ex(argv[..], "", "", false, "", false, false);
    if pid >= 0 { proc_close(pid); return true; }
    return false;
}

fn create_workspace_dir(root_dir: const u8[:], rel_name: const u8[:]) -> bool {
    var full: u8[>..] = [];
    return prepare_new_entry(root_dir, rel_name, full) && os_detail::make_dir_exclusive(full[..]);
}

// Insert children immediately after the folder without displacing later siblings.
fn expand_dir_children(entries: kense_workspace::FileEntry[>..]&, dir_idx: i64, prefetch_room: i64 = -1) -> bool {
    if dir_idx < 0 || dir_idx >= entries.len || !entries[dir_idx].is_dir { return false; }
    let parent = entries[dir_idx];
    if parent.full_path.len == 0 || parent.depth < 0 || parent.depth >= 512 { return false; }
    if parent.expanded { return true; }
    // Cached rows can predate an external edit. Read first so failure leaves
    // the old subtree intact. Replace just this subtree, retaining its siblings.
    var stop = dir_idx + 1;
    while stop < entries.len && entries[stop].depth > parent.depth { stop += 1; }
    var kids: kense_workspace::FileEntry[>..] = [];
    var sig: u64 = 0;
    if stat_kind(parent.full_path[..], false) != 2 ||
       !list_dir_level(parent.full_path[..], parent.rel_path[..], parent.depth + 1, kids, sig, prefetch_room) {
        return false;
    }
    if stop > dir_idx + 1 && !restore_expanded(entries[dir_idx + 1..stop], kids) { return false; }
    return splice_children(entries, dir_idx, stop, kids[..], sig);
}

fn splice_children(entries: kense_workspace::FileEntry[>..]&, dir_idx: i64, stop: i64,
                   kids: const kense_workspace::FileEntry[:], sig: u64) -> bool {
    if !can_insert_children(entries.len, dir_idx, kids.len) || stop <= dir_idx || stop > entries.len { return false; }
    if stop > dir_idx + 1 {
        var tail = dir_idx + 1;
        for i in stop..entries.len { entries[tail] = entries[i]; tail += 1; }
        entries.resize(tail);
    }
    if kids.len > 0 {
        let old_len = entries.len;
        entries.append(kids[..]);
        var k = old_len - 1;
        while k > dir_idx {
            entries[k + kids.len] = entries[k];
            k -= 1;
        }
        for j in kids.len { entries[dir_idx + 1 + j] = kids[j]; }
    }
    entries[dir_idx].listing_signature = sig;
    entries[dir_idx].expanded = true;
    return true;
}

fn rename_target(full_path: const u8[:], new_name: const u8[:], out_new_full: u8[>..]&) -> bool {
    out_new_full.clear();
    let clean = trim(new_name);
    if !entry_path_fits(full_path.len) || !valid_leaf(clean) { return false; }
    var slash = full_path.len - 1;
    while slash > 0 && full_path[slash] != '/' { slash -= 1; }
    if full_path[slash] != '/' || !valid_leaf(full_path[slash + 1..]) || slash + 1 + clean.len > 512 { return false; }
    out_new_full.append(full_path[..slash + 1]);
    out_new_full.append(clean);
    return true;
}

fn rename_workspace_entry(full_path: const u8[:], new_name: const u8[:], out_new_full: u8[>..]&) -> bool {
    out_new_full.clear();
    var target: u8[>..] = [];
    if !rename_target(full_path, new_name, target) || !move_exclusive(full_path, target[..]) { return false; }
    out_new_full.append(target[..]);
    return true;
}

fn delete_workspace_entry(full_path: const u8[:], is_dir: bool) -> bool {
    if full_path.len == 0 { return false; }
    if is_dir { return os::remove_dir_all(full_path); }
    return os::delete_file(full_path);
}

fn read_git_branch(root_path: const u8[:], out: u8[..64]&) -> bool {
    out.clear();
    if root_path.len == 0 { return false; }
    var head_path: u8[>..] = [];
    path::join(root_path, ".git/HEAD", head_path);
    var raw: u8[>..] = [];
    if !read_file(head_path[..], raw) || raw.len == 0 { return false; }
    var end = raw.len;
    while end > 0 && (raw[end - 1] == '\n' || raw[end - 1] == '\r' || raw[end - 1] == ' ') {
        end -= 1;
    }
    let trimmed = raw[0..end];
    if starts_with(trimmed, "ref: refs/heads/") {
        let br = trimmed[16..trimmed.len];
        let n = if br.len > 64 { 64 } else { br.len };
        out.append(br[0..n]);
        return true;
    }
    if trimmed.len >= 7 {
        out.append(trimmed[0..7]);
        return true;
    }
    return false;
}
