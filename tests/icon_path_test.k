import std;
import kstudio from "..";
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.file_icons;
import kstudio.src.interfaces.icon_path;

fn main() {
    // When the user opens .config directly, the first tree level and the
    // tab label both omit the parent that selects the GraphQL artwork.
    var file = kense_workspace::FileEntry {
        full_path: "/repo/.config/graphqlrc.json",
        rel_path: "graphqlrc.json", name: "graphqlrc.json", ..
    };
    let tree = icon_path::entry(file);
    let tab = icon_path::select(file.full_path[..], "", file.name[..]);
    assert(tree == "/repo/.config/graphqlrc.json" && tab == tree);
    assert(file_icons::file_id(tree, false) == "graphql");
    assert(file_icons::file_id(file.name[..], false) == "json");

    let folder = kense_workspace::FileEntry {
        full_path: "/repo/.github/workflows",
        rel_path: "workflows", name: "workflows", is_dir: true, ..
    };
    assert(file_icons::folder_id(icon_path::entry(folder), true, false) == "folder-gh-workflows-open");
    assert(file_icons::folder_id(icon_path::entry(folder), false, false) == "folder-gh-workflows");

    file.full_path.clear();
    file.rel_path.clear();
    file.rel_path.append(".config/graphqlrc.json");
    assert(icon_path::entry(file) == ".config/graphqlrc.json");
    file.rel_path.clear();
    assert(icon_path::entry(file) == "graphqlrc.json");
    assert(icon_path::select("", "", "未命名.k") == "未命名.k");
    assert(icon_path::select("", "", "") == "");
    print("PASS parent-sensitive file and folder icons, workspace root, relative and untitled paths");
}
