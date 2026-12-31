import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("analysis.r") == ide_state::LANG_R);
    assert(ide_state::detect_lang_id("report.rmd") == ide_state::LANG_R);
    assert(ide_state::detect_language_label("analysis.r") == "R");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("result <- function(x) { return(x + 1) } # comment", syntax_lexer::LANG_R, spans);
    var keywords: i32 = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 2 && comment);
    print("PASS R extension detection function return and hash comment highlighting\n");
}
