import std;
import os;
import kstudio from "..";
import kstudio.src.application.app_controller;
import kstudio.src.domain.text_buffer;
import kstudio.src.infrastructure.ext_declarative;

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-emmet-editor-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    ext_declarative::clear_all_contributions();
    ext_declarative::register_builtin_emmet();
    var st = app_controller::AppState { headless_mode: true, .. };
    let path = str(dir[..], "/index.html");
    assert(os::write_file_atomic(path, "div"));
    app_controller::open_file_by_full_path(st, path, "index.html");
    st.active_input = app_controller::INPUT_EDITOR;
    st.editor_buf.cursor_line = 0;
    st.editor_buf.cursor_col = 3;
    assert(app_controller::try_expand_snippet_at_cursor(st));
    assert(text_buffer::line_text(st.editor_buf, 0) == "<div>");
    assert(st.editor_buf.lines.len == 3 && text_buffer::line_text(st.editor_buf, 2) == "</div>");
    print("PASS focused Emmet editor Tab expansion through app controller\n");
}
