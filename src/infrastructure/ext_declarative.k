// KStudio Infrastructure Layer: Real Declarative VSIX Contribution Runtime.
// Extracts & activates VS Code `package.json` contributions from installed Open VSX VSIX directories:
// - `contributes.themes` -> live `ExtThemeEntry` registry for instant Color Theme switching
// - `contributes.languages` + `contributes.grammars` (`.tmLanguage.json` + `language-configuration.json`) -> dynamic syntax rules
// - `contributes.snippets` -> live editor completion & tabstop snippets
// - `contributes.commands` -> live Command Palette commands dispatched to `exthost_bridge`

namespace ext_declarative;

import std;
import os;
import json;
import src.domain.syntax_lexer;
import src.infrastructure.ext_theme_loader;
import src.infrastructure.installed_icons;
import src.infrastructure.file_languages;
import src.infrastructure.first_line;
import src.infrastructure.storage;

struct ExtSnippet {
    lang_id:     i32      = 0,
    ext_id:      u8[..96] = "",
    prefix:      u8[..48] = "",
    description: u8[..128] = "",
    body:        u8[..512] = "",
}

struct ExtCommand {
    ext_id:   u8[..96]  = "",
    command:  u8[..96]  = "",
    title:    u8[..96]  = "",
    category: u8[..48]  = "",
}

struct Language {
    id: u8[..256] = "",
    label: u8[..96] = "",
    lexer: i32 = 0,
}

var g_ext_themes:   ext_theme_loader::ExtThemeEntry[>..] = [];
var g_ext_snippets: ExtSnippet[>..] = [];
var g_ext_commands: ExtCommand[>..] = [];
var g_languages: Language[>..] = [];
var g_custom_count: i64 = 0;

fn cpy24(dst: u8[..24]&, s: const u8[:]) { dst.clear(); let n = if s.len > 24 { 24 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy48(dst: u8[..48]&, s: const u8[:]) { dst.clear(); let n = if s.len > 48 { 48 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy96(dst: u8[..96]&, s: const u8[:]) { dst.clear(); let n = if s.len > 96 { 96 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy128(dst: u8[..128]&, s: const u8[:]) { dst.clear(); let n = if s.len > 128 { 128 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }
fn cpy512(dst: u8[..512]&, s: const u8[:]) { dst.clear(); let n = if s.len > 512 { 512 } else { s.len }; if n > 0 { dst.append(s[0..n]); } }

fn clear_all_contributions() {
    g_ext_themes.clear();
    installed_icons::clear_all();
    g_ext_snippets.clear();
    g_ext_commands.clear();
    file_languages::clear_extensions();
    first_line::clear();
    g_languages.clear();
    g_custom_count = 0;
}

fn theme_count() -> i64 { return g_ext_themes.len; }
fn theme_at(i: i64) -> ext_theme_loader::ExtThemeEntry { return g_ext_themes[i]; }
fn snippet_count() -> i64 { return g_ext_snippets.len; }
fn snippet_at(i: i64) -> ExtSnippet { return g_ext_snippets[i]; }

// Built-in Emmet-compatible HTML abbreviations use the existing pure-K
// snippet/tabstop engine. They remain available without a vendor extension.
fn push_builtin_emmet(prefix: const u8[:], body: const u8[:], description: const u8[:])
    requires bounded: prefix.len <= 48 && body.len <= 512 && description.len <= 128
{
    if g_ext_snippets.len >= 256 || prefix.len == 0 || body.len == 0 || body.len > 512 { return; }
    var sn = ExtSnippet { lang_id: syntax_lexer::LANG_HTML, .. };
    cpy96(sn.ext_id, "kense.emmet");
    cpy48(sn.prefix, prefix);
    cpy128(sn.description, description);
    cpy512(sn.body, body);
    g_ext_snippets.push(sn);
}

fn register_builtin_emmet() {
    push_builtin_emmet("div", "<div>\n\t${0}\n</div>", "Emmet div element");
    push_builtin_emmet("span", "<span>${0}</span>", "Emmet span element");
    push_builtin_emmet("ul", "<ul>\n\t${0}\n</ul>", "Emmet unordered list");
    push_builtin_emmet("li", "<li>${0}</li>", "Emmet list item");
    push_builtin_emmet("a", "<a href=\"${1:#}\">${0}</a>", "Emmet anchor");
    push_builtin_emmet("img", "<img src=\"${1}\" alt=\"${2}\">", "Emmet image");
    push_builtin_emmet("html5", "<!doctype html>\n<html lang=\"${1:en}\">\n<head>\n\t<meta charset=\"${2:UTF-8}\">\n\t<title>${3:Document}</title>\n</head>\n<body>\n\t${0}\n</body>\n</html>", "Emmet HTML5 document");
}

fn register_builtin_themes() {
    let names = ["Abyss", "Kimbie Dark", "Monokai", "Monokai Dimmed", "Quiet Light", "Red", "Solarized Dark", "Solarized Light", "Tomorrow Night Blue"];
    for name in names {
        if g_ext_themes.len >= 128 { break; }
        var te = ext_theme_loader::ExtThemeEntry { .. };
        cpy96(te.ext_id, "kense.builtin-themes");
        cpy96(te.label, name);
        te.ui_theme.append(if name == "Quiet Light" || name == "Solarized Light" { "vs" } else { "vs-dark" });
        g_ext_themes.push(te);
    }
}
fn command_count() -> i64 { return g_ext_commands.len; }
fn command_at(i: i64) -> ExtCommand { return g_ext_commands[i]; }

fn load_associations(dir: const u8[:], folder: const u8[:]) {
    var settings: kense_storage::FileAssociation[>..] = [];
    let _ = kense_storage::load_file_associations(dir, folder, settings);
    file_languages::begin_settings(folder);
    for rule in settings {
        let _ = file_languages::configure(rule.pattern[..], rule.language[..]);
    }
}

// The language name is independent of the limited set of numeric lexer IDs.
// Keep names even when the editor has no highlighter for that language.
fn lookup_lang_by_filename(path: const u8[:]) -> i32 {
    let id = file_languages::lookup(path);
    if id.len == 0 { return -1; }
    let lexer = known_lang_id(id);
    return if lexer < 0 { syntax_lexer::LANG_PLAIN } else { lexer };
}

fn language_label(id: const u8[:]) -> const u8[:] {
    for i in g_languages.len {
        if g_languages[i].id[..] == id && g_languages[i].label.len > 0 { return g_languages[i].label[..]; }
    }
    if id == "javascript" { return "JavaScript"; }
    if id == "typescript" { return "TypeScript"; }
    if id == "python" { return "Python"; }
    if id == "shellscript" { return "Shell Script"; }
    if id == "xml" { return "XML"; }
    if id == "raku" { return "Raku"; }
    if id == "perl" { return "Perl"; }
    if id == "php" { return "PHP"; }
    if id == "ruby" { return "Ruby"; }
    if id == "powershell" { return "PowerShell"; }
    if id == "groovy" { return "Groovy"; }
    if id == "julia" { return "Julia"; }
    if id == "yaml" { return "YAML"; }
    if id == "makefile" { return "Makefile"; }
    return id;
}

fn next_lexer(used: i64) -> i32
    ensures bounded_lexer: result == 0 || (result >= 101 && result <= 199)
    ensures fresh_lexer: !(used >= 0 && used < 99) || result == 101 + used
    ensures exhausted_lexer: (used >= 0 && used < 99) || result == 0
{
    if used < 0 || used >= 99 { return syntax_lexer::LANG_PLAIN; }
    return (101 + used) as! i32;
}

fn register_language(node: json::Node?, id: const u8[:]) {
    if id.len > 256 || !file_languages::valid_text(id) { return; }
    file_languages::register(node, id);
    let pattern, present = json::as_string(json::member(node, "firstLine"));
    if present { let _ = first_line::register(pattern, id); }
    if g_languages.len >= 1024 { return; }
    for i in g_languages.len {
        if g_languages[i].id[..] == id { return; }
    }
    var lang = Language { lexer: known_lang_id(id), .. };
    if lang.lexer < 0 {
        lang.lexer = next_lexer(g_custom_count);
        if lang.lexer != 0 { g_custom_count += 1; }
    }
    lang.id.append(id);
    let names = json::member(node, "aliases");
    if names && names.first {
        let label, ok = json::as_string(names.first);
        if ok && label.len <= 96 && file_languages::valid_text(label) { lang.label.append(label); }
    }
    g_languages.push(lang);
}

fn known_lang_id(name: const u8[:]) -> i32 {
    if name == "plaintext" { return syntax_lexer::LANG_PLAIN; }
    if name == "shellscript" || name == "shell" || name == "makefile" { return syntax_lexer::LANG_SHELL; }
    if name == "dockerfile" { return syntax_lexer::LANG_DOCKERFILE; }
    if name == "diff" { return syntax_lexer::LANG_DIFF; }
    if name == "k" || name == "klang" { return syntax_lexer::LANG_K; }
    if name == "rust" || name == "rs" { return syntax_lexer::LANG_RUST; }
    if name == "typescript" || name == "javascript" || name == "typescriptreact" || name == "javascriptreact" { return syntax_lexer::LANG_TS; }
    if name == "python" || name == "py" { return syntax_lexer::LANG_PYTHON; }
    if name == "go" { return syntax_lexer::LANG_GO; }
    if name == "c" || name == "cpp" { return syntax_lexer::LANG_C; }
    if name == "java" { return syntax_lexer::LANG_JAVA; }
    if name == "html" || name == "xml" || name == "vue" || name == "svelte" { return syntax_lexer::LANG_HTML; }
    if name == "css" || name == "scss" || name == "less" { return syntax_lexer::LANG_CSS; }
    if name == "sql" { return syntax_lexer::LANG_SQL; }
    if name == "yaml" || name == "yml" { return syntax_lexer::LANG_YAML; }
    if name == "toml" { return syntax_lexer::LANG_TOML; }
    if name == "json" || name == "jsonc" { return syntax_lexer::LANG_JSON; }
    if name == "markdown" || name == "md" { return syntax_lexer::LANG_MARKDOWN; }
    for i in g_languages.len {
        if g_languages[i].id[..] == name { return g_languages[i].lexer; }
    }
    return -1;
}

fn join_rel(dir: const u8[:], rel: const u8[:], out: u8[>..]&) {
    out.clear();
    out.append(dir);
    var r = rel;
    if starts_with(r, "./") { r = r[2..r.len]; }
    if r.len > 0 && r[0] != '/' { out.push('/'); }
    out.append(r);
}

// Extract `\b(word1|word2|...)\b` keyword alternation words from TextMate `.tmLanguage.json` regex patterns
fn harvest_tm_words(match_re: const u8[:], dst: u8[>..]&) {
    var i: i64 = 0;
    while i < match_re.len && dst.len < 900 {
        // Look for `(` starting an alternation list
        if match_re[i] == '(' {
            var s = i + 1;
            if s + 1 < match_re.len && match_re[s] == '?' && (match_re[s + 1] == ':' || match_re[s + 1] == '>') {
                s += 2;
            }
            var e = s;
            while e < match_re.len && match_re[e] != ')' { e += 1; }
            if e > s && e < match_re.len {
                let inner = match_re[s..e];
                if find(inner, "|") >= 0 {
                    var wi: i64 = 0;
                    while wi < inner.len && dst.len < 900 {
                        var we = wi;
                        while we < inner.len && inner[we] != '|' { we += 1; }
                        let tok = inner[wi..we];
                        var valid = tok.len >= 2 && tok.len <= 24;
                        for k in tok.len {
                            let c = tok[k];
                            if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '_') {
                                valid = false; break;
                            }
                        }
                        if valid {
                            if dst.len > 0 { dst.push(','); }
                            dst.append(tok);
                        }
                        wi = we + 1;
                    }
                }
            }
            i = e + 1;
            continue;
        }
        i += 1;
    }
}

recursive fn scan_tm_node(node: json::Node?, kw_out: u8[>..]&, ty_out: u8[>..]&, cmt_out: u8&, depth: i32) {
    if !node || depth > 8 { return; }
    let nm_s, okn = json::as_string(json::member(node, "name"));
    let mt_s, okm = json::as_string(json::member(node, "match"));
    let bg_s, okb = json::as_string(json::member(node, "begin"));
    if okn {
        if find(nm_s, "comment.line") >= 0 {
            let src = if okm { mt_s } else if okb { bg_s } else { "" };
            if find(src, "#") >= 0 { cmt_out = '#'; }
            else if find(src, "//") >= 0 { cmt_out = '/'; }
            else if find(src, "--") >= 0 { cmt_out = '-'; }
            else if find(src, ";") >= 0 { cmt_out = ';'; }
        } else if okm && (find(nm_s, "keyword") >= 0 || find(nm_s, "storage") >= 0) {
            harvest_tm_words(mt_s, kw_out);
        } else if okm && (find(nm_s, "entity.name.type") >= 0 || find(nm_s, "support.type") >= 0) {
            harvest_tm_words(mt_s, ty_out);
        }
    }
    let pats = json::member(node, "patterns");
    if pats {
        var c = pats.first;
        while c {
            scan_tm_node(c, kw_out, ty_out, cmt_out, depth + 1);
            c .= c.next;
        }
    }
    let repo = json::member(node, "repository");
    if repo {
        var r = repo.first;
        while r {
            scan_tm_node(r, kw_out, ty_out, cmt_out, depth + 1);
            r .= r.next;
        }
    }
}

fn load_tm_grammar_file(abs_path: const u8[:], lang_id: i32) {
    if !os::file_exists(abs_path) { return; }
    var raw: u8[>..] = [];
    if !os::read_file(abs_path, raw) || raw.len == 0 || raw.len > 2097152 { return; }
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(raw[..], doc, dec);
    if perr.len > 0 || !root { return; }
    var kw: u8[>..] = [];
    var ty: u8[>..] = [];
    var cmt: u8 = 0;
    scan_tm_node(root, kw, ty, cmt, 0);
    if kw.len > 0 || ty.len > 0 || cmt != 0 {
        syntax_lexer::register_dynamic_grammar(lang_id, cmt, kw[..], ty[..]);
    }
}

fn load_snippets_file(abs_path: const u8[:], ext_id: const u8[:], lang_id: i32) {
    if !os::file_exists(abs_path) || g_ext_snippets.len >= 256 { return; }
    var raw: u8[>..] = [];
    if !os::read_file(abs_path, raw) || raw.len == 0 || raw.len > 1048576 { return; }
    var clean: u8[>..] = [];
    ext_theme_loader::strip_jsonc(raw[..], clean);
    var doc: json::Node[>..] = [];
    var dec: u8[>..] = [];
    let root, perr = json::parse(clean[..], doc, dec);
    if perr.len > 0 || !root { return; }
    var c = root.first;
    while c && g_ext_snippets.len < 256 {
        let pfx_n = json::member(c, "prefix");
        var pfx: u8[..48] = "";
        if pfx_n {
            let ps, okp = json::as_string(pfx_n);
            if okp && ps.len <= 48 { cpy48(pfx, ps); }
            else if pfx_n.first {
                let p0, ok0 = json::as_string(pfx_n.first);
                if ok0 && p0.len <= 48 { cpy48(pfx, p0); }
            }
        }
        let body_n = json::member(c, "body");
        var btxt: u8[>..] = [];
        if body_n {
            let bs, okb = json::as_string(body_n);
            if okb {
                btxt.append(bs);
            } else {
                var bc = body_n.first;
                var first_row = true;
                while bc && btxt.len <= 512 {
                    let bl, okbl = json::as_string(bc);
                    if okbl {
                        if !first_row { btxt.push('\n'); }
                        first_row = false;
                        btxt.append(bl);
                    }
                    bc .= bc.next;
                }
            }
        }
        if pfx.len > 0 && btxt.len > 0 && btxt.len <= 512 {
            var sn = ExtSnippet { lang_id: lang_id, .. };
            cpy96(sn.ext_id, ext_id);
            cpy48(sn.prefix, pfx[..]);
            let ds, okd = json::as_string(json::member(c, "description"));
            if okd { cpy128(sn.description, ds); } else { cpy128(sn.description, c.key); }
            cpy512(sn.body, btxt[..]);
            g_ext_snippets.push(sn);
        }
        c .= c.next;
    }
}

// Activate all declarative contributions (`themes`, `languages`, `grammars`, `snippets`, `commands`) from an installed extension directory
fn register_extension_contributions(ext_dir: const u8[:], ext_id: const u8[:], contrib: json::Node?) {
    if !contrib || ext_dir.len == 0 { return; }

    // 1. Themes
    installed_icons::register_themes(ext_dir, contrib);
    let themes = json::member(contrib, "themes");
    if themes {
        var tc = themes.first;
        while tc && g_ext_themes.len < 128 {
            let lbl, okl = json::as_string(json::member(tc, "label"));
            let id_s, oki = json::as_string(json::member(tc, "id"));
            let ui_t, oku = json::as_string(json::member(tc, "uiTheme"));
            let rel_p, okp = json::as_string(json::member(tc, "path"));
            if okp && rel_p.len > 0 {
                var full: u8[>..] = [];
                join_rel(ext_dir, rel_p, full);
                if os::file_exists(full[..]) {
                    var te = ext_theme_loader::ExtThemeEntry { .. };
                    cpy96(te.ext_id, ext_id);
                    cpy96(te.label, if okl && lbl.len > 0 { lbl } else if oki && id_s.len > 0 { id_s } else { ext_id });
                    if oku && ui_t.len > 0 { cpy24(te.ui_theme, ui_t); }
                    cpy512(te.abs_path, full[..]);
                    g_ext_themes.push(te);
                }
            }
            tc .= tc.next;
        }
    }

    // 2. Language contributions are copied before the manifest is released.
    let langs = json::member(contrib, "languages");
    if langs {
        match langs.val {
            Arr => {
                var lc = langs.first;
                while lc {
                    let lid, ok = json::as_string(json::member(lc, "id"));
                    if ok { register_language(lc, lid); }
                    lc .= lc.next;
                }
            },
            _ => {},
        }
    }

    // 3. TextMate `.tmLanguage.json` Grammars
    let grams = json::member(contrib, "grammars");
    if grams {
        var gc = grams.first;
        while gc {
            let glang, okgl = json::as_string(json::member(gc, "language"));
            let gpath, okgp = json::as_string(json::member(gc, "path"));
            if okgp && gpath.len > 0 && ends_with(gpath, ".json") {
                var lid: i32 = if okgl { known_lang_id(glang) } else { -1 };
                if lid < 0 { lid = syntax_lexer::LANG_CUSTOM_BASE; }
                var full: u8[>..] = [];
                join_rel(ext_dir, gpath, full);
                load_tm_grammar_file(full[..], lid);
            }
            gc .= gc.next;
        }
    }

    // 4. Snippets
    let snips = json::member(contrib, "snippets");
    if snips {
        var sc = snips.first;
        while sc {
            let slang, oksl = json::as_string(json::member(sc, "language"));
            let spath, oksp = json::as_string(json::member(sc, "path"));
            if oksp && spath.len > 0 {
                let lid = if oksl { let k = known_lang_id(slang); if k >= 0 { k } else { 0 } } else { 0 };
                var full: u8[>..] = [];
                join_rel(ext_dir, spath, full);
                load_snippets_file(full[..], ext_id, lid);
            }
            sc .= sc.next;
        }
    }

    // 5. Commands
    let cmds = json::member(contrib, "commands");
    if cmds {
        var cc = cmds.first;
        while cc && g_ext_commands.len < 256 {
            let cid, okid = json::as_string(json::member(cc, "command"));
            let ctit, okt = json::as_string(json::member(cc, "title"));
            let ccat, okc = json::as_string(json::member(cc, "category"));
            if okid && cid.len > 0 {
                var ec = ExtCommand { .. };
                cpy96(ec.ext_id, ext_id);
                cpy96(ec.command, cid);
                cpy96(ec.title, if okt && ctit.len > 0 { ctit } else { cid });
                if okc { cpy48(ec.category, ccat); }
                g_ext_commands.push(ec);
            }
            cc .= cc.next;
        }
    }
}
