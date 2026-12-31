import std;
import kstudio from "..";
import kstudio.src.infrastructure.exthost_bridge;

fn main() {
    var s = exthost_bridge::ExtHostSession { .. };
    s.rx_buf.append("{\"method\":\"first\"}\n{\"method\":\"second\"}");
    var line: u8[>..] = [];
    assert(exthost_bridge::pop_buffered_line(s, line));
    assert(line[..] == "{\"method\":\"first\"}");
    assert(!exthost_bridge::pop_buffered_line(s, line));
    s.rx_buf.append("\n");
    assert(exthost_bridge::pop_buffered_line(s, line));
    assert(line[..] == "{\"method\":\"second\"}");
    assert(s.rx_buf.len == 0);

    s.rx_buf.append("\n\npartial");
    assert(exthost_bridge::pop_buffered_line(s, line));
    assert(line.len == 0);
    s.rx_buf.append("\n");
    assert(exthost_bridge::pop_buffered_line(s, line));
    assert(line.len == 0);
    assert(exthost_bridge::pop_buffered_line(s, line));
    assert(line[..] == "partial");
    assert(s.rx_buf.len == 0);
    write_stdout("PASS pure K extension-host newline framing, partial buffering and empty-line handling\n");
}
