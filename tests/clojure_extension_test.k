import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("src/core.clj") == ide_state::LANG_CLOJURE);
    assert(ide_state::detect_language_label("src/core.cljs") == "Clojure");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("(defn greet [name] (str \"hi \" name)) ; comment", syntax_lexer::LANG_CLOJURE, spans);
    var keywords: i32 = 0;
    var comment = false;
    var string = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
        if spans[i].kind == syntax_lexer::TOK_STRING { string = true; }
    }
    assert(keywords >= 1 && comment && string);
    print("PASS Clojure extension detection defn keyword string and semicolon comment highlighting\n");
}
