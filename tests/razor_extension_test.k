import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("Pages/Index.razor") == ide_state::LANG_CSHARP);
    assert(ide_state::detect_lang_id("Views/Home.cshtml") == ide_state::LANG_CSHARP);
    assert(ide_state::detect_language_label("Pages/Index.razor") == "C#");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("@page \"/\" @code { private int count = 1; }", syntax_lexer::LANG_CSHARP, spans);
    var keywords: i32 = 0;
    for i in spans.len { if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; } }
    assert(keywords >= 2);
    print("PASS Razor and cshtml files use the C# embedded-code lexer\n");
}
