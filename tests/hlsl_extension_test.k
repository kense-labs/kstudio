import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("shader.hlsl") == ide_state::LANG_HLSL);
    assert(ide_state::detect_lang_id("lighting.fx") == ide_state::LANG_HLSL);
    assert(ide_state::detect_language_label("shader.hlsl") == "HLSL");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("float4 main(float3 pos) : SV_Target { return float4(1, 1, 1, 1); } // shader", syntax_lexer::LANG_HLSL, spans);
    var keywords: i32 = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 2 && comment);
    print("PASS HLSL extension detection shader types return and line comment highlighting\n");
}
