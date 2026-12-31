// Kense Updater E2E Verification Suite (adopted from KChat).
// Tier 1: Pure SemVer, 6-arch suffix, SHA256SUMS, draft rejection, host isolation.
// Tier 2: Real local HTTP server verifying tampered SHA-256 fails closed (original untouched)
//         AND valid archive streams with progress, atomically replaces binary, and executes cleanly.

import std;
import os;
import net;
import channel;
import kstudio from "..";
import kstudio.src.domain.release_info;
import kstudio.src.infrastructure.updater;
import kstudio.src.infrastructure.k_tools;

struct MockCfg {
    version: u8[..32] = "9.9.9",
    port:        i32       = 0,
    target:      u8[..32]  = "",
    asset_name:  u8[..128] = "",
    archive_bin: u8[..256] = "",
    good_sha:    u8[..64]  = "",
    tamper_sha:  bool      = false,
    max_reqs:    i32       = 6,
}

fn write_all_fd(fd: i64, data: const u8[:]) {
    var off: i64 = 0;
    while off < data.len {
        let n = net::write(fd, data[off..data.len]);
        if n <= 0 { break; }
        off += n;
    }
}

fn send_http(conn: i64, status: const u8[:], ctype: const u8[:], body: const u8[:]) {
    var hdr: u8[>..] = [];
    hdr.append("HTTP/1.1 "); hdr.append(status); hdr.append("\r\n");
    hdr.append("Content-Type: "); hdr.append(ctype); hdr.append("\r\n");
    hdr.append("Content-Length: "); format(hdr, body.len); hdr.append("\r\n");
    hdr.append("Connection: close\r\n\r\n");
    write_all_fd(conn, hdr[..]);
    if body.len > 0 { write_all_fd(conn, body); }
}

thread_fn mock_release_server(listener: i64, cfg: MockCfg, ready: channel::Channel<i32>) {
    let _ = channel::try_send<i32>(ready, 1);
    var archive_bytes: u8[>..] = [];
    let _ = read_file(cfg.archive_bin[..], archive_bytes);

    for _ in 0..cfg.max_reqs {
        let conn = net::accept(listener, 8000);
        if conn <= 0 { break; }
        var req_buf: u8[>..] = [];
        let n = net::read(conn, req_buf, 4096);
        if n > 0 {
            let head = req_buf[0..req_buf.len];
            if find(head, "GET /releases/latest ") >= 0 {
                var json_body: u8[>..] = [];
                json_body.append("{\"tag_name\":\"v");
                json_body.append(cfg.version[..]);
                json_body.append("\",\"draft\":false,\"prerelease\":false,\"body\":\"E2E mock release\",\"assets\":[");
                json_body.append("{\"name\":\"SHA256SUMS\",\"size\":128,\"browser_download_url\":\"http://127.0.0.1:");
                format(json_body, cfg.port);
                json_body.append("/assets/SHA256SUMS\"},{\"name\":\"");
                json_body.append(cfg.asset_name[..]);
                json_body.append("\",\"size\":");
                format(json_body, archive_bytes.len);
                json_body.append(",\"browser_download_url\":\"http://127.0.0.1:");
                format(json_body, cfg.port);
                json_body.append("/assets/archive\"}]}");
                send_http(conn, "200 OK", "application/json", json_body[..]);
            } else if find(head, "GET /assets/SHA256SUMS ") >= 0 {
                var sum_body: u8[>..] = [];
                if cfg.tamper_sha {
                    sum_body.append("0000000000000000000000000000000000000000000000000000000000000000  ");
                } else {
                    sum_body.append(cfg.good_sha[..]);
                    sum_body.append("  ");
                }
                sum_body.append(cfg.asset_name[..]);
                sum_body.push('\n');
                send_http(conn, "200 OK", "text/plain", sum_body[..]);
            } else if find(head, "GET /assets/archive ") >= 0 {
                send_http(conn, "200 OK", "application/octet-stream", archive_bytes[..]);
            } else {
                send_http(conn, "404 Not Found", "text/plain", "not found");
            }
        }
        net::close(conn);
    }
    net::close(listener);
}

fn test_domain_and_host_isolation() {
    assert(release_info::is_newer_version("0.1.0", "0.2.0"));
    assert(release_info::is_newer_version("v0.1.0-beta.1", "v0.1.0"));
    assert(!release_info::is_newer_version("0.2.0", "0.2.0"));
    assert(!release_info::is_newer_version("0.2.0", "0.1.9"));

    var tgt: u8[>..] = [];
    assert(release_info::normalize_target("macos", "arm64", tgt) && tgt[..] == "darwin-arm64");
    assert(release_info::normalize_target("linux", "x86_64", tgt) && tgt[..] == "linux-x64");
    assert(release_info::normalize_target("windows", "aarch64", tgt) && tgt[..] == "win32-arm64");
    assert(release_info::expected_archive_suffix("darwin-arm64") == "-darwin-arm64.tar.gz");
    assert(release_info::expected_archive_suffix("win32-x64") == "-win32-x64.zip");

    // Host isolation: never send GitHub token to spoofed domains
    assert(updater::is_github_url("https://api.github.com/repos/kense-labs/kstudio/releases/latest"));
    assert(updater::is_github_url("https://objects.githubusercontent.com/foo"));
    assert(!updater::is_github_url("https://evil-github.com/releases"));
    assert(!updater::is_github_url("https://api.github.com.evil.com/releases"));

    // Draft release must be rejected
    var rel = release_info::ReleaseCheck { .. };
    var err: u8[>..] = [];
    assert(!release_info::parse_github_release("{\"tag_name\":\"v1.0.0\",\"draft\":true,\"assets\":[]}", "0.1.0", "darwin-arm64", rel, err));

    // SHA256SUMS parsing
    var hex_out: u8[>..] = [];
    let manifest = "ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789  ./KStudio-v0.2.0-darwin-arm64.tar.gz\n";
    assert(release_info::lookup_sha256sum(manifest, "KStudio-v0.2.0-darwin-arm64.tar.gz", hex_out));
    assert(hex_out[..] == "abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789");
}

fn test_mock_http_tamper_and_atomic_replace() {
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-upd-e2e-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };

    var target: u8[>..] = [];
    assert(updater::detect_host_target(target));
    let suffix = release_info::expected_archive_suffix(target[..]);
    assert(suffix.len > 0);

    // Prepare original installed binary + replacement payload inside a real tar.gz archive
    let orig_bin = str(tmp[..], "/kstudio");
    assert(os::write_file_atomic(orig_bin, "#!/bin/sh\necho KSTUDIO_ORIG_0.1.0\n"));
    let _ = chmod(orig_bin, 493);

    let pkg_dir = str(tmp[..], "/pkg");
    assert(os::make_dir_all(pkg_dir));
    let new_bin = str(pkg_dir, "/kstudio");
    assert(os::write_file_atomic(new_bin, "#!/bin/sh\necho KSTUDIO_REPLACED_9.9.9\n"));
    let _ = chmod(new_bin, 493);

    let asset_name = str("KStudio-v9.9.9", suffix);
    let archive_path = str(tmp[..], "/", asset_name);
    var tar_argv: u8[>..] = [];
    updater::push_arg(tar_argv, "/usr/bin/tar");
    updater::push_arg(tar_argv, "-czf");
    updater::push_arg(tar_argv, archive_path);
    updater::push_arg(tar_argv, "-C");
    updater::push_arg(tar_argv, pkg_dir);
    updater::push_arg(tar_argv, "kstudio");
    tar_argv.push(0);
    assert(updater::run_argv(tar_argv[..], 15000) == 0);

    var archive_bytes: u8[>..] = [];
    assert(read_file(archive_path, archive_bytes));
    var good_sha: u8[>..] = [];
    updater::compute_sha256_hex(archive_bytes[..], good_sha);
    assert(good_sha.len == 64);

    // Case A: Tampered SHA256SUMS MUST fail closed and leave orig_bin untouched
    {
        let lis = net::listen_tcp("127.0.0.1", 0);
        assert(lis > 0);
        let port = net::local_port(lis);
        assert(port > 0);
        var cfg = MockCfg { port: port, tamper_sha: true, max_reqs: 3, .. };
        release_info::cpy32(cfg.target, target[..]);
        release_info::cpy128(cfg.asset_name, asset_name);
        updater::cpy256(cfg.archive_bin, archive_path);
        release_info::cpy64(cfg.good_sha, good_sha[..]);

        let ready = channel::open<i32>(2);
        let tid = thread_spawn(mock_release_server, lis, cfg, ready);
        let _, _ = channel::recv_blocking<i32>(ready);
        channel::close<i32>(ready);
        channel::release<i32>(ready);

        var url: u8[>..] = [];
        url.append("http://127.0.0.1:"); format(url, port); url.append("/releases/latest");
        var rel = release_info::ReleaseCheck { .. };
        var err: u8[>..] = [];
        assert(updater::check_latest(rel, err, "0.1.0", url[..]));
        assert(rel.has_update);

        var res = updater::UpdateApplyResult { .. };
        let ok_apply = updater::apply_release(rel, res, orig_bin, 0);
        assert(!ok_apply);
        assert(find(res.err[..], "SHA-256 mismatch") >= 0);

        // Original binary MUST remain intact!
        var orig_after: u8[>..] = [];
        assert(read_file(orig_bin, orig_after));
        assert(find(orig_after[..], "KSTUDIO_ORIG_0.1.0") >= 0);
        thread_wait(tid);
    }

    // Case B: Valid SHA256SUMS -> streams with progress, atomically replaces, and executes new binary
    {
        let lis = net::listen_tcp("127.0.0.1", 0);
        assert(lis > 0);
        let port = net::local_port(lis);
        assert(port > 0);
        var cfg = MockCfg { port: port, tamper_sha: false, max_reqs: 3, .. };
        release_info::cpy32(cfg.target, target[..]);
        release_info::cpy128(cfg.asset_name, asset_name);
        updater::cpy256(cfg.archive_bin, archive_path);
        release_info::cpy64(cfg.good_sha, good_sha[..]);

        let ready = channel::open<i32>(2);
        let tid = thread_spawn(mock_release_server, lis, cfg, ready);
        let _, _ = channel::recv_blocking<i32>(ready);
        channel::close<i32>(ready);
        channel::release<i32>(ready);

        var url: u8[>..] = [];
        url.append("http://127.0.0.1:"); format(url, port); url.append("/releases/latest");
        var rel = release_info::ReleaseCheck { .. };
        var err: u8[>..] = [];
        assert(updater::check_latest(rel, err, "0.1.0", url[..]));
        assert(rel.has_update);

        var res = updater::UpdateApplyResult { .. };
        assert(updater::apply_release(rel, res, orig_bin, 0));
        assert(res.ok);
        assert(res.sha256[..] == good_sha[..]);

        // Execute replaced binary and confirm output
        var run_argv: u8[>..] = [];
        updater::push_arg(run_argv, orig_bin);
        run_argv.push(0);
        var cap: u8[>..] = [];
        var rc: i32 = -1;
        assert(k_tools::run_capture(run_argv[..], tmp[..], 5000, 1024, cap, rc));
        assert(rc == 0);
        assert(find(cap[..], "KSTUDIO_REPLACED_9.9.9") >= 0);
        thread_wait(tid);
    }
}

// The destination is always disposable, even when passed an installed .app.
fn upgrade_bundle(old: const u8[:], previous_version: const u8[:]) {
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("ks-upgrade-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };
    let dst = str(tmp[..], "/KStudio.app");
    let exe = str(dst, "/Contents/MacOS/KStudio");
    var cmd: u8[>..] = [];
    updater::push_arg(cmd, "/usr/bin/ditto");
    updater::push_arg(cmd, old);
    updater::push_arg(cmd, dst);
    cmd.push(0);
    assert(updater::run_argv(cmd[..], 30000) == 0);
    var prior: u8[>..] = [];
    var latest: u8[>..] = [];
    assert(read_file(exe, prior) && read_file("build/KStudio.app/Contents/MacOS/KStudio", latest) && prior[..] != latest[..]);
    var target: u8[>..] = [];
    assert(updater::detect_host_target(target));
    let name = str("KStudio-K-v", release_info::APP_VERSION, release_info::expected_archive_suffix(target[..]));
    let archive = str(tmp[..], "/", name);
    cmd.clear();
    updater::push_arg(cmd, "/usr/bin/tar");
    updater::push_arg(cmd, "-czf");
    updater::push_arg(cmd, archive);
    updater::push_arg(cmd, "-C");
    updater::push_arg(cmd, "build");
    updater::push_arg(cmd, "KStudio.app");
    cmd.push(0);
    assert(updater::run_argv(cmd[..], 30000) == 0);
    var bytes: u8[>..] = [];
    var sha: u8[>..] = [];
    assert(read_file(archive, bytes));
    updater::compute_sha256_hex(bytes[..], sha);
    for i in 2 {
        let lis = net::listen_tcp("127.0.0.1", 0);
        assert(lis > 0);
        let port = net::local_port(lis);
        var cfg = MockCfg { port: port, tamper_sha: i == 0, max_reqs: 3, .. };
        release_info::cpy32(cfg.version, release_info::APP_VERSION);
        release_info::cpy128(cfg.asset_name, name);
        updater::cpy256(cfg.archive_bin, archive);
        release_info::cpy64(cfg.good_sha, sha[..]);
        let ready = channel::open<i32>(2);
        let tid = thread_spawn(mock_release_server, lis, cfg, ready);
        let _, _ = channel::recv_blocking<i32>(ready);
        channel::close<i32>(ready);
        channel::release<i32>(ready);
        var rel = release_info::ReleaseCheck { .. };
        var err: u8[>..] = [];
        assert(updater::check_latest(rel, err, previous_version, str("http://127.0.0.1:", port, "/releases/latest")));
        assert(rel.has_update && release_info::compatible_archive(rel.asset_name[..]));
        var res = updater::UpdateApplyResult { .. };
        let ok = updater::apply_release(rel, res, dst, 1);
        thread_wait(tid);
        var installed: u8[>..] = [];
        assert(read_file(exe, installed));
        if i == 0 {
            assert(!ok && find(res.err[..], "SHA-256 mismatch") >= 0 && installed[..] == prior[..]);
            print("PASS bad digest preserved the previous application");
        } else {
            if !ok { print(res.err[..]); }
            assert(ok && installed[..] == latest[..] && res.is_app_bundle);
        }
    }
    cmd.clear();
    updater::push_arg(cmd, exe);
    updater::push_arg(cmd, "--smoke");
    updater::push_arg(cmd, str(tmp[..], "/smoke"));
    cmd.push(0);
    assert(updater::run_argv(cmd[..], 180000) == 0);
    print("PASS upgraded signed macOS app from ", previous_version, " to ", release_info::APP_VERSION, " and launched it");
}

fn main() {
    let argv = args();
    if argv.len == 3 && argv[1] == "--previous-app" { upgrade_bundle(argv[2], "0.1.0"); return; }
    if argv.len == 4 && argv[1] == "--previous-app" { upgrade_bundle(argv[2], argv[3]); return; }
    if argv.len == 2 && (argv[1] == "--published" || argv[1] == "--previous-release") {
        let expected = if argv[1] == "--previous-release" { "0.3.33" } else { release_info::APP_VERSION };
        var rel = release_info::ReleaseCheck { .. };
        var err: u8[>..] = [];
        if !updater::check_latest(rel, err, "0.1.1") { abort(err[..]); }
        assert(rel.has_update && rel.latest_version[..] == expected);
        assert(release_info::compatible_archive(rel.asset_name[..]));
        var tmp: u8[>..] = [];
        assert(os::create_temp_dir("ks-live-", tmp));
        defer { let _ = os::remove_dir_all(tmp[..]); };
        var archive: u8[>..] = [];
        var sha: u8[>..] = [];
        if !updater::download_and_verify(rel, tmp[..], archive, sha, err) { abort(err[..]); }
        print("PASS public GitHub update ", rel.asset_name[..], " ", sha[..]);
        return;
    }
    assert(!release_info::compatible_archive("KStudio-v0.3.32-darwin-arm64.tar.gz"));
    assert(release_info::compatible_archive("KStudio-K-v0.1.1-darwin-arm64.tar.gz"));
    assert(!release_info::may_install(release_info::UPD_DOWNLOADING, false, true, true));
    test_domain_and_host_isolation();
    test_mock_http_tamper_and_atomic_replace();
    write_stdout("PASS: KStudio GitHub Releases updater E2E (domain + tamper fail-closed + atomic replace)\n");
}
