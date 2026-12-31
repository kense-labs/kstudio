import std;
import kstudio from "..";
import kstudio.src.infrastructure.webview_macos;

fn main() {
    let source = "# Math\n\nInline $E=mc^2$ and $$a^2+b^2=c^2$$\n\n```mermaid\ngraph TD\n  A-->B\n```\n";
    var html: u8[>..] = [];
    webview_macos::markdown_to_html(source, true, html);
    assert(find(html[..], "<span class='math'>E=mc^2</span>") >= 0);
    assert(find(html[..], "<div class='math-block'>a^2+b^2=c^2</div>") >= 0);
    assert(find(html[..], "<div class='mermaid'>") >= 0);
    assert(find(html[..], "graph TD") >= 0 && find(html[..], "A--&gt;B") >= 0);
    print("PASS Markdown math inline/display formulas and Mermaid fenced block rendering\n");
}
