import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("docs/index.rst") == ide_state::LANG_RST);
    assert(ide_state::detect_lang_id("docs/index.rest") == ide_state::LANG_RST);
    assert(ide_state::detect_language_label("docs/index.rst") == "reStructuredText");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line(".. note:: important detail", syntax_lexer::LANG_RST, spans);
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(comment);
    print("PASS reStructuredText extension detection and directive highlighting\n");
}
