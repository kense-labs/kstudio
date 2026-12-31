import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("Materials/Basic.shader") == ide_state::LANG_SHADERLAB);
    assert(ide_state::detect_lang_id("effect.shaderlab") == ide_state::LANG_SHADERLAB);
    assert(ide_state::detect_language_label("Materials/Basic.shader") == "ShaderLab");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("Shader \"Custom/Test\" { Properties { _Color (\"Color\", Color) = (1,1,1,1) } }", syntax_lexer::LANG_SHADERLAB, spans);
    var keywords: i32 = 0;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
    }
    assert(keywords >= 1);
    print("PASS ShaderLab extension detection and shader keyword highlighting\n");
}
