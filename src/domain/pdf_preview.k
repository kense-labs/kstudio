// Pure-K PDF preview HTML builder. The authenticated webview host serves the
// local PDF bytes and this module only accepts loopback resource URLs.
namespace pdf_preview;

import std;

fn is_pdf_path(path: const u8[:]) -> bool {
    return ends_with(path, ".pdf") || ends_with(path, ".PDF");
}

fn relative_path(root: const u8[:], full: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if root.len == 0 || full.len <= root.len || full[0..root.len] != root || full[root.len] != '/' { return false; }
    let rel = full[(root.len + 1)..full.len];
    if rel.len == 0 || rel.len > 512 { return false; }
    for c in rel { if c <= 32 || c == '\\' || c == '?' || c == '#' { return false; } }
    out.append(rel);
    return true;
}

fn safe_resource_url(url: const u8[:]) -> bool {
    if url.len == 0 || url.len > 2048 || !starts_with(url, "http://127.0.0.1:") { return false; }
    for c in url {
        if c <= 32 || c == '\'' || c == '"' || c == '<' || c == '>' || c == '\\' { return false; }
    }
    return true;
}

fn append_html_text(out: u8[>..]&, text: const u8[:]) {
    for c in text {
        if c == '&' { out.append("&amp;"); }
        else if c == '<' { out.append("&lt;"); }
        else if c == '>' { out.append("&gt;"); }
        else if c == '\'' { out.append("&#39;"); }
        else if c == '"' { out.append("&quot;"); }
        else { out.push(c); }
    }
}

fn build_html(url: const u8[:], title: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    if !safe_resource_url(url) || title.len > 128 { return false; }
    out.append("<!doctype html><html><head><meta charset='utf-8'><style>html,body{margin:0;height:100%;background:#202124}embed{width:100%;height:100%;border:0}</style><title>");
    append_html_text(out, title);
    out.append("</title></head><body><embed type='application/pdf' src='");
    append_html_text(out, url);
    out.append("'></body></html>");
    return true;
}
