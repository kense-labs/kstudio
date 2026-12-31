import std;
import kstudio from "..";
import kstudio.src.infrastructure.process_explorer;

fn main() {
    var one = process_explorer::ProcessInfo { .. };
    assert(process_explorer::parse_line(" 42 /usr/bin/kstudio", one));
    assert(one.pid == 42 && one.name[..] == "/usr/bin/kstudio");
    assert(!process_explorer::parse_line("bad process", one));
    var rows: process_explorer::ProcessInfo[>..] = [];
    let count = process_explorer::parse(" 1 launchd\n 42 kstudio\nnot-a-row\n", rows);
    assert(count == 2 && rows[1].pid == 42);
    var live: process_explorer::ProcessInfo[>..] = [];
    assert(process_explorer::list(live) && live.len > 0 && live.len <= process_explorer::MAX_PROCESS_ROWS);
    print("PASS bounded process explorer parses fixture rows and lists live processes\n");
}
