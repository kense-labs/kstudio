//! Runtime models shared by the GUI, `kstudio runtime --json` and the MCP tools.
//!
//! KStudio has exactly one runtime engine: kbox. There is no backend trait,
//! no engine detection and no backend switch; every reader consumes the same
//! `Inventory` / `Summary` shapes produced by the kbox adapter.

pub mod history;
pub mod model;
pub mod preferences;

use crate::ops::kbox;

// This is a binary crate: re-exports are for sibling modules (GUI, CLI, MCP),
// not an external API, so rustc considers them unused until the UI lands.
#[allow(unused_imports)]
pub use history::BuildHistory;
#[allow(unused_imports)]
pub use model::{
    BACKEND_LABEL, Capabilities, Container, DetailTabSpec, Image, Inventory, Network, ResourceKind,
    Summary, Volume, from_kbox, human_bytes, parse_size, tabs_for,
};

/// Collect the kbox projection used by the CLI and the MCP tools. The GUI
/// polls in two tiers (3s core / 30s full); mirror that here so every reader
/// sees the same shape and the same per-command error list.
pub async fn collect_inventory() -> Inventory {
    let mut data = kbox::RuntimeData::default();
    match kbox::collect_core().await {
        kbox::RuntimePatch::Core {
            boxes,
            pool,
            pool_running,
            stats,
            at,
            errors,
        } => {
            data.boxes = boxes;
            data.pool = pool;
            data.pool_running = pool_running;
            data.stats = stats;
            data.core_at = at;
            for (key, message) in errors {
                data.errors.insert(key, message);
            }
        }
        kbox::RuntimePatch::Full { .. } => {}
    }
    match kbox::collect_full().await {
        kbox::RuntimePatch::Full {
            version,
            info,
            images,
            snapshots,
            networks,
            volumes,
            compose,
            df,
            at,
            errors,
        } => {
            data.version = version;
            data.info = info;
            data.images = images;
            data.snapshots = snapshots;
            data.networks = networks;
            data.volumes = volumes;
            data.compose = compose;
            data.df = df;
            data.full_at = at;
            for (key, message) in errors {
                data.errors.insert(key, message);
            }
        }
        kbox::RuntimePatch::Core { .. } => {}
    }
    from_kbox(&data)
}

/// Plain-text form of the CLI output. `--json` prints `Inventory` directly.
pub fn format_inventory(inv: &Inventory) -> String {
    let summary = inv.summary();
    let mut out = format!(
        "运行时：{}\n容器 {}（{} 运行中）· 镜像 {}（{}）· 卷 {} · 网络 {}\n",
        BACKEND_LABEL,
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
    let caps = Capabilities::kbox();
    let yn = |on: bool| if on { "可用" } else { "不可用" };
    out.push_str(&format!(
        "能力：统计 {} · 日志 {} · 构建 {} · Kubernetes {}\n",
        yn(caps.stats),
        yn(caps.logs),
        yn(caps.builds),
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
            backend: BACKEND_LABEL.to_string(),
            ..Default::default()
        };
        inv.containers.push(Container {
            name: "web".into(),
            image: "nginx:latest".into(),
            status: "running".into(),
            running: true,
            ..Default::default()
        });
        inv.images.push(Image {
            reference: "alpine:latest".into(),
            size_bytes: 1024,
            ..Default::default()
        });
        inv.errors.push(("networks".into(), "network query failed".into()));
        let text = format_inventory(&inv);
        assert!(text.contains("运行时：kbox"));
        assert!(text.contains("容器 1（1 运行中）"));
        assert!(text.contains("alpine:latest"));
        assert!(text.contains("network query failed"));
    }

    #[test]
    fn tab_table_is_shared_by_gui_cli_and_mcp() {
        assert_eq!(tabs_for(ResourceKind::Containers).len(), 3);
        assert!(Capabilities::kbox().stats);
        assert!(Capabilities::kbox().logs);
    }
}
