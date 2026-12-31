import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("src/app.coffee") == ide_state::LANG_COFFEESCRIPT);
    assert(ide_state::detect_language_label("src/app.litcoffee") == "CoffeeScript");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    var keywords: i32 = 0;
    var comment = false;
    syntax_lexer::tokenize_line("class Greeter extends Base", syntax_lexer::LANG_COFFEESCRIPT, spans);
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
    }
    syntax_lexer::tokenize_line("greet: (name) -> \"hi #{name}\" # comment", syntax_lexer::LANG_COFFEESCRIPT, spans);
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 1 && comment);
    print("PASS CoffeeScript extension detection class keyword and hash comment highlighting\n");
}
