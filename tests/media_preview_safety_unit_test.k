import std;
import kstudio from "..";
import kstudio.src.domain.ide_state;

fn main() {
    assert(ide_state::is_image_ext("photo.png"));
    assert(ide_state::is_image_ext("PHOTO.JPEG"));
    assert(ide_state::is_image_ext("icon.icns"));
    assert(!ide_state::is_image_ext("notes.md"));
    assert(!ide_state::looks_binary("plain text editor content\n"));
    var binary: u8[>..] = [];
    binary.append("header"); binary.push(0); binary.append("payload");
    assert(ide_state::looks_binary(binary[..]));
    var noisy: u8[>..] = [];
    for _ in 64 { noisy.push(1); }
    assert(ide_state::looks_binary(noisy[..]));
    print("PASS media preview extension detection and binary safety checks\n");
}
