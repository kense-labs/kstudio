import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("Main.vb") == ide_state::LANG_VB);
    assert(ide_state::detect_lang_id("script.vbs") == ide_state::LANG_VB);
    assert(ide_state::detect_language_label("Main.vb") == "Visual Basic");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    var keywords: i32 = 0;
    var comment = false;
    syntax_lexer::tokenize_line("Public Class App", syntax_lexer::LANG_VB, spans);
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
    }
    syntax_lexer::tokenize_line("Public Function Run() As String ' comment", syntax_lexer::LANG_VB, spans);
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 3 && comment);
    print("PASS Visual Basic extension detection visibility class function and apostrophe comment highlighting\n");
}
