import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id(".env") == ide_state::LANG_DOTENV);
    assert(ide_state::detect_lang_id(".env.production") == ide_state::LANG_DOTENV);
    assert(ide_state::detect_language_label(".env.local") == "Dotenv");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("API_URL=https://example.test # local endpoint", syntax_lexer::LANG_DOTENV, spans);
    var attr = false;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_ATTR { attr = true; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(attr && comment);
    print("PASS Dotenv extension detection key assignment and hash comment highlighting\n");
}
