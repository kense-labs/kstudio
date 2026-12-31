import std;
import kui;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.infrastructure.terminal_pty;
import kstudio.src.infrastructure.stdio_proc;
import kstudio.src.interfaces.ide_panel;
import kstudio.src.interfaces.motion;

fn frame(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&) {
    kense_motion::begin_frame(1000, true);
    ui.begin_frame(1000.0, 360.0, 1.0);
    let panel = ide_panel::render_bottom_panel(ui, st, 1000, 360.0, 360.0, true);
    kui_ui::finish_frame(ui, dl, panel.idx);
    ui.clear_events();
}

fn click(ui: kui_ui::Ui&, st: app_controller::AppState&, dl: kui_ui::DrawList&, id: const u8[:]) {
    let b = ui.bounds_of(kui_ui::eid_hash(id));
    assert(b.size.width > 1.0 && b.size.height > 1.0);
    let x = b.origin.x + b.size.width / 2.0;
    let y = b.origin.y + b.size.height / 2.0;
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseDown, x: x, y: y, button: 1, clicks: 1, .. }, "");
    ui.push_event_key(kui_ui::UiEvent { kind: kui_ui::UiEventKind.MouseUp, x: x, y: y, button: 1, clicks: 1, .. }, "");
    kui_ui::dispatch_events(ui);
    frame(ui, st, dl);
    frame(ui, st, dl);
}

fn query(st: app_controller::AppState&, text: const u8[:], expected: i64) {
    st.term_find_query.clear();
    st.term_find_query.append(text);
    app_controller::refresh_term_find(st);
    if st.term_find_rows.len != expected {
        print("Unexpected count for ", text, " got ", st.term_find_rows.len, " expected ", expected, "\n");
    }
    assert(st.term_find_rows.len == expected && st.term_find_spans.len == expected);
    assert(st.term_find_idx == expected - 1);
}

fn main() {
    var ui = kui_ui::Ui { .. };
    kui::reset_theme();
    kui::init(ui);
    kui::sync_theme_to_ui(ui);
    var dl = kui_ui::DrawList { .. };
    var st = app_controller::AppState { .. };
    st.headless_mode = true;
    st.ide_bottom_panel = true;
    st.ide_bottom_tab = app_controller::BOTTOM_TAB_TERMINAL;
    st.active_term_idx = 0;
    var term = terminal_pty::TermSession { .. };
    assert(terminal_pty::spawn_shell(term, 47, "/bin/sh", ".", 100, 16, "printf 'cat Cat scat cat cat42\\nid7 id123\\n'"));
    st.term_sessions.push(term);
    defer app_controller::close_terminal_at(st, 0);
    for _ in 200 {
        let _ = app_controller::poll_terminals(st);
        if !st.term_sessions[0].alive { break; }
        stdio_proc::sleep_ms(10);
    }
    assert(!st.term_sessions[0].alive && st.term_sessions[0].last_exit_code == 0);
    frame(ui, st, dl);
    frame(ui, st, dl);
    let original_rows = st.term_sessions[0].rows;
    st.terminal_font_size = 22;
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(st.term_sessions[0].rows < original_rows);
    st.terminal_font_size = 0;
    frame(ui, st, dl);
    frame(ui, st, dl);
    assert(st.term_sessions[0].rows == original_rows);
    write_stdout("PASS terminal font changes resize the PTY grid and restore automatic sizing\n");
    click(ui, st, dl, "kense-ide-term-find");
    assert(st.term_find_open);
    query(st, "cat", 5);
    click(ui, st, dl, "kense-ide-term-fcase");
    assert(st.term_find_match_case && st.term_find_rows.len == 4);
    click(ui, st, dl, "kense-ide-term-fword");
    assert(st.term_find_whole_word && st.term_find_rows.len == 2);
    assert(st.term_find_rows[0] == st.term_find_rows[1] && st.term_find_spans[1].start == 13);
    click(ui, st, dl, "kense-ide-term-fnext");
    assert(st.term_find_idx == 0 && st.term_find_spans[0].start == 0);
    click(ui, st, dl, "kense-ide-term-fprev");
    assert(st.term_find_idx == 1);
    query(st, "id\\d+", 0);
    click(ui, st, dl, "kense-ide-term-fregex");
    assert(st.term_find_regex && st.term_find_rows.len == 2);
    assert(st.term_find_spans[0].stop == 3 && st.term_find_spans[1].start == 4 && st.term_find_spans[1].stop == 9);
    query(st, "^id[0-9]+", 1);
    query(st, "id\\d+$", 1);
    query(st, "z*", 0);
    query(st, "^$", 0);
    query(st, "", 0);
    write_stdout("PASS live PTY, three measured toggles, exact spans and same-line navigation\n");

    var line: u8[>..] = [];
    line.resize(320, 'a');
    var ends: i64[321] = [-1; 321];
    assert(terminal_pty::terminal_regex_ends(line[..], "a*a*a*a*a*a*a*a*a*a*a*a*b", false, ends));
    assert(ends[0] == -1 && ends[319] == -1);
    assert(terminal_pty::terminal_regex_ends(line[..], "a+", false, ends));
    assert(ends[0] == 256 && ends[256] == 320);
    line.push('x');
    assert(!terminal_pty::terminal_regex_ends(line[..], "a+", false, ends));
    assert(app_controller::next_term_match(678399, 1, 678400) == 0);
    assert(app_controller::next_term_match(0, -1, 678400) == 678399);
    st.term_find_whole_word = false;
    query(st, "中", 0);
    terminal_pty::feed_bytes(st.term_sessions[0], "\r\n中中");
    app_controller::sync_term_find(st);
    assert(st.term_find_rows.len == 2 && st.term_find_spans[1].start == 3 && st.term_find_spans[1].stop == 6);
    write_stdout("PASS empty and adversarial patterns, maximum history wrap and live UTF-8 refresh\n");
}
