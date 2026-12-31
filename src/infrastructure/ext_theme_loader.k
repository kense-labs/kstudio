// KStudio Infrastructure Layer: Real VS Code / Open VSX Color Theme JSONC Loader.
// Parses `contributes.themes[].path` from installed VSIX extensions (with JSONC comment stripping,
// trailing-comma tolerance, recursive `include` inheritance chains, workbench `colors`, and
// TextMate `tokenColors` scope mapping) so any installed Open VSX theme takes effect live!

namespace ext_theme_loader;

import std;
import os;
import json;

struct ExtThemeEntry {
    ext_id:   u8[..96]  = "",
    label:    u8[..96]  = "",
    ui_theme: u8[..24]  = "vs-dark", // "vs" | "vs-dark" | "hc-black" | "hc-light"
    abs_path: u8[..512] = "",
}

// Resolved 24-bit RGB override palette from a real VS Code Color Theme JSON (-1 = inherit default)
struct LoadedColorTheme {
    valid:              bool     = false,
    is_dark:            bool     = true,
    label:              u8[..96] = "",
    ext_id:             u8[..96] = "",
    // Workbench UI surfaces
    editor_bg:          i32      = -1,
    editor_fg:          i32      = -1,
    sidebar_bg:         i32      = -1,
    sidebar_fg:         i32      = -1,
    activitybar_bg:     i32      = -1,
    titlebar_bg:        i32      = -1,
    statusbar_bg:       i32      = -1,
    panel_bg:           i32      = -1,
    input_bg:           i32      = -1,
    border_col:         i32      = -1,
    hover_bg:           i32      = -1,
    selection_bg:       i32      = -1,
    accent_col:         i32      = -1,
    tab_active_bg:      i32      = -1,
    tab_inactive_bg:    i32      = -1,
    // Token syntax colors
    tok_comment:        i32      = -1,
    tok_keyword:        i32      = -1,
    tok_type:           i32      = -1,
    tok_string:         i32      = -1,
    tok_number:         i32      = -1,
    tok_function:       i32      = -1,
    tok_attr:           i32      = -1,
    tok_plain:          i32      = -1,
}

fn cpy96(dst: u8[..96]&, s: const u8[:]) { dst.clear(); let n = if s.len > 96 { 96 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }

fn hex_nibble(c: u8) -> i32 {
    if c >= '0' && c <= '9' { return (c - '0') as i32; }
    if c >= 'a' && c <= 'f' { return 10 + (c - 'a') as i32; }
    if c >= 'A' && c <= 'F' { return 10 + (c - 'A') as i32; }
    return -1;
}

// Parse `#RGB`, `#RRGGBB`, or `#RRGGBBAA` into 24-bit 0xRRGGBB (-1 on invalid)
fn parse_hex_rgb(s: const u8[:]) -> i32 {
    let t = trim(s);
    if t.len < 4 || t[0] != '#' { return -1; }
    if t.len == 4 || t.len == 5 {
        let r = hex_nibble(t[1]);
        let g = hex_nibble(t[2]);
        let b = hex_nibble(t[3]);
        if r < 0 || g < 0 || b < 0 { return -1; }
        return ((r * 17) << 16) | ((g * 17) << 8) | (b * 17);
    }
    if t.len >= 7 {
        let r0 = hex_nibble(t[1]); let r1 = hex_nibble(t[2]);
        let g0 = hex_nibble(t[3]); let g1 = hex_nibble(t[4]);
        let b0 = hex_nibble(t[5]); let b1 = hex_nibble(t[6]);
        if r0 < 0 || r1 < 0 || g0 < 0 || g1 < 0 || b0 < 0 || b1 < 0 { return -1; }
        return (((r0 << 4) | r1) << 16) | (((g0 << 4) | g1) << 8) | ((b0 << 4) | b1);
    }
    return -1;
}

// Strip JSONC comments (`//`, `/* */`) and trailing commas before `}` / `]` for strict JSON parsing
fn strip_jsonc(raw: const u8[:], out: u8[>..]&) {
    out.clear();
    var in_str = false;
    var esc = false;
    var i: i64 = 0;
    var tmp: u8[>..] = [];
    while i < raw.len {
        let ch = raw[i];
        if in_str {
            tmp.push(ch);
            if esc { esc = false; }
            else if ch == '\\' { esc = true; }
            else if ch == '"' { in_str = false; }
            i += 1;
            continue;
        }
        if ch == '"' {
            in_str = true;
            tmp.push(ch);
            i += 1;
            continue;
        }
        if ch == '/' && i + 1 < raw.len && raw[i + 1] == '/' {
            i += 2;
            while i < raw.len && raw[i] != '\n' { i += 1; }
            continue;
        }
        if ch == '/' && i + 1 < raw.len && raw[i + 1] == '*' {
            i += 2;
            while i + 1 < raw.len && !(raw[i] == '*' && raw[i + 1] == '/') { i += 1; }
            if i + 1 < raw.len { i += 2; }
            continue;
        }
        tmp.push(ch);
        i += 1;
    }

    // Second pass: drop trailing commas before `}` or `]` outside strings
    in_str = false;
    esc = false;
    i = 0;
    while i < tmp.len {
        let ch = tmp[i];
        if in_str {
            out.push(ch);
            if esc { esc = false; }
            else if ch == '\\' { esc = true; }
            else if ch == '"' { in_str = false; }
            i += 1;
            continue;
        }
        if ch == '"' {
            in_str = true;
            out.push(ch);
            i += 1;
            continue;
        }
        if ch == ',' {
            var j = i + 1;
            while j < tmp.len && (tmp[j] == ' ' || tmp[j] == '\t' || tmp[j] == '\n' || tmp[j] == '\r') { j += 1; }
            if j < tmp.len && (tmp[j] == '}' || tmp[j] == ']') {
                i += 1;
                continue;
            }
        }
        out.push(ch);
        i += 1;
    }
}

fn dir_of(path: const u8[:], out: u8[>..]&) {
    out.clear();
    var last: i64 = -1;
    for i in path.len {
        if path[i] == '/' { last = i; }
    }
    if last > 0 { out.append(path[0..last]); }
}

fn scope_matches(scope: const u8[:], prefix: const u8[:]) -> bool {
    if scope.len == 0 || prefix.len == 0 { return false; }
    if scope == prefix { return true; }
    if starts_with(scope, prefix) && scope.len > prefix.len && (scope[prefix.len] == '.' || scope[prefix.len] == ' ') {
        return true;
    }
    return false;
}

fn apply_token_scope(scope_str: const u8[:], col: i32, out: LoadedColorTheme&) {
    if col < 0 { return; }
    // Handle comma-separated scopes in a single string
    var i: i64 = 0;
    while i < scope_str.len {
        var e = i;
        while e < scope_str.len && scope_str[e] != ',' { e += 1; }
        let sc = trim(scope_str[i..e]);
        if sc.len > 0 {
            if scope_matches(sc, "comment") || scope_matches(sc, "punctuation.definition.comment") {
                if out.tok_comment < 0 { out.tok_comment = col; }
            } else if scope_matches(sc, "keyword") || scope_matches(sc, "storage") {
                if out.tok_keyword < 0 { out.tok_keyword = col; }
            } else if scope_matches(sc, "entity.name.type") || scope_matches(sc, "support.type") || scope_matches(sc, "entity.name.class") || scope_matches(sc, "entity.name.struct") {
                if out.tok_type < 0 { out.tok_type = col; }
            } else if scope_matches(sc, "string") {
                if out.tok_string < 0 { out.tok_string = col; }
            } else if scope_matches(sc, "constant.numeric") || scope_matches(sc, "constant.language") {
                if out.tok_number < 0 { out.tok_number = col; }
            } else if scope_matches(sc, "entity.name.function") || scope_matches(sc, "support.function") {
                if out.tok_function < 0 { out.tok_function = col; }
            } else if scope_matches(sc, "entity.other.attribute-name") || scope_matches(sc, "meta.decorator") || scope_matches(sc, "meta.attribute") {
                if out.tok_attr < 0 { out.tok_attr = col; }
            } else if scope_matches(sc, "variable") || scope_matches(sc, "source") {
                if out.tok_plain < 0 { out.tok_plain = col; }
            }
        }
        i = e + 1;
    }
}

fn apply_color_key(k: const u8[:], col: i32, out: LoadedColorTheme&) {
    if col < 0 { return; }
    if k == "editor.background" { out.editor_bg = col; }
    else if k == "editor.foreground" { out.editor_fg = col; if out.tok_plain < 0 { out.tok_plain = col; } }
    else if k == "sideBar.background" { out.sidebar_bg = col; }
    else if k == "sideBar.foreground" { out.sidebar_fg = col; }
    else if k == "activityBar.background" { out.activitybar_bg = col; }
    else if k == "titleBar.activeBackground" { out.titlebar_bg = col; }
    else if k == "statusBar.background" { out.statusbar_bg = col; }
    else if k == "panel.background" { out.panel_bg = col; }
    else if k == "input.background" { out.input_bg = col; }
    else if k == "sideBar.border" || k == "editorGroup.border" || k == "panel.border" {
        if out.border_col < 0 || k == "sideBar.border" { out.border_col = col; }
    }
    else if k == "list.hoverBackground" { out.hover_bg = col; }
    else if k == "list.activeSelectionBackground" || k == "list.inactiveSelectionBackground" {
        if out.selection_bg < 0 || k == "list.activeSelectionBackground" { out.selection_bg = col; }
    }
    else if k == "focusBorder" || k == "button.background" || k == "activityBarBadge.background" {
        if out.accent_col < 0 || k == "button.background" { out.accent_col = col; }
    }
    else if k == "tab.activeBackground" { out.tab_active_bg = col; }
    else if k == "tab.inactiveBackground" { out.tab_inactive_bg = col; }
}

fn load_theme_single(abs_path: const u8[:], include_out: u8[..256]&, out: LoadedColorTheme&) -> bool {
    include_out.clear();
    if abs_path.len == 0 || !os::file_exists(abs_path) { return false; }
    var raw: u8[>..] = [];
    if !os::read_file(abs_path, raw) || raw.len == 0 { return false; }
    var clean: u8[>..] = [];
    strip_jsonc(raw[..], clean);
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(clean[..], doc, dec);
    if perr.len > 0 || !root { return false; }

    // Record `include` path if present (resolved relative to current file)
    let inc_s, oki = json::as_string(json::member(root, "include"));
    if oki && inc_s.len > 0 {
        var base_dir: u8[>..] = [];
        dir_of(abs_path, base_dir);
        var inc_path: u8[>..] = [];
        inc_path.append(base_dir[..]); inc_path.push('/'); inc_path.append(inc_s);
        let n = if inc_path.len > 256 { 256 } else { inc_path.len };
        if n > 0 { include_out.append(inc_path[0..n]); }
    }

    // 2. Theme type
    let ty_s, okt = json::as_string(json::member(root, "type"));
    if okt {
        if ty_s == "light" || ty_s == "hcLight" { out.is_dark = false; }
        else if ty_s == "dark" || ty_s == "hc" || ty_s == "hcDark" { out.is_dark = true; }
    }

    // 3. Workbench colors
    let colors = json::member(root, "colors");
    if colors {
        var c = colors.first;
        while c {
            let ck = c.key;
            let cv, okv = json::as_string(c);
            if okv {
                let rgb = parse_hex_rgb(cv);
                if rgb >= 0 { apply_color_key(ck, rgb, out); }
            }
            c .= c.next;
        }
    }

    // 4. TextMate tokenColors
    let tcols = json::member(root, "tokenColors");
    if tcols {
        var tc = tcols.first;
        while tc {
            let settings = json::member(tc, "settings");
            if settings {
                let fg_s, okfg = json::as_string(json::member(settings, "foreground"));
                let rgb = if okfg { parse_hex_rgb(fg_s) } else { -1 };
                if rgb >= 0 {
                    let sc_n = json::member(tc, "scope");
                    if sc_n {
                        let sc_s, oksc = json::as_string(sc_n);
                        if oksc {
                            apply_token_scope(sc_s, rgb, out);
                        } else {
                            // Array of scopes
                            var sc_el = sc_n.first;
                            while sc_el {
                                let sitem, oksi = json::as_string(sc_el);
                                if oksi { apply_token_scope(sitem, rgb, out); }
                                sc_el .= sc_el.next;
                            }
                        }
                    } else if out.tok_plain < 0 {
                        out.tok_plain = rgb;
                    }
                }
            }
            tc .= tc.next;
        }
    }

    // Infer dark/light from editor.background luminance if `type` was omitted
    if !okt && out.editor_bg >= 0 {
        let r = (out.editor_bg >> 16) & 0xFF;
        let g = (out.editor_bg >> 8) & 0xFF;
        let b = out.editor_bg & 0xFF;
        let lum = (r * 299 + g * 587 + b * 114) / 1000;
        out.is_dark = lum < 128;
    }

    out.valid = out.editor_bg >= 0 || out.sidebar_bg >= 0 || out.tok_keyword >= 0;
    return out.valid;
}

fn load_color_theme(entry: const ExtThemeEntry&, out: LoadedColorTheme&) -> bool {
    out = LoadedColorTheme { .. };
    if entry.abs_path.len == 0 {
        if entry.label.len == 0 { return false; }
        out.label.append(entry.label[..]);
        out.ext_id.append(entry.ext_id[..]);
        if entry.label[..] == "Abyss" {
            out.is_dark = true; out.editor_bg = 0x000C18; out.editor_fg = 0xDDEEFF; out.sidebar_bg = 0x001524; out.accent_col = 0x75BEFF;
            out.tok_keyword = 0xFF9D00; out.tok_string = 0xA8FF60; out.tok_comment = 0x5C6773;
        } else if entry.label[..] == "Kimbie Dark" {
            out.is_dark = true; out.editor_bg = 0x221A0F; out.editor_fg = 0xD3AF86; out.sidebar_bg = 0x362712; out.accent_col = 0xF06431;
            out.tok_keyword = 0xF06431; out.tok_string = 0x889B4A; out.tok_comment = 0x7E705A;
        } else if entry.label[..] == "Monokai" {
            out.is_dark = true; out.editor_bg = 0x272822; out.editor_fg = 0xF8F8F2; out.sidebar_bg = 0x1E1F1C; out.accent_col = 0xA6E22E;
            out.tok_keyword = 0xF92672; out.tok_string = 0xE6DB74; out.tok_comment = 0x75715E;
        } else if entry.label[..] == "Monokai Dimmed" {
            out.is_dark = true; out.editor_bg = 0x1E1E1E; out.editor_fg = 0xC5C8C6; out.sidebar_bg = 0x252526; out.accent_col = 0xA6E22E;
            out.tok_keyword = 0xF92672; out.tok_string = 0xE6DB74; out.tok_comment = 0x7F8C8D;
        } else if entry.label[..] == "Quiet Light" {
            out.is_dark = false; out.editor_bg = 0xF5F5F5; out.editor_fg = 0x333333; out.sidebar_bg = 0xEEEEEE; out.accent_col = 0x007ACC;
            out.tok_keyword = 0xAF00DB; out.tok_string = 0xA31515; out.tok_comment = 0x008000;
        } else if entry.label[..] == "Red" {
            out.is_dark = true; out.editor_bg = 0x390000; out.editor_fg = 0xFFFFFF; out.sidebar_bg = 0x260000; out.accent_col = 0xFF5555;
            out.tok_keyword = 0xFF8080; out.tok_string = 0xFFCC99; out.tok_comment = 0xAA7777;
        } else if entry.label[..] == "Solarized Dark" {
            out.is_dark = true; out.editor_bg = 0x002B36; out.editor_fg = 0x839496; out.sidebar_bg = 0x073642; out.accent_col = 0x268BD2;
            out.tok_keyword = 0x859900; out.tok_string = 0x2AA198; out.tok_comment = 0x586E75;
        } else if entry.label[..] == "Solarized Light" {
            out.is_dark = false; out.editor_bg = 0xFDF6E3; out.editor_fg = 0x657B83; out.sidebar_bg = 0xEEE8D5; out.accent_col = 0x268BD2;
            out.tok_keyword = 0x859900; out.tok_string = 0x2AA198; out.tok_comment = 0x93A1A1;
        } else if entry.label[..] == "Tomorrow Night Blue" {
            out.is_dark = true; out.editor_bg = 0x002451; out.editor_fg = 0xFFFFFF; out.sidebar_bg = 0x001B3A; out.accent_col = 0xBBDAFF;
            out.tok_keyword = 0xEBBBFF; out.tok_string = 0xD1F1A9; out.tok_comment = 0x7285B7;
        } else { return false; }
        out.valid = true;
        return true;
    }
    out.is_dark = entry.ui_theme[..] != "vs" && entry.ui_theme[..] != "hc-light";
    cpy96(out.label, entry.label[..]);
    cpy96(out.ext_id, entry.ext_id[..]);

    // Walk up to 4 levels of `include` parents first, then apply parent -> child so child overrides win
    var chain: u8[..256][4] = ["", "", "", ""];
    var cnt: i64 = 0;
    let n0 = if entry.abs_path.len > 256 { 256 } else { entry.abs_path.len };
    if n0 > 0 { chain[0].append(entry.abs_path[0..n0]); cnt = 1; }
    var probe = LoadedColorTheme { .. };
    while cnt < 4 {
        var inc: u8[..256] = "";
        let _ = load_theme_single(chain[cnt - 1][..], inc, probe);
        if inc.len == 0 || !os::file_exists(inc[..]) { break; }
        chain[cnt].append(inc[..]);
        cnt += 1;
    }
    var ok_any = false;
    var idx = cnt - 1;
    while idx >= 0 {
        var ign: u8[..256] = "";
        if load_theme_single(chain[idx][..], ign, out) { ok_any = true; }
        idx -= 1;
    }
    return ok_any && out.valid;
}
