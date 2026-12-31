import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("Dockerfile") == ide_state::LANG_DOCKERFILE);
    assert(ide_state::detect_lang_id("service.dockerfile") == ide_state::LANG_DOCKERFILE);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("FROM alpine", syntax_lexer::LANG_DOCKERFILE, spans);
    assert(spans.len >= 2 && spans[0].kind == syntax_lexer::TOK_KEYWORD);
    syntax_lexer::tokenize_line("RUN echo hello", syntax_lexer::LANG_DOCKERFILE, spans);
    assert(spans.len >= 2 && spans[0].kind == syntax_lexer::TOK_KEYWORD);
    print("PASS Docker extension detection and directive highlighting\n");
}
