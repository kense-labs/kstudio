import std;
import kstudio from "..";
import kstudio.src.infrastructure.ext_theme_loader;
import kstudio.src.infrastructure.ext_declarative;

fn main() {
    ext_declarative::clear_all_contributions();
    ext_declarative::register_builtin_themes();
    assert(ext_declarative::theme_count() == 9);
    for i in ext_declarative::theme_count() {
        let entry = ext_declarative::theme_at(i);
        var loaded = ext_theme_loader::LoadedColorTheme { .. };
        assert(ext_theme_loader::load_color_theme(entry, loaded));
        assert(loaded.valid && loaded.label.len > 0 && loaded.editor_bg >= 0 && loaded.editor_fg >= 0);
    }
    print("PASS nine built-in color themes register and load pure-K palettes\n");
}
