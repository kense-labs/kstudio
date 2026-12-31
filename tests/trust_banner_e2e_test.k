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

fn command(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, value: const u8[:]) {
    key(ui, st, dl, "P", true);
    for i in value.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: value[i], .. }, "");
    }
    frame(ui, st, dl);
    key(ui, st, dl, "Return");
    frame(ui, st, dl);
    assert(st.dialog_kind == ide_state::DIALOG_WORKSPACE_TRUST);
}

fn session(root: const u8[:], previous: bool) {
    var profile: u8[>..] = [];
    assert(env("KSTUDIO_DATA_DIR", profile) && profile.len > 0);
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { headless_mode: !previous, reduced_motion: true, auto_update_disabled: true, .. };
    app_controller::init_app(st, false, previous);
    defer async_worker::stop(st.workers);
    assert(st.data_dir[..] == profile[..]);
    let english = "Restricted Mode limits tasks and extensions.";
    let chinese = "受限模式已限制任务和扩展。";
    if !previous {
        assert(!app_controller::trust_banner_visible(st));
        assert(app_controller::open_folder_path(st, root, stamp));
        app_controller::enter_workspace(st);
        app_controller::open_file_by_full_path(st, str(root, "/main.k"), "main.k");
    }
    assert(st.folder_open && st.folder_path[..] == root && !st.workspace_trusted);
    if previous {
        if st.screen == kense_workspace::SCREEN_SPLASH { key(ui, st, dl, "Return"); }
        if st.screen == kense_workspace::SCREEN_WELCOME { key(ui, st, dl, "Return"); }
    }
    assert(st.screen == kense_workspace::SCREEN_WORKSPACE);
    st.active_input = app_controller::INPUT_EDITOR;
    st.zh = false;
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(!st.ide_right_panel && !app_controller::workspace_can_run(st));
    if previous {
        assert(!rendered(dl, english) && st.trust_banner_hidden && rendered(dl, "Restricted Mode"));
        click(ui, st, dl, kui_ui::eid_hash("kstudio-workspace-trust"));
        assert(st.dialog_kind == ide_state::DIALOG_WORKSPACE_TRUST);
        key(ui, st, dl, "Escape");
        assert(!st.workspace_trusted && st.dialog_kind == ide_state::DIALOG_NONE);
        command(ui, st, dl, "trust folder");
        key(ui, st, dl, "Return");
        frame(ui, st, dl);
        assert(kense_storage::is_workspace_trusted(root) && st.workspace_trusted && !rendered(dl, english));
        assert(!kense_storage::trust_banner_dismissed(root));
        command(ui, st, dl, "revoke trust");
        click(ui, st, dl, kui_ui::eid_hash("kstudio-dlg-ok"));
        assert(!st.workspace_trusted && !kense_storage::is_workspace_trusted(root));
        assert(rendered(dl, english) && !app_controller::workspace_can_run(st));
        print("PASS restart retains dismissal without grant, status, palette grant and revocation restore restricted banner");
        return;
    }
    assert(rendered(dl, english));
    let bar = ui.bounds_of(kui_ui::eid_hash("kstudio-trust-banner"));
    let row = kui_ui::eid_index(kui_ui::eid_hash("kense-ide-line"), 0);
    let y = ui.bounds_of(row).origin.y;
    assert(bar.size.height > 0.0 && bar.origin.y + bar.size.height <= y);
    let sx = 48.0 + st.ide_sidebar_w + 3.0;
    assert(app_controller::hit_test_splitter(st, sx, 55.0, 1600.0, 930.0) == app_controller::RESIZE_NONE);
    assert(app_controller::hit_test_splitter(st, sx, 75.0, 1600.0, 930.0) == app_controller::RESIZE_IDE_SIDEBAR);
    st.zh = true;
    frame(ui, st, dl);
    assert(rendered(dl, chinese));
    click(ui, st, dl, kui_ui::eid_hash("kstudio-banner-trust"));
    assert(!st.workspace_trusted && st.dialog_kind == ide_state::DIALOG_WORKSPACE_TRUST);
    app_controller::activate_trust_banner(st, true, stamp);
    assert(!st.trust_banner_hidden);
    key(ui, st, dl, "Escape");
    assert(st.dialog_kind == ide_state::DIALOG_NONE && rendered(dl, chinese));
    assert(app_controller::open_folder_path(st, str(root, "/child"), stamp));
    app_controller::activate_trust_banner(st, true, stamp);
    assert(!st.trust_banner_hidden);
    frame(ui, st, dl);
    assert(rendered(dl, chinese));
    assert(app_controller::open_folder_path(st, root, stamp));
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_hash("kstudio-banner-dismiss"));
    assert(!rendered(dl, chinese) && kense_storage::trust_banner_dismissed(root));
    assert(!kense_storage::trust_banner_dismissed(str(root, "/child")));
    assert(!app_controller::workspace_can_run(st) && !kense_storage::is_workspace_trusted(root));
    assert(ui.bounds_of(row).origin.y + bar.size.height == y);
    assert(app_controller::hit_test_splitter(st, sx, 55.0, 1600.0, 930.0) == app_controller::RESIZE_IDE_SIDEBAR);
    st.headless_mode = false;
    st.prefs_dirty = true;
    app_controller::flush_prefs_if_dirty(st, false);
    app_controller::persist_workspace_state(st);
    print("PASS bilingual banner, geometry, mouse, Escape, modal and switched root, restricted dismissal");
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
    assert(os::create_temp_dir("ks-banner-ui-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    assert(os::write_file_atomic(str(root[..], "/main.k"), "import std;\nfn main() { print(private_name); }\n"));
    assert(os::make_dir_all(str(root[..], "/child")));
    run_phase(argv[0], "--first", root[..]);
    run_phase(argv[0], "--previous", root[..]);
}

