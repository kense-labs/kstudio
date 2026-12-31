import std;
import time;
import kstudio from "..";
import kstudio.src.domain.syntax_lexer;

fn count_kind(spans: const syntax_lexer::TokenSpan[:], kind: i32) -> i32 {
    var n: i32 = 0;
    for span in spans { if span.kind == kind { n += 1; } }
    return n;
}

fn main() {
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("fn render(value: i64) -> bool { return value > 0; } // sample", syntax_lexer::LANG_K, spans);
    assert(count_kind(spans, syntax_lexer::TOK_KEYWORD) >= 2);
    assert(count_kind(spans, syntax_lexer::TOK_FUNCTION) >= 1);
    assert(count_kind(spans, syntax_lexer::TOK_TYPE) >= 1);
    assert(count_kind(spans, syntax_lexer::TOK_NUMBER) >= 1);
    assert(count_kind(spans, syntax_lexer::TOK_COMMENT) == 1);
    syntax_lexer::tokenize_line("class Demo { string name = \"kstudio\"; }", syntax_lexer::LANG_CSHARP, spans);
    assert(count_kind(spans, syntax_lexer::TOK_KEYWORD) >= 1);
    assert(count_kind(spans, syntax_lexer::TOK_STRING) == 1);
    assert(count_kind(spans, syntax_lexer::TOK_BRACKET_0) >= 2);
    syntax_lexer::tokenize_line("def greet(name): # comment", syntax_lexer::LANG_PYTHON, spans);
    assert(count_kind(spans, syntax_lexer::TOK_KEYWORD) >= 1 && count_kind(spans, syntax_lexer::TOK_COMMENT) == 1);
    write_stdout("PASS colorize fixtures preserve token categories across K, C# and Python\n");
}
