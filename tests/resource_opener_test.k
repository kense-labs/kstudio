import std;
import kstudio from "..";
import kstudio.src.domain.resource_opener;
import kstudio.src.infrastructure.terminal_pty;
import kstudio.src.infrastructure.platform_adapter;
import kstudio.src.application.app_controller;

fn main() {
    assert(resource_opener::relative_start("././ref.txt") == 4);
    assert(resource_opener::relative_start("././") == 4);
    assert(resource_opener::relative_start("../folder") == 0);
    assert(resource_opener::relative_start(".") == 0);
    assert(resource_opener::folder_end("/") == 1 && resource_opener::folder_end("////") == 1);
    assert(resource_opener::folder_end("/root///") == 5 && resource_opener::folder_end("/root") == 5);
    assert(resource_opener::launch_target_valid(256, true, false, 0));
    assert(!resource_opener::launch_target_valid(257, true, false, 0));
    assert(!resource_opener::launch_target_valid(1, true, false, 2));
    assert(resource_opener::launch_target_valid(512, false, true, 1));
    assert(!resource_opener::launch_target_valid(513, false, true, 1));
    assert(!resource_opener::launch_target_valid(0, false, true, 0));
    assert(!resource_opener::launch_target_valid(8, false, false, 0));
    for i in 8 {
        let current = (i & 1) != 0;
        let same = (i & 2) != 0;
        let explicit = (i & 4) != 0;
        let change = resource_opener::choose_launch_folder(current, same, explicit);
        if current { assert(change == (explicit && !same)); }
        else { assert(change); }
    }
    print("PASS launch bounds, directory positions and folder selection matrix\n");
    var path: u8[>..] = [];
    var line: i64 = 0;
    var col: i64 = 0;
    assert(resource_opener::decode_file_uri("file://localhost/tmp/%E6%B5%8B%20a%23b.k#L3C5", path, line, col));
    assert(path[..] == "/tmp/测 a#b.k" && line == 3 && col == 5);
    assert(resource_opener::decode_file_uri("file:///tmp/a%2Bb.k#12,4", path, line, col));
    assert(path[..] == "/tmp/a+b.k" && line == 12 && col == 4);
    for invalid in ["file://remote/tmp/a","file:////host/a","file:///tmp/a%","file:///tmp/%GG","file:///tmp/%00","file:///tmp/%FF","file:///tmp/%2f","file:///a#L0","file:///a#L2,0","file:///a#L1C2bad","file:///a?param"] {
        var rejected: u8[>..] = []; rejected.append("stale"); assert(!resource_opener::decode_file_uri(invalid, rejected, line, col) && rejected.len == 0);
    }
    let text = "(https://one.test/wiki/Item_(x)) <file:///tmp/part.k#L2:4>.";
    assert(resource_opener::link_at(text, 1, true, path) && path[..] == "https://one.test/wiki/Item_(x)");
    assert(resource_opener::link_at(text, 42, true, path) && path[..] == "file:///tmp/part.k#L2:4");
    assert(!resource_opener::link_at(text, 32, true, path) && path.len == 0);
    assert(!resource_opener::link_at(text, 42, false, path));
    assert(!resource_opener::link_at("abchttps://example.org", 8, true, path));
    for invalid in ["https://","https:///docs","https://:443/test","http://bad host","file:///a","javascript:foo","https://a@host","https://host/%0x"] {
        assert(!platform_adapter::is_http_url(invalid));
    }
    var short: u8[..256] = "";
    assert(terminal_pty::detect_file_location("error at src/main.k:42:5 failed", short, line, col));
    assert(short[..] == "src/main.k" && line == 42 && col == 5);
    assert(terminal_pty::detect_url_link("Open http://a. now", short) && short[..] == "http://a");
    var long: u8[>..] = [];
    for _ in 260 { long.push('x'); }
    assert(!terminal_pty::detect_file_link(str(long[..], ".k:2"), short, line) && short.len == 0);
    assert(!terminal_pty::detect_url_link(str("https://a/", long[..]), short) && short.len == 0);
    app_controller::parse_cli_target(str(long[..], ".k:5:10"), short, line, col);
    assert(short.len == 0 && line == 0 && col == 0);
    app_controller::parse_resource_target(str(long[..], ".k:5:10"), path, line, col);
    assert(path.len == 262 && line == 5 && col == 10);
    assert(resource_opener::target_fits(512, 512) && !resource_opener::target_fits(513, 512));
    print("PASS decoded local paths, cursor hit testing, malformed links, authority checks, terminal columns and no prefix opening\n");
}
