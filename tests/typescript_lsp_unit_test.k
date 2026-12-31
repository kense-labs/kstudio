import std;
import kstudio from "..";
import kstudio.src.infrastructure.lsp_client;
import kstudio.src.domain.syntax_lexer;

fn main() {
    lsp_client::clear_custom_servers();
    var spec = lsp_client::LspServerSpec { .. };
    lsp_client::register_custom_server(syntax_lexer::LANG_TS, "TypeScript Probe", "/bin/sh", "--stdio", "");
    assert(lsp_client::resolve_server_for_lang(syntax_lexer::LANG_TS, spec));
    assert(spec.lang_id == syntax_lexer::LANG_TS && spec.cmd.len > 0);
    assert(lsp_client::lang_id_name(syntax_lexer::LANG_TS) == "typescript");
    var init: u8[>..] = [];
    lsp_client::build_initialize_request_with_entry(7, "file:///tmp/project", "/tmp/project/src/main.ts", init);
    assert(find(init[..], "\"id\":7") >= 0 && find(init[..], "initialize") >= 0);
    var completion: u8[>..] = [];
    lsp_client::build_completion_request(8, "file:///tmp/project/src/main.ts", 4, 12, completion);
    assert(find(completion[..], "textDocument/completion") >= 0 && find(completion[..], "\"id\":8") >= 0);
    write_stdout("PASS pure K TypeScript LSP server selection and request encoding\n");
}
