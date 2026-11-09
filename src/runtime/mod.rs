//! Engine-independent runtime layer.
//!
//! The GUI, `kstudio runtime --json` and MCP tools all read the same
//! `Inventory` / `Summary` shapes from a `RuntimeBackend`. Capabilities describe
//! what the current engine can do, so the UI can show an explained empty state
//! instead of hiding a feature or pretending it works.

use std::path::PathBuf;

pub mod backend;
pub mod history;
pub mod model;

// This is a binary crate: re-exports are for sibling modules (GUI, CLI, MCP),
// not an external API, so rustc considers them unused until the UI lands.
#[allow(unused_imports)]
pub use backend::{DockerBackend, KboxBackend, RuntimeBackend, backend_for};
#[allow(unused_imports)]
pub use history::BuildHistory;
#[allow(unused_imports)]
pub use model::{
    BackendKind, Capabilities, Container, DetailTabSpec, Image, Inventory, Network, ResourceKind,
    Summary, Volume, human_bytes, parse_size, tabs_for,
};

/// Prefer kbox when it is installed (that is the runtime the app manages);
/// otherwise fall back to any Docker-compatible daemon on this machine.
/// Missing engines are reported by the backend's `errors`, not hidden here.
pub fn detect() -> BackendKind {
    // Explicit override for screenshot tests and headless verification; the
    // GUI has no AX-exposed backend switch on every platform.
    if let Ok(backend) = std::env::var("KSTUDIO_RUNTIME_BACKEND") {
        match backend.trim().to_ascii_lowercase().as_str() {
            "docker" => return BackendKind::Docker,
            "kbox" => return BackendKind::Kbox,
            _ => {}
        }
    }
    let kbox_from_env = std::env::var_os("KBOX_BIN")
        .map(PathBuf::from)
        .filter(|p| p.exists());
    let kbox_in_home = dirs::home_dir().map(|h| h.join(".kbox/bin/kbox"));
    if kbox_from_env.is_some() || kbox_in_home.is_some_and(|p| p.exists()) {
        return BackendKind::Kbox;
    }
    if std::process::Command::new("docker")
        .arg("--version")
        .output()
        .map(|o| o.status.success())
        .unwrap_or(false)
    {
        return BackendKind::Docker;
    }
    BackendKind::None
}

/// Plain-text form of the CLI output. `--json` prints `Inventory` directly.
pub fn format_inventory(inv: &Inventory) -> String {
    let summary = inv.summary();
    let mut out = format!(
        "运行时：{}\n容器 {}（{} 运行中）· 镜像 {}（{}）· 卷 {} · 网络 {}\n",
        inv.backend.label(),
        summary.containers,
        summary.running,
        summary.images,
        human_bytes(summary.image_bytes),
        summary.volumes,
        summary.networks,
    );
    if !inv.containers.is_empty() {
        out.push_str("\n容器：\n");
        for c in inv.containers.iter().take(10) {
            out.push_str(&format!("  {}  {}  {}\n", c.name, c.image, c.status));
        }
        if inv.containers.len() > 10 {
            out.push_str(&format!("  … 另有 {} 个\n", inv.containers.len() - 10));
        }
    }
    if !inv.images.is_empty() {
        out.push_str("\n镜像：\n");
        for i in inv.images.iter().take(10) {
            out.push_str(&format!("  {}  {}\n", i.reference, human_bytes(i.size_bytes)));
        }
        if inv.images.len() > 10 {
            out.push_str(&format!("  … 另有 {} 个\n", inv.images.len() - 10));
        }
    }
    let caps = Capabilities::for_kind(inv.backend);
    let yn = |on: bool| if on { "可用" } else { "不可用" };
    out.push_str(&format!(
        "能力：终端 {} · 文件浏览 {} · 统计 {} · Kubernetes {}\n",
        yn(caps.terminal),
        yn(caps.files),
        yn(caps.stats),
        yn(caps.kubernetes)
    ));
    if !inv.errors.is_empty() {
        out.push_str("\n部分数据读取失败：\n");
        for (key, message) in &inv.errors {
            out.push_str(&format!("  {key}: {message}\n"));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn text_output_summarises_the_inventory() {
        let mut inv = Inventory {
            backend: BackendKind::Docker,
            ..Default::default()
        };
        inv.containers.push(Container {
            name: "web".into(),
            image: "nginx:latest".into(),
            status: "Up 2 hours".into(),
            running: true,
            ..Default::default()
        });
        inv.images.push(Image {
            reference: "alpine:latest".into(),
            size_bytes: 1024,
            ..Default::default()
        });
        inv.merge_errors("networks", "daemon unavailable");
        let text = format_inventory(&inv);
        assert!(text.contains("容器 1（1 运行中）"));
        assert!(text.contains("alpine:latest"));
        assert!(text.contains("daemon unavailable"));
    }

    #[test]
    fn capability_table_is_shared_by_gui_and_cli() {
        let caps = Capabilities::for_kind(BackendKind::Kbox);
        assert!(!caps.terminal);
        assert!(Capabilities::for_kind(BackendKind::Docker).terminal);
        assert_eq!(tabs_for(ResourceKind::Containers, caps).len(), 5);
    }
}
