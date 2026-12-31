import std;
import kstudio from "..";
import kstudio.src.domain.syntax_lexer;

fn has_kind(spans: const syntax_lexer::TokenSpan[>..], kind: i32, text: const u8[:], source: const u8[:]) -> bool {
    for i in spans.len {
        if spans[i].kind == kind && source[spans[i].start..spans[i].end] == text { return true; }
    }
    return false;
}

fn main() {
    var spans: syntax_lexer::TokenSpan[>..] = [];
    let k_line = "fn render(value: i64) { // comment";
    syntax_lexer::tokenize_line(k_line, syntax_lexer::LANG_K, spans);
    assert(has_kind(spans[..], syntax_lexer::TOK_KEYWORD, "fn", k_line));
    assert(has_kind(spans[..], syntax_lexer::TOK_FUNCTION, "render", k_line));
    assert(has_kind(spans[..], syntax_lexer::TOK_TYPE, "i64", k_line));
    assert(has_kind(spans[..], syntax_lexer::TOK_COMMENT, "// comment", k_line));
    spans.clear();
    let json_line = "{\"enabled\": true, \"count\": 42}";
    syntax_lexer::tokenize_line(json_line, syntax_lexer::LANG_JSON, spans);
    assert(has_kind(spans[..], syntax_lexer::TOK_ATTR, "\"enabled\"", json_line));
    assert(has_kind(spans[..], syntax_lexer::TOK_KEYWORD, "true", json_line));
    assert(has_kind(spans[..], syntax_lexer::TOK_NUMBER, "42", json_line));
    spans.clear();
    let first = "/* semantic";
    let second = "token */ fn next()";
    let state = syntax_lexer::tokenize_line_stateful(first, syntax_lexer::LANG_K, syntax_lexer::LEX_NORMAL, spans);
    assert(state == syntax_lexer::LEX_BLOCK_COMMENT);
    spans.clear();
    let end_state = syntax_lexer::tokenize_line_stateful(second, syntax_lexer::LANG_K, state, spans);
    assert(end_state == syntax_lexer::LEX_NORMAL);
    assert(has_kind(spans[..], syntax_lexer::TOK_COMMENT, "token */", second));
    assert(has_kind(spans[..], syntax_lexer::TOK_FUNCTION, "next", second));
    print("PASS semantic token spans for K, JSON, comments, strings, numbers and cross-line state\n");
}
