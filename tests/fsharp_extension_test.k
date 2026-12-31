import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("Program.fs") == ide_state::LANG_FSHARP);
    assert(ide_state::detect_language_label("Program.fsx") == "F#");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("let greet name = if name = \"K\" then name else \"unknown\" // sample", syntax_lexer::LANG_FSHARP, spans);
    var keywords: i32 = 0;
    var comment = false;
    var string = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
        if spans[i].kind == syntax_lexer::TOK_STRING { string = true; }
    }
    assert(keywords >= 3 && comment && string);
    print("PASS F# extension detection let and conditional keywords string and comment highlighting\n");
}
