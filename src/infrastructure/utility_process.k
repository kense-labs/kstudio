// Bounded utility-process wrapper for Kense OS background helpers.
namespace utility_process;

import std;
import src.infrastructure.open_vsx;

const MAX_COMMAND: i64 = 256;
const MAX_ARGUMENT: i64 = 2048;
const MAX_OUTPUT: i64 = 1048576;

fn run_capture(exe: const u8[:], arg1: const u8[:], arg2: const u8[:], timeout_ms: i32,
               output: u8[>..]&) -> bool
    requires command_bounded: exe.len > 0 && exe.len <= MAX_COMMAND
    requires arguments_bounded: arg1.len <= MAX_ARGUMENT && arg2.len <= MAX_ARGUMENT
    requires timeout_bounded: timeout_ms > 0 && timeout_ms <= 120000
{
    output.clear();
    let rc = open_vsx::run_cmd_capture(exe, arg1, arg2, "", "", timeout_ms, output);
    return rc == 0 && output.len <= MAX_OUTPUT;
}
