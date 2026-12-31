import std;
import os;
import kstudio from "..";
import kstudio.src.domain.window_routing;
import kstudio.src.domain.resource_opener;
import kstudio.src.infrastructure.window_channel;
import kstudio.src.infrastructure.stdio_proc;

fn main() {
    for i in 16 {
        let modal = (i & 1) != 0;
        let changing = (i & 2) != 0;
        let dirty = (i & 4) != 0;
        let busy = (i & 8) != 0;
        let allowed = window_routing::can_accept(modal, changing, dirty, busy);
        assert(allowed == !(modal || (changing && (dirty || busy))));
    }
    for i in 3 {
        let mode = i as! i32;
        assert(window_routing::route_score(mode, false, true) == 0);
        assert(window_routing::route_score(mode, true, true) == (if i == 2 { 0 } else { 2 }));
        assert(window_routing::route_score(mode, true, false) == (if i == 1 { 1 } else { 0 }));
    }
    assert(stdio_proc::process_exists(getpid()));
    assert(!stdio_proc::process_exists(0));
    var profile: u8[>..] = [];
    assert(env("KSTUDIO_DATA_DIR", profile) && profile.len > 0);
    var box = window_channel::Inbox { .. };
    assert(window_channel::start(box, profile[..], profile[..]));
    let dir = str(box.dir[..]);
    assert(stat_mode(dir, false) == 448);
    var plan = resource_opener::LaunchPlan { .. };
    var req = resource_opener::LaunchPlan { .. };
    var folder = resource_opener::LaunchTarget { .. };
    folder.path.append(profile[..]);
    plan.folders.push(folder);
    var file = resource_opener::LaunchTarget { line: 2, col: 4, .. };
    file.path.append(str(profile[..], "/a:b.txt"));
    assert(os::write_file_atomic(file.path[..], "a\nb"));
    plan.files.push(file);
    var bytes: u8[>..] = [];
    assert(window_channel::encode(plan, bytes));
    assert(window_channel::decode(bytes[..], req));
    assert(req.folders.len == 1 && req.files.len == 1 && req.files[0].path[..] == file.path[..]);
    assert(req.files[0].line == 2 && req.files[0].col == 4);
    assert(!window_channel::decode(bytes[0..(bytes.len - 1)], req) && req.rejected);
    assert(!window_channel::decode("1x", req));
    assert(!window_channel::decode("1frelative", req));
    assert(!window_channel::decode("", req));
    let id = "0123456789abcdef";
    assert(os::write_file_atomic(str(dir, "/in-", id), bytes[..]));
    var key: u8[..16] = "";
    assert(window_channel::receive(box, req, key) && !req.rejected && key[..] == id);
    box.next_poll = 0;
    assert(!window_channel::receive(box, req, key));
    window_channel::reply_to(box, key[..], true);
    assert(os::delete_file(str(dir, "/out-", id)));
    window_channel::stop(box);
    assert(!os::is_dir(dir));
    print("PASS window selection matrix, switching guard, private request, claim once, reply, malformed data and cleanup\n");
}
