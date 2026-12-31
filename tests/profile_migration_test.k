import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.profile_migration;

fn read(path: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    assert(os::read_file(path, out));
    return out;
}

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-profile-migration-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let source = str(root[..], "/rust");
    let target = str(root[..], "/kstudio");
    assert(os::make_dir_all(source));
    assert(os::write_file_atomic(str(source, "/desktop.json"), "{\"version\":1,\"editor_font_size\":15}\n"));
    assert(os::write_file_atomic(str(source, "/keybindings.json"), "[{\"key\":\"cmd+p\",\"command\":\"workbench.quickOpen\"}]\n"));

    var report = profile_migration::MigrationReport { .. };
    assert(profile_migration::migrate_profile(source[..], target[..], report));
    assert(report.ok && report.copied == 2 && report.skipped == 0 && report.rejected == 0);
    assert(read(str(target, "/desktop.json"))[..] == "{\"version\":1,\"editor_font_size\":15}\n");
    assert(read(str(target, "/keybindings.json"))[..] == "[{\"key\":\"cmd+p\",\"command\":\"workbench.quickOpen\"}]\n");
    assert(os::file_exists(str(target, "/migration-report.json")));

    assert(os::write_file_atomic(str(target, "/desktop.json"), "{\"version\":1,\"editor_font_size\":99}\n"));
    var second = profile_migration::MigrationReport { .. };
    assert(profile_migration::migrate_profile(source[..], target[..], second));
    assert(second.copied == 0 && second.skipped == 2 && read(str(target, "/desktop.json"))[..] == "{\"version\":1,\"editor_font_size\":99}\n");

    assert(os::write_file_atomic(str(root, "/bad.json"), "{broken"));
    var bad = profile_migration::MigrationReport { .. };
    assert(!profile_migration::migrate_profile(str(root[..], "/bad.json")[..], str(root[..], "/other")[..], bad));
    write_stdout("PASS one-way Rust config import, target preservation, report and rejection\n");
}
