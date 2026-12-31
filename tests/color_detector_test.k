import std;
import kstudio from "..";
import kstudio.src.domain.color_detector;

fn main() {
    var c = color_detector::ColorValue { .. };
    let line = "background: #12aBc3; border: #01020380";
    assert(color_detector::find_at(line, 16, c) && c.r == 0x12 && c.g == 0xAB && c.b == 0xC3 && c.a == 255);
    assert(color_detector::find_at(line, 35, c) && c.r == 1 && c.g == 2 && c.b == 3 && c.a == 0x80 && c.end - c.start == 9);
    assert(!color_detector::find_at("color: #12xz00", 10, c));
    // A caller at the end of a line is valid and must not read past it.
    assert(color_detector::find_at("color: #123456", 14, c) && c.end == 14);
    assert(!color_detector::parse_hex("#12345", 0, c));
    print("PASS color hit testing, RGB/RGBA hex decoding and malformed input rejection\n");
}
