import std;
import os;
import kui;
import gfx;
import kgpui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.infrastructure.exthost_bridge;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_view;

var stamp: i64 = 100;

fn frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    stamp += 40;
    if ui.events.len > 0 { kui_ui::dispatch_events(ui); }
    kense_motion::begin_frame(stamp, true);
    ui.begin_frame(1600.0, 930.0, 1.0);
    app_controller::handle_keyboard(st, ui, stamp);
    let root = ide_view::render_ide(ui, st, stamp);
    kui_ui::finish_frame(ui, dl, root.idx);
    ui.clear_events();
}


fn click(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, id: u64) {
    let b = ui.bounds_of(id);
    assert(b.size.width > 0.0 && b.size.height > 0.0);
    let x = b.origin.x + b.size.width * 0.5;
    let y = b.origin.y + b.size.height * 0.5;
    assert(x > 0.0 && x < 1600.0 && y > 0.0 && y < 930.0);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    frame(ui, st, dl);
    frame(ui, st, dl);
}



fn key(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, name: const u8[:], palette: bool = false) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, shift: palette, meta: palette, .. }, name);
    frame(ui, st, dl);
}

fn rendered(dl: const kui_ui::DrawList&, label: const u8[:]) -> bool {
    for cmd in dl.texts { if dl.text_slice(cmd) == label { return true; } }
    return false;
}

fn chord(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, ctrl: true, alt: true, .. }, "K");
    frame(ui, st, dl);
}

fn command(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, by_mouse: bool) {
    key(ui, st, dl, "P", true);
    let value = "export keyboard";
    for i in value.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: value[i], .. }, "");
    }
    frame(ui, st, dl);
    if by_mouse { click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kense-quick-open-row"), 0)); }
    else { key(ui, st, dl, "Return"); }
    frame(ui, st, dl);
    assert(st.dialog_kind == ide_state::DIALOG_SHORTCUT_EXPORT && rendered(dl, "Export Keyboard Shortcuts"));
}

fn session(root: const u8[:], previous: bool) {
    var profile: u8[>..] = [];
    assert(env("KSTUDIO_DATA_DIR", profile) && profile.len > 0);
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, auto_update_disabled: true, .. };
    app_controller::init_app(st, false, false);
    assert(st.data_dir[..] == profile[..]);
    st.headless_mode = true;
    assert(app_controller::open_folder_path(st, root, stamp));
    app_controller::enter_workspace(st);
    app_controller::open_file_by_full_path(st, str(root, "/main.k"), "main.k");
    st.zh = false;
    st.settings_use_modal = true;
    st.active_input = app_controller::INPUT_EDITOR;
    st.headless_mode = false;
    frame(ui, st, dl);
    frame(ui, st, dl);
    let path = str(root, "/keybindings.json");
    let save = kui_ui::eid_hash("kstudio-export-save");
    let expected = "{\"version\":1,\"bindings\":[{\"cmd_id\":2,\"key\":\"Ctrl+Alt+K\"}]}\n";
    var raw: u8[>..] = [];
    if previous {
        assert(os::read_file(path, raw) && raw[..] == expected);
        assert(st.keybinding_overrides.len == 1 && !st.find_open);
        chord(ui, st, dl);
        assert(st.find_open && !st.quick_open_visible);
        key(ui, st, dl, "Escape");
        command(ui, st, dl, false);
        click(ui, st, dl, save);
        assert(st.export_replace && rendered(dl, "Replace existing file?"));
        assert(os::write_file_atomic(path, "changed elsewhere"));
        key(ui, st, dl, "Return");
        raw.clear();
        assert(os::read_file(path, raw) && raw[..] == "changed elsewhere");
        assert(st.export_problem.len > 0 && !st.export_replace);
        key(ui, st, dl, "Escape");
        command(ui, st, dl, false);
        key(ui, st, dl, "Return");
        key(ui, st, dl, "Escape");
        assert(!st.export_replace && st.dialog_kind == ide_state::DIALOG_SHORTCUT_EXPORT);
        key(ui, st, dl, "Return");
        click(ui, st, dl, kui_ui::eid_hash("kstudio-export-replace"));
        raw.clear();
        assert(os::read_file(path, raw) && raw[..] == expected);
        assert(st.dialog_kind == ide_state::DIALOG_NONE);
        print("PASS independent restart dispatch, changed target rejected, cancel replacement and explicit overwrite");
        return;
    }
    app_controller::open_keyboard_shortcuts(st);
    frame(ui, st, dl);
    frame(ui, st, dl);
    let rows = kui_ui::eid_hash("kense-set-kb-row");
    click(ui, st, dl, kui_ui::eid_index(rows, 0));
    assert(st.kb_recording_id == 0);
    chord(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_index(rows, 2));
    assert(st.kb_recording_id == 2);
    chord(ui, st, dl);
    assert(find(st.toast_text[..], "Shortcut conflict warning") >= 0);
    key(ui, st, dl, "Escape");
    assert(st.settings_mode == ide_state::SETTINGS_CLOSED);
    command(ui, st, dl, true);
    assert(st.export_path[..] == path);
    let browse = kui_ui::eid_hash("kstudio-export-browse");
    click(ui, st, dl, browse);
    assert(st.export_dir[..] == root && st.export_dirs.len == 7);
    click(ui, st, dl, kui_ui::eid_hash("kstudio-export-next"));
    assert(st.export_index == 5 && rendered(dl, "folder5"));
    key(ui, st, dl, "Down");
    key(ui, st, dl, "Right");
    assert(st.export_dir[..] == str(root, "/folder5") && st.export_dirs.len == 0);
    key(ui, st, dl, "Left");
    assert(st.export_dir[..] == root);
    click(ui, st, dl, kui_ui::eid_index(kui_ui::eid_hash("kstudio-export-dir"), 0));
    assert(st.export_dir[..] == str(root, "/child"));
    click(ui, st, dl, kui_ui::eid_hash("kstudio-export-use"));
    assert(st.export_path[..] == str(root, "/child/keybindings.json"));
    click(ui, st, dl, browse);
    click(ui, st, dl, kui_ui::eid_hash("kstudio-export-up"));
    key(ui, st, dl, "Escape");
    assert(st.export_path[..] == str(root, "/child/keybindings.json"));
    click(ui, st, dl, save);
    assert(os::read_file(str(root, "/child/keybindings.json"), raw) && raw[..] == expected);
    raw.clear();
    print("PASS folder pagination, keyboard traversal, mouse choice, cancellation and real nested export");
    command(ui, st, dl, false);
    chord(ui, st, dl);
    assert(!st.find_open);
    click(ui, st, dl, kui_ui::eid_hash("kstudio-export-cancel"));
    assert(!os::file_exists(path) && st.dialog_kind == ide_state::DIALOG_NONE);
    command(ui, st, dl, false);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: 20013, .. }, "");
    frame(ui, st, dl);
    key(ui, st, dl, "Return");
    assert(st.export_problem.len > 0 && st.export_path[..] == "中");
    click(ui, st, dl, kui_ui::eid_hash("kstudio-export-project"));
    key(ui, st, dl, "Left");
    key(ui, st, dl, "Delete");
    assert(st.export_path[..] == str(root, "/"));
    key(ui, st, dl, "Escape");
    command(ui, st, dl, false);
    click(ui, st, dl, save);
    assert(st.dialog_kind == ide_state::DIALOG_NONE);
    assert(os::read_file(path, raw) && raw[..] == expected);
    assert(st.open_files.len == 1 && !app_controller::file_dirty(st, 0));
    print("PASS KUI settings conflict, palette keyboard and mouse, modal guards, UTF-8 paths, cancel and JSON export");
}

fn run_phase(exe: const u8[:], phase: const u8[:], root: const u8[:]) {
    var cmd: u8[>..] = [];
    k_tools::push_arg(cmd, exe);
    k_tools::push_arg(cmd, phase);
    k_tools::push_arg(cmd, root);
    cmd.push(0);
    var out: u8[>..] = [];
    var rc: i32 = -1;
    let ok = k_tools::run_capture(cmd[..], ".", 60000, 8192, out, rc);
    write_stdout(out[..]);
    assert(ok && rc == 0 && find(out[..], "PASS") >= 0);
}

fn main() {
    let argv = args();
    if argv.len == 3 { session(argv[2], argv[1] == "--previous"); return; }
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-export-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    assert(os::write_file_atomic(str(root[..], "/main.k"), "import std;\nfn main() { print(1); }\n"));
    assert(os::make_dir_all(str(root[..], "/child")));
    for i in 6 { assert(os::make_dir_all(str(root[..], "/folder", i))); }
    run_phase(argv[0], "--first", root[..]);
    run_phase(argv[0], "--previous", root[..]);
}

