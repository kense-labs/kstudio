// Pure IDE policy: startup, persisted profiles, workspace entry and drag-drop
// all converge on the Rust-compatible code editor surface.
import std;
import os;
import kstudio from "..";
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.application.app_controller;
import kstudio.src.domain.named_layouts;

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-ide-only-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };

    var prefs = kense_storage::DesktopPrefs { .. };
    prefs.mode = kense_workspace::MODE_AGENTS;
    assert(kense_storage::save_prefs(dir[..], prefs));
    var loaded = kense_storage::DesktopPrefs { .. };
    var oversized: u8[>..] = [];
    assert(kense_storage::load_prefs_with_icon_id(dir[..], loaded, oversized));
    assert(loaded.mode == kense_workspace::MODE_IDE);
    assert(kense_workspace::normalize_workspace_mode(kense_workspace::MODE_AGENTS) == kense_workspace::MODE_IDE);
    assert(kense_workspace::normalize_workspace_mode(99) == kense_workspace::MODE_IDE);
    assert(app_controller::normalize_ide_input(app_controller::INPUT_AGENTS_PROMPT) == app_controller::INPUT_NONE);
    assert(app_controller::normalize_ide_input(app_controller::INPUT_IDE_PROMPT) == app_controller::INPUT_NONE);
    assert(app_controller::normalize_ide_input(app_controller::INPUT_EDITOR) == app_controller::INPUT_EDITOR);

    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, false);
    assert(st.mode == kense_workspace::MODE_IDE);
    assert(st.automations.len == 0 && st.wiki_docs.len == 0 && st.wiki_sel_idx == -1);
    assert(st.installed_harnesses == 0);
    app_controller::enter_workspace(st);
    assert(st.entered_workspace && st.mode == kense_workspace::MODE_IDE);

    var legacy_layout = named_layouts::NamedLayout { mode: kense_workspace::MODE_AGENTS, .. };
    legacy_layout.name.append("legacy");
    st.named_layouts.push(legacy_layout);
    assert(app_controller::apply_named_layout(st, "legacy"));
    assert(st.mode == kense_workspace::MODE_IDE);

    let file = str(dir[..], "/main.k");
    assert(os::write_file_atomic(file, "fn main() {}\n"));
    st.installed_harnesses = 7;
    assert(app_controller::open_folder_path(st, dir[..], 100, true));
    assert(st.automations.len == 0 && st.wiki_docs.len == 0 && st.wiki_sel_idx == -1);
    assert(st.installed_harnesses == 0);
    st.mode = kense_workspace::MODE_AGENTS;
    st.agents_prompt.clear();
    app_controller::handle_dropped_file(st, file, 100);
    assert(st.mode == kense_workspace::MODE_IDE);
    assert(st.active_input == app_controller::INPUT_EDITOR);
    assert(st.active_file_idx >= 0 && st.open_files[st.active_file_idx].name[..] == "main.k");
    assert(st.agents_prompt.len == 0);
    print("PASS pure IDE mode policy for profile restore, startup, workspace entry and drag-drop\n");
}
