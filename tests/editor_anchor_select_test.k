// P2 editor slice: absolute endpoint movement keeps a stable selection anchor.
import std;
import os;
import kstudio from "..";
import kstudio.src.domain.text_buffer;
import kstudio.src.application.app_controller;

fn main() {
    var b = text_buffer::TextBuffer { arena_slot: 4, .. };
    text_buffer::load_text(b, "alpha\nsecond line\nthird");
    b.cursor_line = 0;
    b.cursor_col = 1;

    // Starting a drag records the original caret and selects through line 1.
    assert(text_buffer::anchor_select_to(b, 1, 6));
    assert(b.has_sel);
    assert(b.sel_anchor_line == 0 && b.sel_anchor_col == 1);
    assert(b.cursor_line == 1 && b.cursor_col == 6);
    var copied: u8[>..] = [];
    text_buffer::copy_selection(b, copied);
    assert(copied[..] == "lpha\nsecond");

    // Reversing the drag changes only the endpoint. The original anchor stays.
    assert(text_buffer::anchor_select_to(b, 0, 0));
    assert(b.sel_anchor_line == 0 && b.sel_anchor_col == 1);
    assert(b.cursor_line == 0 && b.cursor_col == 0);
    copied.clear();
    text_buffer::copy_selection(b, copied);
    assert(copied[..] == "a");

    // Replacement and undo leave the original drag anchor observable.
    text_buffer::load_text(b, "alpha\nsecond");
    b.cursor_line = 0; b.cursor_col = 1;
    assert(text_buffer::anchor_select_to(b, 1, 6));
    assert(text_buffer::replace_selection_in_place(b, "X"));
    assert(text_buffer::undo(b));
    var restored: u8[>..] = [];
    text_buffer::serialize_text(b, restored);
    assert(restored[..] == "alpha\nsecond");

    // A fresh selection starts from the current caret after clearing the old one.
    b.cursor_line = 0; b.cursor_col = 0;
    text_buffer::clear_selection(b);
    assert(text_buffer::anchor_select_to(b, 0, 5));
    assert(b.sel_anchor_line == 0 && b.sel_anchor_col == 0);
    assert(b.cursor_line == 0 && b.cursor_col == 5);
    copied.clear();
    text_buffer::copy_selection(b, copied);
    assert(copied[..] == "alpha");

    // Endpoints supplied in the middle of a UTF-8 code point snap backwards to
    // its leading byte, preserving the buffer's byte-offset invariant.
    text_buffer::load_text(b, "a界b");
    assert(text_buffer::anchor_select_to(b, 0, 2));
    assert(b.sel_anchor_col == 0 && b.cursor_col == 1);
    copied.clear();
    text_buffer::copy_selection(b, copied);
    assert(copied[..] == "a");

    // The controller mouse path uses the same anchor primitive for Shift drag.
    var st = app_controller::AppState { headless_mode: true, .. };
    text_buffer::load_text(st.editor_buf, "alpha\nsecond");
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 1;
    app_controller::set_editor_cursor_from_click(st, 1, 0.0, 0.0, 14.0, true);
    assert(st.editor_buf.has_sel && st.editor_buf.sel_anchor_line == 0 && st.editor_buf.sel_anchor_col == 1);
    write_stdout("PASS anchor selection preserves direction and UTF-8 boundaries\n");
}
