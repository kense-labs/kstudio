import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("lib/tool.rb") == ide_state::LANG_RUBY);
    assert(ide_state::detect_lang_id("Gemfile") == ide_state::LANG_RUBY);
    assert(ide_state::detect_language_label("lib/tool.rb") == "Ruby");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("def greet(name)\n  return \"hi #{name}\" # comment", syntax_lexer::LANG_RUBY, spans);
    var keywords: i32 = 0;
    var comment = false;
    syntax_lexer::tokenize_line("return \"hi\" # comment", syntax_lexer::LANG_RUBY, spans);
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 1 && comment);
    print("PASS Ruby extension detection method keyword and hash comment highlighting\n");
}
