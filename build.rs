//! Windows: the app's icon (resource 1, which GPUI gives the window) and
//! its name in the executable's properties. Nothing to do elsewhere —
//! macOS Dock naming for bare binaries is handled at runtime (see
//! `ui::assets::relaunch_from_named_app_if_bare`).

fn main() {
    println!("cargo:rerun-if-changed=assets/brand/kstudio.ico");
    #[cfg(windows)]
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("windows") {
        let mut res = winresource::WindowsResource::new();
        res.set_icon_with_id("assets/brand/kstudio.ico", "1");
        res.set("ProductName", "KStudio");
        res.set("FileDescription", "KStudio 机器与智能体控制台");
        res.set("CompanyName", "Kense");
        if let Err(e) = res.compile() {
            println!("cargo:warning=couldn't embed the icon: {e}");
        }
    }
}
