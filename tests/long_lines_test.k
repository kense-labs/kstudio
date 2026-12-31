// P2 editor slice: large-file mode preserves long documents and fails closed.
import std;
import kstudio from "..";
import kstudio.src.domain.text_buffer;

fn main() {
    assert(!text_buffer::large_file_shape(true, 0, 0));
    assert(text_buffer::large_file_shape(false, 0, 0));
    assert(text_buffer::large_file_shape(true, text_buffer::LARGE_FILE_BYTES + 1, 1));
    assert(text_buffer::large_file_shape(true, 1, text_buffer::LARGE_FILE_LINES + 1));

    var b = text_buffer::TextBuffer { .. };
    var src: u8[>..] = [];
    for _ in text_buffer::LARGE_FILE_LINES { src.append("x\n"); }
    text_buffer::load_text(b, src[..]);
    assert(b.large_file_mode && b.lines.len == text_buffer::LARGE_FILE_LINES + 1);
    var out: u8[>..] = [];
    text_buffer::serialize_text(b, out);
    assert(out[..] == src[..]);
    print("PASS long-line thresholds and large-file roundtrip\n");
}
