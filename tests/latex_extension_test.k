import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("paper.tex") == ide_state::LANG_LATEX);
    assert(ide_state::detect_lang_id("article.cls") == ide_state::LANG_LATEX);
    assert(ide_state::detect_language_label("paper.tex") == "LaTeX");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("\\section{Results} % comment", syntax_lexer::LANG_LATEX, spans);
    var keywords: i32 = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 1 && comment);
    print("PASS LaTeX extension detection section command and percent comment highlighting\n");
}
