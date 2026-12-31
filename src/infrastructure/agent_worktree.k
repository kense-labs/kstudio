// KStudio Infrastructure Layer: Per-Session Git Worktree Isolation.
// Creates isolated git worktrees under `<data_dir>/worktrees/s_<id>` on branch `kstudio/s_<id>`
// so parallel Agent sessions never clobber the main working tree.

namespace agent_worktree;

import std;
import os;
import src.infrastructure.k_tools;
import src.infrastructure.git_ops;

fn create_session_worktree(
    repo_root: const u8[:],
    data_dir: const u8[:],
    session_id: i64,
    branch_out: u8[..64]&,
    wt_path_out: u8[..256]&,
    err_out: u8[>..]&,
) -> bool {
    branch_out.clear();
    wt_path_out.clear();
    err_out.clear();
    if repo_root.len == 0 || data_dir.len == 0 || session_id <= 0 {
        err_out.append("invalid worktree arguments");
        return false;
    }
    let wt_base = str(data_dir, "/worktrees");
    if !os::make_dir_all(wt_base) {
        err_out.append("failed to create worktrees directory");
        return false;
    }
    branch_out.append("kstudio/s");
    format(branch_out, session_id);
    wt_path_out.append(wt_base);
    wt_path_out.append("/s_");
    format(wt_path_out, session_id);
    if os::is_dir(wt_path_out[..]) {
        return true; // already provisioned
    }
    var rc: i32 = -1;
    let ok = git_ops::run_git(repo_root, "worktree", "add", "-b", branch_out[..], wt_path_out[..], err_out, rc);
    if ok && rc == 0 { return true; }
    // Branch may already exist from earlier attempt — try attaching existing branch
    let ok2 = git_ops::run_git(repo_root, "worktree", "add", wt_path_out[..], branch_out[..], "", err_out, rc);
    if ok2 && rc == 0 { return true; }
    wt_path_out.clear();
    branch_out.clear();
    return false;
}

fn remove_session_worktree(repo_root: const u8[:], wt_path: const u8[:], err_out: u8[>..]&) -> bool {
    err_out.clear();
    if repo_root.len == 0 || wt_path.len == 0 { return false; }
    var rc: i32 = -1;
    let ok = git_ops::run_git(repo_root, "worktree", "remove", "--force", wt_path, "", err_out, rc);
    return ok && rc == 0;
}
