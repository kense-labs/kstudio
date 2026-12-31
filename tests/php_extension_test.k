import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("index.php") == ide_state::LANG_PHP);
    assert(ide_state::detect_language_label("index.phtml") == "PHP");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("<?php class App { public function run() { return true; } } // entry", syntax_lexer::LANG_PHP, spans);
    var keywords: i32 = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 3 && comment);
    print("PASS PHP extension detection class visibility function and line comment highlighting\n");
}
