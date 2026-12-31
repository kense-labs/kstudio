import std;
import kstudio from "..";
import kstudio.src.domain.snippet;
import kstudio.src.infrastructure.ext_declarative;

fn main() {
    ext_declarative::clear_all_contributions();
    ext_declarative::register_builtin_emmet();
    assert(ext_declarative::snippet_count() == 7);
    var div_body: u8[>..] = [];
    var div_stops: snippet::Stop[>..] = [];
    for i in ext_declarative::snippet_count() {
        let sn = ext_declarative::snippet_at(i);
        if sn.prefix[..] == "div" {
            assert(sn.lang_id == 11);
            assert(snippet::expand(sn.body[..], div_body, div_stops));
            assert(div_body[..] == "<div>\n\t\n</div>" && div_stops.len == 1);
        }
    }
    var html_body: u8[>..] = [];
    var html_stops: snippet::Stop[>..] = [];
    for i in ext_declarative::snippet_count() {
        let sn = ext_declarative::snippet_at(i);
        if sn.prefix[..] == "html5" {
            assert(snippet::expand(sn.body[..], html_body, html_stops));
            assert(find(html_body[..], "<!doctype html>") == 0 && find(html_body[..], "<meta charset=\"UTF-8\">") >= 0);
            assert(html_stops.len == 4);
        }
    }
    print("PASS built-in Emmet HTML abbreviations, HTML language binding and tabstop expansion\n");
}
