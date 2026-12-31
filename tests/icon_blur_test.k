import std;
import math;
import kstudio from "..";
import kstudio.src.infrastructure.icon_blur;

fn check_limits() {
    var rgba = [73 as u8; 16385];
    assert(!icon_blur::apply(rgba[..16383], 1));
    assert(!icon_blur::apply(rgba[..], 0));
    for sigma in [-0.01, 12.0001, INF, -INF, NAN] {
        assert(!icon_blur::apply(rgba[..16384], sigma));
    }
    assert(icon_blur::apply(rgba[..16384], 0));
    assert(icon_blur::apply(rgba[..16384], 1e-290));
    for b in rgba { assert(b == 73); }
    assert(icon_blur::apply(rgba[..16384], 12));
    assert(rgba[3] > 0 && rgba[3] < 73 && rgba[16384] == 73);
    assert(!icon_blur::kernel_fits(16384, 37) && !icon_blur::kernel_fits(16384, -1));
}

fn check_impulse() {
    var rgba = [0 as u8; 16384];
    // Transparent green must never fringe the red source.
    for i in 4096 { rgba[4 * i + 1] = 255; }
    let center = 4 * (32 * 64 + 32);
    rgba[center] = 255;
    rgba[center + 1] = 0;
    rgba[center + 3] = 255;
    assert(icon_blur::apply(rgba[..], 1));
    // Independently rounded 2D Gaussian at integer offsets 0..2.
    let expected = [41, 25, 5, 25, 15, 3, 5, 3, 1];
    for y in 64 {
        for x in 64 {
            let i = 4 * (y * 64 + x);
            let dx = abs(x - 32);
            let dy = abs(y - 32);
            let alpha = if dx > 2 || dy > 2 { 0 } else { expected[3 * dy + dx] };
            assert(rgba[i + 3] == alpha);
            assert(rgba[i] == (if alpha > 0 { 255 } else { 0 }));
            assert(rgba[i + 1] == 0 && rgba[i + 2] == 0);
        }
    }
    var mixed = [0 as u8; 16384];
    mixed[center - 4] = 255;
    mixed[center - 1] = 255;
    mixed[center + 6] = 255;
    mixed[center + 7] = 128;
    assert(icon_blur::apply(mixed[..], 1));
    assert(mixed[center] == 170 && mixed[center + 1] == 0);
    assert(mixed[center + 2] == 85 && mixed[center + 3] == 37);
}

fn check_edges() {
    var rgba = [255 as u8; 16384];
    assert(icon_blur::apply(rgba[..], 1));
    for k in [0, 63, 64 * 63, 4095] { assert(rgba[4 * k + 3] == 125); }
    for k in [32, 32 * 64, 32 * 64 + 63, 64 * 63 + 32] { assert(rgba[4 * k + 3] == 178); }
    for y in 3..61 {
        for x in 3..61 { assert(rgba[4 * (y * 64 + x) + 3] == 255); }
    }
}

fn main() {
    check_limits();
    check_impulse();
    check_edges();
    print("PASS Gaussian blur limits, symmetry, premultiplied colors and transparent edges\n");
}
