// P3 integration slice: command `when` expressions use the live IDE context mapping.
import std;
import kstudio from "..";
import kstudio.src.domain.text_buffer;
import kstudio.src.domain.workspace;
import kstudio.src.application.app_controller;

fn main() {
    var st = app_controller::AppState { .. };
    app_controller::init_app(st, true, false);
    st.open_files.push(kense_workspace::OpenFile {
        name: "main.k",
        full_path: "/tmp/kstudio-context-main.k",
        ..
    });
    st.active_file_idx = 0;
    st.active_input = app_controller::INPUT_EDITOR;
    st.ide_sidebar = true;
    st.ide_bottom_panel = false;
    st.diff_mode = false;

    assert(app_controller::eval_when_context(st, "editorTextFocus == true"));
    assert(app_controller::eval_when_context(st, "editorLangId == 'k'"));
    assert(app_controller::eval_when_context(st, "resourceExtname == '.k'"));
    assert(app_controller::eval_when_context(st, "editorLangId =~ 'k.*'"));
    assert(app_controller::eval_when_context(st, "editorLangId in k,rust"));
    assert(!app_controller::eval_when_context(st, "editorLangId not in k,rust"));
    assert(app_controller::eval_when_context(st, "(editorTextFocus && sideBarVisible && editorLangId == 'k')"));
    assert(!app_controller::eval_when_context(st, "terminalFocus && inDebugMode"));

    st.active_input = app_controller::INPUT_TERMINAL;
    assert(app_controller::eval_when_context(st, "terminalFocus"));
    assert(!app_controller::eval_when_context(st, "editorTextFocus"));
    write_stdout("PASS controller context mapping for boolean, language, regex, membership and parentheses\n");
}
