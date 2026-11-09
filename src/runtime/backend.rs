//! Runtime backends: one trait, several engines.
//!
//! `KboxBackend` reuses the existing CLI projection. `DockerBackend` talks to
//! whatever Docker-compatible daemon is on this machine (OrbStack, Docker
//! Desktop, a plain Linux daemon) through the `docker` CLI's JSON templates,
//! so no HTTP client or new crate is needed.

use anyhow::{Context, Result, bail};
use async_trait::async_trait;
use serde_json::Value;

use crate::ops::kbox;

use super::model::{
    BackendKind, Capabilities, Container, Image, Inventory, Network, Volume, from_kbox,
    parse_size,
};

#[async_trait]
pub trait RuntimeBackend: Send + Sync {
    fn kind(&self) -> BackendKind;
    fn capabilities(&self) -> Capabilities;
    async fn inventory(&self) -> Result<Inventory>;
}

pub fn backend_for(name: Option<&str>) -> Box<dyn RuntimeBackend> {
    match name.map(|s| s.to_ascii_lowercase()).as_deref() {
        Some("kbox") => Box::new(KboxBackend),
        Some("docker") => Box::new(DockerBackend::default()),
        _ => match super::detect() {
            BackendKind::Kbox => Box::new(KboxBackend),
            BackendKind::Docker => Box::new(DockerBackend::default()),
            BackendKind::None => Box::new(KboxBackend),
        },
    }
}

// ---------------------------------------------------------------------------
// kbox

pub struct KboxBackend;

#[async_trait]
impl RuntimeBackend for KboxBackend {
    fn kind(&self) -> BackendKind {
        BackendKind::Kbox
    }

    fn capabilities(&self) -> Capabilities {
        Capabilities::kbox()
    }

    async fn inventory(&self) -> Result<Inventory> {
        // The UI already polls in two tiers (3s / 30s) and keeps each command
        // isolated. Mirror that here so the CLI sees the same projection.
        let mut data = kbox::RuntimeData::default();
        match kbox::collect_core().await {
            kbox::RuntimePatch::Core {
                boxes,
                pool,
                stats,
                at,
                errors,
            } => {
                data.boxes = boxes;
                data.pool = pool;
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
        Ok(from_kbox(&data))
    }
}

// ---------------------------------------------------------------------------
// Docker / any Docker-compatible engine

pub struct DockerBackend {
    pub binary: String,
}

impl Default for DockerBackend {
    fn default() -> Self {
        Self {
            binary: std::env::var("DOCKER_BIN").unwrap_or_else(|_| "docker".to_string()),
        }
    }
}

impl DockerBackend {
    async fn query(&self, args: &[&str]) -> Result<Vec<Value>> {
        let output = tokio::process::Command::new(&self.binary)
            .args(args)
            .output()
            .await
            .with_context(|| format!("running {} {}", self.binary, args.join(" ")))?;
        if !output.status.success() {
            bail!(
                "{} {} failed: {}",
                self.binary,
                args.first().unwrap_or(&""),
                String::from_utf8_lossy(&output.stderr).trim()
            );
        }
        Ok(parse_lines(&String::from_utf8_lossy(&output.stdout)))
    }

    /// One `docker stats --no-stream` sample. The GUI polls this on every core
    /// tick, so the activity chart tracks either engine at the same cadence.
    pub async fn stats(&self) -> Result<kbox::ResourceSample> {
        let output = tokio::process::Command::new(&self.binary)
            .args(["stats", "--no-stream", "--format", "{{json .}}"])
            .output()
            .await
            .with_context(|| format!("running {} stats", self.binary))?;
        if !output.status.success() {
            bail!(
                "{} stats failed: {}",
                self.binary,
                String::from_utf8_lossy(&output.stderr).trim()
            );
        }
        Ok(stats_sample_from_json(&parse_lines(&String::from_utf8_lossy(
            &output.stdout,
        ))))
    }

    /// List a directory inside a container. Used by the Files detail tab; the
    /// output is `ls -la` parsed into a small, engine-neutral shape.
    pub async fn list_files(&self, container: &str, path: &str) -> Result<Vec<FileEntry>> {
        let output = tokio::process::Command::new(&self.binary)
            .args(["exec", container, "ls", "-la", "--time-style=long-iso", path])
            .output()
            .await
            .with_context(|| format!("listing {path} in {container}"))?;
        if !output.status.success() {
            bail!(
                "无法列出 {path}：{}",
                String::from_utf8_lossy(&output.stderr).trim()
            );
        }
        Ok(parse_file_listing(&String::from_utf8_lossy(&output.stdout)))
    }

    /// List a volume's files through a short-lived helper container. Volumes
    /// have no running process to `exec` into, so this is the equivalent of
    /// OrbStack's volume Files tab.
    pub async fn list_volume_files(&self, volume: &str, path: &str) -> Result<Vec<FileEntry>> {
        let args = volume_listing_args(volume, path);
        let output = tokio::process::Command::new(&self.binary)
            .args(&args)
            .output()
            .await
            .with_context(|| format!("listing volume {volume}"))?;
        if !output.status.success() {
            bail!(
                "无法浏览卷 {volume}：需要本地有 alpine:latest 作为 helper 容器。{}",
                String::from_utf8_lossy(&output.stderr).trim()
            );
        }
        Ok(parse_file_listing(&String::from_utf8_lossy(&output.stdout)))
    }

    /// Read one command's output from a container (terminal one-shot mode).
    pub async fn exec(&self, container: &str, command: &str) -> Result<String> {
        let output = tokio::process::Command::new(&self.binary)
            .args(["exec", container, "sh", "-c", command])
            .output()
            .await
            .with_context(|| format!("exec in {container}"))?;
        let mut text = String::from_utf8_lossy(&output.stdout).to_string();
        if !output.stderr.is_empty() {
            text.push_str(&String::from_utf8_lossy(&output.stderr));
        }
        Ok(text)
    }
}

#[derive(Clone, Debug, PartialEq, Eq, serde::Serialize)]
pub struct FileEntry {
    pub name: String,
    pub directory: bool,
    pub size: String,
    pub modified: String,
}

/// Arguments for a helper container that lists a volume. Kept as a pure
/// function so the mount and path handling can be tested without a daemon.
pub fn volume_listing_args(volume: &str, path: &str) -> Vec<String> {
    let target = if path.is_empty() || path == "/" {
        "/kstudio-volume".to_string()
    } else {
        format!("/kstudio-volume/{}", path.trim_start_matches('/'))
    };
    vec![
        "run".into(),
        "--rm".into(),
        "-v".into(),
        format!("{volume}:/kstudio-volume"),
        "alpine:latest".into(),
        "ls".into(),
        "-la".into(),
        "--time-style=long-iso".into(),
        target,
    ]
}

/// `ls -la --time-style=long-iso` → name / kind / size / timestamp. Skips the
/// `total` line, `.` and `..`, and tolerates column drift.
pub fn parse_file_listing(stdout: &str) -> Vec<FileEntry> {
    stdout
        .lines()
        .filter_map(|line| {
            let cols: Vec<&str> = line.split_whitespace().collect();
            if cols.len() < 8 || cols[0] == "total" {
                return None;
            }
            let name = cols[7..].join(" ");
            if name == "." || name == ".." {
                return None;
            }
            Some(FileEntry {
                directory: cols[0].starts_with('d'),
                name,
                size: cols[4].to_string(),
                modified: format!("{} {}", cols[5], cols[6]),
            })
        })
        .collect()
}

/// Docker `events --format "{{json .}}"` line → the GUI's event shape.
pub fn parse_docker_event(line: &str) -> Option<kbox::RuntimeEvent> {
    let value: Value = serde_json::from_str(line.trim()).ok()?;
    let kind = value
        .get("Type")
        .and_then(Value::as_str)
        .unwrap_or("container")
        .to_string();
    let action = value
        .get("Action")
        .or_else(|| value.get("status"))
        .and_then(Value::as_str)
        .unwrap_or("event")
        .to_string();
    let target = value
        .get("Actor")
        .and_then(|actor| actor.get("Attributes"))
        .and_then(|attributes| attributes.get("name"))
        .and_then(Value::as_str)
        .or_else(|| value.get("id").and_then(Value::as_str))
        .unwrap_or_default()
        .to_string();
    Some(kbox::RuntimeEvent {
        at: chrono::Local::now().format("%H:%M:%S").to_string(),
        kind: format!("{kind}:{action}"),
        target,
        detail: format!("{kind} {action}"),
    })
}

pub fn stats_sample_from_json(rows: &[Value]) -> kbox::ResourceSample {
    let mut sample = kbox::ResourceSample::default();
    for row in rows {
        sample.cpu += string(row, "CPUPerc")
            .trim_end_matches('%')
            .trim()
            .parse::<f32>()
            .unwrap_or(0.);
        let memory = string(row, "MemUsage")
            .split('/')
            .next()
            .unwrap_or_default()
            .trim()
            .to_string();
        sample.memory += parse_size(&memory) as f32 / (1024.0 * 1024.0);
        let flow = |key: &str| -> f32 {
            string(row, key)
                .split('/')
                .map(|part| parse_size(part.trim()) as f32)
                .sum::<f32>()
                / 1024.0
        };
        sample.network += flow("NetIO");
        sample.disk += flow("BlockIO");
    }
    sample
}

/// `docker --format "{{json .}}"` prints one JSON object per line. Warnings on
/// stderr are ignored; malformed stdout lines are skipped rather than failing
/// the whole inventory.
pub fn parse_lines(stdout: &str) -> Vec<Value> {
    stdout
        .lines()
        .map(str::trim)
        .filter(|line| line.starts_with('{'))
        .filter_map(|line| serde_json::from_str(line).ok())
        .collect()
}

fn string(value: &Value, key: &str) -> String {
    value
        .get(key)
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string()
}

pub fn containers_from_json(rows: &[Value]) -> Vec<Container> {
    rows.iter()
        .map(|v| {
            let state = string(v, "State");
            let status = string(v, "Status");
            let running = state.eq_ignore_ascii_case("running")
                || status.to_lowercase().starts_with("up ");
            Container {
                id: string(v, "ID"),
                name: string(v, "Names"),
                image: string(v, "Image"),
                status: if status.is_empty() { state } else { status },
                running,
                created: string(v, "CreatedAt"),
                ports: string(v, "Ports"),
                command: string(v, "Command"),
            }
        })
        .collect()
}

pub fn images_from_json(rows: &[Value]) -> Vec<Image> {
    rows.iter()
        .map(|v| {
            let repository = string(v, "Repository");
            let tag = string(v, "Tag");
            Image {
                id: string(v, "ID"),
                reference: if tag.is_empty() || repository.is_empty() {
                    format!("{repository}{tag}")
                } else {
                    format!("{repository}:{tag}")
                },
                digest: string(v, "Digest"),
                size_bytes: parse_size(&string(v, "Size")),
                created: string(v, "CreatedAt"),
            }
        })
        .collect()
}

pub fn volumes_from_json(rows: &[Value]) -> Vec<Volume> {
    rows.iter()
        .map(|v| Volume {
            name: string(v, "Name"),
            driver: string(v, "Driver"),
            size_bytes: 0,
            in_use: false,
            mount_point: string(v, "Mountpoint"),
        })
        .collect()
}

pub fn networks_from_json(rows: &[Value]) -> Vec<Network> {
    rows.iter()
        .map(|v| Network {
            name: string(v, "Name"),
            driver: string(v, "Driver"),
            subnet: string(v, "Subnet"),
            gateway: string(v, "Gateway"),
            scope: string(v, "Scope"),
            endpoints: string(v, "Endpoints"),
        })
        .collect()
}

#[async_trait]
impl RuntimeBackend for DockerBackend {
    fn kind(&self) -> BackendKind {
        BackendKind::Docker
    }

    fn capabilities(&self) -> Capabilities {
        Capabilities::docker()
    }

    async fn inventory(&self) -> Result<Inventory> {
        const JSON: &str = "{{json .}}";
        let mut inv = Inventory {
            backend: BackendKind::Docker,
            at: chrono::Local::now().format("%Y-%m-%d %H:%M:%S").to_string(),
            ..Default::default()
        };

        // Each query is isolated: a daemon that refuses one call still shows
        // the rest, with the failure named in `errors`.
        let queries: [(&str, &[&str]); 4] = [
            ("containers", &["ps", "-a", "--format", JSON]),
            ("images", &["images", "--format", JSON]),
            ("volumes", &["volume", "ls", "--format", JSON]),
            ("networks", &["network", "ls", "--format", JSON]),
        ];
        for (key, args) in queries {
            match self.query(args).await {
                Ok(rows) => match key {
                    "containers" => inv.containers = containers_from_json(&rows),
                    "images" => inv.images = images_from_json(&rows),
                    "volumes" => inv.volumes = volumes_from_json(&rows),
                    "networks" => inv.networks = networks_from_json(&rows),
                    _ => {}
                },
                Err(e) => inv.merge_errors(key, format!("{e:#}")),
            }
        }
        Ok(inv)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_docker_ps_json() {
        let rows = parse_lines(
            "{\"ID\":\"abc\",\"Names\":\"web\",\"Image\":\"nginx:latest\",\"State\":\"running\",\"Status\":\"Up 2 hours\",\"CreatedAt\":\"2026-11-09\",\"Ports\":\"80/tcp\",\"Command\":\"nginx\"}\n{\"ID\":\"def\",\"Names\":\"old\",\"Image\":\"alpine\",\"State\":\"exited\",\"Status\":\"Exited (0) 1 day ago\"}\n",
        );
        let containers = containers_from_json(&rows);
        assert_eq!(containers.len(), 2);
        assert_eq!(containers[0].name, "web");
        assert!(containers[0].running);
        assert!(!containers[1].running);
    }

    #[test]
    fn parses_docker_sizes_without_a_space() {
        let rows = parse_lines(
            "{\"ID\":\"sha256:aa\",\"Repository\":\"alpine\",\"Tag\":\"latest\",\"Size\":\"28.6MB\",\"CreatedAt\":\"2026-11-01\"}\n",
        );
        let images = images_from_json(&rows);
        assert_eq!(images[0].reference, "alpine:latest");
        assert_eq!(images[0].size_bytes, parse_size("28.6 MB"));
    }

    #[test]
    fn tolerates_warnings_and_broken_lines() {
        let rows = parse_lines("WARNING: daemon warning\nnot json\n{\"Name\":\"bridge\",\"Driver\":\"bridge\"}\n");
        assert_eq!(rows.len(), 1);
        let networks = networks_from_json(&rows);
        assert_eq!(networks[0].name, "bridge");
    }

    #[test]
    fn volumes_and_networks_map_to_shared_models() {
        let volumes = volumes_from_json(&parse_lines(
            "{\"Name\":\"data\",\"Driver\":\"local\",\"Mountpoint\":\"/var/lib/docker/volumes/data\"}",
        ));
        assert_eq!(volumes[0].mount_point, "/var/lib/docker/volumes/data");
        let networks = networks_from_json(&parse_lines(
            "{\"Name\":\"bridge\",\"Driver\":\"bridge\",\"Scope\":\"local\"}",
        ));
        assert_eq!(networks[0].scope, "local");
    }

    #[test]
    fn parses_docker_stats_into_a_sample() {
        let rows = parse_lines(
            "{\"CPUPerc\":\"2.50%\",\"MemUsage\":\"12.3MiB / 8GiB\",\"NetIO\":\"1kB / 2kB\",\"BlockIO\":\"3kB / 4kB\"}",
        );
        let sample = stats_sample_from_json(&rows);
        assert!((sample.cpu - 2.5).abs() < 0.01);
        assert!(sample.memory > 12.0 && sample.memory < 13.0);
        assert!(sample.network > 0.0);
        assert!(sample.disk > 0.0);
    }

    #[test]
    fn parses_docker_event_lines() {
        let line = r#"{"status":"start","id":"abc123","Type":"container","Action":"start","Actor":{"Attributes":{"name":"web"}}}"#;
        let event = parse_docker_event(line).unwrap();
        assert_eq!(event.target, "web");
        assert_eq!(event.kind, "container:start");
        assert!(parse_docker_event("not json").is_none());
    }

    #[test]
    fn builds_volume_listing_args() {
        let root = volume_listing_args("data", "/");
        assert!(root.iter().any(|a| a == "data:/kstudio-volume"));
        assert_eq!(root.last().unwrap(), "/kstudio-volume");
        let nested = volume_listing_args("data", "/app/logs");
        assert_eq!(nested.last().unwrap(), "/kstudio-volume/app/logs");
    }

    #[test]
    fn parses_ls_listing_into_file_entries() {
        let out = "total 8\ndrwxr-xr-x 2 root root 4096 2026-11-09 12:34 app\n-rw-r--r-- 1 root root 12 2026-11-09 12:35 file.txt\n";
        let entries = parse_file_listing(out);
        assert_eq!(entries.len(), 2);
        assert!(entries[0].directory);
        assert_eq!(entries[0].name, "app");
        assert_eq!(entries[0].size, "4096");
        assert_eq!(entries[1].name, "file.txt");
        assert_eq!(entries[1].size, "12");
        assert_eq!(entries[1].modified, "2026-11-09 12:35");
    }
}
