import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("settings.json") == ide_state::LANG_JSON);
    assert(ide_state::detect_lang_id("settings.jsonc") == ide_state::LANG_JSON);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("{\"count\": 42, \"name\": \"KStudio\"}", syntax_lexer::LANG_JSON, spans);
    var attrs = 0;
    var numbers = 0;
    var strings = 0;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_ATTR { attrs += 1; }
        if spans[i].kind == syntax_lexer::TOK_NUMBER { numbers += 1; }
        if spans[i].kind == syntax_lexer::TOK_STRING { strings += 1; }
    }
    assert(attrs >= 2 && numbers == 1 && strings >= 1);
    print("PASS JSON extension detection key number and string highlighting\n");
}
