// P2 editor slice: lexical bracket matching across string and comment forms.
import std;
import kstudio from "..";
import kstudio.src.domain.text_buffer;

fn main() {
    var b = text_buffer::TextBuffer { .. };
    text_buffer::load_text(b, "fn f() {\n    let a = '(]';\n    let b = `}`;\n    /* ignored { [ ( ] } */\n    let c = [1, {2: (3)}];\n}\n");

    // The opening brace must skip single quotes, backticks and block comments.
    b.cursor_line = 0;
    b.cursor_col = 7;
    let open_line, open_col = text_buffer::find_matching_bracket(b);
    assert(open_line == 5 && open_col == 0);

    // The closing brace resolves to the matching opening brace while preserving
    // mixed nesting inside the document.
    b.cursor_line = 5;
    b.cursor_col = 0;
    let close_line, close_col = text_buffer::find_matching_bracket(b);
    assert(close_line == 0 && close_col == 7);

    // A bracket-looking character inside a literal has no match.
    b.cursor_line = 1;
    b.cursor_col = 12;
    let literal_line, literal_col = text_buffer::find_matching_bracket(b);
    assert(literal_line == -1 && literal_col == -1);

    // The caret immediately after the nested array still highlights its opener.
    b.cursor_line = 4;
    b.cursor_col = 13;
    let nested_line, nested_col = text_buffer::find_matching_bracket(b);
    assert(nested_line == 4 && nested_col == 24);
    print("PASS bracket matching skips literals and block comments with mixed nesting\n");
}
