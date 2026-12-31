// Separable SVG Gaussian blur at the icon's raster resolution.
namespace icon_blur;

import std;
import math;

const EDGE: i64 = 64;
const BYTES: i64 = EDGE * EDGE * 4;
const MAX_RADIUS: i64 = 36;

fn kernel_fits(bytes: i64, radius: i64) -> bool
    ensures bounds: !result || (bytes == BYTES && radius >= 0 && radius <= MAX_RADIUS)
    ensures accept: bytes != BYTES || radius < 0 || radius > MAX_RADIUS || result
{
    return bytes == BYTES && radius >= 0 && radius <= MAX_RADIUS;
}

fn offset(x: i64, y: i64) -> i64
    requires inside: x >= 0 && x < EDGE && y >= 0 && y < EDGE
    ensures channels: result >= 0 && result + 3 < BYTES
    ensures row_major: result == (y * EDGE + x) * 4
{
    return (y * EDGE + x) * 4;
}

fn channel(value: f64) -> u8 {
    return round(clamp(value, 0.0, 255.0)) as u8;
}

struct Kernel {
    weights: f64[MAX_RADIUS + 1],
    radius: i64,
}

fn prepare(bytes: i64, sigma: f64, k: Kernel&) -> bool {
    if !is_finite(sigma) || sigma < 0 || sigma > 12 { return false; }
    k.radius = 0;
    k.weights[0] = 1;
    // Below this threshold even the nearest off-centre weight rounds to
    // zero in f64. Avoid dividing by zero for subnormal sigma.
    if sigma < 0.01 { return kernel_fits(bytes, 0); }

    // Normalize across the full support only once. Omitting off-canvas
    // samples in each pass then treats the exterior as transparent black.
    k.radius = ceil(3 * sigma) as i64;
    if !kernel_fits(bytes, k.radius) { return false; }
    var total: f64 = 1;
    var i: i64 = 1;
    let limit = k.weights.len;
    while i < limit && i <= k.radius
        invariant 1 <= i && i <= limit
        decreases limit - i
    {
        let d = i / sigma;
        k.weights[i] = exp(-0.5 * d * d);
        total += 2 * k.weights[i];
        i += 1;
    }
    for j in k.radius + 1 { k.weights[j] /= total; }
    return true;
}

fn apply(rgba: u8[:], sigma: f64) -> bool { return apply_axes(rgba, sigma, sigma); }

fn apply_axes(rgba: u8[:], horizontal: f64, vertical: f64) -> bool {
    var h = Kernel { .. };
    var v = Kernel { .. };
    if !prepare(rgba.len, horizontal, h) || !prepare(rgba.len, vertical, v) { return false; }
    if h.radius == 0 && v.radius == 0 { return true; }

    // The horizontal intermediate holds full-precision premultiplied RGB
    // and alpha. All input has been read before we overwrite any pixel.
    var rows: f64[>..] = [];
    rows.resize(BYTES, 0);
    for y in EDGE {
        for x in EDGE {
            let dst = offset(x, y);
            for sx in max(0, x - h.radius)..min(EDGE, x + h.radius + 1) {
                let src = offset(sx, y);
                let alpha = h.weights[abs(x - sx)] * rgba[src + 3];
                rows[dst + 3] += alpha;
                for c in 3 { rows[dst + c] += alpha * rgba[src + c]; }
            }
        }
    }
    for y in EDGE {
        for x in EDGE {
            var pixel = [0 as f64; 4];
            for sy in max(0, y - v.radius)..min(EDGE, y + v.radius + 1) {
                let src = offset(x, sy);
                let weight = v.weights[abs(y - sy)];
                for c in 4 { pixel[c] += weight * rows[src + c]; }
            }
            let dst = offset(x, y);
            let alpha = channel(pixel[3]);
            rgba[dst + 3] = alpha;
            for c in 3 {
                rgba[dst + c] = if alpha == 0 { 0 } else { channel(pixel[c] / pixel[3]) };
            }
        }
    }
    return true;
}
