// Exercise the UI/worker boundary. The producer and consumer do not share globals.
import std;
import os;
import channel;
import kstudio from "..";
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.git_ops;
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.local_fs;
import kstudio.src.infrastructure.k_tools;
import kstudio.src.infrastructure.stdio_proc;

fn receive(hub: async_worker::WorkerHub&, seq: i64, data: async_worker::WorkspaceData&) -> async_worker::WsResp {
    var r = async_worker::WsResp { .. };
    for _ in 1000 {
        if async_worker::poll_ws(hub, r, data) { assert(r.seq == seq); return r; }
        stdio_proc::sleep_ms(10);
    }
    assert(false);
    return r;
}

fn test_watch_and_search(hub: async_worker::WorkerHub&, dir: const u8[:]) {
    let src = str(dir, "/packages/widget/src");
    assert(os::make_dir_all(src));
    var entries: kense_workspace::FileEntry[>..] = [];
    var sig: u64 = 0;
    var complete = true;
    assert(local_fs::load_tree_snapshot(dir, entries, sig, complete) && complete);
    for i in 3 { assert(local_fs::expand_dir_children(entries, i)); }
    assert(entries[2].full_path[..] == src);
    var data = async_worker::WorkspaceData { .. };
    assert(async_worker::send_ws_watch_tick(hub, 9, dir, "", sig, entries[..], 7, 11));
    let first = receive(hub, 9, data);
    assert(first.kind == async_worker::WRESP_WATCH_TICK && !first.tree_changed);
    assert(first.root_id == 7 && first.root_epoch == 11);
    let file = str(src, "/deep.k");
    var bytes: u8[>..] = [];
    for _ in 520 { bytes.append("bulk_target\n"); }
    assert(os::write_file_atomic(file, bytes[..]));
    assert(async_worker::send_ws_watch_tick(hub, 10, dir, "", sig, entries[..]));
    entries.clear();
    assert(receive(hub, 10, data).tree_changed);
    assert(async_worker::send_ws_search(hub, 11, dir, "bulk_target", true, false, false, "*.k", "", true));
    let found = receive(hub, 11, data);
    assert(found.ok && found.search_status == k_tools::SEARCH_OK && data.hits.len == 520 && data.hits[519].line == 520);
    assert(async_worker::send_ws_search(hub, 12, dir, "[", true, false, true, "", "", true));
    let invalid = receive(hub, 12, data);
    assert(!invalid.ok && invalid.search_status == k_tools::SEARCH_FAILED && data.hits.len == 0);
    assert(local_fs::load_tree_snapshot(dir, entries, sig, complete) && complete);
    for i in 3 { assert(local_fs::expand_dir_children(entries, i)); }
    assert(entries[3].full_path[..] == file);
    assert(os::rename_file(file, str(src, "/renamed.k")));
    assert(async_worker::send_ws_watch_tick(hub, 13, dir, "", sig, entries[..]));
    assert(receive(hub, 13, data).tree_changed);
    assert(async_worker::send_picker_request(hub, 15, dir, "REnamed.k"));
    let files = receive(hub, 15, data);
    assert(files.kind == async_worker::WRESP_FILE_PICKER && files.ok && data.hits.len == 1);
    assert(data.hits[0].file[..] == "packages/widget/src/renamed.k");
    write_stdout("PASS Quick Open finds files below collapsed, unindexed parents via the workspace channel\n");
    assert(os::delete_file(str(src, "/renamed.k")));
    assert(async_worker::send_ws_watch_tick(hub, 14, dir, "", sig, entries[..]));
    assert(receive(hub, 14, data).tree_changed);
    write_stdout("PASS worker observes nested additions, renames and deletions, 520 hits and regex errors\n");
}

fn test_open_search_and_commit(hub: async_worker::WorkerHub&, dir: const u8[:]) {
    var data = async_worker::WorkspaceData { .. };
    var bytes: u8[>..] = [];
    bytes.append("unrelated\nabc_17 abc_92\n");
    var docs: k_tools::OpenDocument[>..] = [];
    docs.push(k_tools::OpenDocument { id: 93, name: "unsaved.k", stop: bytes.len, preview_only: true, .. });
    assert(async_worker::send_open_search(hub, 16, dir, "abc_([0-9]+)", false, false, true, docs[..], bytes[..]));
    bytes.clear();
    docs.clear();
    let reply = receive(hub, 16, data);
    assert(reply.kind == async_worker::WRESP_SEARCH && reply.ok && data.hits.len == 2);
    assert(data.hits[0].line == 2 && data.hits[0].document_id == 93 && data.hits[1].preview_only);
    assert(data.hits[1].file[..] == "unsaved.k" && data.hits[1].byte_start == 17);
    write_stdout("PASS open-editor snapshots own their dirty text and document identity across channels\n");

    var log: u8[>..] = [];
    var rc: i32 = -1;
    assert(git_ops::run_git(dir, "config", "user.name", "Tests", "", "", log, rc) && rc == 0);
    assert(git_ops::run_git(dir, "config", "user.email", "tests@example.invalid", "", "", log, rc) && rc == 0);
    assert(os::write_file_atomic(str(dir, "/test.txt"), "commit this"));
    assert(git_ops::git_stage(dir, "test.txt", log));
    var message: u8[>..] = [];
    for _ in 170 { message.append("中文"); }
    message.append(" end\n\n");
    message.resize(2045, 'x');
    message.append("界");
    assert(message.len == 2048);
    assert(async_worker::send_ws_git_action(hub, 17, async_worker::GIT_ACT_COMMIT, dir, "", message[..]));
    assert(receive(hub, 17, data).ok);
    assert(git_ops::run_git(dir, "log", "-1", "--format=%B", "", "", log, rc) && rc == 0);
    assert(trim(log[..]) == message[..]);
    message.resize(2049, 'x');
    assert(!async_worker::send_ws_git_action(hub, 18, async_worker::GIT_ACT_COMMIT, dir, "", message[..]));
    assert(async_worker::git_request_fits(256, 2048) && !async_worker::git_request_fits(257, 0));
    write_stdout("PASS Git worker transmits full UTF-8 messages and rejects oversize requests\n");
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-ws-worker-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    var log: u8[>..] = [];
    var rc: i32 = -1;
    assert(git_ops::run_git(dir[..], "init", "-q", "", "", "", log, rc) && rc == 0);
    let path = str(dir[..], "/sample.k");
    assert(os::write_file_atomic(path, "alpha beta alpha\n"));
    var hub = async_worker::WorkerHub { started: true, .. };
    hub.ws_req_ch = channel::open<async_worker::WsReq>(12);
    hub.ws_resp_ch = channel::open<async_worker::WsPacket>(2);
    let tid = thread_spawn(async_worker::ws_worker, hub.ws_req_ch, hub.ws_resp_ch, hub.workspace_cancel);
    assert(tid >= 0);
    for i in 8 {
        assert(async_worker::send_ws_search(hub, i, dir[..], if i % 2 == 0 { "alpha" } else { "beta" },
                                            true, false, false, "*.k", "", true));
    }
    assert(async_worker::send_ws_git_refresh(hub, 8, dir[..], "sample.k", 1));
    var data = async_worker::WorkspaceData { .. };
    var seq: i64 = 0;
    var r = async_worker::WsResp { .. };
    for _ in 1000 {
        if !async_worker::poll_ws(hub, r, data) { stdio_proc::sleep_ms(10); continue; }
        assert(r.seq == seq);
        if seq == 8 {
            assert(r.kind == async_worker::WRESP_GIT_REFRESH && r.ok && r.is_repo);
            assert(data.changes.len == 1 && data.changes[0].rel_path[..] == "sample.k" && data.hits.len == 0);
        } else {
            assert(r.kind == async_worker::WRESP_SEARCH && r.ok && data.hits.len > 0 && data.hits[0].file[..] == "sample.k");
            var matches: i64 = 0;
            for i in data.hits.len { matches += data.hits[i].match_count; }
            assert(matches == (if seq % 2 == 0 { 2 } else { 1 }));
            if seq == 7 {
                let n, count = k_tools::replace_confirmed_hits(dir[..], data.hits[..], "beta", "done", true, false, false, false);
                var bytes: u8[>..] = [];
                assert(n == 1 && count == 1 && os::read_file(path, bytes) && bytes[..] == "alpha done alpha\n");
            }
        }
        seq += 1;
        if seq == 9 { break; }
    }
    test_watch_and_search(hub, dir[..]);
    test_open_search_and_commit(hub, dir[..]);
    channel::close<async_worker::WsReq>(hub.ws_req_ch);
    channel::close<async_worker::WsPacket>(hub.ws_resp_ch);
    assert(thread_wait(tid));
    channel::release<async_worker::WsReq>(hub.ws_req_ch);
    channel::release<async_worker::WsPacket>(hub.ws_resp_ch);
    assert(seq == 9);
    var version: u8[..64] = "";
    assert(async_worker::discard_version(dir[..], "sample.k", version));
    assert(async_worker::discard_current(dir[..], "sample.k", version[..]));
    assert(git_ops::git_stage(dir[..], "sample.k", log));
    assert(!async_worker::discard_current(dir[..], "sample.k", version[..]));
    assert(async_worker::discard_version(dir[..], "sample.k", version));
    assert(os::write_file_atomic(path, "external"));
    assert(!async_worker::discard_current(dir[..], "sample.k", version[..]));
    write_stdout("PASS changed Git index or working tree invalidates a discard confirmation\n");
    write_stdout("PASS workspace worker: eight rg results, exact replacement and Git across real channels\n");
}
