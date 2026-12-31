// Focused P3 quick-access acceptance for pure-K breadth-first file lookup.
import std;
import os;
import kstudio from "..";
import kstudio.src.infrastructure.async_worker;
import kstudio.src.infrastructure.k_tools;

fn main() {
    var root: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-quick-access-", root));
    defer { let _ = os::remove_dir_all(root[..]); };
    assert(os::write_file_atomic(str(root[..], "/alpha.k"), "alpha"));
    assert(os::make_dir_all(str(root[..], "/nested")));
    assert(os::write_file_atomic(str(root[..], "/nested/beta.k"), "beta"));
    assert(os::make_dir_all(str(root[..], "/node_modules")));
    assert(os::write_file_atomic(str(root[..], "/node_modules/hidden.k"), "ignored"));
    assert(os::write_file_atomic(str(root[..], "/.gitignore"), "ignored.k\n"));
    assert(os::write_file_atomic(str(root[..], "/ignored.k"), "ignored"));

    var hits: k_tools::SearchHit[>..] = [];
    assert(async_worker::find_picker_files(root[..], "beta", hits) == k_tools::SEARCH_OK);
    assert(hits.len == 1 && hits[0].file[..] == "nested/beta.k");
    assert(async_worker::find_picker_files(root[..], "alpha", hits) == k_tools::SEARCH_OK);
    assert(hits.len == 1 && hits[0].file[..] == "alpha.k");
    assert(async_worker::find_picker_files(root[..], "hidden", hits) == k_tools::SEARCH_OK);
    assert(hits.len == 0);
    assert(async_worker::find_picker_files(root[..], "ignored", hits) == k_tools::SEARCH_OK);
    assert(hits.len == 0);
    assert(async_worker::find_picker_files(root[..], ".k", hits) == k_tools::SEARCH_OK);
    assert(hits.len == 2 && hits[0].file[..] == "alpha.k" && hits[1].file[..] == "nested/beta.k");
    assert(async_worker::find_picker_files(root[..], "", hits) == k_tools::SEARCH_FAILED && hits.len == 0);
    assert(async_worker::picker_can_continue(0, 0, 0));
    assert(async_worker::picker_can_continue(async_worker::PICKER_SUGGESTIONS - 1, async_worker::PICKER_DIRECTORY_BUDGET, 1999));
    assert(!async_worker::picker_can_continue(async_worker::PICKER_SUGGESTIONS, 0, 0));
    assert(!async_worker::picker_can_continue(0, async_worker::PICKER_DIRECTORY_BUDGET + 1, 0));
    assert(!async_worker::picker_can_continue(0, 0, 2000));
    write_stdout("PASS quick access searches nested files, skips ignored names and enforces lookup budgets\n");
}
