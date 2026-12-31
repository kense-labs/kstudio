import std;
import kstudio from "..";
import kstudio.src.domain.screenshot_diff;

fn main() {
    var baseline: u8[>..] = [0, 10, 20, 255, 100, 110, 120, 255, 1, 2, 3, 4, 9, 9, 9, 9];
    var candidate: u8[>..] = [0, 11, 20, 255, 100, 110, 120, 255, 8, 2, 3, 4, 9, 9, 9, 20];
    var result = screenshot_diff::DiffResult { .. };
    assert(screenshot_diff::compare_rgba(baseline[..], candidate[..], 2, 2, 1, 2, result));
    assert(result.pixels == 4 && result.mismatched == 2 && result.max_delta == 11 && result.passed);
    assert(!screenshot_diff::compare_rgba(baseline[..], candidate[..], 2, 2, 0, 0, result));
    assert(result.mismatched == 3 && !result.passed);
    assert(screenshot_diff::channel_delta(10, 3) == 7 && screenshot_diff::channel_delta(3, 10) == 7);
    print("PASS bounded RGBA screenshot diff threshold and mismatch budget\n");
}
