import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("views/home.pug") == ide_state::LANG_PUG);
    assert(ide_state::detect_lang_id("views/home.jade") == ide_state::LANG_PUG);
    assert(ide_state::detect_language_label("views/home.pug") == "Pug");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("if user", syntax_lexer::LANG_PUG, spans);
    var keywords: i32 = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
    }
    syntax_lexer::tokenize_line("p Hello // comment", syntax_lexer::LANG_PUG, spans);
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 1 && comment);
    print("PASS Pug extension detection control keyword and line comment highlighting\n");
}
