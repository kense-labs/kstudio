// Kense Domain Layer: Pure SemVer 2.0 comparison, GitHub Releases JSON parsing,
// 6-architecture asset matching, SHA256SUMS verification, and update state transitions.
// Zero I/O — formally verified with `k verify --solver builtin`.

namespace release_info;

import std;
import json;

fn rj_str(root: json::Node?, key: const u8[:], out: u8[>..]&) -> bool {
    let n = json::member(root, key);
    let s, ok = json::as_string(n);
    if !ok { return false; }
    out.clear();
    out.append(s);
    return true;
}

fn rj_i64(root: json::Node?, key: const u8[:], def: i64) -> i64 {
    let n = json::member(root, key);
    let v, ok = json::as_i64(n);
    if ok { return v; }
    let s, sok = json::as_string(n);
    if sok && s.len > 0 {
        let pv, pok = parse_int(s);
        if pok { return pv; }
    }
    return def;
}

fn rj_bool(root: json::Node?, key: const u8[:], def: bool) -> bool {
    let n = json::member(root, key);
    let v, ok = json::as_bool(n);
    if ok { return v; }
    let iv, iok = json::as_i64(n);
    if iok { return iv != 0; }
    return def;
}

const APP_VERSION     = "0.3.35";
const DEFAULT_REPO    = "kense-labs/kstudio";
const DEFAULT_API_URL = "https://api.github.com/repos/kense-labs/kstudio/releases/latest";

// Updater lifecycle states (mirrors KChat's battle-tested state machine)
const UPD_IDLE:          i32 = 0;
const UPD_CHECKING:      i32 = 1;
const UPD_UP_TO_DATE:    i32 = 2;
const UPD_AVAILABLE:     i32 = 3;
const UPD_DOWNLOADING:   i32 = 4;
const UPD_READY_RESTART: i32 = 5;
const UPD_ERROR:         i32 = 6;

// Updater progress stages
const UPD_STAGE_IDLE:           i32 = 0;
const UPD_STAGE_PREPARE:        i32 = 1;
const UPD_STAGE_DOWNLOAD:       i32 = 2;
const UPD_STAGE_VERIFY_INSTALL: i32 = 3;
const UPD_STAGE_DONE:           i32 = 4;

struct SemVer {
    major: i64      = 0,
    minor: i64      = 0,
    patch: i64      = 0,
    pre:   u8[..32] = "",
}

struct ReleaseCheck {
    current_version:      u8[..32]  = "",
    latest_version:       u8[..32]  = "",
    tag_name:             u8[..64]  = "",
    target:               u8[..32]  = "",
    has_update:           bool      = false,
    prerelease:           bool      = false,
    draft:                bool      = false,
    asset_name:           u8[..128] = "",
    asset_api_url:        u8[..256] = "",
    asset_browser_url:    u8[..256] = "",
    asset_size:           i64       = 0,
    checksum_api_url:     u8[..256] = "",
    checksum_browser_url: u8[..256] = "",
    html_url:             u8[..256] = "",
    notes:                u8[..512] = "",
}

fn cpy32(dst: u8[..32]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 32 { 32 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy64(dst: u8[..64]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 64 { 64 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
}

fn cpy128(dst: u8[..128]&, src: const u8[:]) {
    dst.clear();
    let n = if src.len > 128 { 128 } else { src.len };
    if n > 0 { dst.append(src[0..n]); }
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

// Formally verified core SemVer numeric tuple comparison
fn compare_semver_core(a_maj: i64, a_min: i64, a_pat: i64,
                       b_maj: i64, b_min: i64, b_pat: i64) -> i32
    requires non_neg_a: a_maj >= 0 && a_min >= 0 && a_pat >= 0
    requires non_neg_b: b_maj >= 0 && b_min >= 0 && b_pat >= 0
    ensures tri_value: result >= -1 && result <= 1
    ensures equal_zero: !((a_maj == b_maj) && (a_min == b_min) && (a_pat == b_pat)) || (result == 0)
    ensures major_gt: !(a_maj > b_maj) || (result == 1)
    ensures major_lt: !(a_maj < b_maj) || (result == -1)
{
    if a_maj != b_maj { return if a_maj < b_maj { -1 } else { 1 }; }
    if a_min != b_min { return if a_min < b_min { -1 } else { 1 }; }
    if a_pat != b_pat { return if a_pat < b_pat { -1 } else { 1 }; }
    return 0;
}

// Formally verified download progress percentage in [8, 85] during streaming download
fn download_progress_pct(downloaded: i64, total: i64) -> i32
    requires non_neg_dl: downloaded >= 0 && downloaded <= 1073741824
    requires bounded_tot: total >= 0 && total <= 1073741824
    ensures bounded: result >= 8 && result <= 85
    ensures zero_total_fallback: !(total == 0) || (result == 30)
{
    if total <= 0 { return 30; }
    if downloaded >= total { return 85; }
    let raw = 8 + ((downloaded * 77) / total);
    if raw < 8 { return 8; }
    if raw > 85 { return 85; }
    return raw as! i32;
}

// Formally verified updater state transition after check finishes
fn state_after_check(ok: bool, has_update: bool, silent: bool, prev_state: i32) -> i32
    requires valid_prev: prev_state >= UPD_IDLE && prev_state <= UPD_ERROR
    ensures valid_next: result >= UPD_IDLE && result <= UPD_ERROR
    ensures available_when_found: !(ok && has_update) || (result == UPD_AVAILABLE)
    ensures up_to_date_when_none: !(ok && !has_update) || (result == UPD_UP_TO_DATE)
    ensures silent_err_non_intrusive: !(!ok && silent) || (result == prev_state)
    ensures explicit_err_surfaces: !(!ok && !silent) || (result == UPD_ERROR)
{
    if !ok {
        if silent { return prev_state; }
        return UPD_ERROR;
    }
    if has_update { return UPD_AVAILABLE; }
    return UPD_UP_TO_DATE;
}

// Formally verified updater state transition after apply completes
fn state_after_apply(ok: bool) -> i32
    ensures valid_next: result == UPD_READY_RESTART || result == UPD_ERROR
    ensures ready_only_on_ok: (result == UPD_READY_RESTART) == ok
{
    if ok { return UPD_READY_RESTART; }
    return UPD_ERROR;
}

fn is_hex_byte(b: u8) -> bool
    ensures exact: result == ((b >= 48 && b <= 57) || (b >= 97 && b <= 102) || (b >= 65 && b <= 70))
{
    return (b >= '0' && b <= '9') || (b >= 'a' && b <= 'f') || (b >= 'A' && b <= 'F');
}

fn parse_uint_part(s: const u8[:], pos: i64&, out: i64&) -> bool {
    if pos >= s.len || s[pos] < '0' || s[pos] > '9' { return false; }
    var v: i64 = 0;
    var digits: i64 = 0;
    while pos < s.len && s[pos] >= '0' && s[pos] <= '9' {
        if digits >= 9 { return false; }
        v = v * 10 + (s[pos] - '0');
        pos += 1;
        digits += 1;
    }
    out = v;
    return true;
}

fn parse_semver(raw: const u8[:], out: SemVer&) -> bool {
    out = SemVer { .. };
    let t = trim(raw);
    if t.len == 0 { return false; }
    var pos: i64 = 0;
    if t[0] == 'v' || t[0] == 'V' { pos = 1; }
    var maj: i64 = 0;
    var min: i64 = 0;
    var pat: i64 = 0;
    if !parse_uint_part(t, pos, maj) { return false; }
    if pos >= t.len || t[pos] != '.' { return false; }
    pos += 1;
    if !parse_uint_part(t, pos, min) { return false; }
    if pos < t.len && t[pos] == '.' {
        pos += 1;
        if !parse_uint_part(t, pos, pat) { return false; }
    }
    if pos < t.len {
        if t[pos] == '-' {
            pos += 1;
            var end = pos;
            while end < t.len && t[end] != '+' { end += 1; }
            if end == pos { return false; }
            cpy32(out.pre, t[pos..end]);
            pos = end;
        }
        if pos < t.len && t[pos] != '+' { return false; }
    }
    out.major = maj;
    out.minor = min;
    out.patch = pat;
    return true;
}

fn compare_semver(a: const SemVer&, b: const SemVer&) -> i32 {
    let c = compare_semver_core(
        if a.major < 0 { 0 } else { a.major },
        if a.minor < 0 { 0 } else { a.minor },
        if a.patch < 0 { 0 } else { a.patch },
        if b.major < 0 { 0 } else { b.major },
        if b.minor < 0 { 0 } else { b.minor },
        if b.patch < 0 { 0 } else { b.patch },
    );
    if c != 0 { return c; }
    // Release > prerelease (SemVer 2.0)
    if a.pre.len == 0 && b.pre.len == 0 { return 0; }
    if a.pre.len == 0 && b.pre.len > 0 { return 1; }
    if a.pre.len > 0 && b.pre.len == 0 { return -1; }
    let lim = if a.pre.len < b.pre.len { a.pre.len } else { b.pre.len };
    for i in lim {
        if a.pre[i] != b.pre[i] { return if a.pre[i] < b.pre[i] { -1 } else { 1 }; }
    }
    if a.pre.len != b.pre.len { return if a.pre.len < b.pre.len { -1 } else { 1 }; }
    return 0;
}

fn is_newer_version(current: const u8[:], candidate: const u8[:]) -> bool {
    var ca = SemVer { .. };
    var cb = SemVer { .. };
    if !parse_semver(current, ca) || !parse_semver(candidate, cb) { return false; }
    return compare_semver(ca, cb) < 0;
}

fn normalize_target(os_name: const u8[:], arch_name: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var os_id: u8[..16] = "";
    if os_name == "macos" || os_name == "darwin" || os_name == "osx" { os_id.append("darwin"); }
    else if os_name == "linux" { os_id.append("linux"); }
    else if os_name == "windows" || os_name == "win32" || os_name == "win" { os_id.append("win32"); }
    else { return false; }

    var arch_id: u8[..16] = "";
    if arch_name == "arm64" || arch_name == "aarch64" { arch_id.append("arm64"); }
    else if arch_name == "x86_64" || arch_name == "amd64" || arch_name == "x64" { arch_id.append("x64"); }
    else { return false; }

    out.append(os_id[..]);
    out.push('-');
    out.append(arch_id[..]);
    return true;
}

fn expected_archive_suffix(target: const u8[:]) -> const u8[:] {
    if target == "darwin-arm64" { return "-darwin-arm64.tar.gz"; }
    if target == "darwin-x64" { return "-darwin-x64.tar.gz"; }
    if target == "linux-arm64" { return "-linux-arm64.tar.gz"; }
    if target == "linux-x64" { return "-linux-x64.tar.gz"; }
    if target == "win32-arm64" { return "-win32-arm64.zip"; }
    if target == "win32-x64" { return "-win32-x64.zip"; }
    return "";
}

fn strip_v_prefix(tag: const u8[:]) -> const u8[:] {
    let t = trim(tag);
    if t.len > 1 && (t[0] == 'v' || t[0] == 'V') { return t[1..]; }
    return t;
}

// Only the K archive format is accepted by the current installer.
fn may_install(state: i32, disabled: bool, newer: bool, compatible: bool) -> bool
    ensures require_available: !result || state == UPD_AVAILABLE
    ensures fail_closed: !result || (!disabled && newer && compatible)
    ensures ready: !(state == UPD_AVAILABLE && !disabled && newer && compatible) || result
{
    return state == UPD_AVAILABLE && !disabled && newer && compatible;
}

fn compatible_archive(name: const u8[:]) -> bool {
    return starts_with(name, "KStudio-K-") && name.len <= 128;
}

fn parse_github_release(body: const u8[:], current_ver: const u8[:], target: const u8[:],
                        out: ReleaseCheck&, err: u8[>..]&) -> bool {
    out = ReleaseCheck { .. };
    err.clear();
    cpy32(out.current_version, strip_v_prefix(current_ver));
    cpy32(out.target, target);
    let suffix = expected_archive_suffix(target);
    if suffix.len == 0 {
        err.append("unsupported target platform: ");
        err.append(target);
        return false;
    }
    if body.len == 0 {
        err.append("empty GitHub release response");
        return false;
    }
    var nodes: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(body, nodes, dec);
    if perr.len > 0 || !root {
        err.append("invalid GitHub release JSON");
        return false;
    }
    var tag: u8[>..] = [];
    if !rj_str(root, "tag_name", tag) || tag.len == 0 {
        var msg: u8[>..] = [];
        if rj_str(root, "message", msg) && msg.len > 0 {
            err.append("GitHub API: ");
            err.append(msg[..]);
        } else {
            err.append("missing tag_name in GitHub release");
        }
        return false;
    }
    out.draft = rj_bool(root, "draft", false);
    out.prerelease = rj_bool(root, "prerelease", false);
    if out.draft {
        err.append("release is a draft");
        return false;
    }
    var sv = SemVer { .. };
    if !parse_semver(tag[..], sv) {
        err.append("invalid release version tag: ");
        err.append(tag[..]);
        return false;
    }
    cpy64(out.tag_name, tag[..]);
    cpy32(out.latest_version, strip_v_prefix(tag[..]));

    var hurl: u8[>..] = [];
    if rj_str(root, "html_url", hurl) { cpy256(out.html_url, hurl[..]); }
    var notes: u8[>..] = [];
    if rj_str(root, "body", notes) { cpy512(out.notes, trim(notes[..])); }

    let assets = json::member(root, "assets");
    if assets {
        var aname: u8[>..] = [];
        var aurl: u8[>..] = [];
        var burl: u8[>..] = [];
        json::each(assets) { item =>
            aname.clear(); aurl.clear(); burl.clear();
            if rj_str(item, "name", aname) {
                let _ = rj_str(item, "url", aurl);
                let _ = rj_str(item, "browser_download_url", burl);
                if aname[..] == "SHA256SUMS" || aname[..] == "SHA256SUMS.txt" {
                    cpy256(out.checksum_api_url, aurl[..]);
                    cpy256(out.checksum_browser_url, burl[..]);
                } else if ends_with(aname[..], suffix) && (compatible_archive(aname[..]) || !compatible_archive(out.asset_name[..])) &&
                          (starts_with(aname[..], "KStudio-") || starts_with(aname[..], "kstudio-")) {
                    cpy128(out.asset_name, aname[..]);
                    cpy256(out.asset_api_url, aurl[..]);
                    cpy256(out.asset_browser_url, burl[..]);
                    out.asset_size = rj_i64(item, "size", 0);
                }
            }
        };
    }

    out.has_update = is_newer_version(out.current_version[..], out.latest_version[..]) &&
                     out.asset_name.len > 0 &&
                     (out.asset_browser_url.len > 0 || out.asset_api_url.len > 0);
    return true;
}

// Parse standard `shasum -a 256` manifest (`<64-hex>  <filename>` or `<64-hex> *<filename>`).
fn lookup_sha256sum(manifest: const u8[:], filename: const u8[:], hex64_out: u8[>..]&) -> bool {
    hex64_out.clear();
    if manifest.len < 66 || filename.len == 0 { return false; }
    var pos: i64 = 0;
    while pos < manifest.len {
        var end = pos;
        while end < manifest.len && manifest[end] != '\n' { end += 1; }
        var le = end;
        if le > pos && manifest[le - 1] == '\r' { le -= 1; }
        let line = trim(manifest[pos..le]);
        if line.len > 65 {
            var ok_hex = true;
            for i in 64 {
                if !is_hex_byte(line[i]) { ok_hex = false; break; }
            }
            if ok_hex && (line[64] == ' ' || line[64] == '\t') {
                var fstart: i64 = 64;
                while fstart < line.len && (line[fstart] == ' ' || line[fstart] == '\t') { fstart += 1; }
                if fstart < line.len && line[fstart] == '*' { fstart += 1; }
                var fname = line[fstart..];
                if starts_with(fname, "./") { fname = fname[2..]; }
                if fname == filename {
                    for i in 64 {
                        let c = line[i];
                        if c >= 'A' && c <= 'F' { hex64_out.push(c + 32); } else { hex64_out.push(c); }
                    }
                    return true;
                }
            }
        }
        pos = end + 1;
    }
    return false;
}
