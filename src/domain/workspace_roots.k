// Pure domain contracts for multi-root workspaces.
// The application layer can persist and render these roots without coupling
// the editor to a single folder path.
namespace workspace_roots;

import std;

const MAX_WORKSPACE_ROOTS: i64 = 16;
const MAX_ROOT_PATH_BYTES: i64 = 512;
const MAX_ROOT_EPOCH: i64 = 9223372036854775806;

struct WorkspaceRoot {
    path: u8[..512] = "",
    label: u8[..128] = "",
    trusted: bool = false,
}

fn next_root_epoch(previous: i64) -> i64
    requires valid: previous >= 0 && previous <= MAX_ROOT_EPOCH
    ensures positive: result > 0
    ensures monotone: result > previous || previous == MAX_ROOT_EPOCH
    ensures wrapped: previous < MAX_ROOT_EPOCH || result == 1
{
    if previous >= MAX_ROOT_EPOCH { return 1; }
    return previous + 1;
}

fn response_identity_current(expected_id: i64, expected_epoch: i64, response_id: i64, response_epoch: i64) -> bool
    requires expected_id_nonnegative: expected_id >= 0
    requires expected_epoch_positive: expected_epoch > 0
    requires response_id_nonnegative: response_id >= 0
    requires response_epoch_nonnegative: response_epoch >= 0
    ensures exact: result == ((response_id == 0 || response_id == expected_id) &&
        (response_epoch == 0 || response_epoch == expected_epoch))
{
    return (response_id == 0 || response_id == expected_id) &&
        (response_epoch == 0 || response_epoch == expected_epoch);
}

fn root_path_fits(path: const u8[:]) -> bool
    ensures exact: result == (path.len > 0 && path.len <= MAX_ROOT_PATH_BYTES)
{
    return path.len > 0 && path.len <= MAX_ROOT_PATH_BYTES;
}

fn can_add_root_shape(count: i64, path_len: i64) -> bool
    requires bounded_count: count >= 0 && count <= MAX_WORKSPACE_ROOTS
    requires bounded_path: path_len >= 0 && path_len <= MAX_ROOT_PATH_BYTES
    ensures exact: result == (count < MAX_WORKSPACE_ROOTS && path_len > 0)
{
    return count < MAX_WORKSPACE_ROOTS && path_len > 0;
}

fn can_add_root(roots: const WorkspaceRoot[:], path: const u8[:]) -> bool {
    if !can_add_root_shape(roots.len, path.len) { return false; }
    for i in roots.len {
        if roots[i].path[..] == path { return false; }
    }
    return true;
}

fn root_contains_path(root: const u8[:], path: const u8[:]) -> bool
{
    return path == root || (path.len > root.len && path[0..root.len] == root && path[root.len] == '/');
}

fn add_root(roots: WorkspaceRoot[>..]&, path: const u8[:], label: const u8[:], trusted: bool) -> bool {
    if !can_add_root(roots[..], path) { return false; }
    var root = WorkspaceRoot { trusted: trusted, .. };
    root.path.append(path);
    var n = if label.len > 128 { 128 } else { label.len };
    while n > 0 && n < label.len && (label[n] & 0xC0) == 0x80 { n -= 1; }
    if n > 0 { root.label.append(label[0..n]); }
    roots.push(root);
    return true;
}

fn root_index(roots: const WorkspaceRoot[:], path: const u8[:]) -> i64 {
    for i in roots.len {
        if roots[i].path[..] == path { return i; }
    }
    return -1;
}

fn active_root_for_path(roots: const WorkspaceRoot[:], path: const u8[:]) -> i64 {
    var best: i64 = -1;
    var best_len: i64 = -1;
    for i in roots.len {
        let root = roots[i].path[..];
        if root.len > 0 && root_contains_path(root, path) {
            if root.len > best_len { best = i; best_len = root.len; }
        }
    }
    return best;
}

fn root_relative_path(root: const u8[:], path: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if root.len == 0 || path.len == 0 || root.len > MAX_ROOT_PATH_BYTES || path.len > 4096 { return false; }
    if path == root { return true; }
    if !root_contains_path(root, path) { return false; }
    out.append(path[root.len + 1..path.len]);
    return true;
}

// A compact display label reserves the last bytes for the filename and
// extension. Only labels may be abbreviated, never the path used for I/O.
fn label_tail_start(length: i64, capacity: i64) -> i64
    requires length_ok: length >= 0
    requires limit: capacity >= 32 && capacity <= 512
    ensures fits: (length <= capacity) == (result == 0)
    ensures bounded: result >= 0 && result <= length
    ensures suffix: length <= capacity || length - result == capacity - 27
{
    if length <= capacity { return 0; }
    return length - (capacity - 27);
}

fn show_root_label(count: i64, named: bool, matched: bool) -> bool
    ensures exact: result == (matched && (count > 1 || named))
{
    return matched && (count > 1 || named);
}
