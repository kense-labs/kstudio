import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("screen.css") == ide_state::LANG_CSS);
    assert(ide_state::detect_lang_id("screen.scss") == ide_state::LANG_CSS);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("display: grid; /* layout */", syntax_lexer::LANG_CSS, spans);
    assert(spans.len >= 3);
    var saw_keyword = false;
    var saw_comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { saw_keyword = true; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { saw_comment = true; }
    }
    assert(saw_keyword && saw_comment);
    print("PASS CSS language extension detection and declaration highlighting\n");
}
