import std;
import kstudio from "..";
import kstudio.src.domain.workspace_roots;

fn main() {
    assert(workspace_roots::next_root_epoch(1) == 2);
    assert(workspace_roots::next_root_epoch(workspace_roots::MAX_ROOT_EPOCH) == 1);
    assert(workspace_roots::response_identity_current(2, 7, 2, 7));
    assert(workspace_roots::response_identity_current(2, 7, 0, 0));
    assert(!workspace_roots::response_identity_current(2, 7, 1, 7));
    assert(!workspace_roots::response_identity_current(2, 7, 2, 6));
    var roots: workspace_roots::WorkspaceRoot[>..] = [];
    assert(workspace_roots::root_path_fits("/repo"));
    assert(!workspace_roots::root_path_fits(""));
    assert(workspace_roots::add_root(roots, "/repo", "main", true));
    assert(workspace_roots::add_root(roots, "/repo/packages", "packages", false));
    assert(!workspace_roots::add_root(roots, "/repo", "duplicate", false));
    assert(roots.len == 2);
    assert(workspace_roots::root_index(roots[..], "/repo/packages") == 1);
    assert(workspace_roots::root_index(roots[..], "/missing") == -1);
    assert(workspace_roots::active_root_for_path(roots[..], "/repo/packages/kstudio/main.k") == 1);
    assert(workspace_roots::active_root_for_path(roots[..], "/repo/docs/readme.md") == 0);
    assert(workspace_roots::active_root_for_path(roots[..], "/repo-other/file") == -1);
    var rel: u8[>..] = [];
    assert(workspace_roots::root_relative_path("/repo/packages", "/repo/packages/kstudio/main.k", rel));
    assert(rel[..] == "kstudio/main.k");
    assert(workspace_roots::root_relative_path("/repo/packages", "/repo/packages", rel));
    assert(rel.len == 0);
    assert(!workspace_roots::root_relative_path("/repo/packages", "/repo/packages2/file", rel));
    assert(!workspace_roots::root_relative_path("", "/repo/file", rel));
    assert(workspace_roots::root_contains_path("/repo", "/repo"));
    assert(workspace_roots::root_contains_path("/repo", "/repo/file"));
    assert(!workspace_roots::root_contains_path("/repo", "/repo-other/file"));
    var long_path: u8[>..] = [];
    for _ in 513 { long_path.push('x'); }
    assert(!workspace_roots::root_path_fits(long_path[..]));
    print("PASS multi-root workspace identity, longest-root selection and relative paths\n");
}
