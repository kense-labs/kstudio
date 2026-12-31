import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("app.ts") == ide_state::LANG_TS);
    assert(ide_state::detect_lang_id("view.tsx") == ide_state::LANG_TS);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("interface User { const id = 1; } // type", syntax_lexer::LANG_TS, spans);
    var keywords = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 2 && comment);
    print("PASS TypeScript extension detection interface keywords and comment highlighting\n");
}
