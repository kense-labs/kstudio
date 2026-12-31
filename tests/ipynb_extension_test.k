import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("notebook.ipynb") == ide_state::LANG_IPYNB);
    assert(ide_state::detect_language_label("notebook.ipynb") == "Jupyter Notebook");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("{\"cell_type\": \"code\", \"source\": []}", syntax_lexer::LANG_IPYNB, spans);
    var attrs: i32 = 0;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_ATTR { attrs += 1; }
    }
    assert(attrs >= 2);
    print("PASS Jupyter Notebook extension detection label and JSON key highlighting\n");
}
