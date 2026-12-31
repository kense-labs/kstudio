import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("Program.cs") == ide_state::LANG_CSHARP);
    assert(ide_state::detect_language_label("Program.cs") == "C#");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("public class Program { static void Main() { return; } } // entry", syntax_lexer::LANG_CSHARP, spans);
    var keywords: i32 = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 3 && comment);
    print("PASS C# extension detection class visibility and line comment highlighting\n");
}
