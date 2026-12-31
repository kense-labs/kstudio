import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.ext_registry;

fn main() {
    var home: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-ext-registry-", home));
    defer { let _ = os::remove_dir_all(home[..]); };
    assert(setenv("KSTUDIO_HOME_OVERRIDE", home[..]));
    var ext_dir: u8[>..] = [];
    ext_dir.append(home[..]); ext_dir.append("/sample");
    assert(os::make_dir_all(ext_dir[..]));
    var manifest: u8[>..] = [];
    manifest.append("{\"publisher\":\"kense\",\"name\":\"sample\",\"displayName\":\"Sample Extension\",\"version\":\"1.2.3\",\"description\":\"local probe\",\"contributes\":{\"languages\":[{\"id\":\"k\"}],\"commands\":[{\"command\":\"sample.run\"}],\"grammars\":[{\"language\":\"k\",\"keywords\":\"probe\",\"types\":\"Sample\",\"lineComment\":\"#\"}]}}\n");
    var manifest_path: u8[>..] = [];
    manifest_path.append(ext_dir[..]); manifest_path.append("/package.json");
    assert(os::write_file_atomic(manifest_path[..], manifest[..]));
    var disabled: u8[..96][>..] = [];
    var out = ext_registry::ExtManifest { .. };
    assert(ext_registry::parse_ext_dir(ext_dir[..], disabled, out, false));
    assert(out.id[..] == "kense.sample" && out.display_name[..] == "Sample Extension");
    assert(out.version[..] == "1.2.3" && out.contrib_langs == 2 && out.contrib_cmds == 1);
    assert(out.enabled && out.readme.len > 0);
    var blocked_manifest: u8[>..] = [];
    blocked_manifest.append("{\"publisher\":\"kense\",\"name\":\"code\",\"main\":\"./extension.js\"}\n");
    assert(os::write_file_atomic(manifest_path[..], blocked_manifest[..]));
    var rejected = ext_registry::ExtManifest { .. };
    assert(!ext_registry::parse_ext_dir(ext_dir[..], disabled, rejected, false, false, true));
    write_stdout("PASS pure K extension registry manifest discovery, contributions and project-code rejection\n");
}
