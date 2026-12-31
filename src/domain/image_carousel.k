// Pure-K image carousel state for the Kense OS image preview workbench.
namespace image_carousel;

import std;

const MAX_IMAGES: i64 = 128;

struct ImageItem { path: u8[..512] = "", label: u8[..128] = "" }
struct State {
    selected: i64 = -1,
    zoom_percent: i32 = 100,
    open: bool = false,
    images: ImageItem[>..] = [],
}

fn reset(st: State&) { st.selected = -1; st.zoom_percent = 100; st.open = false; st.images.clear(); }

fn add_image(st: State&, path: const u8[:], label: const u8[:]) -> bool
    requires path_bounded: path.len > 0 && path.len <= 512
{
    if st.images.len >= MAX_IMAGES { return false; }
    var item = ImageItem { .. };
    item.path.append(path);
    let n = if label.len > 128 { 128 } else { label.len };
    if n > 0 { item.label.append(label[0..n]); }
    st.images.push(item);
    if st.selected < 0 { st.selected = 0; st.open = true; }
    return true;
}

fn select(st: State&, index: i64) -> bool {
    if index < 0 || index >= st.images.len { return false; }
    st.selected = index; st.open = true; return true;
}
fn next(st: State&) -> bool {
    if st.images.len == 0 { return false; }
    st.selected = (st.selected + 1) % st.images.len; st.open = true; return true;
}
fn previous(st: State&) -> bool {
    if st.images.len == 0 { return false; }
    st.selected = if st.selected <= 0 { st.images.len - 1 } else { st.selected - 1 };
    st.open = true; return true;
}
fn zoom(st: State&, delta: i32) -> i32 {
    var z = st.zoom_percent + delta;
    if z < 25 { z = 25; }
    if z > 400 { z = 400; }
    st.zoom_percent = z; return z;
}
