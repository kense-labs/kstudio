import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;

fn main() {
    var lines: ide_state::DiffLine[>..] = [];
    ide_state::index_context(lines);
    for i in 80 {
        for j in 3 { lines.push(ide_state::DiffLine { kind: ide_state::DIFF_CTX, new_line: i * 4 + j + 1, .. }); }
        lines.push(ide_state::DiffLine { kind: ide_state::DIFF_ADD, .. });
    }
    lines.push(ide_state::DiffLine { kind: ide_state::DIFF_CTX, .. });
    ide_state::index_context(lines);
    lines[280].context_expanded = true;
    ide_state::index_context(lines);
    for i in 80 {
        for j in 3 {
            let row = lines[i * 4 + j];
            assert(row.context_start == i * 4 && row.context_end == i * 4 + 3);
            assert(ide_state::collapse_context(row.context_end - row.context_start, lines[row.context_start].context_expanded, true) == (i != 70));
        }
    }
    assert(lines[320].context_start == 320 && lines[320].context_end == 321);
    assert(!ide_state::collapse_context(2, false, true));
    assert(!ide_state::collapse_context(30, false, false));
    var sym = ide_state::OutlineSymbol { .. };
    assert(ide_state::extract_outline_line(" fn render_item() {", 5, sym));
    assert(sym.name[..] == "render_item" && sym.line == 5);
    print("PASS diff contexts, 80 independent regions, mid-region lookup, singleton tail, symbol extraction\n");
}
