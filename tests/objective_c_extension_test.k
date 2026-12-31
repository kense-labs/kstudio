import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("ViewController.m") == ide_state::LANG_OBJC);
    assert(ide_state::detect_lang_id("ViewController.mm") == ide_state::LANG_OBJC);
    assert(ide_state::detect_language_label("ViewController.m") == "Objective-C");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("@interface App : NSObject @end // declaration", syntax_lexer::LANG_OBJC, spans);
    var attr = false;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_ATTR { attr = true; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(attr && comment);
    print("PASS Objective-C extension .m/.mm detection attribute and line comment highlighting\n");
}
