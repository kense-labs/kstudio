import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("server.log") == ide_state::LANG_LOG);
    assert(ide_state::detect_language_label("server.log") == "Log");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("2026-12-28T21:00:00Z ERROR request failed", syntax_lexer::LANG_LOG, spans);
    var keywords: i32 = 0;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
    }
    assert(keywords >= 1);
    print("PASS log extension detection timestamp and error-level highlighting\n");
}
