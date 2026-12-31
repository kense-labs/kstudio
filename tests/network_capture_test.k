import std;
import kstudio from "..";
import kstudio.src.infrastructure.network_capture;

fn main() {
    network_capture::clear();
    assert(network_capture::record("GET", "https://api.github.com/repos/kense-labs/kstudio", 200, 512));
    assert(network_capture::record("POST", "http://127.0.0.1:8080/check#fragment", 201, 32));
    assert(!network_capture::record("", "https://example.com/", 200, 1));
    assert(!network_capture::record("GET", "file:///tmp/no-network", 200, 1));
    assert(network_capture::count() == 2);
    assert(network_capture::event(0).host[..] == "api.github.com" && network_capture::event(0).route[..] == "/repos/kense-labs/kstudio");
    assert(network_capture::event(1).status == 201 && network_capture::event(1).bytes == 32);
    var url: u8[>..] = [];
    url.append("https://release-assets.githubusercontent.com/archive?token=");
    for _ in 1200 { url.push('x'); }
    assert(network_capture::record("GET", url[..], 200, 900));
    assert(network_capture::event(2).route[..] == "/archive");
    assert(network_capture::record("GET", "https://example.com?token=x", 200, 1));
    assert(network_capture::event(3).route[..] == "/");
    url.clear();
    url.append("https://example.com/");
    for _ in 511 { url.push('a'); }
    assert(network_capture::record("GET", url[..], 200, 1));
    assert(network_capture::event(4).route.len == 512);
    url.push('b');
    assert(!network_capture::record("GET", url[..], 200, 1));
    assert(network_capture::count() == 5);
    print("PASS bounded HTTP metadata capture strips payloads and rejects non-network URLs\n");
}
