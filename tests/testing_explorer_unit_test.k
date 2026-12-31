import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.test_runner;
import kstudio.src.domain.testing_state;

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-testing-explorer-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    var tests_dir: u8[>..] = [];
    tests_dir.append(root[..]); tests_dir.append("/tests");
    assert(os::make_dir_all(tests_dir[..]));
    var manifest: u8[>..] = [];
    manifest.append(root[..]); manifest.append("/k.kcl");
    assert(os::write_file_atomic(manifest[..], "name = testing-probe\n"));
    var suite: u8[>..] = [];
    suite.append(tests_dir[..]); suite.append("/sample_test.k");
    assert(os::write_file_atomic(suite[..], "fn test_alpha() {}\nfn test_beta() {}\nfn helper() {}\n"));

    assert(test_runner::detect_framework(root[..]) == test_runner::FRAMEWORK_K);
    assert(test_runner::framework_name(test_runner::FRAMEWORK_K) == "K Test");
    var items: testing_state::TestItem[>..] = [];
    assert(test_runner::discover_tests(root[..], items) == test_runner::FRAMEWORK_K);
    assert(items.len >= 3);
    var cases: i64 = 0;
    var saw_alpha = false;
    var saw_beta = false;
    for i in items.len {
        if items[i].kind == testing_state::TEST_KIND_CASE {
            cases += 1;
            if items[i].label[..] == "test_alpha" { saw_alpha = true; }
            if items[i].label[..] == "test_beta" { saw_beta = true; }
            assert(items[i].parent_idx >= 0);
        }
    }
    assert(cases == 2 && saw_alpha && saw_beta);
    var summary = testing_state::TestSummary { .. };
    for i in items.len {
        if items[i].kind == testing_state::TEST_KIND_CASE { items[i].status = testing_state::TEST_PASSED; }
    }
    summary = testing_state::compute_summary(items);
    assert(summary.total == 2 && summary.passed == 2 && testing_state::pass_rate_pct(summary.passed, summary.total) == 100);
    write_stdout("PASS pure K testing explorer framework detection, discovery tree and summary\n");
}
