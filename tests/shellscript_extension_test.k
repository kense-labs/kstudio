import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("build.sh") == ide_state::LANG_SHELL);
    assert(ide_state::detect_lang_id("build.zsh") == ide_state::LANG_SHELL);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("if echo ready; then # comment", syntax_lexer::LANG_SHELL, spans);
    var keyword = false;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keyword = true; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keyword && comment);
    print("PASS shellscript extension detection keyword and comment highlighting\n");
}
