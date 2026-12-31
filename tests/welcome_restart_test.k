import std;
import os;
import kui;
import kgpui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.walkthrough;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_view;

var stamp: i64 = 100;

fn frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    stamp += 40;
    if ui.events.len > 0 { kui_ui::dispatch_events(ui); }
    kense_motion::begin_frame(stamp, true);
    ui.begin_frame(1600.0, 1080.0, 1.0);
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
    assert(x > 0.0 && x < 1600.0 && y > 0.0 && y < 1080.0);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    frame(ui, st, dl);
    frame(ui, st, dl);
}


fn exercise(phase: const u8[:], root: const u8[:]) {
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { reduced_motion: true, .. };
    app_controller::init_app(st, false, false, true, "", true, true);
    app_controller::skip_splash(st);
    app_controller::enter_workspace(st);
    st.ide_sidebar = false;
    st.ide_bottom_panel = false;
    st.reduced_motion = true;
    st.win_lw = 1600.0;
    st.win_lh = 1080.0;
    frame(ui, st, dl);
    frame(ui, st, dl);
    let steps = kui_ui::eid_hash("kense-ide-wt-step");
    let checks = kui_ui::eid_hash("welcome-check");
    let select_step = kui_ui::eid_hash("welcome-select");
    let progress = kui_ui::eid_hash("welcome-progress");
    let back = kui_ui::eid_hash("welcome-back");
    let new_file = kui_ui::eid_hash("kense-ide-wt-newf");
    let recent = kui_ui::eid_hash("kense-ide-wt-rec");
    if phase == "welcome" {
        assert(st.show_welcome_startup && kui_ui::drawlist_has_text(dl, "Get Started with KStudio"));
        click(ui, st, dl, kui_ui::eid_index(steps, 0));
        assert(st.walkthrough_page.category == 0 && st.walkthrough_page.selected == walkthrough::THEME);
        assert(!st.walkthrough_done[0] && kui_ui::drawlist_has_text(dl, "Watch video tutorials"));
        click(ui, st, dl, kui_ui::eid_index(select_step, walkthrough::VIDEO));
        assert(st.walkthrough_page.selected == walkthrough::VIDEO && !st.walkthrough_progress.extra[0]);
        click(ui, st, dl, kui_ui::eid_index(checks, walkthrough::VIDEO));
        assert(st.walkthrough_progress.extra[0] && !st.walkthrough_done[0]);
        click(ui, st, dl, kui_ui::eid_hash("welcome-next-section"));
        assert(st.walkthrough_page.category == 1 && st.walkthrough_page.selected == walkthrough::EXTENSIONS);
        click(ui, st, dl, kui_ui::eid_index(checks, walkthrough::TERMINAL));
        assert(st.walkthrough_done[3] && st.walkthrough_page.selected == walkthrough::EXTENSIONS);
        click(ui, st, dl, back);
        assert(st.walkthrough_page.category == 0 && st.walkthrough_page.selected == walkthrough::THEME);
        click(ui, st, dl, back);
        assert(st.walkthrough_page.category == -1);
        for category in 2 { assert(ui.bounds_of(kui_ui::eid_index(progress, category)).size.height == 4.0); }
        assert(st.prefs_dirty);
        click(ui, st, dl, kui_ui::eid_hash("kense-ide-wt-show"));
        assert(!st.show_welcome_startup && st.welcome_tab_visible);
        app_controller::flush_prefs_if_dirty(st, false);
        assert(!st.prefs_dirty);
        click(ui, st, dl, new_file);
        assert(!st.folder_open && st.active_file_idx == 0 && st.open_files[0].name[..] == "Untitled-1");
        assert(st.editor_buf.dirty && st.active_input == app_controller::INPUT_EDITOR);
        write_stdout("PASS welcome steps, defer hiding until restart and untitled file without folder\n");
        return;
    }
    assert(st.walkthrough_progress.extra[0] && st.walkthrough_done[3] && !st.walkthrough_done[0]);
    assert(!st.walkthrough_done[1] && !st.walkthrough_done[4]);
    for category in 2 { assert(walkthrough::count(st.walkthrough_progress, st.walkthrough_done[..], category) == 1); }
    if phase == "hidden" {
        assert(!st.show_welcome_startup && !st.welcome_tab_visible && !kui_ui::drawlist_has_text(dl, "Get Started with KStudio"));
        app_controller::set_welcome_startup(st, true, true);
        st.zh = true;
        frame(ui, st, dl);
        assert(kui_ui::drawlist_has_text(dl, "开始使用 KStudio"));
        click(ui, st, dl, kui_ui::eid_index(steps, 1));
        assert(kui_ui::drawlist_has_text(dl, "内置终端"));
        click(ui, st, dl, kui_ui::eid_index(checks, walkthrough::TERMINAL));
        assert(!st.walkthrough_done[3]);
        click(ui, st, dl, back);
        assert(walkthrough::count(st.walkthrough_progress, st.walkthrough_done[..], 1) == 0);
        click(ui, st, dl, kui_ui::eid_index(steps, 1));
        click(ui, st, dl, kui_ui::eid_index(checks, walkthrough::TERMINAL));
        click(ui, st, dl, back);
        app_controller::flush_prefs_if_dirty(st, false);
        write_stdout("PASS fresh process restored hidden tab, both category counts, localized reopen and reversible completion\n");
        return;
    }
    assert(st.show_welcome_startup && st.welcome_tab_visible);
    st.zh = false;
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_index(steps, 0));
    click(ui, st, dl, kui_ui::eid_index(checks, walkthrough::THEME));
    assert(st.walkthrough_progress.hidden[0] && st.walkthrough_done[0]);
    // Hiding a completed category and reversing a single step are separate
    // profile changes. Showing it again must preserve its current count.
    click(ui, st, dl, kui_ui::eid_index(checks, walkthrough::THEME));
    assert(st.walkthrough_progress.hidden[0] && !st.walkthrough_done[0]);
    click(ui, st, dl, back);
    assert(st.walkthrough_progress.hidden[0]);
    click(ui, st, dl, kui_ui::eid_hash("welcome-show-all"));
    assert(walkthrough::count(st.walkthrough_progress, st.walkthrough_done[..], 0) == 1);
    click(ui, st, dl, kui_ui::eid_index(steps, 0));
    click(ui, st, dl, kui_ui::eid_hash("welcome-mark-done"));
    assert(st.walkthrough_progress.hidden[0] && st.walkthrough_page.category == -1);
    assert(st.walkthrough_progress.hidden[0] && !st.walkthrough_progress.hidden[1]);
    click(ui, st, dl, kui_ui::eid_hash("welcome-show-all"));
    assert(!st.walkthrough_progress.hidden[0] && !st.walkthrough_progress.hidden[1]);
    let a = str(root, "/first");
    let b = str(root, "/second");
    assert(!os::is_dir(a) && !os::is_dir(b));
    assert(os::make_dir_all(a) && os::make_dir_all(b));
    assert(app_controller::open_folder_path(st, a, stamp));
    assert(app_controller::open_folder_path(st, b, stamp));
    assert(st.recent_folders.len == 2 && st.recent_folders[1][..] == a);
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, kui_ui::eid_index(recent, 1));
    assert(st.folder_path[..] == a && st.recent_folders[0][..] == a && st.recent_folders.len == 2);
    assert(os::delete_dir(b));
    click(ui, st, dl, kui_ui::eid_index(recent, 1));
    assert(st.toast_text[..] == "Recent folder is missing or inaccessible" && st.folder_path[..] == a);
    click(ui, st, dl, new_file);
    assert(st.explorer_new_mode == 1 && st.explorer_new_parent[..] == a);
    assert(st.active_input == app_controller::INPUT_EXPLORER_NEW);
    let filename = "created.k";
    for i in filename.len {
        ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: filename[i], .. }, "");
    }
    frame(ui, st, dl);
    assert(st.explorer_new_name[..] == filename);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, .. }, "Return");
    frame(ui, st, dl);
    assert(os::file_exists(str(a, "/created.k")));
    assert(st.explorer_new_mode == 0 && st.active_file_idx >= 0);
    assert(st.open_files[st.active_file_idx].full_path[..] == str(a, "/created.k"));
    write_stdout("PASS recent folder selection and ordering, missing path warning, new file created under selected root\n");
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
    if argv.len == 3 { exercise(argv[1], argv[2]); return; }
    assert(argv.len == 1);
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-welcome-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    run_phase(argv[0], "welcome", root[..]);
    run_phase(argv[0], "hidden", root[..]);
    run_phase(argv[0], "recent", root[..]);
}
