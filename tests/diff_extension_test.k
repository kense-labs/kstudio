import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("change.diff") == ide_state::LANG_DIFF);
    assert(ide_state::detect_lang_id("change.patch") == ide_state::LANG_DIFF);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("+added line", syntax_lexer::LANG_DIFF, spans);
    assert(spans.len == 1 && spans[0].kind == syntax_lexer::TOK_STRING);
    syntax_lexer::tokenize_line("-removed line", syntax_lexer::LANG_DIFF, spans);
    assert(spans.len == 1 && spans[0].kind == syntax_lexer::TOK_KEYWORD);
    print("PASS Diff extension detection added and removed line highlighting\n");
}
