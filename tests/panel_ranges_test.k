import std;
import kstudio from "..";
import kstudio.src.infrastructure.k_tools;
import kstudio.src.domain.ide_state;

fn main() {
    assert(ide_state::next_output_channel(ide_state::OUT_CH_K_TOOL) == ide_state::OUT_CH_GIT);
    assert(ide_state::next_output_channel(ide_state::OUT_CH_GIT) == ide_state::OUT_CH_UPDATER);
    assert(ide_state::next_output_channel(ide_state::OUT_CH_UPDATER) == ide_state::OUT_CH_K_TOOL);
    assert(ide_state::next_output_channel(-1) == ide_state::OUT_CH_K_TOOL);
    assert(ide_state::output_lock_end(true, 3, 10) == 3);
    assert(ide_state::output_lock_end(false, 3, 10) == 10);
    assert(!k_tools::diagnostic_range_valid(-1, 1, 1));
    assert(!k_tools::diagnostic_range_valid(0, 0, 1));
    assert(k_tools::diagnostic_range_valid(511, 512, 512));
    assert(!k_tools::diagnostic_range_valid(511, 513, 513));
    var ds: k_tools::DiagnosticItem[>..] = [];
    k_tools::parse_diagnostics("a.k:2: error: unresolved\r\n  bad\r\n  ^~~\r\nb.k:3: warning: unused\nx\n^", ds);
    assert(ds.len == 2 && ds[0].source_line[..] == "  bad" && ds[0].start_col == 2 && ds[0].end_col == 5);
    assert(ds[1].severity == 1 && ds[1].start_col == 0 && ds[1].end_col == 1);
    k_tools::parse_diagnostics("a.k:4: error: stale\nx\n  ^\na.k:7: warning: utf8\n中文\n ^\na.k:8: error: no marker", ds);
    assert(ds.len == 3 && ds[0].end_col == 0 && ds[1].end_col == 0 && ds[2].end_col == 0);
    write_stdout("PASS channel cycle, lock bounds, CRLF, multiple markers, UTF-8 and invalid ranges\n");
}
