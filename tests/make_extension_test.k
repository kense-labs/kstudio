import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("project.mk") == ide_state::LANG_SHELL);
    assert(ide_state::detect_lang_id("Makefile") == ide_state::LANG_SHELL);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("all:; echo $(CC)", syntax_lexer::LANG_SHELL, spans);
    assert(spans.len >= 2);
    var saw_variable = false;
    for i in spans.len { if spans[i].kind == syntax_lexer::TOK_TYPE { saw_variable = true; } }
    assert(saw_variable);
    print("PASS Make extension detection and shell-compatible variable highlighting\n");
}
