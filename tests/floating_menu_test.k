import std;
import os;
import kui;
import gfx;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.floating_menu;
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.platform_adapter;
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

fn matrix() {
    assert(floating_menu::selection(-1, 8) == -1);
    assert(floating_menu::selection(4, 0) == -1);
    assert(floating_menu::selection(900, 600) == 599);
    assert(floating_menu::step(9223372036854775807, true) == 9223372036854775807);
    for n in 32 {
        for i in 64 {
            let idx = i - 1;
            for d in 2 {
                let got = floating_menu::selection(floating_menu::step(idx, d == 1), n);
                let wanted = if idx < 0 || (idx == 0 && d == 0) { 0 } else if d == 1 { idx + 1 } else { idx - 1 };
                let expected = if wanted < n { wanted } else { n - 1 };
                assert(got == expected);
            }
        }
    }
    print("PASS 4096 navigation combinations and integer boundaries\n");
}

fn key(ui: kui_ui::Ui&, name: const u8[:], alt: bool = false) {
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.KeyDown, alt: alt, .. }, name);
}

fn session(root: const u8[:], restore: bool) {
    var st = app_controller::AppState { reduced_motion: true, .. };
    app_controller::init_app(st, false, true);
    if restore {
        assert(st.mode == kense_workspace::MODE_IDE && !st.ide_right_panel);
        assert(st.folder_path[..] == root && st.open_files.len == 1);
        assert(st.editor_word_wrap && !st.editor_minimap);
        assert(st.ctx_kind == ide_state::CTX_NONE && !st.ctx_confirm_req);
        app_controller::shutdown_app(st);
        print("PASS new process restored wrap and minimap without reopening the menu\n");
        return;
    }
    let file = str(root, "/sample.txt");
    assert(app_controller::open_folder_path(st, root, 0));
    app_controller::enter_workspace(st);
    app_controller::close_all_files(st);
    st.win_lw = 1600.0;
    st.win_lh = 930.0;
    st.editor_word_wrap = false;
    st.editor_minimap = true;
    var ui = kui_ui::Ui { .. };
    kui::init(ui);
    var dl = kui_ui::DrawList { .. };
    let more = kui_ui::eid_hash("kense-ide-btn-more");
    let rows = kui_ui::eid_hash("kense-ctx-row");
    let wrap = kui_ui::eid_index(rows, 3);
    let mini = kui_ui::eid_index(rows, 4);
    frame(ui, st, dl);
    frame(ui, st, dl);
    app_controller::open_context_menu(st, ide_state::CTX_EDITOR_MORE, 1599.0, 929.0, -1, stamp);
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(st.active_file_idx < 0);
    let card = ui.bounds_of(kui_ui::eid_hash("kense-ctx-surface"));
    assert(card.size.width > 0.0 && card.origin.x + card.size.width <= 1600.0 && card.origin.y + card.size.height <= 930.0);
    click(ui, st, dl, kui_ui::eid_index(rows, 0));
    assert(st.ctx_kind == ide_state::CTX_EDITOR_MORE);
    key(ui, "Down");
    key(ui, "Return");
    frame(ui, st, dl);
    assert(st.editor_word_wrap && st.ctx_kind == ide_state::CTX_NONE);
    print("PASS edge placement, disabled save and skipped separator\n");
    assert(os::write_file_atomic(file, "original"));
    app_controller::open_file_by_full_path(st, file, "sample.txt");
    st.active_input = app_controller::INPUT_EDITOR;
    frame(ui, st, dl);
    frame(ui, st, dl);
    click(ui, st, dl, more);
    assert(st.ctx_kind == ide_state::CTX_EDITOR_MORE);
    let b = ui.bounds_of(wrap);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseMove, x: b.origin.x + 24.0, y: b.origin.y + 10.0, .. }, "");
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(st.ctx_sel == 2);
    key(ui, "Down");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: 'x', .. }, "");
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(st.ctx_sel == 3 && !st.editor_buf.dirty);
    key(ui, "Return");
    key(ui, "Down");
    frame(ui, st, dl);
    assert(st.ctx_kind == ide_state::CTX_NONE);
    assert(!st.editor_minimap);
    assert(st.editor_word_wrap);
    click(ui, st, dl, more);
    key(ui, "Return");
    key(ui, "Escape");
    frame(ui, st, dl);
    assert(st.ctx_kind == ide_state::CTX_NONE && !st.ctx_confirm_req);
    click(ui, st, dl, more);
    assert(ui.bounds_of(mini).size.width > 0.0);
    click(ui, st, dl, wrap);
    assert(!st.editor_word_wrap && st.ctx_kind == ide_state::CTX_NONE);
    st.active_input = app_controller::INPUT_EDITOR;
    key(ui, "Z", true);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.TextInput, codepoint: 'z', .. }, "");
    frame(ui, st, dl);
    assert(st.editor_word_wrap && !st.editor_buf.dirty);
    app_controller::shutdown_app(st);
    print("PASS toolbar, pointer, keyboard priority, text isolation, cancel, click and Alt+Z\n");
}

fn main() {
    let argv = args();
    if argv.len == 3 {
        session(argv[2], argv[1] == "--restore");
        return;
    }
    matrix();
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-floating-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    run_phase(argv[0], "--first", root[..]);
    run_phase(argv[0], "--restore", root[..]);
}
