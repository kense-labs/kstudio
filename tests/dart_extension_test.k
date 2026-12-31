import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("lib/main.dart") == ide_state::LANG_DART);
    assert(ide_state::detect_language_label("lib/main.dart") == "Dart");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("class App extends Widget { const App(); } // widget", syntax_lexer::LANG_DART, spans);
    var keywords: i32 = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 2 && comment);
    print("PASS Dart extension detection class extends and line comment highlighting\n");
}
