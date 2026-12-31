import std;
import os;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.interfaces.theme;
import kstudio.src.domain.workspace_roots;
import kstudio.src.infrastructure.storage;

fn main() {
    var st = app_controller::AppState { .. };
    assert(app_controller::add_workspace_root(st, "/repo", "main", true));
    assert(app_controller::add_workspace_root(st, "/repo/packages", "packages", false));
    assert(!app_controller::add_workspace_root(st, "/repo", "duplicate", false));
    assert(st.workspace_roots.len == 2);
    assert(st.active_workspace_root == 1);
    assert(st.workspace_root_epoch == 1);
    assert(app_controller::workspace_request_root_id(st) == 2);
    assert(workspace_roots::active_root_for_path(st.workspace_roots[..], "/repo/packages/kstudio/main.k") == 1);
    assert(st.workspace_roots[0].trusted);
    assert(!st.workspace_roots[1].trusted);

    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-roots-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    var pws = kense_storage::PersistedWorkspace { .. };
    for i in st.workspace_roots.len { pws.workspace_roots.push(st.workspace_roots[i]); }
    assert(kense_storage::save_workspace_state(dir[..], pws));
    var loaded = kense_storage::PersistedWorkspace { .. };
    assert(kense_storage::load_workspace_state(dir[..], loaded));
    assert(loaded.workspace_roots.len == 2);
    assert(loaded.workspace_roots[0].path[..] == "/repo");
    assert(loaded.workspace_roots[0].trusted);
    assert(loaded.workspace_roots[1].path[..] == "/repo/packages");
    assert(!loaded.workspace_roots[1].trusted);
    print("PASS AppState and workspace_state persist compatible multi-root workspace identity and trust\n");
}
