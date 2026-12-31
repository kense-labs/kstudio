import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("index.html") == ide_state::LANG_HTML);
    assert(ide_state::detect_lang_id("view.xml") == ide_state::LANG_HTML);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("<div class=\"main\">Hello</div>", syntax_lexer::LANG_HTML, spans);
    assert(spans.len >= 3);
    var saw_tag = false;
    var saw_string = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { saw_tag = true; }
        if spans[i].kind == syntax_lexer::TOK_STRING { saw_string = true; }
    }
    assert(saw_tag && saw_string);
    print("PASS HTML language extension detection and tag attribute highlighting\n");
}
