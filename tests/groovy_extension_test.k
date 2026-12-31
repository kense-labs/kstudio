import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("build.gradle") == ide_state::LANG_GROOVY);
    assert(ide_state::detect_lang_id("src/App.gvy") == ide_state::LANG_GROOVY);
    assert(ide_state::detect_language_label("build.gradle") == "Groovy");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("class App { def run() { return true } } // entry", syntax_lexer::LANG_GROOVY, spans);
    var keywords: i32 = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 3 && comment);
    print("PASS Groovy extension detection class def return and line comment highlighting\n");
}
