import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.extension_recommendations;

fn main() {
    var ids: u8[..128][>..] = [];
    let raw = "{\"recommendations\":[\"kense.language\",\"kense.language\",\"bad id\",\"acme.tools\",\"acme.tools\"]}";
    assert(extension_recommendations::parse(raw, ids) == 2);
    assert(ids[0][..] == "kense.language" && ids[1][..] == "acme.tools");
    var dir: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-recommendations-", dir));
    defer { let _ = os::remove_dir_all(dir[..]); };
    let path = str(dir[..], "/extensions.json");
    assert(os::write_file_atomic(path, "{\"recommendations\":[\"one.two\"]}"));
    ids.clear();
    assert(extension_recommendations::load(path, ids) && ids.len == 1 && ids[0][..] == "one.two");
    print("PASS pure K extension recommendations parse, validate, deduplicate and load workspace file\n");
}
