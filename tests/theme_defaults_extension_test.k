import std;
import os;
import kstudio from "..";
import kstudio.src.domain.syntax_lexer;
import kstudio.src.infrastructure.ext_theme_loader;
import kstudio.src.interfaces.theme;

fn main() {
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-theme-ext-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let path = str(dir[..], "/theme.json");
    let raw = "{\n// JSONC comment\n\"name\":\"Theme Test\",\n\"type\":\"dark\",\n\"colors\":{\"editor.background\":\"#282A36\",\"editor.foreground\":\"#F8F8F2\",},\n\"tokenColors\":[{\"scope\":\"keyword\",\"settings\":{\"foreground\":\"#FF79C6\"}},],\n}";
    assert(os::write_file_atomic(path, raw));
    var entry = ext_theme_loader::ExtThemeEntry { .. };
    entry.ext_id.append("kstudio.theme");
    entry.label.append("Theme Test");
    entry.ui_theme.append("vs-dark");
    entry.abs_path.append(path);
    var loaded = ext_theme_loader::LoadedColorTheme { .. };
    assert(ext_theme_loader::load_color_theme(entry, loaded));
    assert(loaded.valid && loaded.is_dark);
    assert(loaded.editor_bg == 0x282A36 && loaded.editor_fg == 0xF8F8F2);
    assert(loaded.tok_keyword == 0xFF79C6);
    kense_theme::set_custom_theme(loaded);
    assert(kense_theme::has_custom_theme());
    let col, ok = kense_theme::custom_token_color(syntax_lexer::TOK_KEYWORD);
    assert(ok && col.a > 0.9);
    kense_theme::clear_custom_theme();
    assert(!kense_theme::has_custom_theme());
    print("PASS theme extension JSONC loading palette and token scope mapping\n");
}
