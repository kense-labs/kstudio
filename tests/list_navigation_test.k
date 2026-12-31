import std;
import kstudio from "..";
import kstudio.src.domain.workspace;

fn main() {
    assert(kense_workspace::list_move(-1, 1, 0) == -1);
    assert(kense_workspace::list_move(-1, 1, 15) == 0);
    assert(kense_workspace::list_move(3, -1000000, 1000000) == 0);
    assert(kense_workspace::list_move(999999, 1000000, 1000000) == 999999);
    for i in 80 {
        for page in 24 {
            let rows = page + 1;
            let top = kense_workspace::list_reveal(20, i, rows);
            assert(top >= 0 && top <= i && i < top + rows);
            assert(kense_workspace::list_reveal(top, i, rows) == top);
            assert(kense_workspace::list_move(i, rows, 80) == (if i + rows > 79 { 79 } else { i + rows }));
            assert(kense_workspace::list_move(i, -rows, 80) == (if i < rows { 0 } else { i - rows }));
        }
        assert(kense_workspace::list_selected(i, 22, 37) == (i >= 22 && i <= 37));
        assert(kense_workspace::list_selected(i, 37, 22) == kense_workspace::list_selected(i, 22, 37));
        assert(!kense_workspace::list_selected(i, -1, 1));
    }
    print("PASS empty and million-row bounds, page navigation, minimal reveal and reversible range selection\n");
}
