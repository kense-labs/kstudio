import std;
import kstudio from "..";
import kstudio.src.infrastructure.stdio_proc;

fn test_utf16_encoding() {
    var out: u8[>..] = [];
    assert(stdio_proc::utf8_to_utf16le("A", out));
    assert(out.len == 4 && out[0] == 0x41 && out[1] == 0 && out[2] == 0 && out[3] == 0);

    out.clear();
    assert(stdio_proc::utf8_to_utf16le("中😀", out));
    // U+4E2D, followed by the UTF-16 surrogate pair D83D DE00, and NUL.
    assert(out.len == 8);
    assert(out[0] == 0x2D && out[1] == 0x4E);
    assert(out[2] == 0x3D && out[3] == 0xD8);
    assert(out[4] == 0x00 && out[5] == 0xDE);
    assert(out[6] == 0 && out[7] == 0);

    out.clear();
    assert(!stdio_proc::utf8_to_utf16le("\xF0\x28\x8C\x28", out));
}

fn main() {
    test_utf16_encoding();
    write_stdout("PASS Win32 UTF-8 to UTF-16 process boundary encoding\n");
}
