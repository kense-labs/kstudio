// Use the real parser, worker and bounded queues. Waiting for a response to
// reach a channel lets us exercise stale replies without timing assumptions.
import std;
import os;
import time;
import json;
import channel;
import kgpui;
import kstudio from "..";
import kstudio.src.infrastructure.icon_worker;
import kstudio.src.infrastructure.installed_icons;
import kstudio.src.infrastructure.file_icons;
import kstudio.src.infrastructure.stdio_proc;

const COUNT: i64 = 75;
let INK = kgpui::Color { 12, 18, 250 };

fn settle() {
    let start = time::monotonic_ns();
    while installed_icons::pending() {
        assert(time::monotonic_ns() - start < 5000000000);
        installed_icons::poll();
        if installed_icons::pending() { stdio_proc::sleep_ms(1); }
    }
}

fn wait_responses(n: i64) {
    let start = time::monotonic_ns();
    let ch = installed_icons::g_worker.replies;
    while channel::len<icon_worker::Reply>(ch) < n {
        assert(time::monotonic_ns() - start < 5000000000);
        stdio_proc::sleep_ms(1);
    }
}

fn register(dir: const u8[:]) {
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let contrib, err = json::parse("{\"iconThemes\":[{\"id\":\"one\",\"path\":\"theme.json\"},{\"id\":\"two\",\"path\":\"new.json\"}]}", doc, decoded);
    assert(contrib && err.len == 0);
    installed_icons::register_themes(dir, contrib);
}

fn setup(dir: const u8[:]) {
    let shape = "<svg viewBox='0 0 64 64'><rect width='64' height='64' fill='#e53015'/></svg>";
    var theme: u8[>..] = [];
    theme.append("{\"iconDefinitions\":{\"alias\":{\"iconPath\":\"icons/../0.svg\"},\"missing\":{\"iconPath\":\"absent.svg\"}");
    for i in COUNT {
        theme.append(str(",\"img", i, "\":{\"iconPath\":\"", i, ".svg\"}"));
        assert(os::write_file_atomic(str(dir, "/", i, ".svg"), shape));
    }
    theme.append("},\"file\":\"img0\",\"folder\":\"alias\"}");
    assert(os::write_file_atomic(str(dir, "/theme.json"), theme[..]));
    assert(os::write_file_atomic(str(dir, "/new.json"),
        "{\"iconDefinitions\":{\"fresh\":{\"iconPath\":\"other.svg\"}},\"file\":\"fresh\"}"));
    assert(os::write_file_atomic(str(dir, "/other.svg"), "<svg viewBox='0 0 64 64'><rect width='64' height='64' fill='#1c75da'/></svg>"));
    register(dir);
}

fn test_requests(dir: const u8[:]) {
    installed_icons::select_theme("one");
    assert(installed_icons::loading("one") && !installed_icons::active() && !installed_icons::load_failed("one"));
    assert(file_icons::custom_file_id("file", true).len == 0);
    settle();
    assert(installed_icons::active() && file_icons::custom_file_id("file", false) == "img0");
    for _ in 12 {
        assert(installed_icons::pixels("img0", INK).len == 0);
        assert(installed_icons::pixels("alias", INK).len == 0);
    }
    assert(installed_icons::g_inflight == 1);
    settle();
    assert(installed_icons::cached_count() == 1);
    assert(installed_icons::pixels("img0", INK) == installed_icons::pixels("alias", INK));
    assert(installed_icons::pixels("img0", INK)[0] == 229);
    assert(installed_icons::pixels("missing", INK).len == 0 && installed_icons::pending());
    settle();
    assert(os::write_file_atomic(str(dir, "/absent.svg"), "<svg><circle r='9'/></svg>"));
    assert(installed_icons::pixels("missing", INK).len == 0 && !installed_icons::pending());
    for i in 1..COUNT { assert(installed_icons::pixels(str("img",i), INK).len == 0); }
    assert(installed_icons::g_inflight == icon_worker::CAPACITY);
    // In the UI each subsequent frame asks again for the visible set.
    for _ in 3 {
        settle();
        for i in COUNT { let _ = installed_icons::pixels(str("img", i), INK); }
    }
    assert(!installed_icons::pending() && installed_icons::cached_count() == COUNT);
    for i in COUNT {
        let data = installed_icons::pixels(str("img", i), INK);
        assert(data.len == 16384 && data[0] == 229 && data[3] == 255);
    }
    write_stdout("PASS shared normalized path, negative cache and 75 images across bounded batches\n");
}

fn test_switch(dir: const u8[:]) {
    installed_icons::select_theme("two");
    wait_responses(1);
    installed_icons::select_theme("one");
    settle();
    assert(file_icons::custom_file_id("file", false) == "img0");
    assert(installed_icons::pixels("alias", INK).len == 0);
    wait_responses(1);
    // Reinstall under the same ID with a new image in the same slot.
    installed_icons::clear_all();
    assert(!installed_icons::pending() && installed_icons::cached_count() == 0);
    assert(os::write_file_atomic(str(dir,"/0.svg"), "<svg viewBox='0 0 64 64'><rect width='64' height='64' fill='#00bb67'/></svg>"));
    register(dir);
    installed_icons::select_theme("one");
    settle();
    assert(installed_icons::active() && installed_icons::cached_count() == 0);
    assert(installed_icons::pixels("alias", INK).len == 0);
    settle();
    assert(installed_icons::pixels("img0", INK)[1] == 187);
    // Saturate both FIFOs, then request a different theme without a drain.
    for i in 1..COUNT { let _ = installed_icons::pixels(str("img",i), INK); }
    wait_responses(channel::capacity<icon_worker::Reply>(installed_icons::g_worker.replies));
    for _ in 40 {
        installed_icons::select_theme("two");
        installed_icons::select_theme("one");
    }
    installed_icons::select_theme("two");
    assert(installed_icons::pending() && !installed_icons::g_queued);
    settle();
    assert(installed_icons::active() && file_icons::custom_file_id("file", true) == "fresh");
    assert(installed_icons::pixels("fresh", INK).len == 0);
    settle();
    assert(installed_icons::pixels("fresh", INK)[2] == 218);
    assert(installed_icons::cached_count() == 1);
    write_stdout("PASS stale table and raster rejection, same-ID reload, retry after queue saturation\n");
}

fn test_shutdown(dir: const u8[:]) {
    installed_icons::select_theme("one");
    settle();
    for i in COUNT { let _ = installed_icons::pixels(str("img",i), INK); }
    wait_responses(channel::capacity<icon_worker::Reply>(installed_icons::g_worker.replies));
    installed_icons::shutdown();
    installed_icons::shutdown();
    assert(!installed_icons::pending() && !installed_icons::active() && installed_icons::g_worker.tid < 0);
    register(dir);
    installed_icons::select_theme("two");
    settle();
    assert(installed_icons::active() && file_icons::custom_file_id("file", true) == "fresh");
    assert(installed_icons::pixels("fresh", INK).len == 0);
    settle();
    assert(installed_icons::pixels("fresh", INK)[2] == 218);
    write_stdout("PASS shutdown with a full response queue, idempotent cleanup and restart\n");
}

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-icon-worker-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    defer installed_icons::shutdown();
    setup(dir[..]);
    test_requests(dir[..]);
    test_switch(dir[..]);
    test_shutdown(dir[..]);
}
