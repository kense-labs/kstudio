// Kense Infrastructure Layer: GitHub Releases Updater (adopted from KChat).
// Fetches latest release metadata over HTTPS, downloads platform archive + SHA256SUMS
// (with strict cross-host Authorization stripping on 302 redirects for private repos),
// verifies cryptographic SHA-256 + macOS codesign, performs atomic in-place replacement
// with automatic `.kense_old` rollback on failure, and supports detached relaunch.

namespace updater;

import std;
import os;
import sync;
import time;
import crypto;
import hex;
import http.client;
import src.domain.release_info;
import src.infrastructure.network_capture;

struct UpdateApplyResult {
    ok:              bool      = false,
    new_version:     u8[..32]  = "",
    installed_path:  u8[..512] = "",
    is_app_bundle:   bool      = false,
    sha256:          u8[..64]  = "",
    err:             u8[..256] = "",
}

fn cpy256(dst: u8[..256]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 256 { 256 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy512(dst: u8[..512]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 512 { 512 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn resolve_token(override_tok: const u8[:], out: u8[>..]&) {
    out.clear();
    if override_tok.len > 0 { out.append(override_tok); return; }
    if env("KSTUDIO_GITHUB_TOKEN", out) && out.len > 0 { return; }
    out.clear();
    if env("GITHUB_TOKEN", out) && out.len > 0 { return; }
    out.clear();
    if env("GH_TOKEN", out) && out.len > 0 { return; }
    out.clear();
}

fn normalize_feed_url(raw_url: const u8[:], out: u8[>..]&) {
    out.clear();
    let trimmed = trim(raw_url);
    if trimmed.len == 0 { return; }
    if find(trimmed, "/updates/") >= 0 || find(trimmed, "/releases/") >= 0 || ends_with(trimmed, ".json") {
        out.append(trimmed);
        return;
    }
    var n = trimmed.len;
    while n > 0 && trimmed[n - 1] == '/' { n -= 1; }
    out.append(trimmed[0..n]);
    out.append("/kstudio/v1/updates/latest");
}

fn resolve_api_url(override_url: const u8[:], out: u8[>..]&) {
    out.clear();
    if override_url.len > 0 { normalize_feed_url(override_url, out); return; }
    var env_u: u8[>..] = [];
    if env("KSTUDIO_UPDATE_URL", env_u) && trim(env_u[..]).len > 0 {
        normalize_feed_url(env_u[..], out);
        return;
    }
    out.append(release_info::DEFAULT_API_URL);
}

fn url_host(u: const u8[:], out: u8[>..]&) {
    out.clear();
    var s: i64 = 0;
    let sep = find(u, "://");
    if sep >= 0 { s = sep + 3; }
    var e = s;
    while e < u.len && u[e] != '/' && u[e] != '?' && u[e] != '#' { e += 1; }
    if e > s { out.append(u[s..e]); }
}

// Strict host isolation: GitHub tokens are NEVER sent to third-party or spoofed hosts.
fn is_github_url(u: const u8[:]) -> bool {
    var h: u8[>..] = [];
    url_host(u, h);
    let colon = find(h[..], ":");
    let host = if colon >= 0 { h[0..colon] } else { h[..] };
    return host == "api.github.com" || host == "github.com"
        || ends_with(host, ".github.com") || ends_with(host, ".githubusercontent.com");
}

fn resolve_current_version(override_ver: const u8[:], out: u8[>..]&) {
    out.clear();
    if override_ver.len > 0 { out.append(override_ver); return; }
    if env("KSTUDIO_CURRENT_VERSION", out) && out.len > 0 { return; }
    out.clear();
    out.append(release_info::APP_VERSION);
}

fn detect_host_target(out: u8[>..]&) -> bool {
    out.clear();
    var ov: u8[>..] = [];
    if env("KSTUDIO_TARGET_OVERRIDE", ov) && ov.len > 0 {
        out.append(ov[..]);
        return release_info::expected_archive_suffix(out[..]).len > 0;
    }
    var hos: u8[>..] = [];
    var harch: u8[>..] = [];
    if !host_os(hos) || !host_arch(harch) { return false; }
    return release_info::normalize_target(hos[..], harch[..], out);
}

fn is_allowed_update_url(url: const u8[:]) -> bool {
    if starts_with(url, "https://") { return true; }
    if starts_with(url, "http://127.0.0.1:") || starts_with(url, "http://localhost:") { return true; }
    return false;
}

// Manual redirect-following HTTP GET (max 5 hops) that strips Authorization & Accept
// on cross-host redirects (required for private GitHub Releases -> objects.githubusercontent.com).
fn http_get_bytes(url: const u8[:], accept: const u8[:], token: const u8[:], max_bytes: i64,
                  timeout_ms: i32, body_out: u8[>..]&, err: u8[>..]&) -> bool {
    body_out.clear();
    err.clear();
    if url.len == 0 {
        err.append("empty download URL");
        return false;
    }
    var cur_url: u8[>..] = [];
    cur_url.append(url);
    var orig_host: u8[>..] = [];
    url_host(url, orig_host);
    var cur_host: u8[>..] = [];
    var send_auth = token.len > 0;
    var cur_accept: u8[>..] = [];
    cur_accept.append(accept);

    for hop in 6 {
        let _ = hop;
        var req = http::Request { .. };
        req.method.clear(); req.method.append("GET");
        req.url.clear();
        if cur_url.len > 2040 {
            err.append("redirect URL exceeds 2040 bytes");
            return false;
        }
        req.url.append(cur_url[..]);
        req.allow_private = true;
        req.follow_redirects = false;
        req.use_env_proxy = true;
        req.connect_timeout_ms = 6000;
        req.timeout_ms = timeout_ms;
        req.max_response_bytes = max_bytes;
        req.headers.append("User-Agent: KStudio/");
        req.headers.append(release_info::APP_VERSION);
        req.headers.append("\r\n");
        if cur_accept.len > 0 {
            req.headers.append("Accept: ");
            req.headers.append(cur_accept[..]);
            req.headers.append("\r\n");
        }
        if send_auth && token.len > 0 {
            req.headers.append("Authorization: Bearer ");
            req.headers.append(token);
            req.headers.append("\r\n");
        }
        var resp = http::Response { .. };
        var herr: u8[>..] = [];
        if !http::request(req, resp, herr) {
            let _ = network_capture::record(req.method[..], req.url[..], 0, 0);
            err.append("HTTP GET failed: ");
            err.append(herr[..]);
            return false;
        }
        let _ = network_capture::record(req.method[..], req.url[..], resp.status, resp.body.len);
        if resp.status >= 200 && resp.status < 300 {
            body_out.append(resp.body[..]);
            return true;
        }
        if (resp.status == 301 || resp.status == 302 || resp.status == 303 ||
            resp.status == 307 || resp.status == 308) && resp.location.len > 0 {
            if !is_allowed_update_url(resp.location[..]) {
                err.append("refused insecure non-HTTPS redirect");
                return false;
            }
            cur_url.clear();
            cur_url.append(resp.location[..]);
            url_host(cur_url[..], cur_host);
            if cur_host[..] != orig_host[..] {
                send_auth = false;
                cur_accept.clear();
            }
            continue;
        }
        err.append("HTTP status ");
        format(err, resp.status);
        if resp.status == 404 && token.len == 0 && is_github_url(cur_url[..]) {
            err.append(" (no public release found or repo requires token)");
        }
        return false;
    }
    err.append("too many HTTP redirects");
    return false;
}

fn check_latest(out: release_info::ReleaseCheck&, err: u8[>..]&,
                current_ver_override: const u8[:] = "", api_url_override: const u8[:] = "",
                token_override: const u8[:] = "") -> bool {
    out = release_info::ReleaseCheck { .. };
    err.clear();
    var target: u8[>..] = [];
    if !detect_host_target(target) {
        err.append("could not determine host OS/arch");
        return false;
    }
    var api_url: u8[>..] = [];
    resolve_api_url(api_url_override, api_url);
    var cur_ver: u8[>..] = [];
    resolve_current_version(current_ver_override, cur_ver);
    var tok: u8[>..] = [];
    resolve_token(token_override, tok);

    let gh_primary = is_github_url(api_url[..]);
    let primary_tok = if gh_primary { tok[..] } else { "" };
    let primary_accept = if gh_primary { "application/vnd.github+json" } else { "application/json" };

    var body: u8[>..] = [];
    if !http_get_bytes(api_url[..], primary_accept, primary_tok, 2097152, 15000, body, err) {
        return false;
    }
    return release_info::parse_github_release(body[..], cur_ver[..], target[..], out, err);
}

fn compute_sha256_hex(data: const u8[:], hex64_out: u8[>..]&) {
    hex64_out.clear();
    let dig = crypto::sha256(data);
    hex::encode(hex64_out, dig[..]);
}

// Streaming 32 KB chunked HTTP(S) GET with byte-level progress & speed callbacks (~80ms cadence)
fn http_get_stream_bytes<OnProgress>(url: const u8[:], accept: const u8[:], token: const u8[:],
                                     expected_total: i64, max_bytes: i64, timeout_ms: i32,
                                     body_out: u8[>..]&, err: u8[>..]&) -> bool {
    body_out.clear();
    err.clear();
    if url.len == 0 { err.append("empty download URL"); return false; }
    if url.len > 2040 { err.append("download URL exceeds 2040 bytes"); return false; }

    // Resolve cross-host redirects manually before streaming so Authorization is never leaked to CDN hosts
    var cur_url: u8[>..] = [];
    cur_url.append(url);
    var orig_host: u8[>..] = [];
    url_host(url, orig_host);
    var cur_host: u8[>..] = [];
    var send_auth = token.len > 0;
    var cur_accept: u8[>..] = [];
    cur_accept.append(accept);
    if send_auth {
        for _ in 4 {
            var probe = http::Request { .. };
            probe.method.clear(); probe.method.append("GET");
            probe.url.clear(); probe.url.append(cur_url[..]);
            probe.allow_private = true;
            probe.follow_redirects = false;
            probe.use_env_proxy = true;
            probe.connect_timeout_ms = 6000;
            probe.timeout_ms = 10000;
            probe.max_response_bytes = 65536;
            probe.headers.append("User-Agent: KStudio/");
            probe.headers.append(release_info::APP_VERSION);
            probe.headers.append("\r\n");
            if cur_accept.len > 0 { probe.headers.append("Accept: "); probe.headers.append(cur_accept[..]); probe.headers.append("\r\n"); }
            probe.headers.append("Authorization: Bearer "); probe.headers.append(token); probe.headers.append("\r\n");
            var presp = http::Response { .. };
            var perr: u8[>..] = [];
            if !http::request(probe, presp, perr) { break; }
            if (presp.status == 301 || presp.status == 302 || presp.status == 303 ||
                presp.status == 307 || presp.status == 308) && presp.location.len > 0 {
                if !is_allowed_update_url(presp.location[..]) {
                    err.append("refused insecure non-HTTPS redirect");
                    return false;
                }
                cur_url.clear(); cur_url.append(presp.location[..]);
                url_host(cur_url[..], cur_host);
                if cur_host[..] != orig_host[..] {
                    send_auth = false;
                    cur_accept.clear();
                    break;
                }
            } else {
                break;
            }
        }
    }

    var req = http::Request { .. };
    req.method.clear(); req.method.append("GET");
    req.url.clear(); req.url.append(cur_url[..]);
    req.allow_private = true;
    req.follow_redirects = !send_auth;
    req.max_redirects = 5;
    req.use_env_proxy = true;
    req.connect_timeout_ms = 6000;
    req.timeout_ms = timeout_ms;
    req.max_response_bytes = max_bytes;
    req.headers.append("User-Agent: KStudio/");
    req.headers.append(release_info::APP_VERSION);
    req.headers.append("\r\n");
    if cur_accept.len > 0 {
        req.headers.append("Accept: ");
        req.headers.append(cur_accept[..]);
        req.headers.append("\r\n");
    }
    if send_auth && token.len > 0 {
        req.headers.append("Authorization: Bearer ");
        req.headers.append(token);
        req.headers.append("\r\n");
    }

    var stream = http::Stream { .. };
    var herr: u8[>..] = [];
    if !http::stream_start(req, sync::cancel_token_none(), 0, stream, herr) {
        err.append("HTTP stream failed: ");
        err.append(herr[..]);
        return false;
    }
    defer http::stream_close(stream);

    if stream.status < 200 || stream.status >= 300 {
        err.append("HTTP status ");
        format(err, stream.status);
        return false;
    }
    let total = if stream.content_length > 0 { stream.content_length } else { expected_total };
    if total > max_bytes {
        err.append("download size exceeds limit");
        return false;
    }
    let t0_ns = time::monotonic_ns();
    var last_emit_ns = t0_ns;
    OnProgress(0, total, 0);

    var chunk: u8[>..] = [];
    chunk.resize(32768, 0);
    let deadline_ns = if timeout_ms > 0 { t0_ns + (timeout_ms as i64) * 1000000 } else { 0 };
    loop {
        if deadline_ns > 0 && time::monotonic_ns() > deadline_ns {
            err.append("download timed out");
            return false;
        }
        let n = http::stream_read(stream, chunk[..], 5000);
        if n == 0 { break; }
        if n == -3 { continue; }
        if n < 0 {
            err.append("HTTP stream read error");
            return false;
        }
        if body_out.len + n > max_bytes {
            err.append("download exceeds max_bytes");
            return false;
        }
        body_out.append(chunk[0..n]);
        let now_ns = time::monotonic_ns();
        if now_ns - last_emit_ns >= 80000000 {
            let elapsed_ms = (now_ns - t0_ns) / 1000000;
            let bps = if elapsed_ms > 0 { (body_out.len * 1000) / elapsed_ms } else { 0 };
            let eff_tot = if total > body_out.len { total } else { body_out.len };
            OnProgress(body_out.len, eff_tot, bps);
            last_emit_ns = now_ns;
        }
    }
    let elapsed_ms = (time::monotonic_ns() - t0_ns) / 1000000;
    let final_bps = if elapsed_ms > 0 { (body_out.len * 1000) / elapsed_ms } else { 0 };
    let final_tot = if total > body_out.len { total } else { body_out.len };
    OnProgress(body_out.len, final_tot, final_bps);
    return true;
}

fn download_and_verify_progress<OnProgress>(rel: const release_info::ReleaseCheck&, stage_dir: const u8[:],
                                            archive_path_out: u8[>..]&, sha256_out: u8[>..]&, err: u8[>..]&,
                                            token_override: const u8[:] = "") -> bool {
    archive_path_out.clear();
    sha256_out.clear();
    err.clear();
    if rel.asset_name.len == 0 {
        err.append("release has no matching asset for target");
        return false;
    }
    if !os::make_dir_all(stage_dir) {
        err.append("failed to create update staging directory");
        return false;
    }
    var tok: u8[>..] = [];
    resolve_token(token_override, tok);

    // 1. Fetch & parse SHA256SUMS before downloading the archive
    var expected_sha: u8[>..] = [];
    let has_chk_url = rel.checksum_api_url.len > 0 || rel.checksum_browser_url.len > 0;
    if !has_chk_url {
        err.append("SHA256SUMS manifest missing from release (fail-closed)");
        return false;
    }
    if has_chk_url {
        let chk_use_api = tok.len > 0 && rel.checksum_api_url.len > 0 && is_github_url(rel.checksum_api_url[..]);
        let chk_url = if chk_use_api { rel.checksum_api_url[..] }
            else if rel.checksum_browser_url.len > 0 { rel.checksum_browser_url[..] }
            else { rel.checksum_api_url[..] };
        let chk_tok = if is_github_url(chk_url) { tok[..] } else { "" };
        let chk_accept = if chk_use_api { "application/octet-stream" } else { "" };
        var chk_body: u8[>..] = [];
        if !http_get_bytes(chk_url, chk_accept, chk_tok, 262144, 15000, chk_body, err) {
            var e2: u8[>..] = [];
            e2.append("SHA256SUMS fetch failed: ");
            e2.append(err[..]);
            err.clear(); err.append(e2[..]);
            return false;
        }
        if !release_info::lookup_sha256sum(chk_body[..], rel.asset_name[..], expected_sha) {
            err.append("SHA256SUMS missing entry for ");
            err.append(rel.asset_name[..]);
            return false;
        }
    }

    // 2. Stream platform archive
    let use_api = tok.len > 0 && rel.asset_api_url.len > 0 && is_github_url(rel.asset_api_url[..]);
    let dl_url = if use_api { rel.asset_api_url[..] }
        else if rel.asset_browser_url.len > 0 { rel.asset_browser_url[..] }
        else { rel.asset_api_url[..] };
    let dl_tok = if is_github_url(dl_url) { tok[..] } else { "" };
    let dl_accept = if use_api { "application/octet-stream" } else { "" };

    var archive_bytes: u8[>..] = [];
    let ok_stream = http_get_stream_bytes(dl_url, dl_accept, dl_tok, rel.asset_size, 67108864, 90000, archive_bytes, err) { dl, tot, bps =>
        OnProgress(dl, tot, bps);
    };
    if !ok_stream {
        var e2: u8[>..] = [];
        e2.append("archive download failed: ");
        e2.append(err[..]);
        err.clear(); err.append(e2[..]);
        return false;
    }
    if archive_bytes.len < 64 {
        err.append("downloaded update archive is unexpectedly small");
        return false;
    }

    // 3. Cryptographic SHA-256 verification (fail-closed)
    compute_sha256_hex(archive_bytes[..], sha256_out);
    if expected_sha.len == 64 && sha256_out[..] != expected_sha[..] {
        err.append("SHA-256 mismatch: expected ");
        err.append(expected_sha[0..12]);
        err.append(".. got ");
        err.append(sha256_out[0..12]);
        err.append("..");
        return false;
    }

    archive_path_out.append(stage_dir);
    if stage_dir.len > 0 && stage_dir[stage_dir.len - 1] != '/' { archive_path_out.push('/'); }
    archive_path_out.append(rel.asset_name[..]);
    if !os::write_file_atomic(archive_path_out[..], archive_bytes[..]) {
        err.append("failed to write verified archive to staging directory");
        return false;
    }
    return true;
}

fn download_and_verify(rel: const release_info::ReleaseCheck&, stage_dir: const u8[:],
                       archive_path_out: u8[>..]&, sha256_out: u8[>..]&, err: u8[>..]&,
                       token_override: const u8[:] = "") -> bool {
    return download_and_verify_progress(rel, stage_dir, archive_path_out, sha256_out, err, token_override) { dl, tot, bps =>
        let _ = dl; let _ = tot; let _ = bps;
    };
}

fn push_arg(argv: u8[>..]&, s: const u8[:]) {
    argv.append(s);
    argv.push(0);
}

fn run_argv(argv: const u8[:], timeout_ms: i64) -> i32 {
    let pid = spawn(argv, "", "", timeout_ms);
    if pid < 0 { return -1; }
    let rc = wait(pid as u64);
    child_close(pid as u64);
    return rc;
}

fn resolve_install_target(exe_path: const u8[:], target_out: u8[>..]&, is_app_bundle_out: bool&) -> bool {
    target_out.clear();
    is_app_bundle_out = false;
    if exe_path.len == 0 { return false; }
    var resolved: u8[>..] = [];
    if !realpath(exe_path, resolved) || resolved.len == 0 {
        resolved.clear();
        resolved.append(exe_path);
    }
    let marker = ".app/Contents/MacOS/";
    let idx = find(resolved[..], marker);
    if idx > 0 {
        target_out.append(resolved[0..idx + 4]);
        is_app_bundle_out = true;
        return true;
    }
    target_out.append(resolved[..]);
    return true;
}

fn detect_self_install_target(target_out: u8[>..]&, is_app_bundle_out: bool&) -> bool {
    var ov: u8[>..] = [];
    if env("KSTUDIO_INSTALL_TARGET", ov) && ov.len > 0 {
        target_out.clear();
        target_out.append(ov[..]);
        is_app_bundle_out = ends_with(ov[..], ".app");
        return true;
    }
    if arg_count() <= 0 { return false; }
    var a0: u8[>..] = [];
    arg(0, a0);
    return resolve_install_target(a0[..], target_out, is_app_bundle_out);
}

fn find_extracted_file(root_dir: const u8[:], name: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var direct: u8[>..] = [];
    direct.append(root_dir); direct.push('/'); direct.append(name);
    if os::file_exists(direct[..]) {
        out.append(direct[..]);
        return true;
    }
    var app_bin: u8[>..] = [];
    app_bin.append(root_dir); app_bin.append("/KStudio.app/Contents/MacOS/"); app_bin.append(name);
    if os::file_exists(app_bin[..]) {
        out.append(app_bin[..]);
        return true;
    }
    var entries: os::DirEntry[>..] = [];
    if os::read_dir(root_dir, entries) {
        for e in entries {
            if e.kind != 2 { continue; }
            var cand: u8[>..] = [];
            cand.append(root_dir); cand.push('/'); cand.append(e.name[..]); cand.push('/'); cand.append(name);
            if os::file_exists(cand[..]) {
                out.append(cand[..]);
                return true;
            }
        }
    }
    return false;
}

fn move_tree(src: const u8[:], dst: const u8[:]) -> bool {
    if os::rename_file(src, dst) { return true; }
    var argv: u8[>..] = [];
    push_arg(argv, "/bin/mv");
    push_arg(argv, src);
    push_arg(argv, dst);
    argv.push(0);
    return run_argv(argv[..], 30000) == 0;
}

fn replace_single_binary(new_bin: const u8[:], dst_bin: const u8[:], is_win: bool, err: u8[>..]&) -> bool {
    var tmp_new: u8[>..] = [];
    tmp_new.append(dst_bin); tmp_new.append(".kstudio_new");
    var bak: u8[>..] = [];
    bak.append(dst_bin); bak.append(".kstudio_old");
    let _ = os::delete_file(tmp_new[..]);
    let _ = os::delete_file(bak[..]);
    if !os::copy_file(new_bin, tmp_new[..]) {
        err.append("failed to stage replacement binary beside target");
        return false;
    }
    if !is_win {
        let _ = chmod(tmp_new[..], 493); // 0755
    }
    let had_old = os::file_exists(dst_bin);
    if had_old {
        if !os::rename_file(dst_bin, bak[..]) {
            let _ = os::delete_file(tmp_new[..]);
            err.append("failed to back up existing binary");
            return false;
        }
    }
    if !os::rename_file(tmp_new[..], dst_bin) {
        if had_old { let _ = os::rename_file(bak[..], dst_bin); }
        let _ = os::delete_file(tmp_new[..]);
        err.append("failed to atomically replace binary (rolled back)");
        return false;
    }
    if had_old && !is_win {
        let _ = os::delete_file(bak[..]);
    }
    return true;
}

fn install_archive_in_place(archive_path: const u8[:], stage_dir: const u8[:],
                            install_target: const u8[:], is_app_bundle: bool,
                            err: u8[>..]&) -> bool {
    err.clear();
    if !os::file_exists(archive_path) {
        err.append("staged archive missing");
        return false;
    }
    var hos: u8[>..] = [];
    let is_win = host_os(hos) && hos[..] == "windows";
    let is_mac = !is_win && hos[..] == "macos";

    var extract_dir: u8[>..] = [];
    extract_dir.append(stage_dir);
    if stage_dir.len > 0 && stage_dir[stage_dir.len - 1] != '/' { extract_dir.push('/'); }
    extract_dir.append("extracted");
    let _ = os::remove_dir_all(extract_dir[..]);
    if !os::make_dir_all(extract_dir[..]) {
        err.append("failed to create extraction directory");
        return false;
    }

    var argv: u8[>..] = [];
    if ends_with(archive_path, ".zip") {
        push_arg(argv, if is_win { "tar" } else { "/usr/bin/unzip" });
        if is_win {
            push_arg(argv, "-xf"); push_arg(argv, archive_path); push_arg(argv, "-C"); push_arg(argv, extract_dir[..]);
        } else {
            push_arg(argv, "-oq"); push_arg(argv, archive_path); push_arg(argv, "-d"); push_arg(argv, extract_dir[..]);
        }
    } else {
        push_arg(argv, if is_win { "tar" } else { "/usr/bin/tar" });
        push_arg(argv, "-xzf"); push_arg(argv, archive_path); push_arg(argv, "-C"); push_arg(argv, extract_dir[..]);
    }
    argv.push(0);
    if run_argv(argv[..], 60000) != 0 {
        err.append("failed to extract update archive");
        return false;
    }

    if is_app_bundle {
        var new_app: u8[>..] = [];
        new_app.append(extract_dir[..]);
        new_app.append("/KStudio.app");
        var new_exe: u8[>..] = [];
        new_exe.append(new_app[..]);
        new_exe.append("/Contents/MacOS/KStudio");
        if !os::is_dir(new_app[..]) || !os::file_exists(new_exe[..]) {
            err.append("extracted archive does not contain valid KStudio.app");
            return false;
        }
        if is_mac {
            var cs_argv: u8[>..] = [];
            push_arg(cs_argv, "/usr/bin/codesign");
            push_arg(cs_argv, "--verify");
            push_arg(cs_argv, "--deep");
            push_arg(cs_argv, "--strict");
            push_arg(cs_argv, "-R");
            push_arg(cs_argv, "=anchor apple generic and identifier \"com.kense.kstudio\" and certificate leaf[subject.OU] = \"5L9P7TS6DM\" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists");
            push_arg(cs_argv, new_app[..]);
            cs_argv.push(0);
            if run_argv(cs_argv[..], 30000) != 0 {
                err.append("codesign verification failed on downloaded KStudio.app");
                return false;
            }
        }
        var bak_app: u8[>..] = [];
        bak_app.append(install_target);
        bak_app.append(".kstudio_old");
        let _ = os::remove_dir_all(bak_app[..]);
        let had_app = os::is_dir(install_target);
        if had_app {
            if !move_tree(install_target, bak_app[..]) {
                err.append("failed to back up existing KStudio.app (check write permission)");
                return false;
            }
        }
        if !move_tree(new_app[..], install_target) {
            if had_app { let _ = move_tree(bak_app[..], install_target); }
            err.append("failed to install new KStudio.app (rolled back)");
            return false;
        }
        if had_app { let _ = os::remove_dir_all(bak_app[..]); }
        return true;
    }

    let client_name = if is_win { "kstudio.exe" } else { "kstudio" };
    var new_client: u8[>..] = [];
    if !find_extracted_file(extract_dir[..], client_name, new_client) {
        if !find_extracted_file(extract_dir[..], "KStudio", new_client) {
            err.append("extracted archive missing ");
            err.append(client_name);
            return false;
        }
    }
    return replace_single_binary(new_client[..], install_target, is_win, err);
}

fn apply_release(rel: const release_info::ReleaseCheck&, out: UpdateApplyResult&,
                 install_target_override: const u8[:] = "", is_app_override: i32 = -1,
                 token_override: const u8[:] = "") -> bool {
    out = UpdateApplyResult { .. };
    release_info::cpy32(out.new_version, rel.latest_version[..]);

    var target_path: u8[>..] = [];
    var is_app = false;
    if install_target_override.len > 0 {
        target_path.append(install_target_override);
        is_app = if is_app_override >= 0 { is_app_override != 0 } else { ends_with(install_target_override, ".app") };
    } else if !detect_self_install_target(target_path, is_app) {
        cpy256(out.err, "could not resolve current KStudio install path");
        return false;
    }
    cpy512(out.installed_path, target_path[..]);
    out.is_app_bundle = is_app;

    var stage_dir: u8[>..] = [];
    if !os::create_temp_dir("kstudio-upd-", stage_dir) {
        cpy256(out.err, "failed to create temp update directory");
        return false;
    }
    defer { let _ = os::remove_dir_all(stage_dir[..]); };

    var archive_path: u8[>..] = [];
    var sha_hex: u8[>..] = [];
    var err: u8[>..] = [];
    if !download_and_verify(rel, stage_dir[..], archive_path, sha_hex, err, token_override) {
        cpy256(out.err, err[..]);
        return false;
    }
    release_info::cpy64(out.sha256, sha_hex[..]);

    if !install_archive_in_place(archive_path[..], stage_dir[..], target_path[..], is_app, err) {
        cpy256(out.err, err[..]);
        return false;
    }
    out.ok = true;
    return true;
}

// The successful caller exits immediately. A synchronous proc_close here
// would wait for the entire lifetime of the replacement editor.
fn relaunch_installed(install_target: const u8[:], is_app_bundle: bool) -> i64 {
    if install_target.len == 0 || install_target[0] != '/' { return -1; }
    var expected: u8[>..] = [];
    var bundle = false;
    if !detect_self_install_target(expected, bundle) || bundle != is_app_bundle ||
       expected[..] != install_target { return -1; }
    var executable: u8[>..] = [];
    executable.append(install_target);
    if is_app_bundle {
        if stat_kind(install_target, false) != 2 { return -1; }
        executable.append("/Contents/MacOS/KStudio");
    }
    if stat_kind(executable[..], false) != 1 { return -1; }
    var argv: u8[>..] = [];
    push_arg(argv, executable[..]);
    argv.push(0);
    return spawn(argv[..], "", "", 0);
}
