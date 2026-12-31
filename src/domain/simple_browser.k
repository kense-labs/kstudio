// Safe, lightweight browser navigation state for the Kense OS webview panel.
// Network rendering remains owned by the existing authenticated webview host.
namespace simple_browser;

import std;
import src.domain.resource_opener;

const MAX_HISTORY: i64 = 64;

struct BrowserState {
    current_url: u8[..2048] = "",
    history_index: i64 = -1,
    history: u8[..2048][>..] = [],
}

fn navigate(st: BrowserState&, url: const u8[:]) -> bool
    requires bounded_url: url.len > 0 && url.len <= resource_opener::MAX_URI
{
    if !resource_opener::web_uri(url) { return false; }
    if st.history_index >= 0 && st.history_index < st.history.len - 1 {
        st.history.resize(st.history_index + 1);
    }
    if st.history.len >= MAX_HISTORY {
        for i in 1..st.history.len { st.history[i - 1] = st.history[i]; }
        st.history.resize(st.history.len - 1);
    }
    var copy: u8[..2048] = "";
    copy.append(url);
    st.history.push(copy);
    st.history_index = st.history.len - 1;
    st.current_url.clear();
    st.current_url.append(url);
    return true;
}

fn can_back(st: const BrowserState&) -> bool { return st.history_index > 0; }
fn can_forward(st: const BrowserState&) -> bool { return st.history_index >= 0 && st.history_index + 1 < st.history.len; }

fn back(st: BrowserState&) -> bool {
    if !can_back(st) { return false; }
    st.history_index -= 1;
    st.current_url.clear();
    st.current_url.append(st.history[st.history_index][..]);
    return true;
}

fn forward(st: BrowserState&) -> bool {
    if !can_forward(st) { return false; }
    st.history_index += 1;
    st.current_url.clear();
    st.current_url.append(st.history[st.history_index][..]);
    return true;
}
