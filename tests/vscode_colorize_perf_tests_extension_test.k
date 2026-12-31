import std;
import time;
import kstudio from "..";
import kstudio.src.domain.syntax_lexer;

fn main() {
    let fixtures = [
        "fn render(value: i64) -> bool { return value > 0; } // sample",
        "class Demo { string name = \"kstudio\"; }",
        "def greet(name): # comment",
        "const result = items.map((item) => item.value + 1);"
    ];
    var spans: syntax_lexer::TokenSpan[>..] = [];
    let start = time::monotonic_ns();
    var total: i64 = 0;
    for _ in 100 {
        for i in fixtures.len {
            let lang = if i == 0 { syntax_lexer::LANG_K }
                       else if i == 1 { syntax_lexer::LANG_CSHARP }
                       else if i == 2 { syntax_lexer::LANG_PYTHON }
                       else { syntax_lexer::LANG_TS };
            syntax_lexer::tokenize_line(fixtures[i], lang, spans);
            assert(spans.len > 0 && spans.len <= syntax_lexer::MAX_LINE_TOKENS);
            total += spans.len;
        }
    }
    let elapsed = time::monotonic_ns() - start;
    assert(total > 0 && elapsed > 0);
    print("PASS colorize benchmark fixtures iterations=100 spans=", total, " elapsed_ns=", elapsed, "\n");
}
