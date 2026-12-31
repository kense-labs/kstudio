import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("settings.ini") == ide_state::LANG_INI);
    assert(ide_state::detect_lang_id("service.cfg") == ide_state::LANG_INI);
    assert(ide_state::detect_language_label("settings.ini") == "INI");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("port=8080 ; comment", syntax_lexer::LANG_INI, spans);
    var attr = false;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_ATTR { attr = true; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(attr && comment);
    print("PASS INI extension detection key assignment and semicolon comment highlighting\n");
}
