import std;
import os;
import kstudio from "..";
import kstudio.src.application.app_controller;

fn main() {
    var base: u8[>..] = [];
    assert(os::create_temp_dir("kstudio-pdf-", base));
    defer { let _ = os::remove_dir_all(base[..]); };
    let ws = str(base[..], "/workspace");
    assert(os::make_dir_all(ws));
    let path = str(ws, "/guide.pdf");
    assert(os::write_file_atomic(path[..], "%PDF-1.7\nfixture\n"));
    var st = app_controller::AppState { .. };
    st.folder_open = true;
    st.folder_path.append(ws[..]);
    st.workspace_trusted = true;
    app_controller::open_file_by_full_path(st, path[..], "guide.pdf");
    assert(st.active_file_is_image == false && st.active_file_idx >= 0);
    app_controller::open_pdf_preview(st, 0);
    assert(st.webview_active && find(st.webview_html[..], "application/pdf") >= 0);
    assert(find(st.webview_html[..], "guide.pdf") >= 0);
    app_controller::shutdown_app(st);
    print("PASS real workspace PDF preview opens authenticated webview embed\n");
}
