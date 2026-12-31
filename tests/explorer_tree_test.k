// Exercise the production Explorer adapter against isolated directories on disk.
import std;
import os;
import kstudio from "..";
import kstudio.src.domain.workspace;
import kstudio.src.infrastructure.local_fs;

const FILE_COUNT: i64 = 2101;

fn locate(entries: const kense_workspace::FileEntry[:], rel: const u8[:]) -> i64 {
    var found: i64 = -1;
    for i in entries.len {
        if entries[i].rel_path[..] == rel {
            assert(found == -1);
            found = i;
        }
    }
    return found;
}

fn expect_entry(entries: const kense_workspace::FileEntry[:], rel: const u8[:], depth: i32, dir: bool) -> i64 {
    let idx = locate(entries, rel);
    assert(idx >= 0 && entries[idx].depth == depth && entries[idx].is_dir == dir);
    return idx;
}

fn expand(entries: kense_workspace::FileEntry[>..]&, rel: const u8[:]) {
    let idx = locate(entries[..], rel);
    assert(idx >= 0 && entries[idx].is_dir);
    let _ = local_fs::expand_dir_children(entries, idx);
    assert(entries[idx].expanded);
    // Repeated clicks and reopening a cached subtree must not insert a second copy.
    let count = entries.len;
    let _ = local_fs::expand_dir_children(entries, idx);
    assert(entries.len == count && entries[idx].expanded);
}

fn check_roots(entries: const kense_workspace::FileEntry[:]) {
    let big = expect_entry(entries, ".cache-tests", 0, true);
    let src = expect_entry(entries, "src", 0, true);
    let tools = expect_entry(entries, "tools", 0, true);
    let main_file = expect_entry(entries, "main.k", 0, false);
    assert(big < src && src < tools && tools < main_file);
    assert(locate(entries, "ignored") < 0 && locate(entries, "ignored.tmp") < 0);
    assert(locate(entries, "node_modules") < 0 && locate(entries, "build") < 0);
}

fn check_large_listing(entries: const kense_workspace::FileEntry[:], as_root: bool) {
    let first = if as_root { 0 } else { expect_entry(entries, ".cache-tests", 0, true) + 1 };
    let prefix = if as_root { "" } else { ".cache-tests/" };
    let depth: i32 = if as_root { 0 } else { 1 };
    assert(first + FILE_COUNT <= entries.len);
    // Fixed-width names make sorted order a linear check for truncation, gaps and duplicates.
    for i in FILE_COUNT {
        let row = entries[first + i];
        assert(!row.is_dir && row.depth == depth);
        assert(row.rel_path[..] == str(prefix, "item-", 10000 + i, ".k"));
    }
    if as_root { assert(entries.len == FILE_COUNT); }
    else { assert(entries[first - 1].expanded && first + FILE_COUNT == locate(entries, "src")); }
}

fn check_siblings(entries: const kense_workspace::FileEntry[:]) {
    check_roots(entries);
    assert(entries[locate(entries, "src")].expanded && entries[locate(entries, "tools")].expanded);
    let _ = expect_entry(entries, "tools/peer.k", 1, false);
    let _ = expect_entry(entries, "src/stay.k", 1, false);
    let _ = expect_entry(entries, "src/inner", 1, true);
    assert(locate(entries, "src/hidden.tmp") < 0);
}

fn expand_deep(entries: kense_workspace::FileEntry[>..]&) {
    expand(entries, "src");
    expand(entries, "src/inner");
    expand(entries, "src/inner/deeper");
}

fn check_deep(entries: const kense_workspace::FileEntry[:], leaf: const u8[:]) {
    let src = expect_entry(entries, "src", 0, true);
    let inner = expect_entry(entries, "src/inner", 1, true);
    let deeper = expect_entry(entries, "src/inner/deeper", 2, true);
    let file = expect_entry(entries, str("src/inner/deeper/", leaf), 3, false);
    assert(entries[src].expanded && entries[inner].expanded && entries[deeper].expanded);
    assert(src < inner && inner < deeper && deeper < file);
}

// Optionally compare an existing workspace with a second, read-only enumeration.
fn check_live_root(root: const u8[:]) {
    var entries: kense_workspace::FileEntry[>..] = [];
    assert(local_fs::load_workspace_tree(root, entries));
    var names: u8[>..] = [];
    assert(os::list_dir(root, names));
    var count: i64 = 0;
    var pos: i64 = 0;
    while pos < names.len {
        var end = pos;
        while end < names.len && names[end] != '\n' { end += 1; }
        let name = names[pos..end];
        if !local_fs::is_ignored_name(name) {
            let idx = locate(entries[..], name);
            assert(idx >= 0 && entries[idx].name[..] == name && entries[idx].depth == 0);
            assert(!entries[idx].expanded && entries[idx].is_dir == (stat_kind(entries[idx].full_path[..], false) == 2));
            count += 1;
        }
        pos = end + 1;
    }
    assert(count > 0 && count == entries.len);
    print("PASS live root matches all ", count, " unfiltered entries without descending into children\n");
}

fn main() {
    let argv = args();
    if argv.len == 2 { check_live_root(argv[1]); }
    var tmp: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-tree-", tmp));
    defer { let _ = os::remove_dir_all(tmp[..]); };
    let root = str(tmp[..], "/one");
    let big = str(root, "/.cache-tests");
    assert(os::make_dir_all(big));
    assert(os::make_dir_all(str(root, "/src/inner/deeper")));
    assert(os::make_dir_all(str(root, "/tools")));
    assert(symlink(root, str(root, "/tools/back")));
    assert(os::make_dir_all(str(root, "/ignored")));
    assert(os::make_dir_all(str(root, "/node_modules")));
    assert(os::make_dir_all(str(root, "/build")));
    assert(os::write_file(str(root, "/.gitignore"), "*.tmp\nignored/\n"));
    assert(os::write_file(str(root, "/ignored.tmp"), ""));
    assert(os::write_file(str(root, "/src/hidden.tmp"), ""));
    assert(os::write_file(str(root, "/src/stay.k"), ""));
    assert(os::write_file(str(root, "/tools/peer.k"), ""));
    let old_file = str(root, "/src/inner/deeper/old.k");
    assert(os::write_file(old_file, ""));
    assert(os::write_file(str(root, "/main.k"), "fn main() {}\n"));
    for i in FILE_COUNT {
        assert(os::write_file(str(big, "/item-", 10000 + i, ".k"), ""));
    }
    var entries: kense_workspace::FileEntry[>..] = [];
    assert(local_fs::load_workspace_tree(root, entries));
    check_roots(entries[..]);
    let src_idx = locate(entries[..], "src");
    assert(src_idx >= 0);
    assert(local_fs::expand_dir_children(entries, src_idx, 2));
    assert(locate(entries[..], "src/stay.k") >= 0 && locate(entries[..], "src/inner") >= 0);
    assert(locate(entries[..], "src/hidden.tmp") < 0);
    write_stdout("PASS ignored files do not consume the quick-open prefetch budget\n");
    expand(entries, "tools");
    let link = expect_entry(entries[..], "tools/back", 1, false);
    assert(!local_fs::expand_dir_children(entries, link));
    expand_deep(entries);
    expand(entries, ".cache-tests");
    check_large_listing(entries[..], false);
    check_siblings(entries[..]);
    check_deep(entries[..], "old.k");
    write_stdout("PASS 2101 direct children of the first dot directory preserve later roots and siblings\n");

    assert(os::delete_file(old_file));
    assert(os::write_file(str(root, "/src/inner/deeper/new.k"), ""));
    assert(local_fs::load_workspace_tree(root, entries));
    check_large_listing(entries[..], false);
    check_siblings(entries[..]);
    check_deep(entries[..], "new.k");
    assert(locate(entries[..], "src/inner/deeper/old.k") == -1);
    let deep_idx = locate(entries[..], "src/inner/deeper");
    assert(deep_idx >= 0);
    entries[deep_idx].expanded = false;
    assert(os::write_file(str(root, "/src/inner/deeper/external.k"), ""));
    expand(entries, "src/inner/deeper");
    assert(locate(entries[..], "src/inner/deeper/external.k") >= 0);
    assert(os::delete_file(str(root, "/src/inner/deeper/external.k")));
    entries[deep_idx].expanded = false;
    expand(entries, "src/inner/deeper");
    assert(locate(entries[..], "src/inner/deeper/external.k") < 0);
    check_large_listing(entries[..], false);
    check_siblings(entries[..]);
    write_stdout("PASS reopening a cached nested directory sees external additions and removals immediately\n");
    let cache = locate(entries[..], ".cache-tests");
    let inner = locate(entries[..], "src/inner");
    entries[cache].expanded = false;
    entries[inner].expanded = false;
    assert(local_fs::load_workspace_tree(root, entries));
    check_siblings(entries[..]);
    let collapsed_cache = locate(entries[..], ".cache-tests");
    let collapsed_inner = locate(entries[..], "src/inner");
    assert(!entries[collapsed_cache].expanded && !entries[collapsed_inner].expanded);
    expand(entries, ".cache-tests");
    expand_deep(entries);
    check_deep(entries[..], "new.k");
    check_large_listing(entries[..], false);
    check_siblings(entries[..]);
    write_stdout("PASS refresh, collapse and repeated expansion preserve siblings and nested paths without duplicates\n");

    // Compare with a fresh load so either an eager or collapsed initial policy is valid.
    let other = str(tmp[..], "/two");
    assert(os::make_dir_all(str(other, "/src/inner/deeper")));
    assert(os::write_file(str(other, "/src/inner/deeper/other.k"), ""));
    assert(os::write_file(str(other, "/ignored.tmp"), ""));
    var fresh: kense_workspace::FileEntry[>..] = [];
    assert(local_fs::load_workspace_tree(other, fresh));
    assert(local_fs::load_workspace_tree(other, entries) && entries.len == fresh.len);
    for i in entries.len {
        assert(entries[i].full_path[..] == fresh[i].full_path[..] && entries[i].expanded == fresh[i].expanded);
    }
    expand_deep(entries);
    check_deep(entries[..], "other.k");
    assert(locate(entries[..], "src/inner/deeper/new.k") == -1 && locate(entries[..], "ignored.tmp") >= 0);
    for i in entries.len { assert(entries[i].full_path[..] == str(other, "/", entries[i].rel_path[..])); }
    assert(!local_fs::load_workspace_tree(str(tmp[..], "/missing"), entries));
    check_deep(entries[..], "other.k");
    assert(local_fs::load_workspace_tree(big, entries));
    check_large_listing(entries[..], true);
    write_stdout("PASS switching roots resets expansion and ignore state, including a root with 2101 files\n");
}
