import std;
import kstudio from "..";
import kstudio.src.infrastructure.lsp_client;

fn main() {
    var out: lsp_client::LspSemanticToken[>..] = [];
    let raw = "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"data\":[0,0,2,1,0,0,4,3,0,0,1,0,5,0,1,2,0,0,6,2]}}";
    assert(lsp_client::parse_semantic_token_response(raw, out));
    assert(out.len == 4);
    assert(out[0].line == 0 && out[0].start_u16 == 0 && out[0].length_u16 == 2 && out[0].token_type == 1);
    assert(out[1].line == 0 && out[1].start_u16 == 4 && out[1].length_u16 == 3);
    assert(out[2].line == 1 && out[2].start_u16 == 0);
    assert(out[3].line == 3 && out[3].start_u16 == 0 && out[3].token_type == 6);
    out.clear();
    assert(!lsp_client::parse_semantic_token_response("{\"result\":{\"data\":[0,0,1]}}", out));
    print("PASS LSP semantic token delta decoding, bounds and malformed response rejection\n");
}
