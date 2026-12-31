// KStudio Domain Layer: Testing Explorer State Machine & Summary Invariants.
// Pure domain module with zero OS/UI dependencies — formally verified via `k verify --solver builtin`.

namespace testing_state;

import std;

const TEST_IDLE:    i32 = 0;
const TEST_QUEUED:  i32 = 1;
const TEST_RUNNING: i32 = 2;
const TEST_PASSED:  i32 = 3;
const TEST_FAILED:  i32 = 4;
const TEST_SKIPPED: i32 = 5;

const TEST_KIND_SUITE: i32 = 0;
const TEST_KIND_FILE:  i32 = 1;
const TEST_KIND_CASE:  i32 = 2;

struct TestItem {
    id:          u8[..96]  = "",
    label:       u8[..96]  = "",
    file_path:   u8[..256] = "",
    runner:      u8[..24]  = "", // "k", "cargo", "pytest", "bun", "ext"
    line:        i64       = 0,
    kind:        i32       = TEST_KIND_CASE,
    parent_idx:  i32       = -1,
    status:      i32       = TEST_IDLE,
    duration_ms: i64       = 0,
    expanded:    bool      = true,
    message:     u8[..256] = "",
}

struct TestSummary {
    total:   i64 = 0,
    passed:  i64 = 0,
    failed:  i64 = 0,
    running: i64 = 0,
    skipped: i64 = 0,
}

fn clamp_test_status(st: i32) -> i32
    ensures valid: result >= TEST_IDLE && result <= TEST_SKIPPED
{
    if st < TEST_IDLE || st > TEST_SKIPPED { return TEST_IDLE; }
    return st;
}

// Aggregate child test status into parent suite status:
// Precedence: FAILED > RUNNING > QUEUED > PASSED > SKIPPED > IDLE.
fn aggregate_suite_status(cur: i32, child: i32) -> i32
    requires valid_cur: cur >= TEST_IDLE && cur <= TEST_SKIPPED
    requires valid_child: child >= TEST_IDLE && child <= TEST_SKIPPED
    ensures valid_out: result >= TEST_IDLE && result <= TEST_SKIPPED
    ensures failed_dominates: !(cur == TEST_FAILED || child == TEST_FAILED) || result == TEST_FAILED
{
    if cur == TEST_FAILED || child == TEST_FAILED { return TEST_FAILED; }
    if cur == TEST_RUNNING || child == TEST_RUNNING { return TEST_RUNNING; }
    if cur == TEST_QUEUED || child == TEST_QUEUED { return TEST_QUEUED; }
    if cur == TEST_PASSED || child == TEST_PASSED { return TEST_PASSED; }
    if cur == TEST_SKIPPED || child == TEST_SKIPPED { return TEST_SKIPPED; }
    return TEST_IDLE;
}

fn is_terminal_status(st: i32) -> bool
    requires valid_st: st >= TEST_IDLE && st <= TEST_SKIPPED
    ensures exact: result == (st == TEST_PASSED || st == TEST_FAILED || st == TEST_SKIPPED)
{
    return st == TEST_PASSED || st == TEST_FAILED || st == TEST_SKIPPED;
}

fn pass_rate_pct(passed: i64, total: i64) -> i64
    requires valid_total: total >= 0 && total <= 1000000
    requires valid_passed: passed >= 0 && passed <= total
    ensures bounded: result >= 0 && result <= 100
    ensures zero_when_empty: !(total == 0) || result == 0
    ensures full_when_all_pass: !(total > 0 && passed == total) || result == 100
{
    if total == 0 { return 0; }
    return (passed * 100) / total;
}

fn compute_summary(items: const TestItem[>..]&) -> TestSummary {
    var s = TestSummary { .. };
    for i in items.len {
        if items[i].kind != TEST_KIND_CASE { continue; }
        s.total += 1;
        if items[i].status == TEST_PASSED { s.passed += 1; }
        else if items[i].status == TEST_FAILED { s.failed += 1; }
        else if items[i].status == TEST_RUNNING || items[i].status == TEST_QUEUED { s.running += 1; }
        else if items[i].status == TEST_SKIPPED { s.skipped += 1; }
    }
    return s;
}
