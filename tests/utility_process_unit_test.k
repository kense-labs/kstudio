import std;
import kstudio from "..";
import kstudio.src.infrastructure.utility_process;

fn main() {
    var output: u8[>..] = [];
    assert(utility_process::run_capture("/bin/echo", "utility-ok", "", 3000, output));
    assert(output[..] == "utility-ok\n");
    output.clear();
    assert(!utility_process::run_capture("/bin/definitely-missing-kstudio-helper", "", "", 3000, output));
    print("PASS bounded utility process wrapper captures output and fails closed on missing helper\n");
}
