// KStudio Domain Layer: Open VSX Marketplace Query Model, SemVer, Enablement & Safe Key Validation.
// Pure domain module with zero OS/UI/HTTP dependencies — formally verified via `k verify --solver builtin`.

namespace ext_model;

import std;

// High-level Extensions View query kinds (aligned with kstudio-rust `extensions_view.rs`)
const EXT_Q_DEFAULT:      i32 = 0;
const EXT_Q_INSTALLED:    i32 = 1;
const EXT_Q_BUILTIN:      i32 = 2;
const EXT_Q_ENABLED:      i32 = 3;
const EXT_Q_DISABLED:     i32 = 4;
const EXT_Q_POPULAR:      i32 = 5;
const EXT_Q_RECOMMENDED:  i32 = 6;
const EXT_Q_OUTDATED:     i32 = 7;
const EXT_Q_SEARCH:       i32 = 8;

// Open VSX Gallery API FilterType constants (`exthost/src/gallery.rs:165-174`)
const FILTER_TAG:                i32 = 1;
const FILTER_EXTENSION_ID:       i32 = 4;
const FILTER_CATEGORY:           i32 = 5;
const FILTER_EXTENSION_NAME:     i32 = 7;
const FILTER_TARGET:             i32 = 8;
const FILTER_FEATURED:           i32 = 9;
const FILTER_SEARCH_TEXT:        i32 = 10;
const FILTER_EXCLUDE_WITH_FLAGS: i32 = 12;

// Open VSX Gallery API SortBy constants (`exthost/src/gallery.rs:153-162`)
const SORT_RELEVANCE:     i32 = 0;
const SORT_UPDATED_DATE:  i32 = 1;
const SORT_TITLE:         i32 = 2;
const SORT_PUBLISHER:     i32 = 3;
const SORT_INSTALL_COUNT: i32 = 4;
const SORT_RATING:        i32 = 6;
const SORT_PUBLISHED:     i32 = 10;

// Open VSX Query Flag bitmask (918 = Versions | Files | CategoryAndTags | VersionProperties | AssetUri | Statistics | LatestOnly)
const GALLERY_QUERY_FLAGS: i32 = 918;
const DEFAULT_PAGE_SIZE:   i64 = 50;
const MAX_PAGE_SIZE:       i64 = 100;

// Extension enablement states (`kstudio-rust/extension_enablement.rs`)
const EN_ENABLED_GLOBAL:     i32 = 0;
const EN_ENABLED_WORKSPACE:  i32 = 1;
const EN_DISABLED_GLOBAL:    i32 = 2;
const EN_DISABLED_WORKSPACE: i32 = 3;

struct ExtQueryParsed {
    kind:        i32      = EXT_Q_DEFAULT,
    sort_by:     i32      = SORT_RELEVANCE,
    search_text: u8[..128] = "",
    category:    u8[..48]  = "",
}

fn clamp_page_number(page: i64) -> i64
    ensures result >= 1 && result <= 200
{
    if page < 1 { return 1; }
    if page > 200 { return 200; }
    return page;
}

fn clamp_page_size(size: i64) -> i64
    ensures result >= 1 && result <= MAX_PAGE_SIZE
{
    if size < 1 { return DEFAULT_PAGE_SIZE; }
    if size > MAX_PAGE_SIZE { return MAX_PAGE_SIZE; }
    return size;
}

fn should_load_next_page(visible_end: i64, loaded_count: i64, total_count: i64, loading: bool) -> bool
    requires visible_end >= 0 && visible_end <= 1000000 && loaded_count >= 0 && loaded_count <= 1000000 && total_count >= 0 && total_count <= 1000000
    ensures !result || (!loading && loaded_count < total_count)
{
    if loading { return false; }
    if loaded_count >= total_count { return false; }
    if visible_end + 5 >= loaded_count { return true; }
    return false;
}

fn is_ext_enabled(state: i32) -> bool
    ensures result == (state == EN_ENABLED_GLOBAL || state == EN_ENABLED_WORKSPACE)
{
    return state == EN_ENABLED_GLOBAL || state == EN_ENABLED_WORKSPACE;
}

fn toggle_ext_enablement(state: i32) -> i32
    ensures (result == EN_ENABLED_GLOBAL) || (result == EN_DISABLED_GLOBAL)
    ensures (state == EN_ENABLED_GLOBAL || state == EN_ENABLED_WORKSPACE) != (result == EN_ENABLED_GLOBAL)
{
    if state == EN_ENABLED_GLOBAL || state == EN_ENABLED_WORKSPACE {
        return EN_DISABLED_GLOBAL;
    }
    return EN_ENABLED_GLOBAL;
}

fn compare_semver_triple(a_maj: i64, a_min: i64, a_pat: i64, b_maj: i64, b_min: i64, b_pat: i64) -> i32
    requires a_maj >= 0 && a_min >= 0 && a_pat >= 0 && b_maj >= 0 && b_min >= 0 && b_pat >= 0
    ensures result >= -1 && result <= 1
    ensures !(a_maj == b_maj && a_min == b_min && a_pat == b_pat) || (result == 0)
    ensures !(a_maj > b_maj) || (result == 1)
    ensures !(a_maj < b_maj) || (result == -1)
{
    if a_maj > b_maj { return 1; }
    if a_maj < b_maj { return -1; }
    if a_min > b_min { return 1; }
    if a_min < b_min { return -1; }
    if a_pat > b_pat { return 1; }
    if a_pat < b_pat { return -1; }
    return 0;
}

fn is_safe_key_byte(b: u8) -> bool
    ensures !result || (b != '/' && b != '\\' && b >= 33 && b <= 126)
{
    if (b >= 'a' && b <= 'z') || (b >= 'A' && b <= 'Z') || (b >= '0' && b <= '9') {
        return true;
    }
    return b == '.' || b == '-' || b == '_';
}

// Strict validation for `<publisher>.<name>-<version>` directory keys (blocks Zip Slip & path traversal)
fn is_safe_ext_key(key: const u8[:]) -> bool
    ensures !result || (key.len >= 3 && key.len <= 128)
{
    if key.len < 3 || key.len > 128 { return false; }
    if key[0] == '.' || key[0] == '-' { return false; }
    var prev_dot = false;
    var i: i64 = 0;
    while i < key.len {
        let ch = key[i];
        if !is_safe_key_byte(ch) { return false; }
        if ch == '.' {
            if prev_dot { return false; } // forbids ".."
            prev_dot = true;
        } else {
            prev_dot = false;
        }
        i += 1;
    }
    if prev_dot { return false; }
    return true;
}

// Validate ZIP entry relative path inside a VSIX (blocks absolute paths, drive letters, and `..` traversal)
fn is_safe_zip_relpath(path: const u8[:]) -> bool
    ensures !result || (path.len >= 1 && path.len <= 512)
{
    if path.len < 1 || path.len > 512 { return false; }
    if path[0] == '/' || path[0] == '\\' { return false; }
    var seg_start: i64 = 0;
    var i: i64 = 0;
    while i < path.len {
        let ch = path[i];
        if ch == 0 || ch == ':' { return false; }
        if ch == '/' || ch == '\\' {
            let seg_len = i - seg_start;
            if seg_len == 2 && path[seg_start] == '.' && path[seg_start + 1] == '.' {
                return false;
            }
            seg_start = i + 1;
        }
        i += 1;
    }
    let tail_len = path.len - seg_start;
    if tail_len == 2 && path[seg_start] == '.' && path[seg_start + 1] == '.' {
        return false;
    }
    return true;
}

fn parse_semver_str(s: const u8[:]) -> i64, i64, i64 {
    var parts: i64[3] = [0, 0, 0];
    var pi: i64 = 0;
    var i: i64 = 0;
    if i < s.len && (s[i] == 'v' || s[i] == 'V') { i += 1; }
    while i < s.len && pi < 3 {
        let ch = s[i];
        if ch >= '0' && ch <= '9' {
            let d = (ch - '0') as i64;
            if parts[pi] < 1000000 { parts[pi] = parts[pi] * 10 + d; }
        } else if ch == '.' {
            pi += 1;
        } else {
            break;
        }
        i += 1;
    }
    return parts[0], parts[1], parts[2];
}

fn is_version_newer(candidate: const u8[:], current: const u8[:]) -> bool {
    let cmaj, cmin, cpat = parse_semver_str(candidate);
    let lmaj, lmin, lpat = parse_semver_str(current);
    let c0 = if cmaj < 0 { 0 } else { cmaj };
    let c1 = if cmin < 0 { 0 } else { cmin };
    let c2 = if cpat < 0 { 0 } else { cpat };
    let l0 = if lmaj < 0 { 0 } else { lmaj };
    let l1 = if lmin < 0 { 0 } else { lmin };
    let l2 = if lpat < 0 { 0 } else { lpat };
    return compare_semver_triple(c0, c1, c2, l0, l1, l2) > 0;
}

fn format_install_count(count: i64, out: u8[..16]&) {
    out.clear();
    if count <= 0 { return; }
    if count >= 1000000 {
        let tenths = count / 100000;
        let whole = tenths / 10;
        let frac = tenths % 10;
        format(out, whole);
        if frac > 0 && out.len < 13 {
            out.push('.');
            format(out, frac);
        }
        if out.len < 15 { out.push('M'); }
    } else if count >= 1000 {
        let k = count / 1000;
        format(out, k);
        if out.len < 15 { out.push('K'); }
    } else {
        format(out, count);
    }
}

fn format_rating_1dp(rating_x10: i64, out: u8[..8]&) {
    out.clear();
    if rating_x10 <= 0 { return; }
    let clamped = if rating_x10 > 50 { 50 } else { rating_x10 };
    let whole = clamped / 10;
    let frac = clamped % 10;
    format(out, whole);
    out.push('.');
    format(out, frac);
}

fn parse_ext_query(raw: const u8[:], filter_mode: i32, out: ExtQueryParsed&) {
    out = ExtQueryParsed { .. };
    let q = trim(raw);
    if q.len == 0 {
        if filter_mode == 1 {
            out.kind = EXT_Q_INSTALLED;
        } else if filter_mode == 2 {
            out.kind = EXT_Q_BUILTIN;
        } else {
            out.kind = EXT_Q_DEFAULT;
            out.sort_by = SORT_INSTALL_COUNT;
        }
        return;
    }
    if q == "@installed" {
        out.kind = EXT_Q_INSTALLED;
        return;
    }
    if q == "@builtin" {
        out.kind = EXT_Q_BUILTIN;
        return;
    }
    if q == "@enabled" {
        out.kind = EXT_Q_ENABLED;
        return;
    }
    if q == "@disabled" {
        out.kind = EXT_Q_DISABLED;
        return;
    }
    if q == "@popular" {
        out.kind = EXT_Q_POPULAR;
        out.sort_by = SORT_INSTALL_COUNT;
        return;
    }
    if q == "@recommended" {
        out.kind = EXT_Q_RECOMMENDED;
        out.sort_by = SORT_RATING;
        return;
    }
    if q == "@outdated" || q == "@updates" {
        out.kind = EXT_Q_OUTDATED;
        return;
    }
    if starts_with(q, "@sort:installs") {
        out.kind = EXT_Q_POPULAR;
        out.sort_by = SORT_INSTALL_COUNT;
        return;
    }
    if starts_with(q, "@sort:rating") {
        out.kind = EXT_Q_POPULAR;
        out.sort_by = SORT_RATING;
        return;
    }
    if starts_with(q, "@category:") {
        out.kind = EXT_Q_SEARCH;
        out.sort_by = SORT_INSTALL_COUNT;
        let rest = trim(q[10..q.len]);
        var cat_end: i64 = rest.len;
        var tail_start: i64 = rest.len;
        var cat_start: i64 = 0;
        if rest.len >= 2 && rest[0] == '"' {
            cat_start = 1;
            var j: i64 = 1;
            while j < rest.len && rest[j] != '"' { j += 1; }
            cat_end = j;
            tail_start = if j < rest.len { j + 1 } else { rest.len };
        } else {
            var j: i64 = 0;
            while j < rest.len && rest[j] != ' ' { j += 1; }
            cat_end = j;
            tail_start = j;
        }
        let cat = rest[cat_start..cat_end];
        let cn = if cat.len > 48 { 48 } else { cat.len };
        if cn > 0 { out.category.append(cat[0..cn]); }
        if tail_start < rest.len {
            let tail = trim(rest[tail_start..rest.len]);
            let tn = if tail.len > 128 { 128 } else { tail.len };
            if tn > 0 { out.search_text.append(tail[0..tn]); }
        }
        return;
    }
    out.kind = EXT_Q_SEARCH;
    out.sort_by = SORT_RELEVANCE;
    let n = if q.len > 128 { 128 } else { q.len };
    if n > 0 { out.search_text.append(q[0..n]); }
}
