import std;
import kstudio from "..";
import kstudio.src.domain.lsp_protocol;

fn test_requests() {
    assert(!lsp_protocol::editor_reply_matches(0, 0, true, true, true));
    assert(!lsp_protocol::editor_reply_matches(42, 41, true, true, true));
    assert(!lsp_protocol::editor_reply_matches(42, 43, true, false, true));
    assert(!lsp_protocol::editor_reply_matches(42, 42, false, false, true));
    assert(!lsp_protocol::editor_reply_matches(42, 42, true, true, false));
    assert(lsp_protocol::editor_reply_matches(42, 42, true, true, true));
    assert(lsp_protocol::editor_reply_matches(42, 42, true, false, false));
}

fn test_hint_boundaries() {
    assert(!lsp_protocol::reference_line_fits(-1));
    assert(lsp_protocol::reference_line_fits(0));
    assert(lsp_protocol::reference_line_fits(2147483647));
    assert(!lsp_protocol::reference_line_fits(2147483648));
    assert(lsp_protocol::hint_coordinate(-1) == 0);
    assert(lsp_protocol::hint_coordinate(0) == 1);
    assert(lsp_protocol::hint_coordinate(2147483647) == 2147483648);
    assert(lsp_protocol::hint_coordinate(9223372036854775807) == 0);
    let line = "a😀字";
    for col in 0..6 {
        let byte = lsp_protocol::utf16_col_to_utf8(line, col);
        let actual = lsp_protocol::utf8_col_to_utf16(line, byte);
        assert(lsp_protocol::valid_hint_position(0, 1, col, actual) == (col != 2 && col <= 4));
    }
    assert(!lsp_protocol::valid_hint_position(-1, 3, 0, 0));
    assert(!lsp_protocol::valid_hint_position(3, 3, 0, 0));
    assert(!lsp_protocol::valid_hint_position(0, 1, -1, -1));
    assert(lsp_protocol::parameter_number(-1) == 0);
    assert(lsp_protocol::parameter_number(0) == 1);
    assert(lsp_protocol::parameter_number(1) == 2);
    assert(lsp_protocol::parameter_number(2147483647) == 2147483648);
}

fn main() {
    test_requests();
    test_hint_boundaries();
    print("PASS cursor anchoring, stale sequences, document revisions, reference lines, accessible coordinates, UTF-16 hint columns and parameter numbering\n");
}
