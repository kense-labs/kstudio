import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("lib.rs") == ide_state::LANG_RUST);
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("pub fn main() { let value = 42; }", syntax_lexer::LANG_RUST, spans);
    var keywords: i32 = 0;
    var number = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_NUMBER { number = true; }
    }
    assert(keywords >= 2 && number);
    print("PASS Rust extension detection keyword and numeric highlighting\n");
}
