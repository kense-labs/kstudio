import std;
import kstudio from "..";
import kstudio.src.domain.terminal_suggest;

fn main() {
    var out: terminal_suggest::Suggestion[>..] = [];
    assert(terminal_suggest::suggest("ma", 2, out) == 1 && out[0].label[..] == "make");
    assert(terminal_suggest::suggest("g", 1, out) >= 2 && out[0].label[..] == "git");
    assert(terminal_suggest::suggest("git c", 5, out) == 0);
    assert(terminal_suggest::suggest("he", 2, out) == 1 && out[0].kind == 2 && out[0].insert_text[..] == "help");
    assert(terminal_suggest::suggest("", 0, out) == 0);
    print("PASS bounded terminal command and shell builtin suggestions\n");
}
