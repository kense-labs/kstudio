import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("Sources/App.swift") == ide_state::LANG_SWIFT);
    assert(ide_state::detect_language_label("Sources/App.swift") == "Swift");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("public struct App { func run() { return true } } // entry", syntax_lexer::LANG_SWIFT, spans);
    var keywords: i32 = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 3 && comment);
    print("PASS Swift extension detection visibility struct func and line comment highlighting\n");
}
