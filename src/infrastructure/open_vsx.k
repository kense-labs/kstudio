// KStudio Infrastructure Layer: Real Open VSX Marketplace HTTPS Client & Atomic VSIX Installer.
// Aligned 1:1 with `kstudio-rust/native/crates/exthost/src/gallery.rs` & `extension_management.rs`:
// - POST https://open-vsx.org/vscode/gallery/extensionquery (real live search, sort, categories, 50-item pagination)
// - Real icon caching (./kstudio/CachedExtensionIcons/), README & CHANGELOG fetch
// - Real VSIX download (./kstudio/CachedExtensionVSIXs/), ZIP magic + Zip-Slip validation, atomic extraction
// - Compatible `./kstudio/extensions/<publisher>.<name>-<version>/` + `extensions.json` + `.obsolete` persistence

namespace open_vsx;

import std;
import os;
import time;
import json;
import http.client;
import src.domain.ext_model;
import src.infrastructure.stdio_proc;
import src.infrastructure.storage;
import src.infrastructure.network_capture;

const DEFAULT_SERVICE_URL: const u8[:] = "https://open-vsx.org/vscode/gallery";
const CLIENT_VER:          const u8[:] = "1.150.0";

struct GalleryItem {
    id:                u8[..96]  = "",
    uuid:              u8[..64]  = "",
    display_name:      u8[..96]  = "",
    publisher:         u8[..48]  = "",
    publisher_display: u8[..64]  = "",
    version:           u8[..24]  = "",
    category:          u8[..48]  = "",
    description:       u8[..256] = "",
    install_count:     i64       = 0,
    install_str:       u8[..16]  = "",
    rating_x10:        i64       = 0,
    rating_str:        u8[..8]   = "",
    vsix_url:          u8[..512] = "",
    icon_url:          u8[..512] = "",
    readme_url:        u8[..512] = "",
    changelog_url:     u8[..512] = "",
    deps:              u8[..256] = "",
}

fn cpy24(dst: u8[..24]&, s: const u8[:]) { dst.clear(); let n = if s.len > 24 { 24 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy48(dst: u8[..48]&, s: const u8[:]) { dst.clear(); let n = if s.len > 48 { 48 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy64(dst: u8[..64]&, s: const u8[:]) { dst.clear(); let n = if s.len > 64 { 64 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy96(dst: u8[..96]&, s: const u8[:]) { dst.clear(); let n = if s.len > 96 { 96 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy256(dst: u8[..256]&, s: const u8[:]) { dst.clear(); let n = if s.len > 256 { 256 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy512(dst: u8[..512]&, s: const u8[:]) { dst.clear(); let n = if s.len > 512 { 512 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }

fn resolve_service_url(out: u8[>..]&) {
    out.clear();
    var ov: u8[>..] = [];
    if env("KSTUDIO_OPENVSX_URL", ov) && trim(ov[..]).len > 0 {
        var s = trim(ov[..]);
        while s.len > 0 && s[s.len - 1] == '/' { s = s[0..s.len - 1]; }
        out.append(s);
        return;
    }
    out.append(DEFAULT_SERVICE_URL);
}

fn kstudio_home_dir(out: u8[>..]&) {
    out.clear();
    var home: u8[>..] = [];
    var slot: u8[>..] = [];
    if env("KSTUDIO_SESSION_PROFILE", slot) && slot.len > 0 {
        let _ = kense_storage::data_dir(out);
        return;
    }
    if env("KSTUDIO_HOME_OVERRIDE", home) && home.len > 0 {
        out.append(home[..]);
        return;
    }
    let _ = kense_storage::data_dir(out);
}

fn extensions_root_dir(out: u8[>..]&) {
    kstudio_home_dir(out);
    out.append("/extensions");
}

fn vsix_cache_dir(out: u8[>..]&) {
    kstudio_home_dir(out);
    out.append("/CachedExtensionVSIXs");
}

fn icon_cache_dir(out: u8[>..]&) {
    kstudio_home_dir(out);
    out.append("/CachedExtensionIcons");
}

fn is_allowed_url(u: const u8[:]) -> bool {
    return starts_with(u, "https://") || starts_with(u, "http://127.0.0.1:") || starts_with(u, "http://localhost:");
}

fn http_get_follow(url: const u8[:], accept: const u8[:], max_bytes: i64, timeout_ms: i32,
                   body_out: u8[>..]&, err: u8[>..]&) -> bool {
    body_out.clear();
    err.clear();
    if url.len == 0 || url.len > 2040 {
        err.append("invalid Open VSX URL");
        return false;
    }
    if !is_allowed_url(url) {
        err.append("refused non-HTTPS Open VSX URL");
        return false;
    }
    var cur_url: u8[>..] = [];
    cur_url.append(url);
    for hop in 6 {
        let _ = hop;
        var req = http::Request { .. };
        req.method.clear(); req.method.append("GET");
        req.url.clear(); req.url.append(cur_url[..]);
        req.allow_private = true;
        req.follow_redirects = false;
        req.use_env_proxy = true;
        req.connect_timeout_ms = 8000;
        req.timeout_ms = timeout_ms;
        req.max_response_bytes = max_bytes;
        req.headers.append("User-Agent: VSCode ");
        req.headers.append(CLIENT_VER);
        req.headers.append(" (KStudio)\r\nX-Market-Client-Id: VSCode ");
        req.headers.append(CLIENT_VER);
        req.headers.append("\r\n");
        if accept.len > 0 {
            req.headers.append("Accept: ");
            req.headers.append(accept);
            req.headers.append("\r\n");
        }
        var resp = http::Response { .. };
        var herr: u8[>..] = [];
        if !http::request(req, resp, herr) {
            let _ = network_capture::record(req.method[..], req.url[..], 0, 0);
            err.append("Open VSX GET failed: ");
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
            if !is_allowed_url(resp.location[..]) {
                err.append("refused insecure redirect");
                return false;
            }
            if resp.location.len > 2040 {
                err.append("redirect URL too long");
                return false;
            }
            cur_url.clear();
            cur_url.append(resp.location[..]);
            continue;
        }
        err.append("Open VSX HTTP ");
        format(err, resp.status);
        return false;
    }
    err.append("too many redirects");
    return false;
}

fn push_criterion(body: u8[>..]&, first: bool&, ftype: i32, val: const u8[:]) {
    if !first { body.push(','); }
    first = false;
    body.append("{\"filterType\":");
    format(body, ftype);
    body.append(",\"value\":");
    json::format_string(body, val);
    body.push('}');
}

fn parse_gallery_response(raw: const u8[:], items_out: GalleryItem[>..]&, total_out: i64&, err: u8[>..]&) -> bool {
    items_out.clear();
    total_out = 0;
    err.clear();
    if raw.len == 0 {
        err.append("empty Open VSX response");
        return false;
    }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(raw, doc, dec);
    if perr.len > 0 || !root {
        err.append("invalid Open VSX JSON: ");
        err.append(perr);
        return false;
    }
    let results = json::member(root, "results");
    if !results || !results.first { return true; }
    let r0 = results.first;

    // Parse ResultCount metadata
    let rmeta = json::member(r0, "resultMetadata");
    if rmeta {
        var mc = rmeta.first;
        while mc {
            let mtype, okm = json::as_string(json::member(mc, "metadataType"));
            if okm && mtype == "ResultCount" {
                let mitems = json::member(mc, "metadataItems");
                if mitems && mitems.first {
                    let cnt, okc = json::as_i64(json::member(mitems.first, "count"));
                    if okc && cnt > 0 { total_out = cnt; }
                }
            }
            mc .= mc.next;
        }
    }

    // Parse extensions array
    let exts = json::member(r0, "extensions");
    if !exts { return true; }
    var c = exts.first;
    while c && items_out.len < 64 {
        var it = GalleryItem { .. };
        let ename, oke = json::as_string(json::member(c, "extensionName"));
        let eid,   oki = json::as_string(json::member(c, "extensionId"));
        let dname, okd = json::as_string(json::member(c, "displayName"));
        let sdesc, oks = json::as_string(json::member(c, "shortDescription"));

        let pub_n = json::member(c, "publisher");
        var pname: u8[..48] = "";
        var pdisp: u8[..64] = "";
        if pub_n {
            let ps, okps = json::as_string(json::member(pub_n, "publisherName"));
            let pd, okpd = json::as_string(json::member(pub_n, "displayName"));
            if okps { cpy48(pname, ps); }
            if okpd && pd.len > 0 { cpy64(pdisp, pd); } else if okps { cpy64(pdisp, ps); }
        }
        if oke && pname.len > 0 {
            var full_id: u8[>..] = [];
            full_id.append(pname[..]);
            full_id.push('.');
            full_id.append(ename);
            cpy96(it.id, full_id[..]);
            cpy48(it.publisher, pname[..]);
            cpy64(it.publisher_display, pdisp[..]);
            if oki { cpy64(it.uuid, eid); }
            if okd && dname.len > 0 { cpy96(it.display_name, dname); } else { cpy96(it.display_name, ename); }
            if oks { cpy256(it.description, sdesc); }

            let cats = json::member(c, "categories");
            if cats && cats.first {
                let cs, okcs = json::as_string(cats.first);
                if okcs { cpy48(it.category, cs); }
            }
            if it.category.len == 0 { cpy48(it.category, "Other"); }

            // Statistics: install, averagerating
            let stats = json::member(c, "statistics");
            if stats {
                var sc = stats.first;
                while sc {
                    let sname, oksn = json::as_string(json::member(sc, "statisticName"));
                    if oksn {
                        let iv, okiv = json::as_i64(json::member(sc, "value"));
                        let fv, okfv = json::as_f64(json::member(sc, "value"));
                        if sname == "install" {
                            if okiv { it.install_count = iv; }
                            else if okfv { it.install_count = fv as! i64; }
                            ext_model::format_install_count(it.install_count, it.install_str);
                        } else if sname == "averagerating" {
                            if okfv { it.rating_x10 = (fv * 10.0 + 0.5) as! i64; }
                            else if okiv { it.rating_x10 = iv * 10; }
                            ext_model::format_rating_1dp(it.rating_x10, it.rating_str);
                        }
                    }
                    sc .= sc.next;
                }
            }

            // Versions[0]: version, files (VSIXPackage, Icon, README, Changelog), properties (dependencies)
            let vers = json::member(c, "versions");
            if vers && vers.first {
                let v0 = vers.first;
                let vs, okv = json::as_string(json::member(v0, "version"));
                if okv { cpy24(it.version, vs); }
                let fallback_uri, okfu = json::as_string(json::member(v0, "fallbackAssetUri"));
                let asset_uri, okau    = json::as_string(json::member(v0, "assetUri"));
                let files = json::member(v0, "files");
                if files {
                    var fc = files.first;
                    while fc {
                        let atype, okat = json::as_string(json::member(fc, "assetType"));
                        let src_u, oksu = json::as_string(json::member(fc, "source"));
                        if okat && oksu && src_u.len > 0 {
                            if atype == "Microsoft.VisualStudio.Services.VSIXPackage" {
                                cpy512(it.vsix_url, src_u);
                            } else if atype == "Microsoft.VisualStudio.Services.Icons.Default" {
                                cpy512(it.icon_url, src_u);
                            } else if atype == "Microsoft.VisualStudio.Services.Content.Details" {
                                cpy512(it.readme_url, src_u);
                            } else if atype == "Microsoft.VisualStudio.Services.Content.Changelog" {
                                cpy512(it.changelog_url, src_u);
                            }
                        }
                        fc .= fc.next;
                    }
                }
                if it.vsix_url.len == 0 && (okfu || okau) {
                    var vu: u8[>..] = [];
                    vu.append(if okfu && fallback_uri.len > 0 { fallback_uri } else { asset_uri });
                    vu.append("/Microsoft.VisualStudio.Services.VSIXPackage?redirect=true");
                    cpy512(it.vsix_url, vu[..]);
                }
                let props = json::member(v0, "properties");
                if props {
                    var pc = props.first;
                    while pc {
                        let pk, okpk = json::as_string(json::member(pc, "key"));
                        let pv, okpv = json::as_string(json::member(pc, "value"));
                        if okpk && okpv && pv.len > 0 {
                            if pk == "Microsoft.VisualStudio.Code.ExtensionDependencies" ||
                               pk == "Microsoft.VisualStudio.Code.ExtensionPack" {
                                if it.deps.len == 0 { cpy256(it.deps, pv); }
                            }
                        }
                        pc .= pc.next;
                    }
                }
            }
            if it.version.len == 0 { cpy24(it.version, "0.0.1"); }
            items_out.push(it);
        }
        c .= c.next;
    }
    if total_out < items_out.len { total_out = items_out.len; }
    return true;
}

// Query live Open VSX Marketplace (`POST {service_url}/extensionquery`)
fn query_gallery(spec: const ext_model::ExtQueryParsed&, page: i64, page_size: i64,
                 items_out: GalleryItem[>..]&, total_out: i64&, err: u8[>..]&) -> bool {
    items_out.clear();
    total_out = 0;
    err.clear();

    var svc: u8[>..] = [];
    resolve_service_url(svc);
    var url: u8[>..] = [];
    url.append(svc[..]);
    url.append("/extensionquery");
    if !is_allowed_url(url[..]) {
        err.append("refused non-HTTPS Open VSX endpoint");
        return false;
    }

    let pno = ext_model::clamp_page_number(page);
    let psz = ext_model::clamp_page_size(page_size);

    var payload: u8[>..] = [];
    payload.append("{\"filters\":[{\"criteria\":[");
    var first = true;
    push_criterion(payload, first, ext_model::FILTER_TARGET, "Microsoft.VisualStudio.Code");
    push_criterion(payload, first, ext_model::FILTER_EXCLUDE_WITH_FLAGS, "4096");
    if spec.search_text.len > 0 {
        push_criterion(payload, first, ext_model::FILTER_SEARCH_TEXT, spec.search_text[..]);
    }
    if spec.category.len > 0 {
        push_criterion(payload, first, ext_model::FILTER_CATEGORY, spec.category[..]);
    }
    payload.append("],\"pageNumber\":");
    format(payload, pno);
    payload.append(",\"pageSize\":");
    format(payload, psz);
    payload.append(",\"sortBy\":");
    format(payload, spec.sort_by);
    payload.append(",\"sortOrder\":0}],\"assetTypes\":[],\"flags\":");
    format(payload, ext_model::GALLERY_QUERY_FLAGS);
    payload.push('}');

    var req = http::Request { .. };
    req.method.clear(); req.method.append("POST");
    req.url.clear(); req.url.append(url[..]);
    req.allow_private = true;
    req.follow_redirects = true;
    req.use_env_proxy = true;
    req.connect_timeout_ms = 8000;
    req.timeout_ms = 20000;
    req.max_response_bytes = 4194304;
    req.headers.append("Accept: application/json;api-version=3.0-preview.1\r\n");
    req.headers.append("Content-Type: application/json\r\n");
    req.headers.append("User-Agent: VSCode "); req.headers.append(CLIENT_VER); req.headers.append(" (KStudio)\r\n");
    req.headers.append("X-Market-Client-Id: VSCode "); req.headers.append(CLIENT_VER); req.headers.append("\r\n");
    req.body.append(payload[..]);

    var resp = http::Response { .. };
    var herr: u8[>..] = [];
    if !http::request(req, resp, herr) {
        err.append("Open VSX query failed: ");
        err.append(herr[..]);
        return false;
    }
    if resp.status < 200 || resp.status >= 300 {
        err.append("Open VSX HTTP ");
        format(err, resp.status);
        return false;
    }
    return parse_gallery_response(resp.body[..], items_out, total_out, err);
}

// Query a single extension by exact `<publisher>.<name>` ID
fn query_by_id(ext_id: const u8[:], out: GalleryItem&, err: u8[>..]&) -> bool {
    out = GalleryItem { .. };
    err.clear();
    var svc: u8[>..] = [];
    resolve_service_url(svc);
    var url: u8[>..] = [];
    url.append(svc[..]);
    url.append("/extensionquery");
    var payload: u8[>..] = [];
    payload.append("{\"filters\":[{\"criteria\":[");
    var first = true;
    push_criterion(payload, first, ext_model::FILTER_EXTENSION_NAME, ext_id);
    push_criterion(payload, first, ext_model::FILTER_TARGET, "Microsoft.VisualStudio.Code");
    push_criterion(payload, first, ext_model::FILTER_EXCLUDE_WITH_FLAGS, "4096");
    payload.append("],\"pageNumber\":1,\"pageSize\":5,\"sortBy\":0,\"sortOrder\":0}],\"assetTypes\":[],\"flags\":");
    format(payload, ext_model::GALLERY_QUERY_FLAGS);
    payload.push('}');

    var req = http::Request { .. };
    req.method.clear(); req.method.append("POST");
    req.url.clear(); req.url.append(url[..]);
    req.allow_private = true;
    req.follow_redirects = true;
    req.use_env_proxy = true;
    req.connect_timeout_ms = 8000;
    req.timeout_ms = 15000;
    req.max_response_bytes = 2097152;
    req.headers.append("Accept: application/json;api-version=3.0-preview.1\r\n");
    req.headers.append("Content-Type: application/json\r\n");
    req.headers.append("User-Agent: VSCode "); req.headers.append(CLIENT_VER); req.headers.append(" (KStudio)\r\n");
    req.headers.append("X-Market-Client-Id: VSCode "); req.headers.append(CLIENT_VER); req.headers.append("\r\n");
    req.body.append(payload[..]);

    var resp = http::Response { .. };
    var herr: u8[>..] = [];
    if !http::request(req, resp, herr) {
        err.append(herr[..]);
        return false;
    }
    if resp.status < 200 || resp.status >= 300 {
        err.append("HTTP "); format(err, resp.status);
        return false;
    }
    var items: GalleryItem[>..] = [];
    var tot: i64 = 0;
    if !parse_gallery_response(resp.body[..], items, tot, err) { return false; }
    for i in items.len {
        if items[i].id[..] == ext_id {
            out = items[i];
            return true;
        }
    }
    if items.len > 0 {
        out = items[0];
        return true;
    }
    err.append("extension not found on Open VSX");
    return false;
}

fn fetch_text_asset(url: const u8[:], max_bytes: i64, out: u8[>..]&, err: u8[>..]&) -> bool {
    return http_get_follow(url, "text/plain, text/markdown, */*", max_bytes, 15000, out, err);
}

fn fetch_icon_to_cache(ext_id: const u8[:], icon_url: const u8[:], cached_path_out: u8[>..]&, err: u8[>..]&) -> bool {
    cached_path_out.clear();
    err.clear();
    if icon_url.len == 0 || !ext_model::is_safe_ext_key(ext_id) {
        err.append("invalid icon args");
        return false;
    }
    var cdir: u8[>..] = [];
    icon_cache_dir(cdir);
    let _ = os::make_dir_all(cdir[..]);

    var p_png: u8[>..] = []; p_png.append(cdir[..]); p_png.push('/'); p_png.append(ext_id); p_png.append(".png");
    if os::file_exists(p_png[..]) {
        cached_path_out.append(p_png[..]);
        return true;
    }
    var p_svg: u8[>..] = []; p_svg.append(cdir[..]); p_svg.push('/'); p_svg.append(ext_id); p_svg.append(".svg");
    if os::file_exists(p_svg[..]) {
        cached_path_out.append(p_svg[..]);
        return true;
    }

    var raw: u8[>..] = [];
    if !http_get_follow(icon_url, "image/*, */*", 524288, 12000, raw, err) { return false; }
    if raw.len < 8 { err.append("empty icon"); return false; }

    let is_png = raw[0] == 0x89 && raw[1] == 0x50 && raw[2] == 0x4E && raw[3] == 0x47;
    let is_svg = find(raw[0..min(raw.len, 128)], "<svg") >= 0;
    let target = if is_svg { p_svg[..] } else if is_png { p_png[..] } else { p_png[..] };
    if !os::write_file_atomic(target, raw[..]) {
        err.append("failed to cache icon");
        return false;
    }
    cached_path_out.append(target);
    return true;
}

// --- Safe Subprocess Helpers (No Shell Injection) ---

const MAX_LISTING: i64 = 16777216;

fn listing_fits(used: i64, incoming: i64) -> bool
    ensures valid_size: !result || (used >= 0 && incoming >= 0 && used <= MAX_LISTING)
    ensures listing_budget: !result || incoming <= MAX_LISTING - used
    ensures complete_listing: !(used >= 0 && used <= MAX_LISTING && incoming >= 0 && incoming <= MAX_LISTING - used) || result
{
    return used >= 0 && used <= MAX_LISTING && incoming >= 0 && incoming <= MAX_LISTING - used;
}

fn run_cmd_capture(exe: const u8[:], a1: const u8[:], a2: const u8[:], a3: const u8[:], a4: const u8[:],
                   timeout_ms: i32, stdout_out: u8[>..]&) -> i32 {
    stdout_out.clear();
    var p = stdio_proc::StdioProc { .. };
    if timeout_ms <= 0 || !stdio_proc::spawn(p, exe, a1, a2, a3, a4, ".") { return -1; }
    defer stdio_proc::terminate(p);
    stdio_proc::close_stdin(p);
    let start = time::monotonic_ns();
    let limit = (timeout_ms as i64) * 1000000;
    var data: u8[>..] = [];
    var chunk: u8[>..] = [];
    while time::monotonic_ns() - start < limit {
        // Drain both pipes, without interleaving diagnostics with ZIP names.
        chunk.clear();
        let stderr_bytes = stdio_proc::read_stderr_nonblock(p, chunk);
        chunk.clear();
        let n = stdio_proc::read_stdout_nonblock(p, chunk);
        if !listing_fits(data.len, chunk.len) { return -3; }
        data.append(chunk[..]);
        // check_alive would disable reads even when a just-exited process
        // left a final block in the pipe. Wait for EOF and the exit status.
        let status = stdio_proc::capture_status(p);
        if status < 0 { return -1; }
        if status == 0 {
            stdout_out.append(data[..]);
            return 0;
        }
        if n <= 0 && stderr_bytes <= 0 { stdio_proc::sleep_ms(2); }
    }
    return -2;
}

// Verify VSIX is a genuine ZIP containing `extension/package.json` with ZERO Zip-Slip path traversal entries
fn validate_vsix_zip(vsix_path: const u8[:], err: u8[>..]&) -> bool {
    err.clear();
    var hdr: u8[>..] = [];
    if !os::read_file(vsix_path, hdr) || hdr.len < 64 {
        err.append("VSIX file missing or truncated");
        return false;
    }
    if hdr[0] != 0x50 || hdr[1] != 0x4B || hdr[2] != 0x03 || hdr[3] != 0x04 {
        err.append("VSIX is not a valid ZIP archive (bad PK magic)");
        return false;
    }
    var listing: u8[>..] = [];
    if run_cmd_capture("/usr/bin/unzip", "-Z1", vsix_path, "", "", 15000, listing) != 0 || listing.len == 0 {
        err.append("failed to inspect VSIX ZIP entries");
        return false;
    }
    var has_pkg = false;
    var i: i64 = 0;
    while i < listing.len {
        var e = i;
        while e < listing.len && listing[e] != '\n' && listing[e] != '\r' { e += 1; }
        let line = listing[i..e];
        if line.len > 0 {
            if !ext_model::is_safe_zip_relpath(line) {
                err.append("VSIX rejected: unsafe ZIP path traversal entry");
                return false;
            }
            if line == "extension/package.json" { has_pkg = true; }
        }
        while e < listing.len && (listing[e] == '\n' || listing[e] == '\r') { e += 1; }
        i = e;
    }
    if !has_pkg {
        err.append("VSIX rejected: missing extension/package.json");
        return false;
    }
    return true;
}

fn j_mem_str(obj: json::Node?, k: const u8[:]) -> const u8[:], bool {
    if !obj { return "", false; }
    return json::as_string(json::member(obj, k));
}

// Atomically update `./kstudio/extensions/extensions.json` (compatible with `kstudio-rust`)
fn upsert_extensions_json(ext_id: const u8[:], uuid: const u8[:], version: const u8[:],
                          rel_loc: const u8[:], full_loc: const u8[:], pub_disp: const u8[:],
                          source: const u8[:]) {
    var root: u8[>..] = [];
    extensions_root_dir(root);
    let _ = os::make_dir_all(root[..]);
    var jp: u8[>..] = [];
    jp.append(root[..]); jp.append("/extensions.json");

    // Preserve all other installed entries while replacing matching id
    var out: u8[>..] = [];
    out.append("[\n");
    var count: i64 = 0;

    if os::file_exists(jp[..]) {
        var raw: u8[>..] = [];
        if os::read_file(jp[..], raw) && raw.len > 0 {
            var doc: json::Node[>..] = [];
            var dec: u8[>..] = [];
            let arr, perr = json::parse(raw[..], doc, dec);
            if perr.len == 0 && arr {
                var c = arr.first;
                while c {
                    let id_n = json::member(c, "identifier");
                    let cid, okid = j_mem_str(id_n, "id");
                    let cuuid, _  = j_mem_str(id_n, "uuid");
                    let cver, _   = json::as_string(json::member(c, "version"));
                    let crel, _   = json::as_string(json::member(c, "relativeLocation"));
                    let loc_n     = json::member(c, "location");
                    let cpath, _  = j_mem_str(loc_n, "path");
                    let meta_n    = json::member(c, "metadata");
                    let csrc, _   = j_mem_str(meta_n, "source");
                    let cpub, _   = j_mem_str(meta_n, "publisherDisplayName");
                    if okid && cid != ext_id && crel.len > 0 {
                        if count > 0 { out.append(",\n"); }
                        count += 1;
                        out.append("  {\"identifier\":{\"id\":"); json::format_string(out, cid);
                        if cuuid.len > 0 { out.append(",\"uuid\":"); json::format_string(out, cuuid); }
                        out.append("},\"version\":"); json::format_string(out, cver);
                        out.append(",\"location\":{\"scheme\":\"file\",\"path\":"); json::format_string(out, cpath);
                        out.append("},\"relativeLocation\":"); json::format_string(out, crel);
                        out.append(",\"metadata\":{\"source\":"); json::format_string(out, if csrc.len > 0 { csrc } else { "gallery" });
                        if cpub.len > 0 { out.append(",\"publisherDisplayName\":"); json::format_string(out, cpub); }
                        out.append("}}");
                    }
                    c .= c.next;
                }
            }
        }
    }

    if count > 0 { out.append(",\n"); }
    let now_ms = time::monotonic_ns() / 1000000;
    out.append("  {\"identifier\":{\"id\":"); json::format_string(out, ext_id);
    if uuid.len > 0 { out.append(",\"uuid\":"); json::format_string(out, uuid); }
    out.append("},\"version\":"); json::format_string(out, version);
    out.append(",\"location\":{\"scheme\":\"file\",\"path\":"); json::format_string(out, full_loc);
    out.append("},\"relativeLocation\":"); json::format_string(out, rel_loc);
    out.append(",\"metadata\":{\"source\":"); json::format_string(out, source);
    out.append(",\"installedTimestamp\":"); format(out, now_ms);
    if pub_disp.len > 0 { out.append(",\"publisherDisplayName\":"); json::format_string(out, pub_disp); }
    out.append("}}\n]\n");

    let _ = os::write_file_atomic(jp[..], out[..]);
}

fn remove_from_extensions_json(ext_id: const u8[:], rel_key: const u8[:]) {
    var root: u8[>..] = [];
    extensions_root_dir(root);
    var jp: u8[>..] = [];
    jp.append(root[..]); jp.append("/extensions.json");
    if os::file_exists(jp[..]) {
        var raw: u8[>..] = [];
        if os::read_file(jp[..], raw) && raw.len > 0 {
            var doc: json::Node[>..] = [];
            var dec: u8[>..] = [];
            let arr, perr = json::parse(raw[..], doc, dec);
            if perr.len == 0 && arr {
                var out: u8[>..] = [];
                out.append("[\n");
                var count: i64 = 0;
                var c = arr.first;
                while c {
                    let id_n = json::member(c, "identifier");
                    let cid, okid = j_mem_str(id_n, "id");
                    let cuuid, _  = j_mem_str(id_n, "uuid");
                    let cver, _   = json::as_string(json::member(c, "version"));
                    let crel, _   = json::as_string(json::member(c, "relativeLocation"));
                    let loc_n     = json::member(c, "location");
                    let cpath, _  = j_mem_str(loc_n, "path");
                    let meta_n    = json::member(c, "metadata");
                    let csrc, _   = j_mem_str(meta_n, "source");
                    let cpub, _   = j_mem_str(meta_n, "publisherDisplayName");
                    if okid && cid != ext_id && crel.len > 0 {
                        if count > 0 { out.append(",\n"); }
                        count += 1;
                        out.append("  {\"identifier\":{\"id\":"); json::format_string(out, cid);
                        if cuuid.len > 0 { out.append(",\"uuid\":"); json::format_string(out, cuuid); }
                        out.append("},\"version\":"); json::format_string(out, cver);
                        out.append(",\"location\":{\"scheme\":\"file\",\"path\":"); json::format_string(out, cpath);
                        out.append("},\"relativeLocation\":"); json::format_string(out, crel);
                        out.append(",\"metadata\":{\"source\":"); json::format_string(out, if csrc.len > 0 { csrc } else { "gallery" });
                        if cpub.len > 0 { out.append(",\"publisherDisplayName\":"); json::format_string(out, cpub); }
                        out.append("}}");
                    }
                    c .= c.next;
                }
                out.append("\n]\n");
                let _ = os::write_file_atomic(jp[..], out[..]);
            }
        }
    }
    // Record removed key in `.obsolete` (matches kstudio-rust cleanup contract)
    if rel_key.len > 0 {
        var obp: u8[>..] = [];
        obp.append(root[..]); obp.append("/.obsolete");
        var ob: u8[>..] = [];
        ob.append("{"); json::format_string(ob, rel_key); ob.append(":true}\n");
        let _ = os::write_file_atomic(obp[..], ob[..]);
    }
}

fn cleanup_obsolete() {
    var root: u8[>..] = [];
    extensions_root_dir(root);
    var obp: u8[>..] = [];
    obp.append(root[..]); obp.append("/.obsolete");
    if !os::file_exists(obp[..]) { return; }
    var raw: u8[>..] = [];
    if os::read_file(obp[..], raw) && raw.len > 0 {
        var doc: json::Node[>..] = [];
        var dec: u8[>..] = [];
        let obj, perr = json::parse(raw[..], doc, dec);
        if perr.len == 0 && obj {
            var c = obj.first;
            while c {
                let k = c.key;
                if ext_model::is_safe_ext_key(k) {
                    var target: u8[>..] = [];
                    target.append(root[..]); target.push('/'); target.append(k);
                    if os::is_dir(target[..]) { let _ = os::remove_dir_all(target[..]); }
                }
                c .= c.next;
            }
        }
    }
    let _ = os::delete_file(obp[..]);
}

// Extract a validated `.vsix` file atomically into `./kstudio/extensions/<key>/`
fn extract_vsix_to_extensions(vsix_path: const u8[:], ext_id_hint: const u8[:], uuid_hint: const u8[:],
                              ver_hint: const u8[:], pub_disp_hint: const u8[:], source: const u8[:],
                              installed_dir_out: u8[>..]&, err: u8[>..]&) -> bool {
    installed_dir_out.clear();
    err.clear();
    if !validate_vsix_zip(vsix_path, err) { return false; }

    var root: u8[>..] = [];
    extensions_root_dir(root);
    let _ = os::make_dir_all(root[..]);

    var stage: u8[>..] = [];
    stage.append(root[..]);
    stage.append("/.stage-");
    format(stage, time::monotonic_ns());
    let _ = os::make_dir_all(stage[..]);

    var uout: u8[>..] = [];
    let rc = run_cmd_capture("/usr/bin/unzip", "-qqo", vsix_path, "-d", stage[..], 45000, uout);
    if rc != 0 {
        let _ = os::remove_dir_all(stage[..]);
        err.append("failed to extract VSIX archive");
        return false;
    }

    var ext_sub: u8[>..] = [];
    ext_sub.append(stage[..]); ext_sub.append("/extension");
    var pkg_p: u8[>..] = [];
    pkg_p.append(ext_sub[..]); pkg_p.append("/package.json");
    if !os::file_exists(pkg_p[..]) {
        let _ = os::remove_dir_all(stage[..]);
        err.append("extracted VSIX missing extension/package.json");
        return false;
    }

    // Read publisher, name, version from package.json
    var pkg_raw: u8[>..] = [];
    if !os::read_file(pkg_p[..], pkg_raw) || pkg_raw.len == 0 {
        let _ = os::remove_dir_all(stage[..]);
        err.append("unable to read extracted package.json");
        return false;
    }
    var eid: u8[..96] = "";
    var ver: u8[..24] = "";
    var pub_disp: u8[..64] = "";
    if pub_disp_hint.len > 0 {
        let pn = if pub_disp_hint.len > 64 { 64 } else { pub_disp_hint.len };
        pub_disp.append(pub_disp_hint[0..pn]);
    }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let p_root, perr = json::parse(pkg_raw[..], doc, dec);
    if perr.len == 0 && p_root {
        let pub_s, okp = json::as_string(json::member(p_root, "publisher"));
        let nm_s,  okn = json::as_string(json::member(p_root, "name"));
        let ver_s, okv = json::as_string(json::member(p_root, "version"));
        if okp && okn && pub_s.len > 0 && nm_s.len > 0 {
            var tmp: u8[>..] = [];
            tmp.append(pub_s); tmp.push('.'); tmp.append(nm_s);
            cpy96(eid, tmp[..]);
            if pub_disp.len == 0 {
                let pn = if pub_s.len > 64 { 64 } else { pub_s.len };
                pub_disp.append(pub_s[0..pn]);
            }
        }
        if okv && ver_s.len > 0 { cpy24(ver, ver_s); }
    } else if ext_id_hint.len == 0 {
        let _ = os::remove_dir_all(stage[..]);
        err.append("invalid JSON in extracted package.json");
        return false;
    }
    if eid.len == 0 {
        if ext_id_hint.len > 0 { cpy96(eid, ext_id_hint); }
        else {
            let _ = os::remove_dir_all(stage[..]);
            err.append("package.json missing publisher/name");
            return false;
        }
    }
    if ver.len == 0 {
        if ver_hint.len > 0 { cpy24(ver, ver_hint); }
        else { cpy24(ver, "1.0.0"); }
    }

    var key: u8[>..] = [];
    key.append(eid[..]); key.push('-'); key.append(ver[..]);
    if !ext_model::is_safe_ext_key(key[..]) {
        let _ = os::remove_dir_all(stage[..]);
        err.append("unsafe extension directory key");
        return false;
    }

    var final_dir: u8[>..] = [];
    final_dir.append(root[..]); final_dir.push('/'); final_dir.append(key[..]);
    if os::is_dir(final_dir[..]) {
        let _ = os::remove_dir_all(final_dir[..]);
    }
    if !os::rename_file(ext_sub[..], final_dir[..]) {
        let _ = os::remove_dir_all(stage[..]);
        err.append("failed to move extracted extension into place");
        return false;
    }
    let _ = os::remove_dir_all(stage[..]);

    upsert_extensions_json(eid[..], uuid_hint, ver[..], key[..], final_dir[..],
                           pub_disp[..], source);
    installed_dir_out.append(final_dir[..]);
    return true;
}

// Download real `.vsix` from Open VSX (with retry) and atomically install into `./kstudio/extensions/<id>-<ver>/`
fn install_gallery_vsix(item: const GalleryItem&, installed_dir_out: u8[>..]&, err: u8[>..]&) -> bool {
    installed_dir_out.clear();
    err.clear();
    if item.id.len == 0 || item.vsix_url.len == 0 {
        err.append("gallery item missing VSIX download URL");
        return false;
    }
    var key: u8[>..] = [];
    key.append(item.id[..]); key.push('-'); key.append(if item.version.len > 0 { item.version[..] } else { "latest" });
    if !ext_model::is_safe_ext_key(key[..]) {
        err.append("invalid extension key");
        return false;
    }
    var cdir: u8[>..] = [];
    vsix_cache_dir(cdir);
    let _ = os::make_dir_all(cdir[..]);
    var vsix_path: u8[>..] = [];
    vsix_path.append(cdir[..]); vsix_path.push('/'); vsix_path.append(key[..]); vsix_path.append(".vsix");

    // Download with 2 attempts
    var dl_ok = false;
    for attempt in 2 {
        let _ = attempt;
        var bytes: u8[>..] = [];
        if http_get_follow(item.vsix_url[..], "application/octet-stream, */*", 67108864, 60000, bytes, err) && bytes.len >= 64 {
            if os::write_file_atomic(vsix_path[..], bytes[..]) {
                dl_ok = true;
                break;
            } else {
                err.clear(); err.append("failed to write cached VSIX file");
            }
        }
    }
    if !dl_ok { return false; }

    return extract_vsix_to_extensions(vsix_path[..], item.id[..], item.uuid[..],
                                      item.version[..], item.publisher_display[..], "gallery",
                                      installed_dir_out, err);
}

fn install_local_vsix(vsix_path: const u8[:], installed_dir_out: u8[>..]&, err: u8[>..]&) -> bool {
    return extract_vsix_to_extensions(vsix_path, "", "", "", "", "vsix", installed_dir_out, err);
}
