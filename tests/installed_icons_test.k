import std;
import os;
import time;
import kgpui;
import kstudio from "..";
import kstudio.src.infrastructure.ext_registry;
import kstudio.src.infrastructure.open_vsx;
import kstudio.src.infrastructure.storage;
import kstudio.src.infrastructure.installed_icons;
import kstudio.src.infrastructure.file_icons;
import kstudio.src.infrastructure.stdio_proc;

fn test_listing_capture() {
    assert(open_vsx::listing_fits(16777215, 1));
    assert(!open_vsx::listing_fits(16777215, 2) && !open_vsx::listing_fits(0, -1));
    assert(stdio_proc::capture_result(0, 42, 0) == 1 && stdio_proc::capture_result(42, 42, 0) == 0);
    assert(stdio_proc::capture_result(-1, 42, 0) == -1 && stdio_proc::capture_result(42, 42, 256) == -1);
    var data: u8[>..] = [];
    // Force both pipes to fill, with the manifest in the last short write.
    let cmd = "/usr/bin/head -c 131072 /dev/zero >&2; /usr/bin/head -c 131072 /dev/zero; echo extension/package.json";
    assert(open_vsx::run_cmd_capture("/bin/sh", "-c", cmd, "", "", 10000, data) == 0);
    assert(data.len == 131095 && data[131072..] == "extension/package.json\n");
    // EOF before the exit code must never publish a partial listing.
    let failure = "echo extension/package.json; exec 1>&-; /bin/sleep 0.04; exit 23";
    assert(open_vsx::run_cmd_capture("/bin/sh", "-c", failure, "", "", 5000, data) == -1 && data.len == 0);
    assert(open_vsx::run_cmd_capture("/bin/sleep", "2", "", "", "", 50, data) == -2 && data.len == 0);
    write_stdout("PASS VSIX listing drains both pipes, preserves the last record and rejects nonzero exit and timeout\n");
}

fn demo(root: const u8[:]) {
    assert(os::make_dir_all(str(root, "/dist")));
    assert(os::write_file_atomic(str(root, "/package.json"),
        str("{\"publisher\":\"example\",\"name\":\"art\",\"contributes\":{\"iconThemes\":[",
        "{\"id\":\"demo\",\"label\":\"图标示例\",\"path\":\"./dist/theme.json\"},",
        "{\"id\":\"demo\",\"path\":\"dupe.json\"},{\"id\":\"material-icon-theme\",\"path\":\"override.json\"},",
        "{\"id\":\"bad\",\"path\":\"../outside.json\"},{\"id\":\"nop\"},",
        "{\"id\":\"broken\",\"path\":\"bad.json\"},{\"id\":\"glyph\",\"path\":\"font.json\"}]}}")));
    assert(os::write_file_atomic(str(root, "/bad.json"), "{invalid}"));
    assert(os::write_file_atomic(str(root, "/font.json"),
        "{\"iconDefinitions\":{\"font\":{\"fontCharacter\":\"x\"}},\"file\":\"font\"}"));
    assert(os::write_file_atomic(str(root, "/dist/theme.json"),
        str("\xef\xbb\xbf{// test JSONC\n\"usesCurrentColor\":true,\"iconDefinitions\":{",
        "\"skip\":null,\"normal\":{\"iconPath\":\"../art.svg\"},\"blank\":{\"iconPath\":\"../empty.svg\"},",
        "\"unsafe\":{\"iconPath\":\"../../outside.svg\"},\"absolute\":{\"iconPath\":\"/art.svg\"},",
        "\"invalid\":{\"iconPath\":\"../bad.json\"}},\"file\":\"normal\",\"folder\":\"normal\",}")));
    assert(os::write_file_atomic(str(root, "/art.svg"), "<svg viewBox='0 0 64 64'><rect width='32' height='32' fill='#40bfc0'/></svg>"));
    assert(os::write_file_atomic(str(root, "/empty.svg"), "<svg/>"));
}

fn settle() {
    let start = time::monotonic_ns();
    while installed_icons::pending() {
        assert(time::monotonic_ns() - start < 5000000000);
        installed_icons::poll();
        if installed_icons::pending() { stdio_proc::sleep_ms(1); }
    }
}

fn select(id: const u8[:]) {
    installed_icons::select_theme(id);
    settle();
}

fn ready_pixels(id: const u8[:], ink: kgpui::Color) -> const u8[:] {
    let _ = installed_icons::pixels(id, ink);
    settle();
    return installed_icons::pixels(id, ink);
}

fn test_lifecycle(ws: const u8[:]) {
    let root = str(ws, "/.kstudio/extensions/example.art");
    demo(root);
    var exts: ext_registry::ExtManifest[>..] = [];
    ext_registry::discover_all(ws, exts, true);
    assert(installed_icons::theme_count() == 0);
    assert(kense_storage::set_workspace_trusted(ws, true));
    ext_registry::discover_all(ws, exts, true);
    assert(installed_icons::theme_count() == 3 && installed_icons::theme_id(0) == "demo");
    assert(installed_icons::theme_label(0) == "图标示例" && installed_icons::theme_label(2) == "glyph");
    assert(installed_icons::theme_id(-1).len == 0 && installed_icons::theme_label(3).len == 0);
    assert(installed_icons::theme_index("bad") == -1 && installed_icons::theme_index("material-icon-theme") == -1);
    select("demo");
    assert(installed_icons::active() && !installed_icons::load_failed("demo"));
    assert(file_icons::custom_file_id("example.k", false) == "normal");
    let ink = kgpui::Color { 7, 44, 201 };
    assert(installed_icons::pixels("normal", ink).len == 0);
    assert(installed_icons::pending() && installed_icons::cached_count() == 0);
    let first = ready_pixels("normal", ink);
    assert(first.len == 16384 && first[0] == 7 && first[1] == 44 && first[2] == 201 && first[3] == 255 && first[16383] == 0);
    assert(os::delete_file(str(root, "/art.svg")));
    select("demo");
    let next = ready_pixels("normal", kgpui::Color { 201, 4, 3 });
    assert(next.len == 16384 && next[0] == 201 && next[3] == 255);
    assert(ready_pixels("blank", ink).len == 0 && ready_pixels("invalid", ink).len == 0);
    assert(ready_pixels("unsafe", ink).len == 0 && ready_pixels("absolute", ink).len == 0);
    select("broken");
    assert(!installed_icons::active() && installed_icons::load_failed("broken"));
    assert(ready_pixels("normal", ink).len == 0 && file_icons::custom_file_id("example.k", true).len == 0);
    select("glyph");
    assert(!installed_icons::active() && installed_icons::load_failed("glyph"));
    select("not-installed");
    assert(!installed_icons::active() && !installed_icons::load_failed("glyph"));
    demo(root);
    select("demo");
    assert(ready_pixels("normal", ink).len == 16384);
    for i in exts.len { if exts[i].id[..] == "example.art" { exts[i].enabled = false; } }
    assert(ext_registry::save_disabled_state(exts));
    ext_registry::discover_all(ws, exts, true);
    assert(!installed_icons::active() && installed_icons::theme_count() == 0);
    assert(ready_pixels("normal", ink).len == 0);
    for i in exts.len { if exts[i].id[..] == "example.art" { exts[i].enabled = true; } }
    assert(ext_registry::save_disabled_state(exts));
    ext_registry::discover_all(ws, exts, true);
    select("demo");
    assert(installed_icons::active());
    // Revoke after dispatch but before an image can be accepted.
    assert(installed_icons::pixels("normal", ink).len == 0 && installed_icons::pending());
    assert(kense_storage::set_workspace_trusted(ws, false));
    ext_registry::discover_all(ws, exts, true);
    assert(!installed_icons::active() && installed_icons::theme_count() == 0 && installed_icons::g_cache.len == 0);
    installed_icons::poll();
    assert(!installed_icons::pending() && installed_icons::cached_count() == 0);
    write_stdout("PASS trust, duplicate IDs, relative paths, tint, cache, malformed assets, disable, restore and revoke\n");
}

fn own_id(id: const u8[:]) -> u8[..256] {
    var out: u8[..256] = "";
    out.append(id);
    return out;
}

// Repeat the same 12 cold lookups and 100 warm passes used to measure the
// synchronous implementation. Report wall-clock latency separately from the
// calls that execute on the UI thread. Timing is diagnostic, not a CI limit.
fn sample(folders: const u8[:][:], files: const u8[:][:], ink: kgpui::Color, expected: i64) {
    for folder in folders {
        let id = file_icons::custom_folder_id(folder, false, false);
        assert(installed_icons::pixels(id, ink).len == expected);
    }
    for file in files {
        let id = file_icons::custom_file_id(file, false);
        assert(installed_icons::pixels(id, ink).len == expected);
    }
}

fn measure_theme(folders: const u8[:][:], files: const u8[:][:], ink: kgpui::Color) {
    for trial in 5 {
        installed_icons::select_theme("");
        let a = time::monotonic_ns();
        installed_icons::select_theme("vscode-icons");
        let b = time::monotonic_ns();
        var poll_ns: i64 = 0;
        var peak_ns: i64 = 0;
        var dispatch_ns: i64 = 0;
        var sent = false;
        while installed_icons::pending() {
            stdio_proc::sleep_ms(8);
            let start = time::monotonic_ns();
            assert(start - a < 5000000000);
            installed_icons::poll();
            let ns = time::monotonic_ns() - start;
            poll_ns += ns;
            if ns > peak_ns { peak_ns = ns; }
            if installed_icons::active() && !sent {
                let begin = time::monotonic_ns();
                sample(folders, files, ink, 0);
                dispatch_ns = time::monotonic_ns() - begin;
                sent = true;
            }
        }
        assert(sent && installed_icons::cached_count() == 12);
        let c = time::monotonic_ns();
        for _ in 100 { sample(folders, files, ink, 16384); }
        let d = time::monotonic_ns();
        print("trial=", trial, " select_ns=", b - a, " request12_ns=", dispatch_ns,
              " poll_ns=", poll_ns, " peak_poll_ns=", peak_ns, " ready_us=", (c - a) / 1000,
              " warm12_ns=", (d - c) / 100);
    }
}

fn check_artwork(ink: kgpui::Color) {
    let folders = ["auth", "schema", "wit"];
    let files = [".bazelignore", ".bazelversion", ".yo-rc.json", "Cargo.toml", "data.csv",
                 "diagram.fprg", "doc.pdf", "main.p6", "app.mxml", "route.eskip", "sample.ua",
                 "spec.wit", "tsdown.config.ts", "warp.md"];
    let ids = ["_f_bazel_ignore", "_f_bazel_version", "_f_yeoman", "_f_cargo", "_f_csv",
               "_f_flowgorithm", "_f_pdf", "_f_perl6", "_f_mxml", "_f_skipper", "_f_uiua",
               "_f_wit", "_f_tsdown", "_f_warp"];
    for appearance in 2 {
        let light = appearance == 1;
        for i in folders.len {
            let closed = own_id(file_icons::custom_folder_id(folders[i], false, light));
            let expanded = own_id(file_icons::custom_folder_id(folders[i], true, light));
            assert(closed == str("_fd_", folders[i]) && expanded == str(closed, "_open"));
            assert(ready_pixels(closed, ink).len == 16384 && ready_pixels(expanded, ink).len == 16384);
            assert(installed_icons::pixels(closed, ink) != installed_icons::pixels(expanded, ink));
        }
        for i in files.len {
            let id = own_id(file_icons::custom_file_id(files[i], light));
            if light && files[i] == "warp.md" { assert(id == "_f_light_warp"); }
            else { assert(id == ids[i]); }
            assert(ready_pixels(id, ink).len == 16384);
        }
    }
    write_stdout("PASS VSIX artwork pixels, both appearances, three folder pairs and fourteen file mappings\n");
}

fn test_vsix(ws: const u8[:], path: const u8[:]) {
    var dir: u8[>..] = [];
    var err: u8[>..] = [];
    for _ in 6 { assert(open_vsx::validate_vsix_zip(path, err)); }
    let ok = open_vsx::install_local_vsix(path, dir, err);
    if !ok { print("Install failed ", err[..], "\n"); }
    assert(ok);
    var exts: ext_registry::ExtManifest[>..] = [];
    ext_registry::discover_all(ws, exts, true);
    assert(installed_icons::theme_count() == 1 && installed_icons::theme_id(0) == "vscode-icons");
    select("vscode-icons");
    assert(installed_icons::active());
    let ink = kgpui::Color { 90, 90, 90 };
    let src = own_id(file_icons::custom_folder_id("src", false, false));
    let open = own_id(file_icons::custom_folder_id("src", true, false));
    let npm = own_id(file_icons::custom_file_id("package.json", true));
    assert(src == "_fd_src" && src != open && npm == "_f_npm");
    assert(ready_pixels(src, ink).len == 16384);
    assert(ready_pixels(open, ink).len == 16384);
    assert(ready_pixels(npm, ink).len == 16384);
    assert(installed_icons::pixels(src, ink) != installed_icons::pixels(open, ink));
    // Previously these definitions fell back to built-in artwork. Check the
    // exact provider ID and pixels before any Material fallback can run.
    let folders = ["docs", "azure-pipelines", ".gemini", "ravendb"];
    let ids = ["_fd_docs", "_fd_azurepipelines", "_fd_gemini", "_fd_ravendb"];
    let files = ["api.dal", "icon.kra", "poetry.lock", "GEMINI.md", "nitro.config.ts", "server.test.ts", "vite.config.ts", "vitest.config.ts"];
    let kinds = ["_f_al_dal", "_f_krita", "_f_poetry", "_f_gemini", "_f_nitro", "_f_testts", "_f_vite", "_f_vitest"];
    for appearance in 2 {
        let light = appearance == 1;
        for i in folders.len {
            let closed = own_id(file_icons::custom_folder_id(folders[i], false, light));
            let expanded = own_id(file_icons::custom_folder_id(folders[i], true, light));
            assert(closed == ids[i] && closed != expanded);
            assert(ready_pixels(closed, ink).len == 16384 && ready_pixels(expanded, ink).len == 16384);
            assert(installed_icons::pixels(closed, ink) != installed_icons::pixels(expanded, ink));
        }
        for i in files.len {
            let id = own_id(file_icons::custom_file_id(files[i], light));
            assert(id == kinds[i] || (light && id == str("_f_light_", kinds[i][3..])));
            assert(ready_pixels(id, ink).len == 16384);
        }
    }
    write_stdout("PASS VSIX provider pixels in both appearances, four open/closed folder pairs and eight file mappings\n");
    check_artwork(ink);
    measure_theme(folders, files, ink);
    assert(ext_registry::uninstall_extension("vscode-icons-team.vscode-icons", ws, exts));
    assert(!installed_icons::active() && installed_icons::theme_count() == 0);
    write_stdout("PASS VSCode Icons VSIX installed, src open and closed, package.json, uninstall and cache invalidation\n");
}

fn main() {
    defer installed_icons::shutdown();
    test_listing_capture();
    assert(installed_icons::valid_text(256, 256, true));
    assert(!installed_icons::valid_text(257, 256, true));
    assert(!installed_icons::valid_text(0, 256, true));
    assert(!installed_icons::valid_text(3, 256, installed_icons::clean_text("a\nb")));
    var base: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-icons-", base));
    defer { let _ = os::remove_dir_all(base[..]); };
    let profile = str(base[..], "/kstudio");
    assert(setenv("KSTUDIO_HOME_OVERRIDE", profile));
    assert(setenv("KSTUDIO_DATA_DIR", profile));
    let ws = str(base[..], "/workspace");
    test_lifecycle(ws);
    let argv = args();
    if argv.len == 2 { test_vsix(ws, argv[1]); }
}
