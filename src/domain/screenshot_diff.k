// Pure-K screenshot comparison used by the Kense OS visual gate.
// Images are tightly bounded RGBA byte buffers. The comparison is deterministic
// and reports both the largest channel delta and the number of bad pixels.
namespace screenshot_diff;

import std;

struct DiffResult {
    pixels: i64 = 0,
    mismatched: i64 = 0,
    max_delta: i32 = 0,
    passed: bool = false,
}

fn channel_delta(a: u8, b: u8) -> i32
    ensures nonnegative: result >= 0
{
    return if a >= b { a - b } else { b - a };
}

fn compare_rgba(baseline: const u8[:], candidate: const u8[:], width: i64, height: i64,
               channel_threshold: i32, allowed_bad_pixels: i64, out: DiffResult&) -> bool
    requires dimensions: width > 0 && height > 0 && width <= 8192 && height <= 8192
    requires buffers: baseline.len == width * height * 4 && candidate.len == width * height * 4
    requires thresholds: channel_threshold >= 0 && channel_threshold <= 255 && allowed_bad_pixels >= 0
{
    out = DiffResult { pixels: width * height, .. };
    for p in out.pixels {
        let base = p * 4;
        var bad = false;
        for c in 4 {
            let d = channel_delta(baseline[base + c], candidate[base + c]);
            if d > out.max_delta { out.max_delta = d; }
            if d > channel_threshold { bad = true; }
        }
        if bad { out.mismatched += 1; }
    }
    out.passed = out.mismatched <= allowed_bad_pixels;
    return out.passed;
}
