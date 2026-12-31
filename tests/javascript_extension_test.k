import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("app.js") == ide_state::LANG_TS);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("function greet(name) { return name; } // ok", syntax_lexer::LANG_TS, spans);
    assert(spans.len >= 4);
    var saw_keyword = false;
    var saw_comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { saw_keyword = true; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { saw_comment = true; }
    }
    assert(saw_keyword && saw_comment);
    print("PASS JavaScript extension language detection and TypeScript-compatible highlighting\n");
}
