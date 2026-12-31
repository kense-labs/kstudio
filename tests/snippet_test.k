import std;
import kstudio from "..";
import kstudio.src.domain.snippet;
import kstudio.src.domain.ide_state;

fn main() {
    var out: u8[>..] = [];
    var stops: snippet::Stop[>..] = [];
    assert(snippet::expand("$0${10:十}\n${2|a\\,b,c|}-$1-\\$4", out, stops));
    assert(out[..] == "十\na,b--$4" && stops.len == 4);
    assert(stops[0].number == 1 && stops[0].line == 1 && stops[0].start == 4);
    assert(stops[1].number == 2 && stops[1].start == 0 && stops[1].end == 3);
    assert(stops[2].number == 10 && stops[2].line == 0 && stops[2].end == 3);
    assert(stops[3].number == 0 && stops[3].start == 0);
    assert(snippet::step(0, true, 4) == 0 && snippet::step(2, false, 4) == 3);
    assert(snippet::expand("\n\n😀$12", out, stops) && stops.len == 2);
    assert(stops[1].number == 0 && stops[1].line == 2 && stops[1].start == 4);
    assert(!snippet::expand("${1:no closing brace", out, stops));
    assert(!snippet::expand("${1/x/y/}", out, stops));
    assert(!snippet::expand("${1|}", out, stops));
    assert(!snippet::expand("${1|a\\|}", out, stops));
    assert(!snippet::expand("$12345", out, stops));
    assert(ide_state::picker_row(999, 0) == -1 && ide_state::picker_row(999, 700) == 699);
    assert(ide_state::picker_row(-1, 2) == 0 && ide_state::picker_row(1, 2) == 1);
    assert(!ide_state::drop_path_fits(0, false) && ide_state::drop_path_fits(512, false));
    assert(!ide_state::drop_path_fits(513, false) && ide_state::drop_path_fits(256, true));
    assert(!ide_state::drop_path_fits(257, true));
    assert(ide_state::notification_visible(true, ide_state::NOTIF_ERROR));
    assert(!ide_state::notification_visible(true, ide_state::NOTIF_WARN));
    print("PASS numeric snippet ordering, escaping, UTF-8 columns, malformed templates, picker, drop and quiet mode boundaries\n");
}
