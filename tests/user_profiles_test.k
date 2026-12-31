import std;
import os;
import kstudio from "..";
import kstudio.src.domain.profile_policy;
import kstudio.src.infrastructure.user_profiles;

fn main() {
    assert(profile_policy::valid_name("项目 A") && !profile_policy::valid_name("Default"));
    assert(!profile_policy::valid_name("a/b") && !profile_policy::valid_name("foo\nbar"));
    assert(!profile_policy::slot_valid("../../1234567890") && profile_policy::slot_valid("0123456789abcdef"));
    assert(profile_policy::can_create(31, 80, false) && !profile_policy::can_create(32, 1, false));
    assert(!profile_policy::can_create(0, 81, false) && !profile_policy::can_create(0, 2, true));
    assert(profile_policy::path_fits(230, true) && !profile_policy::path_fits(231, true));
    assert(profile_policy::path_fits(256, false) && !profile_policy::path_fits(257, false));
    for flags in 16 {
        assert(profile_policy::can_switch((flags & 1) != 0, (flags & 2) != 0, (flags & 4) != 0, (flags & 8) != 0) == (flags == 3));
    }
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-profiles-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    assert(setenv("KSTUDIO_DATA_DIR", root[..]));
    var active = user_profiles::Profile { .. };
    var saved = user_profiles::Profile { .. };
    var path: u8[>..] = [];
    assert(user_profiles::begin_session(active) && active.id.len == 0);
    assert(user_profiles::write_name(root[..], "", "Work", saved));
    let id = saved.id;
    assert(!user_profiles::write_name(root[..], "", "work", saved));
    assert(!user_profiles::choose(root[..], "../"));
    assert(user_profiles::choose(root[..], id[..]));
    assert(user_profiles::session_dir(path) && path[..] == root[..]);
    assert(user_profiles::begin_session(active) && active.name[..] == "Work");
    assert(user_profiles::session_dir(path) && path[..] == str(root[..], "/profiles/", id[..]));
    assert(user_profiles::write_name(root[..], id[..], "个人", saved) && saved.id[..] == id[..]);
    assert(user_profiles::write_name(root[..], "", "Alpha", saved));
    var all: user_profiles::Profile[>..] = [];
    assert(user_profiles::enumerate(root[..], all) && all.len == 3 && all[1].name[..] == "Alpha");
    assert(os::write_file_atomic(str(root[..], "/profiles/current"), "../../bad"));
    assert(!user_profiles::begin_session(active) && active.id.len == 0);
    assert(user_profiles::choose(root[..], ""));
    assert(user_profiles::begin_session(active) && active.id.len == 0);
    assert(symlink(root[..], str(root[..], "/profiles/eeeeeeeeeeeeeeee")));
    assert(!user_profiles::choose(root[..], "eeeeeeeeeeeeeeee"));
    print("PASS default, create, duplicate, rename, sorted discovery, pinned session, corrupt marker and symlink");
    print("PASS profile identity, path bounds and all switch guards");
}
