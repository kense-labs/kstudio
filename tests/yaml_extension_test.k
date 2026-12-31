import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("config.yaml") == ide_state::LANG_YAML);
    assert(ide_state::detect_lang_id("config.yml") == ide_state::LANG_YAML);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("name: value # comment", syntax_lexer::LANG_YAML, spans);
    var saw_attr = false;
    var saw_comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_ATTR { saw_attr = true; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { saw_comment = true; }
    }
    assert(saw_attr && saw_comment);
    print("PASS YAML extension detection mapping keys and comments highlighting\n");
}
