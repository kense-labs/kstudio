import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("script.pl") == ide_state::LANG_PERL);
    assert(ide_state::detect_lang_id("Module.pm") == ide_state::LANG_PERL);
    assert(ide_state::detect_language_label("script.pl") == "Perl");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("use strict; my $value = 1; return $value; # comment", syntax_lexer::LANG_PERL, spans);
    var keywords: i32 = 0;
    var comment = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
    }
    assert(keywords >= 2 && comment);
    print("PASS Perl extension detection use/my/return keywords and hash comment highlighting\n");
}
