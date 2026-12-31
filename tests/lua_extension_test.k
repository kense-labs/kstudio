import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;
import kstudio.src.domain.syntax_lexer;

fn main() {
    assert(ide_state::detect_lang_id("init.lua") == ide_state::LANG_LUA);
    assert(ide_state::detect_language_label("init.lua") == "Lua");
    var spans: syntax_lexer::TokenSpan[>..] = [];
    syntax_lexer::tokenize_line("local function greet(name) return 'hi ' .. name end -- comment", syntax_lexer::LANG_LUA, spans);
    var keywords: i32 = 0;
    var comment = false;
    var string = false;
    for i in spans.len {
        if spans[i].kind == syntax_lexer::TOK_KEYWORD { keywords += 1; }
        if spans[i].kind == syntax_lexer::TOK_COMMENT { comment = true; }
        if spans[i].kind == syntax_lexer::TOK_STRING { string = true; }
    }
    assert(keywords >= 3 && comment && string);
    print("PASS Lua extension detection local function string and double-dash comment highlighting\n");
}
