import std;
import os;
import kstudio from "..";
import kstudio.src.domain.syntax_lexer;
import kstudio.src.infrastructure.lsp_client;

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-type-hierarchy-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let file = str(dir[..], "/main.cpp");
    let source = "class Base {};\nclass Derived : public Base {};\nint main() { Derived value; return 0; }\n";
    assert(os::write_file_atomic(file[..], source));
    let compile_db = str("[{\"directory\":\"", dir[..], "\",\"file\":\"", file[..], "\",\"command\":\"clang++ -std=c++14 -c main.cpp\"}]");
    assert(os::write_file_atomic(str(dir[..], "/compile_commands.json"), compile_db[..]));
    var sess = lsp_client::LspSession { .. };
    assert(lsp_client::start(sess, syntax_lexer::LANG_C, dir[..], file[..]));
    defer lsp_client::stop(sess);
    assert(sess.cap_type_hierarchy);
    assert(lsp_client::did_open(sess, file[..], syntax_lexer::LANG_C, 1, source, "cpp"));
    var supers: lsp_client::LspLocation[>..] = [];
    let got = lsp_client::request_type_hierarchy(sess, file[..], 1, 8, true, supers);
    if !got { write_stdout(str("type hierarchy request failed cap=", sess.cap_type_hierarchy, " state=", sess.state, " stderr=", sess.stderr_log[..], "\n")); }
    assert(got);
    assert(supers.len > 0 && supers[0].line == 0 && ends_with(supers[0].path[..], file[..]));
    write_stdout("PASS live clangd type hierarchy returns Base for Derived\n");
}
