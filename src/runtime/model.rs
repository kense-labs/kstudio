//! Runtime models for KStudio's single runtime engine: kbox.
//!
//! The UI, the CLI and MCP all consume these types instead of parsing the
//! engine's stdout directly. `ops::kbox` is the CLI adapter; there is no
//! backend selection, detection or persistence anywhere in the app.

use serde::{Deserialize, Serialize};

use crate::ops::kbox;

/// KStudio manages exactly one runtime engine. This is a label, not an enum:
/// there is no second backend to select, detect or persist. The string is kept
/// on `Inventory` / `Summary` so the CLI and MCP JSON shape stays stable.
pub const BACKEND_LABEL: &str = "kbox";

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Container {
    pub id: String,
    pub name: String,
    pub image: String,
    pub status: String,
    pub running: bool,
    pub created: String,
    pub ports: String,
    pub command: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Image {
    pub id: String,
    pub reference: String,
    pub digest: String,
    pub size_bytes: u64,
    pub created: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Volume {
    pub name: String,
    pub driver: String,
    pub size_bytes: u64,
    pub in_use: bool,
    pub mount_point: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Network {
    pub name: String,
    pub driver: String,
    pub subnet: String,
    pub gateway: String,
    pub scope: String,
    pub endpoints: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Inventory {
    pub backend: String,
    pub containers: Vec<Container>,
    pub images: Vec<Image>,
    pub volumes: Vec<Volume>,
    pub networks: Vec<Network>,
    /// Per-command failures. One failing query never blanks the whole view.
    pub errors: Vec<(String, String)>,
    pub at: String,
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Summary {
    pub backend: String,
    pub containers: usize,
    pub running: usize,
    pub images: usize,
    pub volumes: usize,
    pub networks: usize,
    pub image_bytes: u64,
    pub volume_bytes: u64,
}

impl Inventory {
    pub fn summary(&self) -> Summary {
        Summary {
            backend: self.backend.clone(),
            containers: self.containers.len(),
            running: self.containers.iter().filter(|c| c.running).count(),
            images: self.images.len(),
            volumes: self.volumes.len(),
            networks: self.networks.len(),
            image_bytes: self.images.iter().map(|i| i.size_bytes).sum(),
            volume_bytes: self.volumes.iter().map(|v| v.size_bytes).sum(),
        }
    }
}

/// Human sizes from either engine: `4.64 GB`, `205.1 MB`, `49 KB`, `Zero KB`.
/// Unparseable values count as zero rather than corrupting a total.
pub fn parse_size(input: &str) -> u64 {
    let raw = input.trim();
    // kbox prints "4.64 GB" for some fields and "28.6MB" for others.
    let (number, unit) = match raw.split_once(char::is_whitespace) {
        Some((n, rest)) => (n.trim(), rest.trim()),
        None => {
            let cut = raw
                .find(|c: char| !(c.is_ascii_digit() || c == '.' || c == '-' || c == '+'))
                .unwrap_or(raw.len());
            (&raw[..cut], &raw[cut..])
        }
    };
    let unit = unit.trim_end_matches(',').to_ascii_uppercase();
    let number = number.replace(',', "");
    let value: f64 = if number.eq_ignore_ascii_case("zero") {
        0.0
    } else {
        number.parse().unwrap_or(0.0)
    };
    let factor = match unit.as_str() {
        "KB" | "KIB" => 1024.0,
        "MB" | "MIB" => 1024.0_f64.powi(2),
        "GB" | "GIB" => 1024.0_f64.powi(3),
        "TB" | "TIB" => 1024.0_f64.powi(4),
        _ => 1.0,
    };
    (value * factor).max(0.0) as u64
}

/// Convert the existing kbox projection into the shared model. Keeping this
/// as one pure function means the GUI can migrate without rewriting its
/// existing 3s/30s collection loop.
pub fn from_kbox(data: &kbox::RuntimeData) -> Inventory {
    Inventory {
        backend: BACKEND_LABEL.to_string(),
        containers: data
            .boxes
            .iter()
            .map(|b| Container {
                id: b.id.clone(),
                name: b.label().to_string(),
                image: b.image.clone(),
                status: b.status.clone(),
                running: b.running(),
                created: b.created.clone(),
                ports: b.ports.clone(),
                command: b.command.clone(),
            })
            .collect(),
        images: data
            .images
            .iter()
            .map(|i| Image {
                id: i.digest.clone(),
                reference: if i.tag.is_empty() {
                    i.repository.clone()
                } else {
                    format!("{}:{}", i.repository, i.tag)
                },
                digest: i.digest.clone(),
                size_bytes: parse_size(&i.size),
                created: i.pulled.clone(),
            })
            .collect(),
        volumes: data
            .volumes
            .iter()
            .map(|v| Volume {
                name: v.name.clone(),
                driver: v.driver.clone(),
                size_bytes: 0,
                in_use: !v.in_use_by.trim().is_empty(),
                mount_point: v.mount_point.clone(),
            })
            .collect(),
        networks: data
            .networks
            .iter()
            .map(|n| Network {
                name: n.name.clone(),
                driver: n.driver.clone(),
                subnet: n.subnet.clone(),
                gateway: n.gateway.clone(),
                scope: n.isolation.clone(),
                endpoints: n.endpoints.clone(),
            })
            .collect(),
        errors: data
            .errors
            .iter()
            .map(|(k, v)| (k.clone(), v.clone()))
            .collect(),
        at: data.full_at.clone(),
    }
}

// ---------------------------------------------------------------------------
// Capabilities: the static feature set of kbox. There is no second engine,
// so no per-engine degradation table and no "switch backend" empty states.

#[derive(Clone, Copy, Debug)]
pub struct Capabilities {
    pub stats: bool,
    pub logs: bool,
    pub builds: bool,
    pub kubernetes: bool,
    pub linux_vm: bool,
    pub devices: bool,
}

impl Capabilities {
    pub const fn kbox() -> Self {
        Self {
            stats: true,
            logs: true,
            builds: true,
            kubernetes: false,
            linux_vm: false,
            devices: false,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ResourceKind {
    Containers,
    Images,
    Volumes,
    Networks,
    Builds,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DetailTabSpec {
    pub key: &'static str,
    pub label: &'static str,
    pub default: bool,
}

fn tab(key: &'static str, label: &'static str, default: bool) -> DetailTabSpec {
    DetailTabSpec { key, label, default }
}

/// The detail tabs available per resource. Every tab here is backed by kbox;
/// there is no capability-gated tab that only works with another engine.
pub fn tabs_for(kind: ResourceKind) -> Vec<DetailTabSpec> {
    match kind {
        ResourceKind::Containers => vec![
            tab("overview", "概览", true),
            tab("logs", "日志", false),
            tab("stats", "统计", false),
        ],
        ResourceKind::Images => vec![
            tab("overview", "概览", true),
            tab("config", "配置", false),
        ],
        ResourceKind::Volumes => vec![tab("overview", "概览", true)],
        ResourceKind::Networks => vec![tab("overview", "概览", true)],
        ResourceKind::Builds => vec![tab("steps", "步骤", true)],
    }
}

pub fn human_bytes(bytes: u64) -> String {
    const UNITS: [&str; 5] = ["B", "KB", "MB", "GB", "TB"];
    let mut value = bytes as f64;
    let mut unit = 0;
    while value >= 1024.0 && unit < UNITS.len() - 1 {
        value /= 1024.0;
        unit += 1;
    }
    if unit == 0 {
        format!("{} {}", bytes, UNITS[unit])
    } else {
        format!("{:.2} {}", value, UNITS[unit])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_human_sizes() {
        assert_eq!(parse_size("49 KB"), 49 * 1024);
        assert_eq!(parse_size("205.1 MB"), (205.1 * 1024.0 * 1024.0) as u64);
        assert_eq!(parse_size("4.64 GB"), (4.64 * 1024.0_f64.powi(3)) as u64);
        assert_eq!(parse_size("28.6MB"), parse_size("28.6 MB"));
        assert_eq!(parse_size("Zero KB"), 0);
        assert_eq!(parse_size(""), 0);
    }

    #[test]
    fn tab_table_matches_the_single_backend() {
        let tabs = tabs_for(ResourceKind::Containers);
        assert_eq!(tabs.len(), 3);
        assert!(tabs.iter().all(|t| !t.key.is_empty()));
        assert_eq!(tabs[0].key, "overview");
        assert!(tabs[0].default);
        assert_eq!(tabs_for(ResourceKind::Images).len(), 2);
        assert_eq!(tabs_for(ResourceKind::Volumes).len(), 1);
        assert_eq!(tabs_for(ResourceKind::Networks).len(), 1);
        assert!(!Capabilities::kbox().kubernetes);
        assert!(Capabilities::kbox().stats);
    }

    #[test]
    fn kbox_projection_converts_to_shared_model() {
        let mut data = kbox::RuntimeData::default();
        data.boxes.push(kbox::BoxRecord {
            id: "abc".into(),
            name: "web".into(),
            image: "nginx:latest".into(),
            status: "running".into(),
            ..Default::default()
        });
        data.images.push(kbox::ImageRecord {
            repository: "alpine".into(),
            tag: "latest".into(),
            size: "28.6 MB".into(),
            ..Default::default()
        });
        data.volumes.push(kbox::VolumeRecord {
            name: "data".into(),
            in_use_by: "web".into(),
            ..Default::default()
        });
        let inv = from_kbox(&data);
        assert_eq!(inv.backend, BACKEND_LABEL);
        assert_eq!(inv.containers[0].name, "web");
        assert!(inv.containers[0].running);
        assert_eq!(inv.images[0].reference, "alpine:latest");
        assert_eq!(inv.images[0].size_bytes, parse_size("28.6 MB"));
        assert!(inv.volumes[0].in_use);
        let summary = inv.summary();
        assert_eq!(summary.backend, BACKEND_LABEL);
        assert_eq!(summary.running, 1);
        assert_eq!(summary.image_bytes, parse_size("28.6 MB"));
    }

    #[test]
    fn human_bytes_uses_binary_units() {
        assert_eq!(human_bytes(512), "512 B");
        assert_eq!(human_bytes(1024), "1.00 KB");
    }
}
