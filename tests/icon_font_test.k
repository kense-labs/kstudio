// Exercise the same asynchronous provider path as tabs and the Explorer.
// No font is installed on the system and no extension code runs.
import std;
import os;
import json;
import time;
import kgpui;
import kstudio from "..";
import kstudio.src.infrastructure.icon_font;
import kstudio.src.infrastructure.icon_labels;
import kstudio.src.infrastructure.installed_icons;
import kstudio.src.infrastructure.file_icons;
import kstudio.src.infrastructure.ext_registry;
import kstudio.src.infrastructure.open_vsx;
import kstudio.src.infrastructure.stdio_proc;

let INK = kgpui::Color { 27, 39, 75 };

fn settle() {
    let start = time::monotonic_ns();
    while installed_icons::pending() {
        assert(time::monotonic_ns() - start < 10000000000);
        installed_icons::poll();
        if installed_icons::pending() { stdio_proc::sleep_ms(1); }
    }
}

fn ready(id: const u8[:], ink: kgpui::Color) -> const u8[:] {
    let _ = installed_icons::pixels(id, ink);
    settle();
    return installed_icons::pixels(id, ink);
}

fn check_color(data: const u8[:], ink: kgpui::Color, peak: i64) -> i64 {
    assert(data.len == 16384);
    var count: i64 = 0;
    var maximum: i64 = 0;
    for i in 4096 {
        let pos = i * 4;
        if data[pos + 3] == 0 { continue; }
        assert(data[pos] == ink.r && data[pos + 1] == ink.g && data[pos + 2] == ink.b);
        maximum = max(maximum, data[pos + 3]);
        count += 1;
    }
    assert(count > 0 && maximum <= peak && (peak == 255 || maximum == peak));
    return count;
}

fn boundary_checks() {
    assert(icon_font::character("\\E023") == 0xe023 && icon_font::character("\\00e023 ") == 0xe023);
    assert(icon_font::character("好") == 22909 && icon_font::character("😀") == 128512);
    assert(icon_font::character("\\10ffff") == 1114111);
    for invalid in ["", "abc", "\\0", "\\d800", "\\dfff", "\\110000", "\\1234567", "\\zz", "\xff"] {
        assert(icon_font::character(invalid) == 0);
    }
    assert(icon_font::hex_step(9223372036854775807, 1) == -1);
    assert(icon_font::font_fits(4194304, 4194304) && !icon_font::font_fits(4194305, 4194304));
    assert(!icon_font::font_fits(1, 9223372036854775807) && !icon_font::valid_span(1, 0, 1));
    assert(icon_font::size_or(401, 125) == 125 && icon_font::size_or(25, 150) == 25);
    assert(installed_icons::glyph_asset(4, 4, 4, 3, 3) && !installed_icons::glyph_asset(4, 4, 4, 2, 3));
    assert(!installed_icons::glyph_asset(0, 1, 1, 0, 0) && !installed_icons::glyph_asset(2, 2, 1, 0, 0));
    assert(!icon_font::live_glyph(1, 2, 0, 1) && !icon_font::live_glyph(1, 1, 1, 1));
    for c in 256 {
        for a in 256 { assert(icon_font::alpha(c, a) == (c * a + 127) / 255); }
    }
    write_stdout("PASS literal and escaped Unicode, source bounds, generation, indexing and all 65536 opacity pairs\n");
}

fn manifest_labels(root: const u8[:]) {
    let ext = str(root, "/labels");
    assert(os::make_dir_all(ext));
    let file = str(ext, "/package.nls.json");
    let message = "{\"a\":\"图标\",\"b\":\"Second\",\"bad\":\"line\\nbreak\"}";
    let manifest = str("{\"iconThemes\":[{\"id\":\"first\",\"label\":\"%a%\",\"path\":\"a.json\"},",
                       "{\"id\":\"second\",\"label\":\"%b%\",\"path\":\"b.json\"},",
                       "{\"id\":\"unknown\",\"label\":\"%absent%\",\"path\":\"c.json\"},",
                       "{\"id\":\"invalid\",\"label\":\"%bad%\",\"path\":\"d.json\"}]}");
    var nodes: json::Node[>..] = [];
    var data: u8[>..] = [];
    let contrib, err = json::parse(manifest, nodes, data);
    assert(contrib && err.len == 0);
    for pass in 4 {
        if pass == 1 { assert(os::write_file_atomic(file, str("\xef\xbb\xbf", message))); }
        if pass == 2 { assert(os::write_file_atomic(file, "{broken")); }
        if pass == 3 {
            let other = str(root, "/outside.json");
            assert(os::delete_file(file) && os::write_file_atomic(other, message) && symlink(other, file));
        }
        installed_icons::register_themes(ext, contrib);
        assert(installed_icons::theme_count() == 4);
        assert(installed_icons::theme_label(0) == (if pass == 1 { "图标" } else { "first" }));
        assert(installed_icons::theme_label(1) == (if pass == 1 { "Second" } else { "second" }));
        assert(installed_icons::theme_label(2) == "unknown" && installed_icons::theme_label(3) == "invalid");
        installed_icons::clear_all();
    }
    write_stdout("PASS localized labels, missing keys, malformed, control characters and linked catalogs\n");
}

fn synthetic(root: const u8[:]) {
    let ext = str(root, "/fonts");
    assert(os::make_dir_all(str(ext, "/dist")));
    assert(os::write_file_atomic(str(ext, "/regular.ttf"), icon_labels::FONT_LATIN_REGULAR));
    assert(os::write_file_atomic(str(ext, "/bold.ttf"), icon_labels::FONT_LATIN_BOLD));
    assert(os::write_file_atomic(str(root, "/outside.ttf"), icon_labels::FONT_LATIN_REGULAR));
    assert(symlink(str(root, "/outside.ttf"), str(ext, "/link.ttf")));
    assert(os::write_file_atomic(str(ext, "/bad.woff"), "wOFFbad"));
    assert(os::write_file_atomic(str(ext, "/art.svg"), "<svg viewBox='0 0 64 64'><rect width='64' height='64' fill='red'/></svg>"));
    let fonts = str("\"fonts\":[{\"id\":\"base\",\"src\":[{\"path\":\"../bad.woff\"},{\"path\":\"../regular.ttf\",\"format\":\"truetype\"}],\"size\":\"100%\"},",
                    "{\"id\":\"strong\",\"src\":[{\"path\":\"../bold.ttf\"}],\"size\":\"100%\"},",
                    "{\"id\":\"escape\",\"src\":[{\"path\":\"../../outside.ttf\"}]},",
                    "{\"id\":\"link\",\"src\":[{\"path\":\"../link.ttf\"}]}],");
    let defs = str("\"iconDefinitions\":{\"ignore\":null,\"plain\":{\"fontCharacter\":\"O\"},",
                   "\"small\":{\"fontCharacter\":\"\\\\004f\",\"fontSize\":\"50%\"},",
                   "\"strong\":{\"fontCharacter\":\"O\",\"fontId\":\"strong\",\"fontColor\":\"#c4171880\"},",
                   "\"unsafe\":{\"fontCharacter\":\"O\",\"fontId\":\"escape\"},",
                   "\"symlink\":{\"fontCharacter\":\"O\",\"fontId\":\"link\"},",
                   "\"unknown\":{\"fontCharacter\":\"O\",\"fontId\":\"absent\"},",
                   "\"missing\":{\"fontCharacter\":\"\\\\10ffff\"},\"broken\":{\"fontCharacter\":\"\\\\d800\"},",
                   "\"clear\":{\"fontCharacter\":\"O\",\"fontColor\":\"#fff0\"},",
                   "\"both\":{\"iconPath\":\"../art.svg\",\"fontCharacter\":\"O\",\"fontColor\":\"#333\"}}");
    let theme = str("{", fonts, defs, ",\"usesCurrentColor\":true,\"file\":\"plain\",\"folder\":\"strong\"}");
    assert(os::write_file_atomic(str(ext, "/dist/theme.json"), theme));
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let contrib, err = json::parse("{\"iconThemes\":[{\"id\":\"glyph\",\"path\":\"./dist/theme.json\"}]}", doc, decoded);
    assert(contrib && err.len == 0);
    installed_icons::register_themes(ext, contrib);
    installed_icons::select_theme("glyph");
    settle();
    assert(installed_icons::active() && installed_icons::cached_count() == 0);
    let plain = check_color(ready("plain", INK), INK, 255);
    let other = kgpui::Color { 99, 8, 7 };
    assert(check_color(ready("plain", other), other, 255) == plain && installed_icons::cached_count() == 1);
    assert(check_color(ready("small", INK), INK, 255) < plain);
    let strong = check_color(ready("strong", INK), kgpui::Color { 196, 23, 24 }, 128);
    assert(strong > plain);
    assert(check_color(ready("both", INK), INK, 255) == 4096);
    let invalid = ["unsafe", "symlink", "unknown", "missing", "broken", "clear"];
    for i in invalid.len {
        assert(ready(invalid[i], INK).len == 0 && !installed_icons::pending());
    }
    assert(installed_icons::cached_count() == 4);
    // A second selection under the same ID must not reuse the previous font.
    installed_icons::clear_all();
    assert(os::delete_file(str(ext, "/regular.ttf")));
    installed_icons::register_themes(ext, contrib);
    installed_icons::select_theme("glyph");
    settle();
    assert(installed_icons::active() && ready("plain", INK).len == 0);
    assert(check_color(ready("strong", other), kgpui::Color { 196, 23, 24 }, 128) == strong);
    assert(ready("both", other).len == 16384);
    installed_icons::clear_all();
    write_stdout("PASS mixed theme, two faces, scale, source fallback, opacity, path confinement and same-ID reload\n");
}

struct Expected {
    id: u8[..256] = "",
    ink: kgpui::Color,
}

fn own_id(id: const u8[:]) -> u8[..256] {
    var out: u8[..256] = "";
    out.append(id);
    return out;
}

fn real_theme(ws: const u8[:], vsix: const u8[:], id: const u8[:], expected: i64) {
    var dir: u8[>..] = [];
    var error: u8[>..] = [];
    let ok = open_vsx::install_local_vsix(vsix, dir, error);
    if !ok { print("Install failed ", error[..], "\n"); }
    assert(ok);
    var exts: ext_registry::ExtManifest[>..] = [];
    ext_registry::discover_all(ws, exts, true);
    assert(installed_icons::theme_count() == 1 && installed_icons::theme_id(0) == id);
    let label = if id == "vs-seti" { "Seti (Visual Studio Code)" } else { "Seti folder" };
    assert(installed_icons::theme_label(0) == label);
    installed_icons::select_theme(id);
    settle();
    assert(installed_icons::active() && installed_icons::cached_count() == 0);
    var raw: u8[>..] = [];
    assert(os::read_file(str(dir[..], "/icons/vs-seti-icon-theme.json"), raw));
    var doc: json::Node[>..] = [];
    var decoded: u8[>..] = [];
    let root, err = json::parse(raw[..], doc, decoded);
    assert(root && err.len == 0);
    let defs = json::member(root, "iconDefinitions");
    assert(defs);
    var node = defs.first;
    var entries: Expected[>..] = [];
    while node {
        if json::member(node, "fontCharacter") {
            let value, colored = json::as_string(json::member(node, "fontColor"));
            let ink, valid = kgpui::parse_rgba(value);
            assert(!colored || valid);
            entries.push(Expected { id: own_id(node.key), ink: if colored { ink.ink } else { INK } });
        }
        node .= node.next;
    }
    let count = entries.len;
    for i in count {
        let pixels = ready(entries[i].id[..], INK);
        if pixels.len == 0 { print("Missing glyph ", entries[i].id[..], "\n"); }
        let _ = check_color(pixels, entries[i].ink, 255);
    }
    assert(count == expected && installed_icons::cached_count() == expected);
    // Keep the Rust v0.3.32 Seti reference cases as independent checks.
    let files = ["README.md", "app.js", "app.test.js", "lib.rs", "karma.conf.js", "sample.unknown",
                 "notes.txt", "package.json", "main.ts", "main.spec.ts", "tsconfig.json",
                 ".gitignore", "src/Main.SWIFT", "main.rb", "index.php", "View.cs", "data.jsonl",
                 "script.lua", "style.less", "setup.ps1", "module.fs", "test.clj", "lib.coffee",
                 "demo.jl", "kern.cu", "view.hbs", "test.groovy", "page.pug", "COMMIT_EDITMSG",
                 "view.mm", ".zshrc", "app.razor", "main.dart", "doc.tex", "build.mk", "lib.pyi",
                 "lib.cxx", "Containerfile", "docker-compose.yml", "compose.dev.yaml", "Gemfile",
                 "install.bat", "script.pl", "config.properties"];
    let keys = ["_info", "_javascript", "_javascript_1", "_rust", "_karma", "_default",
                "_default", "_json", "_typescript", "_typescript_1", "_tsconfig",
                "_git", "_swift", "_ruby", "_php", "_c-sharp", "_json",
                "_lua", "_less", "_powershell", "_f-sharp", "_clojure", "_coffee",
                "_julia", "_cu", "_mustache", "_grails", "_pug", "_git",
                "_cpp_2", "_shell", "_html", "_dart", "_tex", "_makefile", "_python",
                "_cpp", "_docker", "_docker_3", "_docker_3", "_ruby",
                "_windows", "_perl", "_config"];
    assert(files.len == keys.len);
    let _ = check_color(ready("_default", INK), kgpui::Color { 212, 215, 214 }, 255);
    let _ = check_color(ready("_json", INK), kgpui::Color { 203, 203, 65 }, 255);
    let _ = check_color(ready("_info_light", INK), kgpui::Color { 73, 139, 167 }, 255);
    let mixed = id == "vs-seti-folder";
    for appearance in 2 {
        let light = appearance == 1;
        for i in files.len {
            let selected = own_id(file_icons::custom_file_id(files[i], light));
            let wanted = str(keys[i], if light { "_light" } else { "" });
            if selected != wanted { print(files[i], " got ", selected, " expected ", wanted, "\n"); }
            assert(selected == wanted && ready(selected, INK).len == 16384);
        }
        let js = installed_icons::pixels(file_icons::custom_file_id("app.js", light), INK);
        let test = installed_icons::pixels(file_icons::custom_file_id("app.test.js", light), INK);
        assert(js != test);
        for p in 4096 { assert(js[p * 4 + 3] == test[p * 4 + 3]); }
        assert(file_icons::custom_file_id("todo.md", light) == "_todo");
        let fg = kgpui::Color { 154, 187, 16 };
        let _ = check_color(ready("_todo", fg), fg, 255);
        let closed = own_id(file_icons::custom_folder_id("src", false, light));
        let opened = own_id(file_icons::custom_folder_id("src", true, light));
        if mixed {
            assert(closed == (if light { "_folder_light" } else { "_folder_dark" }) && opened == "_folder_open");
            assert(ready(closed, INK).len == 16384 && ready(opened, INK).len == 16384);
            assert(installed_icons::pixels(closed, INK) != installed_icons::pixels(opened, INK));
        } else { assert(closed.len == 0 && opened.len == 0); }
    }
    let key = if mixed { "l-igh-t.vscode-theme-seti-folder" } else { "vscode.vscode-theme-seti" };
    assert(ext_registry::uninstall_extension(key, ws, exts));
    assert(!installed_icons::active() && installed_icons::theme_count() == 0 && installed_icons::cached_count() == 0);
    print("PASS ", id, " installed, ", count, " glyph definitions visible with expected colors, dark/light selection, folders and uninstall\n");
}

fn main() {
    defer installed_icons::shutdown();
    boundary_checks();
    var base: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-font-", base));
    defer { let _ = os::remove_dir_all(base[..]); };
    let home = str(base[..], "/kstudio");
    assert(setenv("KSTUDIO_HOME_OVERRIDE", home) && setenv("KSTUDIO_DATA_DIR", home));
    manifest_labels(base[..]);
    synthetic(base[..]);
    let argv = args();
    if argv.len == 4 {
        let expected, ok = parse_int(argv[3]);
        assert(ok && expected > 0);
        real_theme(str(base[..], "/workspace"), argv[1], argv[2], expected);
    }
}
