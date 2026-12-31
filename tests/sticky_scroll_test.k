// Pure-K UI acceptance for sticky editor scope rows.
import std;
import os;
import kgpui;
import kui;
import kstudio from "..";
import kstudio.src.domain.workspace;
import kstudio.src.domain.ide_state;
import kstudio.src.domain.text_buffer;
import kstudio.src.application.app_controller;
import kstudio.src.interfaces.theme;
import kstudio.src.interfaces.motion;
import kstudio.src.interfaces.ide_view;

fn render_frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, now_ms: i64) {
    kense_motion::begin_frame(now_ms, true);
    ui.begin_frame(1280.0, 800.0, 1.0);
    let root = ide_view::render_ide(ui, st, now_ms);
    kui_ui::finish_frame(ui, dl, root.idx);
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-sticky-scroll-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let path = str(dir[..], "/main.k");
    var source: u8[>..] = "fn outer() {\nfn middle() {\nfn inner() {\n";
    for _ in 60 { source.append("line\n"); }
    source.append("}\n}\n}\n");
    assert(os::write_file_atomic(path, source[..]));

    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    kense_theme::set_dark_mode(false);
    var st = app_controller::AppState { headless_mode: true, reduced_motion: true, .. };
    app_controller::init_app(st, false, false);
    assert(app_controller::open_folder_path(st, dir[..], 1));
    app_controller::enter_workspace(st);
    app_controller::open_file_by_full_path(st, path, "main.k");
    text_buffer::load_text(st.editor_buf, source[..]);
    st.outline_symbols.clear();
    for line in [0, 1, 2] {
        var sym = ide_state::OutlineSymbol { line: line, kind: ide_state::SYM_FN, .. };
        sym.name.append(if line == 0 { "outer" } else if line == 1 { "middle" } else { "inner" });
        st.outline_symbols.push(sym);
    }
    st.editor_scroll_line = 30;
    st.active_input = app_controller::INPUT_EDITOR;
    var dl = kui_ui::DrawList { .. };
    render_frame(ui, st, dl, 100);
    assert(kui_ui::drawlist_has_text(dl, "fn outer()"));
    assert(kui_ui::drawlist_has_text(dl, "fn middle()"));
    assert(kui_ui::drawlist_has_text(dl, "fn inner()"));
    let row0 = kui_ui::eid_index(kui_ui::eid_hash("kense-ed-sticky"), 0);
    let row1 = kui_ui::eid_index(kui_ui::eid_hash("kense-ed-sticky"), 1);
    let row2 = kui_ui::eid_index(kui_ui::eid_hash("kense-ed-sticky"), 2);
    assert(ui.bounds_of(row0).size.height > 1.0 && ui.bounds_of(row1).size.height > 1.0 && ui.bounds_of(row2).size.height > 1.0);
    ui.clear_events();
    let b = ui.bounds_of(row1);
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: b.origin.x + 8.0, y: b.origin.y + 8.0, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: b.origin.x + 8.0, y: b.origin.y + 8.0, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    render_frame(ui, st, dl, 116);
    assert(st.editor_buf.cursor_line == 1 && st.editor_scroll_line == 1);
    assert(ide_state::clamp_sticky_depth(3) == 3 && ide_state::clamp_sticky_depth(4) == 3);
    write_stdout("PASS sticky scope rows cap at three, derive enclosing symbols and jump on click\n");
}
