import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("views/home.hbs") == ide_state::LANG_HANDLEBARS);
    assert(ide_state::detect_lang_id("views/home.handlebars") == ide_state::LANG_HANDLEBARS);
    assert(ide_state::detect_language_label("views/home.hbs") == "Handlebars");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("<h1>{{if title}}{{title}}{{else}}Empty{{/if}}</h1>", syntax_lexer::LANG_HANDLEBARS, spans);
    var attrs: i32 = 0;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_ATTR { attrs += 1; }
    }
    assert(attrs >= 2);
    print("PASS Handlebars extension detection and mustache expression highlighting\n");
}
