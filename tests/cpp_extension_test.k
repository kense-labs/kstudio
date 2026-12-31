import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("main.cpp") == ide_state::LANG_C);
    assert(ide_state::detect_lang_id("header.hpp") == ide_state::LANG_C);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("class Widget { int count = 3; }", syntax_lexer::LANG_C, spans);
    var keywords = 0;
    var number = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_NUMBER { number = true; }
    }
    assert(keywords >= 2 && number);
    print("PASS C++ extension detection class keywords and number highlighting\n");
}
