//! Engine-independent runtime models.
//!
//! The UI, the CLI and MCP all consume these types instead of parsing a
//! particular engine's stdout. `ops::kbox` remains the kbox adapter; the new
//! `backend::DockerBackend` produces the same shapes from Docker's JSON.

use serde::{Deserialize, Serialize};

use crate::ops::kbox;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum BackendKind {
    Kbox,
    Docker,
    #[default]
    None,
}

impl BackendKind {
    pub fn label(self) -> &'static str {
        match self {
            BackendKind::Kbox => "kbox",
            BackendKind::Docker => "Docker",
            BackendKind::None => "无运行时",
        }
    }
}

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
    pub backend: BackendKind,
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
    pub backend: BackendKind,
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
            backend: self.backend,
            containers: self.containers.len(),
            running: self.containers.iter().filter(|c| c.running).count(),
            images: self.images.len(),
            volumes: self.volumes.len(),
            networks: self.networks.len(),
            image_bytes: self.images.iter().map(|i| i.size_bytes).sum(),
            volume_bytes: self.volumes.iter().map(|v| v.size_bytes).sum(),
        }
    }

    pub fn merge_errors(&mut self, key: &str, message: impl Into<String>) {
        self.errors.push((key.to_string(), message.into()));
    }
}

/// Human sizes from either engine: `4.64 GB`, `205.1 MB`, `49 KB`, `Zero KB`.
/// Unparseable values count as zero rather than corrupting a total.
pub fn parse_size(input: &str) -> u64 {
    let raw = input.trim();
    // kbox prints "4.64 GB"; Docker prints "28.6MB". Handle both shapes.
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
        backend: BackendKind::Kbox,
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
// Capabilities: what the current engine can actually do. Tabs stay visible
// when a capability is missing, but explain why instead of silently vanishing.

#[derive(Clone, Copy, Debug)]
pub struct Capabilities {
    pub terminal: bool,
    pub files: bool,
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
            terminal: false,
            files: false,
            stats: true,
            logs: true,
            builds: true,
            kubernetes: false,
            linux_vm: false,
            devices: false,
        }
    }

    pub const fn docker() -> Self {
        Self {
            terminal: true,
            files: true,
            stats: true,
            logs: true,
            builds: true,
            kubernetes: false,
            linux_vm: false,
            devices: false,
        }
    }

    pub fn for_kind(kind: BackendKind) -> Self {
        match kind {
            BackendKind::Kbox => Self::kbox(),
            BackendKind::Docker => Self::docker(),
            BackendKind::None => Self {
                terminal: false,
                files: false,
                stats: false,
                logs: false,
                builds: false,
                kubernetes: false,
                linux_vm: false,
                devices: false,
            },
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
    pub available: bool,
    pub reason: &'static str,
    pub default: bool,
}

fn tab(
    key: &'static str,
    label: &'static str,
    available: bool,
    reason: &'static str,
    default: bool,
) -> DetailTabSpec {
    DetailTabSpec {
        key,
        label,
        available,
        reason,
        default,
    }
}

const NO_TERMINAL: &str = "当前引擎未提供交互式容器终端；接入 Docker Engine 后可用。";
const NO_FILES: &str = "当前引擎未开放容器内文件浏览；接入 Docker Engine 后可用。";

/// The OrbStack-style capability table: container 5 tabs, images 4, volumes 2
/// (files first), networks/builds none. Unavailable tabs keep their label and
/// carry a reason so the UI can render an explained empty state.
pub fn tabs_for(kind: ResourceKind, caps: Capabilities) -> Vec<DetailTabSpec> {
    match kind {
        ResourceKind::Containers => vec![
            tab("overview", "概览", true, "", true),
            tab("logs", "日志", caps.logs, "当前引擎未提供容器日志流。", false),
            tab("stats", "统计", caps.stats, "当前引擎未提供实时统计。", false),
            tab("terminal", "终端", caps.terminal, NO_TERMINAL, false),
            tab("files", "文件", caps.files, NO_FILES, false),
        ],
        ResourceKind::Images => vec![
            tab("overview", "概览", true, "", true),
            tab("config", "配置", true, "", false),
            tab("terminal", "终端", caps.terminal, NO_TERMINAL, false),
            tab("files", "文件", caps.files, NO_FILES, false),
        ],
        ResourceKind::Volumes => vec![
            tab("files", "文件", caps.files, NO_FILES, true),
            tab("overview", "概览", true, "", false),
        ],
        ResourceKind::Networks => vec![tab("overview", "概览", true, "", true)],
        ResourceKind::Builds => vec![tab("steps", "步骤", caps.builds, "", true)],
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

/// Split `repo:tag` without mistaking a registry port for a tag.
fn split_reference(reference: &str) -> (String, String) {
    let slash = reference.rfind('/');
    let colon = reference.rfind(':');
    match (slash, colon) {
        (Some(s), Some(c)) if c > s => {
            (reference[..c].to_string(), reference[c + 1..].to_string())
        }
        (None, Some(c)) => (reference[..c].to_string(), reference[c + 1..].to_string()),
        _ => (reference.to_string(), String::new()),
    }
}

/// Convert a shared inventory back into the GUI's existing `RuntimeData`
/// projection. This lets the 3s/30s polling loop render either engine without
/// rewriting every page that reads `data.boxes` / `data.images` / ...
pub fn into_runtime_data(inv: &Inventory) -> kbox::RuntimeData {
    let label = inv.backend.label().to_string();
    kbox::RuntimeData {
        installed: true,
        version: label.clone(),
        virtualization: label.clone(),
        platform: std::env::consts::ARCH.to_string(),
        backend: label,
        boxes: inv
            .containers
            .iter()
            .map(|c| kbox::BoxRecord {
                id: c.id.clone(),
                name: c.name.clone(),
                image: c.image.clone(),
                status: c.status.clone(),
                created: c.created.clone(),
                ports: c.ports.clone(),
                command: c.command.clone(),
            })
            .collect(),
        images: inv
            .images
            .iter()
            .map(|i| {
                let (repository, tag) = split_reference(&i.reference);
                kbox::ImageRecord {
                    repository,
                    tag,
                    digest: i.digest.clone(),
                    size: human_bytes(i.size_bytes),
                    pulled: i.created.clone(),
                }
            })
            .collect(),
        volumes: inv
            .volumes
            .iter()
            .map(|v| kbox::VolumeRecord {
                driver: v.driver.clone(),
                name: v.name.clone(),
                mount_point: v.mount_point.clone(),
                in_use_by: if v.in_use { "in use".into() } else { String::new() },
            })
            .collect(),
        networks: inv
            .networks
            .iter()
            .map(|n| kbox::NetworkRecord {
                name: n.name.clone(),
                driver: n.driver.clone(),
                subnet: n.subnet.clone(),
                gateway: n.gateway.clone(),
                isolation: n.scope.clone(),
                endpoints: n.endpoints.clone(),
            })
            .collect(),
        errors: inv.errors.iter().cloned().collect(),
        core_at: inv.at.clone(),
        full_at: inv.at.clone(),
        ..Default::default()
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
        assert_eq!(parse_size("Zero KB"), 0);
        assert_eq!(parse_size(""), 0);
    }

    #[test]
    fn capability_table_matches_resource_shape() {
        let kbox_tabs = tabs_for(ResourceKind::Containers, Capabilities::kbox());
        assert_eq!(kbox_tabs.len(), 5);
        assert!(kbox_tabs.iter().any(|t| t.key == "terminal" && !t.available));
        assert!(!kbox_tabs.iter().find(|t| t.key == "terminal").unwrap().reason.is_empty());

        let docker_tabs = tabs_for(ResourceKind::Containers, Capabilities::docker());
        assert!(docker_tabs.iter().find(|t| t.key == "files").unwrap().available);

        let volumes = tabs_for(ResourceKind::Volumes, Capabilities::docker());
        assert_eq!(volumes[0].key, "files");
        assert!(volumes[0].default);
        assert!(tabs_for(ResourceKind::Networks, Capabilities::kbox()).len() == 1);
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
        assert_eq!(inv.backend, BackendKind::Kbox);
        assert_eq!(inv.containers[0].name, "web");
        assert!(inv.containers[0].running);
        assert_eq!(inv.images[0].reference, "alpine:latest");
        assert_eq!(inv.images[0].size_bytes, parse_size("28.6 MB"));
        assert!(inv.volumes[0].in_use);
        let summary = inv.summary();
        assert_eq!(summary.running, 1);
        assert_eq!(summary.image_bytes, parse_size("28.6 MB"));
    }

    #[test]
    fn human_bytes_uses_binary_units() {
        assert_eq!(human_bytes(512), "512 B");
        assert_eq!(human_bytes(1024), "1.00 KB");
    }

    #[test]
    fn docker_inventory_round_trips_into_the_gui_view() {
        let inv = Inventory {
            backend: BackendKind::Docker,
            containers: vec![Container {
                id: "abc".into(),
                name: "web".into(),
                image: "nginx:latest".into(),
                status: "Up 2 hours".into(),
                running: true,
                ..Default::default()
            }],
            images: vec![Image {
                reference: "localhost:5000/alpine:latest".into(),
                size_bytes: 4 * 1024 * 1024,
                ..Default::default()
            }],
            volumes: vec![Volume {
                name: "data".into(),
                ..Default::default()
            }],
            networks: vec![Network {
                name: "bridge".into(),
                ..Default::default()
            }],
            ..Default::default()
        };
        let data = into_runtime_data(&inv);
        assert_eq!(data.boxes.len(), 1);
        assert_eq!(data.boxes[0].name, "web");
        assert_eq!(data.images[0].repository, "localhost:5000/alpine");
        assert_eq!(data.images[0].tag, "latest");
        assert_eq!(data.volumes[0].name, "data");
        let back = from_kbox(&data);
        assert_eq!(back.containers[0].name, "web");
        assert!(back.containers[0].running);
        assert_eq!(back.images[0].size_bytes, 4 * 1024 * 1024);
        assert_eq!(back.networks[0].name, "bridge");
    }
}
