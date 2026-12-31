import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("build.ps1") == ide_state::LANG_POWERSHELL);
    assert(ide_state::detect_lang_id("module.psm1") == ide_state::LANG_POWERSHELL);
    assert(ide_state::detect_language_label("build.ps1") == "PowerShell");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("function Invoke-Build { return $true } # command", syntax_lexer::LANG_POWERSHELL, spans);
    var keywords: i32 = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 2 && comment);
    print("PASS PowerShell extension detection function return and hash comment highlighting\n");
}
