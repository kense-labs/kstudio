import std;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.workspace_roots;

fn main() {
    var st = app_controller::AppState { folder_open: true, .. };
    st.folder_path.append("/proj");
    assert(app_controller::add_workspace_root(st, "/proj"));
    var label: u8[>..] = [];
    app_controller::resource_label(st, "./src/模块.k", label);
    assert(label[..] == "src/模块.k");
    app_controller::resource_label(st, "/project/src/script.k", label);
    assert(label[..] == "/project/src/script.k");
    assert(app_controller::add_workspace_root(st, "/proj/core", "基础"));
    app_controller::resource_label(st, "./core/lib/main.k", label);
    assert(label[..] == "基础/lib/main.k");
    app_controller::resource_label(st, "/proj/main.k", label);
    assert(label[..] == "proj/main.k");
    assert(app_controller::add_workspace_root(st, "/other/core", "基础"));
    app_controller::resource_label(st, "/proj/core/lib/main.k", label);
    assert(label[..] == "/proj/core/lib/main.k");
    app_controller::resource_label(st, "/other/core/lib/main.k", label);
    assert(label[..] == "/other/core/lib/main.k");
    var long: u8[>..] = [];
    long.push('x');
    for _ in 48 { long.append("测"); }
    assert(app_controller::add_workspace_root(st, "/langs", long[..]));
    assert(st.workspace_roots[3].label.len == 127);
    long.append("/组件.k");
    var out: u8[..96] = "";
    app_controller::compact_label(long[..], out);
    assert(out.len <= 96 && starts_with(out[..], "x测测测测测测测…") && ends_with(out[..], "/组件.k"));
    assert(workspace_roots::label_tail_start(96, 96) == 0 && workspace_roots::label_tail_start(97, 96) == 28);
    assert(ide_state::editor_limit(true, false) == ide_state::LIMIT_NONE);
    assert(ide_state::editor_limit(true, true) == ide_state::LIMIT_LARGE);
    assert(ide_state::editor_limit(false, false) == ide_state::LIMIT_PARTIAL);
    assert(ide_state::editor_limit(false, true) == ide_state::LIMIT_PARTIAL);
    print("PASS labels honor nested roots, root boundaries, duplicate labels, UTF-8 tails and editor limit precedence\n");
}
