import std;
import kstudio from "..";
import kstudio.src.domain.simple_browser;

fn main() {
    var st = simple_browser::BrowserState { .. };
    assert(simple_browser::navigate(st, "https://kense.dev/") && st.current_url[..] == "https://kense.dev/");
    assert(simple_browser::navigate(st, "https://kense.dev/docs") && simple_browser::can_back(st));
    assert(simple_browser::back(st) && st.current_url[..] == "https://kense.dev/");
    assert(simple_browser::forward(st) && st.current_url[..] == "https://kense.dev/docs");
    assert(!simple_browser::navigate(st, "javascript:alert(1)"));
    assert(!simple_browser::navigate(st, "https://user@example.com/"));
    print("PASS authenticated webview browser navigation history and URL safety\n");
}
