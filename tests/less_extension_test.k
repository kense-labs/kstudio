import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("theme.less") == ide_state::LANG_CSS);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line(".panel { display: grid; }", syntax_lexer::LANG_CSS, spans);
    var saw_keyword = false;
    for i in spans.len { if spans[i].kind == syntax_lexer::TOK_KEYWORD { saw_keyword = true; } }
    assert(saw_keyword);
    print("PASS LESS extension detection reuses CSS declaration highlighting\n");
}
