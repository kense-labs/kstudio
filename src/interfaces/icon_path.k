// A root-level relative path loses the parent used by rules such as
// .config/graphqlrc.json. Keep the UI label separate from the lookup path.
namespace icon_path;

import src.domain.workspace;

enum PathSource { Full, Relative, Name }

fn source(has_full: bool, has_relative: bool) -> PathSource
    ensures full_path: (result == PathSource.Full) == has_full
    ensures relative_path: (result == PathSource.Relative) == (!has_full && has_relative)
    ensures display_name: (result == PathSource.Name) == (!has_full && !has_relative)
{
    if has_full { return PathSource.Full; }
    if has_relative { return PathSource.Relative; }
    return PathSource.Name;
}

fn select(full: const u8[:], relative: const u8[:], name: const u8[:]) -> const u8[:] {
    match source(full.len > 0, relative.len > 0) {
        Full => { return full; },
        Relative => { return relative; },
        Name => { return name; },
    }
}

fn entry(item: const kense_workspace::FileEntry&) -> const u8[:] {
    return select(item.full_path[..], item.rel_path[..], item.name[..]);
}
