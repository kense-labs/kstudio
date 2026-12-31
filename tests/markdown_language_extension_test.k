import std;
import kstudio from "..";
import kstudio.src.infrastructure.webview_macos;

fn main() {
    let source = "# Title\n\n- item & one\n> quote\n\n```k\nfn main() {}\n```\n";
    var dark: u8[>..] = [];
    var light: u8[>..] = [];
    webview_macos::markdown_to_html(source, true, dark);
    webview_macos::markdown_to_html(source, false, light);
    assert(find(dark[..], "<h1>Title</h1>") >= 0);
    assert(find(dark[..], "<li>item &amp; one</li>") >= 0);
    assert(find(dark[..], "<blockquote>quote</blockquote>") >= 0);
    assert(find(dark[..], "<pre><code>fn main() {}\n</code></pre>") >= 0);
    assert(find(dark[..], "background:#18181B") >= 0);
    assert(find(light[..], "background:#FFFFFF") >= 0);
    assert(find(light[..], "color:#18181B") >= 0);
    print("PASS Markdown language extension headings lists quotes fenced code escaping and theme output\n");
}
