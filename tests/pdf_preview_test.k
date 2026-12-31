import std;
import kstudio from "..";
import kstudio.src.domain.pdf_preview;

fn main() {
    assert(pdf_preview::is_pdf_path("docs/guide.pdf") && pdf_preview::is_pdf_path("GUIDE.PDF"));
    assert(!pdf_preview::is_pdf_path("docs/guide.pdf.txt"));
    var rel: u8[>..] = [];
    assert(pdf_preview::relative_path("/workspace", "/workspace/docs/guide.pdf", rel) && rel[..] == "docs/guide.pdf");
    assert(!pdf_preview::relative_path("/workspace", "/tmp/guide.pdf", rel));
    var html: u8[>..] = [];
    assert(pdf_preview::build_html("http://127.0.0.1:43123/res/token/docs/guide.pdf", "Guide <PDF>", html));
    assert(find(html[..], "application/pdf") >= 0 && find(html[..], "Guide &lt;PDF&gt;") >= 0);
    assert(!pdf_preview::build_html("https://evil.invalid/guide.pdf", "Guide", html));
    assert(!pdf_preview::build_html("http://127.0.0.1:43123/res/token/guide.pdf' onload='x", "Guide", html));
    print("PASS safe PDF detection, loopback resource URL and escaped preview HTML\n");
}
