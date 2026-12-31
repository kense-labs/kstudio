// KStudio Infrastructure Layer: Pure-K Declarative Extension & Grammar Registry.
// Scans `./kstudio/extensions/` and `<workspace>/.kstudio/extensions/` for `kstudio-ext.json`
// or VS Code-compatible `package.json` manifests, persists enable/disable state, supports local
// folder install/uninstall, and wires `grammars`, `lspServers`, `languages`, `commands`, `themes`.

namespace ext_registry;

import std;
import os;
import json;
import src.domain.syntax_lexer;
import src.domain.workspace_policy;
import src.domain.display_language;
import src.infrastructure.language_packs;
import src.infrastructure.storage;
import src.infrastructure.lsp_client;
import src.infrastructure.open_vsx;
import src.infrastructure.ext_declarative;

const MAX_EXTENSIONS: i64 = 64;

struct ExtManifest {
    id:            u8[..96]   = "",
    display_name:  u8[..96]   = "",
    publisher:     u8[..48]   = "",
    version:       u8[..24]   = "1.0.0",
    category:      u8[..32]   = "Languages",
    description:   u8[..256]  = "",
    dir_path:      u8[..256]  = "",
    icon_path:     u8[..256]  = "",
    enabled:       bool       = true,
    is_builtin:    bool       = false,
    installed:     bool       = true,
    has_main_js:   bool       = false,
    activation_ms: i64        = -1,
    install_count: u8[..16]   = "",
    rating:        u8[..8]    = "",
    contrib_langs: i32        = 0,
    contrib_lsp:   i32        = 0,
    contrib_dap:   i32        = 0,
    contrib_cmds:  i32        = 0,
    contrib_themes: i32       = 0,
    contrib_snips: i32        = 0,
    contrib_summary: u8[..256] = "",
    readme:        u8[..2048] = "",
    changelog:     u8[..512]  = "",
}

fn cp8(dst: u8[..8]&, s: const u8[:]) { dst.clear(); let n = if s.len > 8 { 8 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp16(dst: u8[..16]&, s: const u8[:]) { dst.clear(); let n = if s.len > 16 { 16 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp24(dst: u8[..24]&, s: const u8[:]) { dst.clear(); let n = if s.len > 24 { 24 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp32(dst: u8[..32]&, s: const u8[:]) { dst.clear(); let n = if s.len > 32 { 32 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp48(dst: u8[..48]&, s: const u8[:]) { dst.clear(); let n = if s.len > 48 { 48 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp96(dst: u8[..96]&, s: const u8[:]) { dst.clear(); let n = if s.len > 96 { 96 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp256(dst: u8[..256]&, s: const u8[:]) { dst.clear(); let n = if s.len > 256 { 256 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp512(dst: u8[..512]&, s: const u8[:]) { dst.clear(); let n = if s.len > 512 { 512 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cp2048(dst: u8[..2048]&, s: const u8[:]) { dst.clear(); let n = if s.len > 2048 { 2048 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }

fn user_ext_root(out: u8[>..]&) {
    open_vsx::extensions_root_dir(out);
}

fn state_file_path(out: u8[>..]&) {
    open_vsx::kstudio_home_dir(out);
    out.append("/extensions_state.json");
}

fn load_disabled_ids(disabled_out: u8[..96][>..]&) {
    disabled_out.clear();
    var sp: u8[>..] = [];
    state_file_path(sp);
    if !os::file_exists(sp[..]) { return; }
    var raw: u8[>..] = [];
    if !os::read_file(sp[..], raw) || raw.len == 0 { return; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(raw[..], doc, dec);
    if err.len > 0 || !root { return; }
    let arr = json::member(root, "disabled");
    if !arr { return; }
    var c = arr.first;
    while c && disabled_out.len < 64 {
        let s, ok = json::as_string(c);
        if ok && s.len > 0 {
            var id: u8[..96] = "";
            cp96(id, s);
            disabled_out.push(id);
        }
        c .= c.next;
    }
}

fn save_disabled_state(exts: const ExtManifest[>..]&) -> bool {
    var sp: u8[>..] = [];
    state_file_path(sp);
    var dir: u8[>..] = [];
    open_vsx::kstudio_home_dir(dir);
    let _ = os::make_dir_all(dir[..]);
    var out: u8[>..] = [];
    out.append("{\"disabled\":[");
    var first = true;
    for i in exts.len {
        if !exts[i].enabled && exts[i].id.len > 0 {
            if !first { out.push(','); }
            first = false;
            json::format_string(out, exts[i].id[..]);
        }
    }
    out.append("]}\n");
    return os::write_file_atomic(sp[..], out[..]);
}

fn is_id_disabled(id: const u8[:], disabled: const u8[..96][>..]&) -> bool {
    for i in disabled.len {
        if disabled[i][..] == id { return true; }
    }
    return false;
}

fn lang_name_to_id(name: const u8[:]) -> i32 {
    if name == "k" || name == "klang" { return syntax_lexer::LANG_K; }
    if name == "rust" { return syntax_lexer::LANG_RUST; }
    if name == "typescript" || name == "javascript" { return syntax_lexer::LANG_TS; }
    if name == "python" { return syntax_lexer::LANG_PYTHON; }
    if name == "go" { return syntax_lexer::LANG_GO; }
    if name == "c" || name == "cpp" { return syntax_lexer::LANG_C; }
    if name == "java" { return syntax_lexer::LANG_JAVA; }
    if name == "html" { return syntax_lexer::LANG_HTML; }
    if name == "css" { return syntax_lexer::LANG_CSS; }
    if name == "sql" { return syntax_lexer::LANG_SQL; }
    if name == "yaml" { return syntax_lexer::LANG_YAML; }
    if name == "toml" { return syntax_lexer::LANG_TOML; }
    return syntax_lexer::LANG_CUSTOM_BASE;
}

fn append_summary(dst: u8[..256]&, item: const u8[:]) {
    if item.len == 0 || dst.len >= 250 { return; }
    if dst.len > 0 {
        let sep = " · ";
        if dst.len + sep.len < 256 { dst.append(sep); }
    }
    let rem = 256 - dst.len;
    let take = if item.len > rem { rem } else { item.len };
    dst.append(item[0..take]);
}

fn parse_ext_dir(ext_dir: const u8[:], disabled: const u8[..96][>..]&, out: ExtManifest&, apply_runtime: bool, allow_code: bool = false, from_project: bool = false) -> bool {
    if ext_dir.len > 256 { return false; }
    var mpath: u8[>..] = [];
    mpath.append(ext_dir); mpath.append("/kstudio-ext.json");
    if !os::file_exists(mpath[..]) {
        mpath.clear();
        mpath.append(ext_dir); mpath.append("/package.json");
        if !os::file_exists(mpath[..]) { return false; }
    }
    var raw: u8[>..] = [];
    if !os::read_file(mpath[..], raw) || raw.len == 0 { return false; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, err = json::parse(raw[..], doc, dec);
    if err.len > 0 || !root { return false; }

    out = ExtManifest { .. };
    cp256(out.dir_path, ext_dir);
    let pub_s, ok_p = json::as_string(json::member(root, "publisher"));
    let nm_s, ok_n  = json::as_string(json::member(root, "name"));
    let disp_s, ok_dn = json::as_string(json::member(root, "displayName"));
    let ver_s, ok_v = json::as_string(json::member(root, "version"));
    let desc_s, ok_d = json::as_string(json::member(root, "description"));
    let id_s, ok_id = json::as_string(json::member(root, "id"));

    if ok_p { cp48(out.publisher, pub_s); } else { cp48(out.publisher, "local"); }
    if ok_id && id_s.len > 0 {
        cp96(out.id, id_s);
    } else if ok_n && nm_s.len > 0 {
        var fid: u8[>..] = [];
        fid.append(out.publisher[..]); fid.push('.'); fid.append(nm_s);
        cp96(out.id, fid[..]);
    } else {
        return false;
    }
    if ok_dn && disp_s.len > 0 { cp96(out.display_name, disp_s); }
    else if ok_n && nm_s.len > 0 { cp96(out.display_name, nm_s); }
    else { cp96(out.display_name, out.id[..]); }
    if ok_v { cp24(out.version, ver_s); }
    if ok_d { cp256(out.description, desc_s); }
    let main_s, ok_m = json::as_string(json::member(root, "main"));
    out.has_main_js = ok_m && main_s.len > 0;
    // Restricted projects may contribute inert, inline grammar rules only.
    // Never expose a project-supplied executable as an installed extension.
    if from_project && !allow_code && out.has_main_js { return false; }
    let icon_s, ok_ic = json::as_string(json::member(root, "icon"));
    if ok_ic && icon_s.len > 0 {
        var ip: u8[>..] = [];
        ip.append(ext_dir); ip.push('/'); ip.append(icon_s);
        if os::file_exists(ip[..]) { cp256(out.icon_path, ip[..]); }
    }
    let cats = json::member(root, "categories");
    if cats && cats.first {
        let cs, okcs = json::as_string(cats.first);
        if okcs && cs.len > 0 { cp32(out.category, cs); }
    }
    out.enabled = !is_id_disabled(out.id[..], disabled);

    // Parse `contributes` and activate real declarative themes/grammars/snippets/commands
    let contrib = json::member(root, "contributes");
    if contrib {
        if display_language::allow_manifest(out.enabled, from_project, apply_runtime) {
            language_packs::register(ext_dir, contrib);
        }
        if apply_runtime && out.enabled && (!from_project || allow_code) {
            ext_declarative::register_extension_contributions(ext_dir, out.id[..], contrib);
        }
        let snips = json::member(contrib, "snippets");
        if snips {
            var sc = snips.first;
            while sc { out.contrib_snips += 1; sc .= sc.next; }
            if out.contrib_snips > 0 { append_summary(out.contrib_summary, "Snippets"); }
        }
        let langs = json::member(contrib, "languages");
        if langs {
            var c = langs.first;
            while c { out.contrib_langs += 1; c .= c.next; }
            if out.contrib_langs > 0 { append_summary(out.contrib_summary, "Languages"); }
        }
        let grammars = json::member(contrib, "grammars");
        if grammars {
            var c = grammars.first;
            while c {
                let lid_s, okl = json::as_string(json::member(c, "language"));
                let kw_s, okk = json::as_string(json::member(c, "keywords"));
                let ty_s, _ = json::as_string(json::member(c, "types"));
                let cm_s, okc = json::as_string(json::member(c, "lineComment"));
                if apply_runtime && out.enabled && okl && okk {
                    let lid = lang_name_to_id(lid_s);
                    let cc: u8 = if okc && cm_s.len > 0 { cm_s[0] } else { 0 };
                    syntax_lexer::register_dynamic_grammar(lid, cc, kw_s, ty_s);
                }
                out.contrib_langs += 1;
                c .= c.next;
            }
            append_summary(out.contrib_summary, "Grammars");
        }
        let lsps = json::member(contrib, "lspServers");
        if lsps {
            var c = lsps.first;
            while c {
                let lid_s, okl = json::as_string(json::member(c, "language"));
                let cmd_s, okc = json::as_string(json::member(c, "command"));
                let a1_s, _ = json::as_string(json::member(c, "arg1"));
                let a2_s, _ = json::as_string(json::member(c, "arg2"));
                if workspace_policy::allow_extension_code(allow_code, out.enabled, apply_runtime) && okl && okc {
                    lsp_client::register_custom_server(lang_name_to_id(lid_s), out.display_name[..], cmd_s, a1_s, a2_s);
                }
                out.contrib_lsp += 1;
                c .= c.next;
            }
            if out.contrib_lsp > 0 { append_summary(out.contrib_summary, "LSP Server"); }
        }
        let daps = json::member(contrib, "debuggers");
        if daps {
            var c = daps.first;
            while c { out.contrib_dap += 1; c .= c.next; }
            if out.contrib_dap > 0 { append_summary(out.contrib_summary, "Debugger"); }
        }
        let cmds = json::member(contrib, "commands");
        if cmds {
            var c = cmds.first;
            while c { out.contrib_cmds += 1; c .= c.next; }
            if out.contrib_cmds > 0 { append_summary(out.contrib_summary, "Commands"); }
        }
        let icons = json::member(contrib, "iconThemes");
        if icons && icons.first {
            var item = icons.first;
            while item { out.contrib_themes += 1; item .= item.next; }
            append_summary(out.contrib_summary, "File Icons");
        }
        let thms = json::member(contrib, "themes");
        if thms {
            var c = thms.first;
            while c { out.contrib_themes += 1; c .= c.next; }
            if out.contrib_themes > 0 { append_summary(out.contrib_summary, "Themes"); }
        }
    }

    // Load README.md & CHANGELOG.md if present
    var rpath: u8[>..] = [];
    rpath.append(ext_dir); rpath.append("/README.md");
    if !os::file_exists(rpath[..]) { rpath.clear(); rpath.append(ext_dir); rpath.append("/readme.md"); }
    if os::file_exists(rpath[..]) {
        var rbuf: u8[>..] = [];
        if os::read_file(rpath[..], rbuf) && rbuf.len > 0 {
            cp2048(out.readme, rbuf[..]);
        }
    }
    var clpath: u8[>..] = [];
    clpath.append(ext_dir); clpath.append("/CHANGELOG.md");
    if !os::file_exists(clpath[..]) { clpath.clear(); clpath.append(ext_dir); clpath.append("/changelog.md"); }
    if os::file_exists(clpath[..]) {
        var cbuf: u8[>..] = [];
        if os::read_file(clpath[..], cbuf) && cbuf.len > 0 {
            cp512(out.changelog, cbuf[..]);
        }
    }
    if out.readme.len == 0 {
        var fallback: u8[>..] = [];
        fallback.append("# "); fallback.append(out.display_name[..]);
        fallback.append("\n\n"); fallback.append(out.description[..]);
        cp2048(out.readme, fallback[..]);
    }
    return true;
}

fn push_builtin(out: ExtManifest[>..]&, disabled: const u8[..96][>..]&,
                id: const u8[:], disp: const u8[:], pub_s: const u8[:], ver: const u8[:],
                cat: const u8[:], desc: const u8[:], contrib: const u8[:], readme: const u8[:],
                cl: i32, clsp: i32, cdap: i32, ccmd: i32, cthm: i32) {
    var m = ExtManifest {
        is_builtin: true,
        installed: true,
        contrib_langs: cl,
        contrib_lsp: clsp,
        contrib_dap: cdap,
        contrib_cmds: ccmd,
        contrib_themes: cthm,
        ..
    };
    cp96(m.id, id);
    cp96(m.display_name, disp);
    cp48(m.publisher, pub_s);
    cp24(m.version, ver);
    cp32(m.category, cat);
    cp256(m.description, desc);
    cp256(m.contrib_summary, contrib);
    cp2048(m.readme, readme);
    var clg: u8[>..] = [];
    clg.append("## v"); clg.append(ver); clg.append("\n- Built-in KStudio extension synced with core runtime.");
    cp512(m.changelog, clg[..]);
    m.enabled = !is_id_disabled(id, disabled);
    out.push(m);
}

fn push_catalog(out: ExtManifest[>..]&,
                id: const u8[:], disp: const u8[:], pub_s: const u8[:], ver: const u8[:],
                cat: const u8[:], desc: const u8[:], contrib: const u8[:], readme: const u8[:],
                installs: const u8[:], rate: const u8[:],
                cl: i32, clsp: i32, cdap: i32, ccmd: i32, cthm: i32) {
    // Skip catalog entry if already installed (builtin or user)
    for k in out.len {
        if out[k].id[..] == id {
            if out[k].install_count.len == 0 { cp16(out[k].install_count, installs); }
            if out[k].rating.len == 0 { cp8(out[k].rating, rate); }
            return;
        }
    }
    if out.len >= MAX_EXTENSIONS { return; }
    var m = ExtManifest {
        is_builtin: false,
        installed: false,
        enabled: true,
        contrib_langs: cl,
        contrib_lsp: clsp,
        contrib_dap: cdap,
        contrib_cmds: ccmd,
        contrib_themes: cthm,
        ..
    };
    cp96(m.id, id);
    cp96(m.display_name, disp);
    cp48(m.publisher, pub_s);
    cp24(m.version, ver);
    cp32(m.category, cat);
    cp256(m.description, desc);
    cp256(m.contrib_summary, contrib);
    cp2048(m.readme, readme);
    cp16(m.install_count, installs);
    cp8(m.rating, rate);
    var clg: u8[>..] = [];
    clg.append("## v"); clg.append(ver); clg.append("\n- Latest Open VSX / KStudio Marketplace release.");
    cp512(m.changelog, clg[..]);
    out.push(m);
}

fn scan_ext_root(dir_root: const u8[:], disabled: const u8[..96][>..]&, out: ExtManifest[>..]&, apply_runtime: bool, allow_code: bool, from_project: bool) {
    if dir_root.len == 0 || !os::is_dir(dir_root) { return; }
    var names: u8[>..] = [];
    if !os::list_dir(dir_root, names) { return; }
    var i: i64 = 0;
    while i < names.len && out.len < MAX_EXTENSIONS {
        var e = i;
        while e < names.len && names[e] != '\n' { e += 1; }
        let nm = names[i..e];
        if nm.len > 0 && nm[0] != '.' {
            var full: u8[>..] = [];
            full.append(dir_root); full.push('/'); full.append(nm);
            if os::is_dir(full[..]) {
                var m = ExtManifest { .. };
                if parse_ext_dir(full[..], disabled, m, apply_runtime, allow_code, from_project) {
                    var dup = false;
                    for k in out.len {
                        if out[k].id[..] == m.id[..] {
                            if !from_project || allow_code { out[k] = m; }
                            dup = true; break;
                        }
                    }
                    if !dup { out.push(m); }
                }
            }
        }
        i = e + 1;
    }
}

// Discover all built-in + user (./kstudio/extensions) + workspace (.kstudio/extensions) installed extensions.
// Marketplace extensions are fetched live from Open VSX (`open_vsx::query_gallery`), zero static fakes!
fn discover_all(workspace_root: const u8[:], out: ExtManifest[>..]&, apply_runtime: bool = true) {
    out.clear();
    open_vsx::cleanup_obsolete();
    if apply_runtime {
        language_packs::reset();
        syntax_lexer::clear_dynamic_grammars();
        lsp_client::clear_custom_servers();
        ext_declarative::clear_all_contributions();
        ext_declarative::register_builtin_emmet();
        ext_declarative::register_builtin_themes();
    }
    var disabled: u8[..96][>..] = [];
    load_disabled_ids(disabled);

    push_builtin(out, disabled,
        "kense.klang-lsp", "K Language Support (LSP 3.17)", "kense", "0.9.3", "Languages",
        "Official K language intelligence: real-time diagnostics, hover, definition, references, rename, inlay hints & k format.",
        "Languages · LSP 3.17 · Formal Verify · Formatting",
        "# K Language Support\n\nConnects directly to `k lsp --stdio` (v3.17) for real-time semantic diagnostics, type hover, cross-file rename, inlay hints, document symbols, and `k format` formatting.",
        1, 1, 0, 4, 0);

    push_builtin(out, disabled,
        "kense.k-debugger", "K & LLDB Native Debugger (DAP)", "kense", "0.9.3", "Debuggers",
        "Live source-level DAP debugging powered by `k dap` and Xcode `lldb-dap` with decoded locals, call stack & REPL.",
        "DAP Adapter · Breakpoints · Watch · Debug Console",
        "# K & LLDB Native Debugger\n\nDrives `k dap` and `/Applications/Xcode.app/.../lldb-dap` via `.kstudio/launch.json` or zero-config single-click launch.",
        0, 0, 2, 5, 0);

    push_builtin(out, disabled,
        "kense.multi-lang-pack", "Multi-Language Grammar & LSP Pack", "kense", "1.2.0", "Languages",
        "Syntax highlighting & auto-detected LSP routing for Rust, TypeScript, Python, Go, C/C++, Java, HTML, CSS, SQL, YAML, TOML & Diff.",
        "16+ Languages · clangd · rust-analyzer · pyright · tsserver",
        "# Multi-Language Pack\n\nProvides stateful syntax lexing for 16+ languages and auto-connects installed language servers (`clangd`, `rust-analyzer`, `typescript-language-server`, `pyright-langserver`, `gopls`).",
        16, 5, 0, 0, 0);

    push_builtin(out, disabled,
        "kense.git-workflow", "Git Source Control & Inline Diff", "kense", "1.1.0", "SCM",
        "Hunk staging/reverting, inline Quick Diff gutter stripes, branch switching, stash management & commit timeline.",
        "SCM · Quick Diff · Hunk Actions · Timeline",
        "# Git Source Control\n\nFull Git status, diff viewer (side-by-side & inline), hunk stage/revert, branch manager, and file timeline.",
        0, 0, 0, 8, 0);

    push_builtin(out, disabled,
        "kense.theme-studio", "KStudio Light & Dark Themes", "kense", "1.0.0", "Themes",
        "High-contrast Light and Dark workbench palettes with bidirectional reveal transitions and semantic syntax colors.",
        "Light Theme · Dark Theme · Semantic Tokens",
        "# KStudio Theme Studio\n\nDefault Light theme with instant Dark mode switching and semantic token colors.",
        0, 0, 0, 2, 2);

    var uroot: u8[>..] = [];
    user_ext_root(uroot);
    let trusted = kense_storage::is_workspace_trusted(workspace_root);
    scan_ext_root(uroot[..], disabled, out, apply_runtime, trusted, false);
    if apply_runtime { language_packs::sort_packs(); }

    if workspace_root.len > 0 {
        var wroot: u8[>..] = [];
        wroot.append(workspace_root);
        wroot.append("/.kstudio/extensions");
        scan_ext_root(wroot[..], disabled, out, apply_runtime, trusted, true);
    }
}

fn uninstall_extension(ext_id: const u8[:], workspace_root: const u8[:], exts: ExtManifest[>..]&) -> bool {
    for i in exts.len {
        if exts[i].id[..] == ext_id && !exts[i].is_builtin && exts[i].dir_path.len > 0 {
            var rel_key: u8[..128] = "";
            let dp = exts[i].dir_path[..];
            var last_s: i64 = -1;
            for k in dp.len { if dp[k] == '/' { last_s = k; } }
            if last_s >= 0 && last_s + 1 < dp.len {
                let tail = dp[last_s + 1..dp.len];
                let tn = if tail.len > 128 { 128 } else { tail.len };
                rel_key.append(tail[0..tn]);
            }
            let _ = os::remove_dir_all(dp);
            open_vsx::remove_from_extensions_json(ext_id, rel_key[..]);
            discover_all(workspace_root, exts, true);
            return true;
        }
    }
    return false;
}

// Install a declarative extension from a local directory into `./kstudio/extensions/<id>/`.
fn install_from_local_dir(src_dir: const u8[:], workspace_root: const u8[:], out: ExtManifest[>..]&) -> bool {
    var empty_dis: u8[..96][>..] = [];
    var probe = ExtManifest { .. };
    if !parse_ext_dir(src_dir, empty_dis, probe, false) { return false; }

    var uroot: u8[>..] = [];
    user_ext_root(uroot);
    let _ = os::make_dir_all(uroot[..]);
    var dst_dir: u8[>..] = [];
    dst_dir.append(uroot[..]); dst_dir.push('/'); dst_dir.append(probe.id[..]);
    let _ = os::make_dir_all(dst_dir[..]);

    // Copy manifest & README.md (and any small JSON files in the extension directory)
    let files = ["kstudio-ext.json", "package.json", "README.md"];
    for f in files {
        var sp: u8[>..] = []; sp.append(src_dir); sp.push('/'); sp.append(f);
        if os::file_exists(sp[..]) {
            var buf: u8[>..] = [];
            if os::read_file(sp[..], buf) {
                var dp: u8[>..] = []; dp.append(dst_dir[..]); dp.push('/'); dp.append(f);
                let _ = os::write_file_atomic(dp[..], buf[..]);
            }
        }
    }
    discover_all(workspace_root, out, true);
    return true;
}
