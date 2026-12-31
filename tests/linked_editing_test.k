import std;
import kstudio from "..";
import kstudio.src.domain.linked_editing;

import kstudio.src.domain.text_buffer;

fn main() {
    edits();
    let doc = "<!-- <row> -->\n<row text='</row>'>\n  <row><br><img/></row>\n  中文</row>";
    let outer = linked_editing::find_pair(doc, 17, true);
    let inner = linked_editing::find_pair(doc, find(doc, "<row><br>") + 1, true);
    assert(outer.opening == 16 && outer.closing == doc.len - 4 && outer.width == 3);
    assert(inner.opening > outer.opening && inner.closing < outer.closing);
    assert(linked_editing::find_pair(doc, inner.closing + 3, true).opening == inner.opening);
    assert(linked_editing::find_pair(doc, 7, true).width == 0);
    assert(linked_editing::find_pair("<a><b></a></b>", 1, false).width == 0);
    assert(linked_editing::find_pair("<a x='>' />", 1, false).width == 0);
    assert(linked_editing::find_pair("<script>'<a></a>'</script>", 10, true).width == 0);
    assert(linked_editing::find_pair("<节点><![CDATA[</节点>]]></节点>", 1, false).width == 6);
    assert(linked_editing::find_pair("<x:y\n a='>'>text</x:y>", 3, false).width == 3);
    assert(linked_editing::linked_span(1, 6, 2, 8));
    assert(!linked_editing::linked_span(1, 3, 2, 8));
    assert(!linked_editing::linked_span(1, 7, 2, 8));
    print("PASS paired names, nested tags, HTML void and raw elements, comments, CDATA, quotes, UTF-8 and malformed input\n");
}

fn edits() {
    var b = text_buffer::TextBuffer { .. };
    let original = "<node>\r\n  中文\n</node>";
    text_buffer::load_text(b, original);
    b.cursor_line = 2;
    b.cursor_col = 4;
    var session = linked_editing::start(b, false, 1, 7, 0);
    assert(session.active && session.closing && b.has_sel);
    assert(linked_editing::apply(b, session, "条目", 0));
    var out: u8[>..] = [];
    text_buffer::serialize_text(b, out);
    assert(out[..] == "<条目>\r\n  中文\n</条目>" && b.cursor_col == 8 && b.cursor_line == 2);
    assert(linked_editing::apply(b, session, "", -1));
    assert(text_buffer::line_text(b, 0) == "<条>" && text_buffer::line_text(b, 2) == "</条>");
    assert(text_buffer::undo(b) && text_buffer::undo(b));
    text_buffer::serialize_text(b, out);
    assert(out[..] == original && b.cursor_line == 2 && b.cursor_col == 6);
    assert(text_buffer::redo(b) && b.cursor_col == 8);
    text_buffer::load_text(b, "<a>中文</a>");
    b.cursor_col = 12;
    session = linked_editing::start(b, false, 1, 8, 0);
    assert(session.active && session.closing);
    assert(linked_editing::apply(b, session, "span", 0));
    assert(text_buffer::line_text(b, 0) == "<span>中文</span>" && b.cursor_col == 18);
    assert(linked_editing::apply(b, session, "x", 0));
    assert(text_buffer::line_text(b, 0) == "<spanx>中文</spanx>" && b.cursor_col == 20);
    assert(!linked_editing::apply(b, session, " ", 0) && !session.active);
    assert(text_buffer::undo(b) && text_buffer::line_text(b, 0) == "<span>中文</span>");
    print("PASS grouped undo/redo, closing-tag caret, mixed EOL, UTF-8 backspace, same-line offsets and stop on whitespace\n");
}
