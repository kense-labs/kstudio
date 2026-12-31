import std;
import os;
import kstudio from "..";
import kstudio.src.domain.workspace_policy;
import kstudio.src.infrastructure.storage;

fn main() {
    for flags in 8 {
        let a = (flags & 1) != 0;
        let b = (flags & 2) != 0;
        let c = (flags & 4) != 0;
        assert(workspace_policy::show_trust_banner(a,b,c) == (flags == 1));
        assert(workspace_policy::banner_action_allowed(a,b,c) == (flags == 5));
    }
    var root: u8[>..] = [];
    assert(os::create_temp_dir("ks-banner-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    let other = str(root[..], "/child");
    assert(os::make_dir_all(other));
    assert(!kense_storage::set_banner_dismissed("", true));
    assert(kense_storage::set_banner_dismissed(root[..], true));
    assert(kense_storage::trust_banner_dismissed(str(root[..], "/.")));
    assert(!kense_storage::trust_banner_dismissed(other));
    assert(!kense_storage::is_workspace_trusted(root[..]));
    assert(kense_storage::set_workspace_trusted(root[..], true));
    assert(kense_storage::set_banner_dismissed(root[..], false));
    assert(kense_storage::is_workspace_trusted(root[..]));
    assert(kense_storage::set_workspace_trusted(root[..], false));
    var canonical: u8[>..] = [];
    var marker: u8[>..] = [];
    assert(kense_storage::workspace_grant(root[..], canonical, marker, true));
    marker.append(".dismissed");
    assert(os::write_file_atomic(marker[..], other));
    assert(!kense_storage::trust_banner_dismissed(root[..]));
    assert(!kense_storage::set_banner_dismissed(root[..], true));
    assert(!kense_storage::is_workspace_trusted(root[..]));
    print("PASS canonical folder isolation, grant independence and mismatched preference");
    print("PASS all visibility and action combinations");
}
