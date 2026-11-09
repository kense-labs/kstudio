//! kbox CLI adapter for the Runtime page.
//!
//! The GUI is a read-only projection of the runtime plus a command channel:
//! it never writes kbox state files and never keeps a second execution state
//! machine. Every command is spawned with an argument array (never a shell),
//! and only allow-listed subcommands may be sent.
//!
//! Parsing of both JSON and human-readable table output is confined to this
//! module: the UI only ever sees typed records, never column positions.

use std::collections::BTreeMap;
use std::path::PathBuf;
use std::process::Stdio;
use std::sync::{OnceLock, RwLock};
use std::time::Duration;

use serde::{Deserialize, Serialize};
use serde_json::Value;
use tokio::process::Command;

// ---------------------------------------------------------------------------
// User settings (persisted under ~/.config/kstudio/runtime.json)

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct RuntimeSettings {
    /// Empty means "use KBOX_BIN or the default install location".
    pub cli_path: String,
    pub core_secs: u64,
    pub full_secs: u64,
    pub events_enabled: bool,
    /// Optional default registry mirror. `serde(default)` keeps older
    /// runtime.json files readable instead of dropping all their settings.
    #[serde(default)]
    pub registry: String,
}

impl Default for RuntimeSettings {
    fn default() -> Self {
        Self {
            cli_path: String::new(),
            core_secs: 3,
            full_secs: 30,
            events_enabled: true,
            registry: String::new(),
        }
    }
}

/// Prefix a short image reference with the configured registry mirror.
/// Fully qualified references (`docker.io/library/alpine:latest`,
/// `localhost:5000/app`) are left untouched.
pub fn with_registry(registry: &str, image: &str) -> String {
    let host = registry.trim().trim_end_matches('/');
    let image = image.trim();
    if host.is_empty() || image.is_empty() {
        return image.to_string();
    }
    // The app's default reference is fully qualified; a mirror should still
    // replace Docker Hub for it, otherwise configuring a mirror does nothing
    // until the user edits the image field by hand.
    if let Some(rest) = image.strip_prefix("docker.io/library/") {
        return format!("{host}/{rest}");
    }
    if has_registry_host(image) {
        return image.to_string();
    }
    format!("{host}/{image}")
}

fn has_registry_host(image: &str) -> bool {
    let Some((first, _)) = image.split_once('/') else {
        return false;
    };
    first.contains('.') || first.contains(':') || first == "localhost"
}

#[cfg(test)]
mod registry_tests {
    use super::*;

    #[test]
    fn an_empty_mirror_leaves_the_reference_alone() {
        assert_eq!(with_registry("", "alpine:latest"), "alpine:latest");
        assert_eq!(with_registry("  ", " docker.io/library/alpine "), "docker.io/library/alpine");
    }

    #[test]
    fn a_mirror_prefixes_short_names_only() {
        assert_eq!(
            with_registry("mirror.example.com/", "alpine:latest"),
            "mirror.example.com/alpine:latest"
        );
        // A third-party fully qualified reference keeps its own host.
        assert_eq!(
            with_registry("mirror.example.com", "ghcr.io/org/app:1"),
            "ghcr.io/org/app:1"
        );
        assert_eq!(
            with_registry("mirror.example.com", "localhost:5000/app:1"),
            "localhost:5000/app:1"
        );
    }

    #[test]
    fn a_mirror_replaces_the_docker_hub_default() {
        assert_eq!(
            with_registry("mirror.example.com", "docker.io/library/alpine:latest"),
            "mirror.example.com/alpine:latest"
        );
    }

    #[test]
    fn older_settings_files_still_deserialize() {
        let old = r#"{"cli_path":"","core_secs":5,"full_secs":60,"events_enabled":false}"#;
        let parsed: RuntimeSettings = serde_json::from_str(old).unwrap();
        assert_eq!(parsed.core_secs, 5);
        assert!(!parsed.events_enabled);
        assert!(parsed.registry.is_empty());
    }
}

fn settings_path() -> PathBuf {
    let home = std::env::var("HOME").unwrap_or_default();
    PathBuf::from(home).join(".config/kstudio/runtime.json")
}

static SETTINGS: OnceLock<RwLock<RuntimeSettings>> = OnceLock::new();

fn state() -> &'static RwLock<RuntimeSettings> {
    SETTINGS.get_or_init(|| {
        let loaded = std::fs::read_to_string(settings_path())
            .ok()
            .and_then(|text| serde_json::from_str::<RuntimeSettings>(&text).ok())
            .unwrap_or_default();
        RwLock::new(loaded)
    })
}

pub fn settings() -> RuntimeSettings {
    state().read().map(|guard| guard.clone()).unwrap_or_default()
}

pub fn save_settings(value: RuntimeSettings) {
    if let Ok(mut guard) = state().write() {
        *guard = value.clone();
    }
    if let Some(parent) = settings_path().parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    if let Ok(text) = serde_json::to_string_pretty(&value) {
        let _ = std::fs::write(settings_path(), text);
    }
}

pub fn reset_settings() {
    save_settings(RuntimeSettings::default());
}

// ---------------------------------------------------------------------------
// Typed records

#[derive(Clone, Debug, Default)]
pub struct BoxRecord {
    pub id: String,
    pub name: String,
    pub image: String,
    pub status: String,
    pub created: String,
    pub ports: String,
    pub command: String,
}

impl BoxRecord {
    pub fn running(&self) -> bool {
        let status = self.status.to_lowercase();
        // Docker prints "Up 2 hours"; kbox prints "running" / "up".
        status.contains("running") || status == "up" || status.starts_with("up ")
    }

    pub fn label(&self) -> &str {
        if self.name.is_empty() {
            &self.id
        } else {
            &self.name
        }
    }
}

#[derive(Clone, Debug, Default)]
pub struct ImageRecord {
    pub repository: String,
    pub tag: String,
    pub digest: String,
    pub size: String,
    pub pulled: String,
}

#[derive(Clone, Debug, Default)]
pub struct SnapshotRecord {
    pub name: String,
    pub source: String,
    pub size: String,
    pub created: String,
}

#[derive(Clone, Debug, Default)]
pub struct NetworkRecord {
    pub name: String,
    pub driver: String,
    pub subnet: String,
    pub gateway: String,
    pub isolation: String,
    pub endpoints: String,
}

#[derive(Clone, Debug, Default)]
pub struct VolumeRecord {
    pub driver: String,
    pub name: String,
    pub mount_point: String,
    pub in_use_by: String,
}

#[derive(Clone, Debug, Default)]
pub struct ComposeRecord {
    pub name: String,
    pub status: String,
    pub services: String,
}

#[derive(Clone, Debug, Default)]
pub struct ServiceRecord {
    pub name: String,
    pub image: String,
    pub service: String,
    pub status: String,
    pub ports: String,
}

#[derive(Clone, Debug, Default)]
pub struct DiskRow {
    pub kind: String,
    pub total: String,
    pub active: String,
    pub size: String,
    pub reclaimable: String,
}

#[derive(Clone, Debug, Default)]
pub struct PoolRecord {
    pub image: String,
    pub idle: u64,
    pub in_use: u64,
    pub max: u64,
}

#[derive(Clone, Debug, Default)]
pub struct RuntimeEvent {
    pub at: String,
    pub kind: String,
    pub target: String,
    pub detail: String,
}

/// One collected view of the local runtime.
#[derive(Clone, Debug, Default)]
pub struct RuntimeData {
    pub installed: bool,
    pub version: String,
    pub home: String,
    pub virtualization: String,
    pub platform: String,
    pub backend: String,
    pub info: Vec<(String, String)>,
    pub boxes: Vec<BoxRecord>,
    pub images: Vec<ImageRecord>,
    pub snapshots: Vec<SnapshotRecord>,
    pub networks: Vec<NetworkRecord>,
    pub volumes: Vec<VolumeRecord>,
    pub compose: Vec<ComposeRecord>,
    pub df: Vec<DiskRow>,
    pub pool: Vec<PoolRecord>,
    pub stats: String,
    pub errors: BTreeMap<String, String>,
    pub core_at: String,
    pub full_at: String,
}

impl RuntimeData {
    pub fn info_value(&self, key: &str) -> String {
        self.info
            .iter()
            .find(|(k, _)| k == key)
            .map(|(_, v)| v.clone())
            .unwrap_or_default()
    }

    pub fn running_boxes(&self) -> usize {
        self.boxes.iter().filter(|b| b.running()).count()
    }

    pub fn pool_idle(&self) -> u64 {
        self.pool.iter().map(|p| p.idle).sum()
    }

    pub fn pool_in_use(&self) -> u64 {
        self.pool.iter().map(|p| p.in_use).sum()
    }
}

/// Incremental updates: fast state changes often, inventory changes rarely.
#[derive(Clone, Debug)]
pub enum RuntimePatch {
    Core {
        boxes: Vec<BoxRecord>,
        pool: Vec<PoolRecord>,
        stats: String,
        at: String,
        errors: Vec<(String, String)>,
    },
    Full {
        version: String,
        info: Vec<(String, String)>,
        images: Vec<ImageRecord>,
        snapshots: Vec<SnapshotRecord>,
        networks: Vec<NetworkRecord>,
        volumes: Vec<VolumeRecord>,
        compose: Vec<ComposeRecord>,
        df: Vec<DiskRow>,
        at: String,
        errors: Vec<(String, String)>,
    },
}

// ---------------------------------------------------------------------------
// CLI plumbing

/// Where the CLI lives. `KBOX_BIN` lets a source build or a custom prefix be used.
pub fn cli_path() -> PathBuf {
    // An explicit environment override always wins (source builds, test fixtures).
    if let Ok(path) = std::env::var("KBOX_BIN") {
        return PathBuf::from(path);
    }
    let configured = settings().cli_path;
    if !configured.trim().is_empty() {
        return PathBuf::from(configured);
    }
    let home = std::env::var("HOME").unwrap_or_default();
    PathBuf::from(home).join(".kbox/bin/kbox")
}

async fn run(argv: &[&str], timeout: Duration) -> Result<String, String> {
    let mut command = Command::new(cli_path());
    command
        .args(argv)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .kill_on_drop(true)
        .env("NO_COLOR", "1")
        .env("PAGER", "cat");
    let output = tokio::time::timeout(timeout, command.output())
        .await
        .map_err(|_| "命令超时".to_string())?
        .map_err(|e| format!("无法执行 kbox：{e}"))?;
    if output.status.success() {
        Ok(String::from_utf8_lossy(&output.stdout).to_string())
    } else {
        let text = String::from_utf8_lossy(&output.stderr).trim().to_string();
        Err(if text.is_empty() {
            format!("退出码 {}", output.status.code().unwrap_or(-1))
        } else {
            // kbox prints the real reason on the lines after the first one
            // (e.g. "Failed to remove image(s):" then "<ref>: Image not found").
            // Keeping only line one made every failure look identical.
            text.lines().take(4).collect::<Vec<_>>().join(" | ")
        })
    }
}

/// Runs a command, recording its own failure without affecting other fields.
async fn read(label: &str, argv: &[&str], errors: &mut Vec<(String, String)>) -> Option<String> {
    match run(argv, Duration::from_secs(10)).await {
        Ok(text) => Some(text),
        Err(error) => {
            errors.push((label.to_string(), error));
            None
        }
    }
}

/// comfy_table prints columns separated by two or more spaces.
fn columns(line: &str) -> Vec<String> {
    let chars: Vec<char> = line.trim().chars().collect();
    let mut parts = Vec::new();
    let mut start = 0usize;
    let mut i = 0usize;
    while i < chars.len() {
        if chars[i] == ' ' && i + 1 < chars.len() && chars[i + 1] == ' ' {
            let part: String = chars[start..i].iter().collect();
            if !part.trim().is_empty() {
                parts.push(part.trim().to_string());
            }
            while i < chars.len() && chars[i] == ' ' {
                i += 1;
            }
            start = i;
        } else {
            i += 1;
        }
    }
    let tail: String = chars[start..].iter().collect();
    if !tail.trim().is_empty() {
        parts.push(tail.trim().to_string());
    }
    parts
}

fn table_rows(text: &str) -> Vec<Vec<String>> {
    text.lines()
        .filter(|line| !line.trim().is_empty())
        .skip(1)
        .map(columns)
        .filter(|row| !row.is_empty())
        .collect()
}

fn cell(row: &[String], index: usize) -> String {
    row.get(index).cloned().unwrap_or_default()
}

/// One row of `kbox history`: a layer and how it was made.
#[derive(Clone, Debug, Default)]
pub struct ImageLayer {
    pub created: String,
    pub created_by: String,
    pub size: String,
    pub comment: String,
}

/// `kbox image-inspect`, flattened into fields the detail dialog can show
/// without dumping raw JSON at the user.
#[derive(Clone, Debug, Default)]
pub struct ImageInspect {
    pub summary: Vec<(String, String)>,
    pub config: Vec<(String, String)>,
    pub raw: String,
}

pub fn parse_image_history(text: &str) -> Vec<ImageLayer> {
    table_rows(text)
        .iter()
        .map(|r| ImageLayer {
            created: cell(r, 0),
            created_by: cell(r, 1),
            size: cell(r, 2),
            comment: cell(r, 3),
        })
        .collect()
}

fn human_bytes(n: f64) -> String {
    const UNITS: [&str; 5] = ["B", "KB", "MB", "GB", "TB"];
    let mut i = 0;
    let mut v = n;
    while v >= 1024.0 && i < UNITS.len() - 1 {
        v /= 1024.0;
        i += 1;
    }
    if i == 0 {
        format!("{} {}", v as u64, UNITS[i])
    } else {
        format!("{v:.1} {}", UNITS[i])
    }
}

fn json_value(v: &Value) -> String {
    match v {
        Value::Null => "—".into(),
        Value::String(s) => s.clone(),
        Value::Number(n) => n.to_string(),
        Value::Bool(b) => b.to_string(),
        Value::Array(a) if a.is_empty() => "—".into(),
        Value::Array(a) => a.iter().map(json_value).collect::<Vec<_>>().join(", "),
        Value::Object(o) if o.is_empty() => "—".into(),
        Value::Object(o) => o
            .iter()
            .map(|(k, v)| format!("{k}={}", json_value(v)))
            .collect::<Vec<_>>()
            .join("\n"),
    }
}

/// kbox returns an array with one image; older/mock output can be a bare object.
pub fn parse_image_inspect(text: &str) -> ImageInspect {
    let Ok(parsed) = serde_json::from_str::<Value>(text.trim()) else {
        return ImageInspect {
            raw: text.trim().to_string(),
            ..Default::default()
        };
    };
    let raw = serde_json::to_string_pretty(&parsed).unwrap_or_else(|_| text.trim().to_string());
    let image = match &parsed {
        Value::Array(a) => a.first(),
        other => Some(other),
    };
    let Some(image) = image else {
        return ImageInspect {
            raw,
            ..Default::default()
        };
    };
    let obj = image.as_object();
    let get = |k: &str| obj.and_then(|o| o.get(k));

    let mut summary = Vec::new();
    for key in [
        "Reference",
        "Digest",
        "Id",
        "RepoTags",
        "Size",
        "LayerCount",
        "PulledAt",
        "Architecture",
        "Os",
    ] {
        if let Some(v) = get(key) {
            let value = if key == "Size" && v.is_number() {
                human_bytes(v.as_f64().unwrap_or(0.0))
            } else {
                json_value(v)
            };
            if value != "—" {
                summary.push((key.to_string(), value));
            }
        }
    }

    let mut config = Vec::new();
    if let Some(cfg) = get("Config").and_then(Value::as_object) {
        let order = [
            "Cmd",
            "Entrypoint",
            "Env",
            "ExposedPorts",
            "Volumes",
            "WorkingDir",
            "User",
            "StopSignal",
            "Healthcheck",
            "Labels",
            "OnBuild",
        ];
        let mut keys: Vec<String> = order
            .iter()
            .filter(|k| cfg.contains_key(**k))
            .map(|k| k.to_string())
            .collect();
        for k in cfg.keys() {
            if !keys.contains(k) {
                keys.push(k.clone());
            }
        }
        for k in keys {
            if let Some(v) = cfg.get(&k) {
                config.push((k, json_value(v)));
            }
        }
    }
    ImageInspect {
        summary,
        config,
        raw,
    }
}

fn parse_info(text: &str) -> Vec<(String, String)> {
    text.lines()
        .filter_map(|line| {
            line.split_once(": ")
                .map(|(k, v)| (k.trim().to_string(), v.trim().to_string()))
        })
        .collect()
}

fn value_text(value: Option<&Value>) -> String {
    match value {
        None | Some(Value::Null) => String::new(),
        Some(Value::String(s)) => s.clone(),
        Some(other) => other.to_string(),
    }
}

fn field(item: &Value, names: &[&str]) -> String {
    for name in names {
        if let Some(value) = item.get(*name) {
            return value_text(Some(value));
        }
        let lower = name.to_lowercase();
        if let Some(value) = item.get(lower.as_str()) {
            return value_text(Some(value));
        }
    }
    String::new()
}

fn json_array(text: &str) -> Vec<Value> {
    match serde_json::from_str::<Value>(text) {
        Ok(Value::Array(items)) => items,
        Ok(Value::Object(_)) => vec![serde_json::from_str(text).unwrap_or(Value::Null)],
        _ => Vec::new(),
    }
}

fn parse_boxes(text: &str) -> Vec<BoxRecord> {
    json_array(text)
        .iter()
        .map(|item| BoxRecord {
            id: field(item, &["ID", "id", "Id"]),
            name: field(item, &["Names", "names", "Name", "name"]),
            image: field(item, &["Image", "image"]),
            status: field(item, &["Status", "status", "State", "state"]),
            created: field(item, &["Created", "created", "CreatedAt"]),
            ports: field(item, &["Ports", "ports"]),
            command: field(item, &["Command", "command"]),
        })
        .collect()
}

fn parse_snapshots(text: &str) -> Vec<SnapshotRecord> {
    json_array(text)
        .iter()
        .map(|item| SnapshotRecord {
            name: field(item, &["name", "Name", "id", "ID"]),
            source: field(item, &["box", "box_id", "Box", "source"]),
            size: field(item, &["size", "size_bytes", "Size"]),
            created: field(item, &["created_at", "created", "Created"]),
        })
        .collect()
}

fn parse_pool(text: &str) -> Vec<PoolRecord> {
    json_array(text)
        .iter()
        .map(|item| {
            let num = |keys: &[&str]| -> u64 {
                for key in keys {
                    if let Some(value) = item.get(*key) {
                        if let Some(n) = value.as_u64() {
                            return n;
                        }
                        if let Some(s) = value.as_str() {
                            if let Ok(n) = s.parse::<u64>() {
                                return n;
                            }
                        }
                    }
                }
                0
            };
            PoolRecord {
                image: field(item, &["image", "Image"]),
                idle: num(&["idle", "Idle", "ready"]),
                in_use: num(&["in_use", "in-use", "used", "acquired"]),
                max: num(&["max", "Max", "size"]),
            }
        })
        .collect()
}

/// A single line of `kbox events --json`.
pub fn parse_event(line: &str) -> Option<RuntimeEvent> {
    let value: Value = serde_json::from_str(line.trim()).ok()?;
    if !value.is_object() {
        return None;
    }
    let at = field(&value, &["time", "timestamp", "ts", "at"]);
    let kind = field(&value, &["type", "event", "action", "Type", "Event"]);
    let target = field(&value, &["name", "box", "id", "target", "Name"]);
    let detail = field(&value, &["status", "message", "detail", "Status"]);
    Some(RuntimeEvent {
        at: if at.is_empty() {
            chrono::Local::now().format("%H:%M:%S").to_string()
        } else {
            at.chars().take(19).collect()
        },
        kind: if kind.is_empty() { "event".into() } else { kind },
        target,
        detail,
    })
}

/// Fast state: boxes, warm pool and stats. Three processes per tick.
pub async fn collect_core() -> RuntimePatch {
    let mut errors = Vec::new();
    let boxes = read("boxes", &["ps", "-a", "--format", "json"], &mut errors)
        .await
        .map(|t| parse_boxes(&t))
        .unwrap_or_default();
    let pool = read("pool", &["pool", "status", "--json"], &mut errors)
        .await
        .map(|t| parse_pool(&t))
        .unwrap_or_default();
    let stats = read("stats", &["stats"], &mut errors)
        .await
        .unwrap_or_default()
        .trim()
        .to_string();
    RuntimePatch::Core {
        boxes,
        pool,
        stats,
        at: chrono::Local::now().format("%H:%M:%S").to_string(),
        errors,
    }
}

/// Slow inventory: versions, info, images, snapshots, networks, volumes,
/// compose projects and disk usage. Each command fails independently.
pub async fn collect_full() -> RuntimePatch {
    let mut errors = Vec::new();
    let version = read("version", &["version"], &mut errors)
        .await
        .unwrap_or_default()
        .trim()
        .trim_start_matches("kbox version ")
        .to_string();
    let info = read("info", &["info"], &mut errors)
        .await
        .map(|t| parse_info(&t))
        .unwrap_or_default();

    let images = read("images", &["images"], &mut errors)
        .await
        .map(|t| {
            table_rows(&t)
                .iter()
                .map(|r| ImageRecord {
                    repository: cell(r, 0),
                    tag: cell(r, 1),
                    digest: cell(r, 2),
                    size: cell(r, 3),
                    pulled: cell(r, 4),
                })
                .collect()
        })
        .unwrap_or_default();
    let snapshots = read("snapshots", &["snapshot", "ls", "--json"], &mut errors)
        .await
        .map(|t| parse_snapshots(&t))
        .unwrap_or_default();
    let networks = read("networks", &["network", "ls"], &mut errors)
        .await
        .map(|t| {
            table_rows(&t)
                .iter()
                .map(|r| NetworkRecord {
                    name: cell(r, 0),
                    driver: cell(r, 1),
                    subnet: cell(r, 2),
                    gateway: cell(r, 3),
                    isolation: cell(r, 4),
                    endpoints: cell(r, 5),
                })
                .collect()
        })
        .unwrap_or_default();
    let volumes = read("volumes", &["volume", "ls"], &mut errors)
        .await
        .map(|t| {
            table_rows(&t)
                .iter()
                .map(|r| VolumeRecord {
                    driver: cell(r, 0),
                    name: cell(r, 1),
                    mount_point: cell(r, 2),
                    in_use_by: cell(r, 3),
                })
                .collect()
        })
        .unwrap_or_default();
    let compose = read("compose", &["compose", "ls"], &mut errors)
        .await
        .map(|t| {
            table_rows(&t)
                .iter()
                .map(|r| ComposeRecord {
                    name: cell(r, 0),
                    status: cell(r, 1),
                    services: cell(r, 2),
                })
                .collect()
        })
        .unwrap_or_default();
    let df = read("df", &["df"], &mut errors)
        .await
        .map(|t| {
            table_rows(&t)
                .iter()
                .map(|r| DiskRow {
                    kind: cell(r, 0),
                    total: cell(r, 1),
                    active: cell(r, 2),
                    size: cell(r, 3),
                    reclaimable: cell(r, 4),
                })
                .collect()
        })
        .unwrap_or_default();

    RuntimePatch::Full {
        version,
        info,
        images,
        snapshots,
        networks,
        volumes,
        compose,
        df,
        at: chrono::Local::now().format("%H:%M:%S").to_string(),
        errors,
    }
}

/// Services of one compose project. `kbox compose -p <project> ps` prints a table.
pub async fn compose_services(project: &str) -> Vec<ServiceRecord> {
    let Some(text) = read(
        "compose-services",
        &["compose", "-p", project, "ps"],
        &mut Vec::new(),
    )
    .await else {
        return Vec::new();
    };
    table_rows(&text)
        .iter()
        .map(|r| ServiceRecord {
            name: cell(r, 0),
            image: cell(r, 1),
            service: cell(r, 2),
            status: cell(r, 3),
            ports: cell(r, 4),
        })
        .collect()
}

/// One row of a build's step list. kbox has no build-history query, so the
/// builder's own output is the only source; we keep what BuildKit-style logs
/// print and degrade to an empty list (the UI then shows the raw output).
#[derive(Clone, Debug, Default, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct BuildStep {
    /// `[2/4]` or `internal` as printed, when present.
    pub label: String,
    /// The instruction or description, e.g. `RUN pip install ...`.
    pub command: String,
    /// The builder reported this step came from cache.
    pub cached: bool,
    /// Duration as printed, e.g. `0.0s`.
    pub duration: String,
    /// OrbStack hides these behind its "Internal Steps" tab.
    pub internal: bool,
    /// The builder reported this step as the failing one (red status dot).
    pub failed: bool,
}

#[derive(Clone, Debug, Default, serde::Serialize, serde::Deserialize)]
pub struct BuildRecord {
    pub id: String,
    pub name: String,
    pub status: String,
    pub duration_ms: u64,
    /// Wall-clock time of the build (kept for the detail header).
    pub at: String,
    /// Unix seconds, for the "1 week ago" label in the history list.
    pub started_at: i64,
    pub argv: Vec<String>,
    pub log: String,
    pub steps: Vec<BuildStep>,
    pub tag: String,
    pub context: String,
    /// Short `sha256:` image digest printed by `writing image`, e.g. `qvtxsseb6rvo`.
    /// Empty when the builder did not print one.
    pub digest: String,
}

impl BuildRecord {
    pub fn age(&self) -> String {
        relative_time(self.started_at)
    }

    pub fn duration(&self) -> String {
        format_duration(self.duration_ms)
    }

    pub fn cached_steps(&self) -> usize {
        self.steps.iter().filter(|s| s.cached).count()
    }

    pub fn is_ok(&self) -> bool {
        self.status == "completed"
    }

    /// Short human-readable name for a detail header: the image repository
    /// without registry or tag. The full path stays on a secondary line, so a
    /// 100-character build root never becomes the page title.
    pub fn display_name(&self) -> String {
        let repo = self
            .tag
            .rsplit('/')
            .next()
            .unwrap_or_default()
            .split('@')
            .next()
            .unwrap_or_default()
            .split(':')
            .next()
            .unwrap_or_default();
        if !repo.is_empty() {
            return repo.to_string();
        }
        self.name
            .rsplit('/')
            .find(|s| !s.is_empty())
            .unwrap_or(&self.name)
            .to_string()
    }

    /// Last path segment of the build context: the part that actually differs
    /// between builds, unlike the shared `workspace/tmp/staged/...` prefix.
    pub fn short_context(&self) -> String {
        let segment = self
            .context
            .rsplit('/')
            .find(|s| !s.is_empty())
            .unwrap_or(&self.context);
        if segment.is_empty() {
            ".".to_string()
        } else {
            segment.to_string()
        }
    }
}

/// `1200` -> "1.2s", `40` -> "40 ms". Build steps are usually sub-second.
pub fn format_duration(ms: u64) -> String {
    if ms < 1000 {
        format!("{ms} ms")
    } else {
        format!("{:.1}s", ms as f64 / 1000.)
    }
}

/// A short age in Chinese, like the rest of the runtime UI.
pub fn relative_time(at: i64) -> String {
    if at <= 0 {
        return String::new();
    }
    let seconds = chrono::Utc::now().timestamp().saturating_sub(at).max(0);
    match seconds {
        0..=59 => "刚刚".into(),
        60..=3599 => format!("{} 分钟前", seconds / 60),
        3600..=86_399 => format!("{} 小时前", seconds / 3600),
        86_400..=604_799 => format!("{} 天前", seconds / 86_400),
        604_800..=2_591_999 => format!("{} 周前", seconds / 604_800),
        2_592_000..=31_535_999 => format!("{} 个月前", seconds / 2_592_000),
        _ => format!("{} 年前", seconds / 31_536_000),
    }
}

/// The `-t` tag and the build context from `kbox build -t tag path`.
pub fn build_target(argv: &[String]) -> (String, String) {
    let (mut tag, mut context) = (String::new(), String::new());
    let mut i = 0;
    while i < argv.len() {
        match argv[i].as_str() {
            "-t" | "--tag" => {
                if let Some(v) = argv.get(i + 1) {
                    tag = v.clone();
                }
                i += 2;
            }
            "-f" | "--file" => i += 2,
            a if a.starts_with('-') => i += 1,
            a => {
                if a != "build" && context.is_empty() {
                    context = a.to_string();
                }
                i += 1;
            }
        }
    }
    (tag, context)
}

const BUILD_INSTRUCTIONS: &[&str] = &[
    "ADD",
    "ARG",
    "CMD",
    "COPY",
    "ENTRYPOINT",
    "ENV",
    "EXPOSE",
    "FROM",
    "HEALTHCHECK",
    "LABEL",
    "ONBUILD",
    "RUN",
    "SHELL",
    "STOPSIGNAL",
    "USER",
    "VOLUME",
    "WORKDIR",
];

const INTERNAL_MARKERS: &[&str] = &[
    "exporting to image",
    "naming to",
    "writing image",
    "load build definition",
    "load .dockerignore",
    "load metadata for",
    "resolve image config",
    "importing cache manifest",
];

/// Drops BuildKit's `#7 ` prefix from a progress line.
fn strip_build_number(line: &str) -> &str {
    let t = line.trim();
    let Some(rest) = t.strip_prefix('#') else {
        return t;
    };
    rest.trim_start_matches(|c: char| c.is_ascii_digit())
        .trim_start()
}

/// `[2/4] RUN ...` -> ("2/4", "RUN ..."); otherwise ("", line).
fn split_stage(line: &str) -> (String, &str) {
    let t = line.trim();
    if let Some(rest) = t.strip_prefix('[') {
        if let Some(end) = rest.find(']') {
            return (rest[..end].to_string(), rest[end + 1..].trim());
        }
    }
    (String::new(), t)
}

/// "DONE 0.1s" / "exporting layers 0.1s done" -> "0.1s".
fn step_duration(line: &str) -> Option<String> {
    line.split_whitespace().find_map(|word| {
        let w = word.trim_matches(|c: char| c == ',' || c == ';');
        let digits = w.strip_suffix('s')?;
        digits.parse::<f32>().ok().map(|_| w.to_string())
    })
}

/// Pulls a step list out of a builder's log. Tolerant by design: BuildKit
/// `#N [stage M/K] RUN ...`, plain Dockerfile instructions, `CACHED` and
/// `DONE 0.0s` markers all work; anything else yields fewer steps and the UI
/// falls back to the raw output tab.
pub fn parse_build_steps(log: &str) -> Vec<BuildStep> {
    let mut steps: Vec<BuildStep> = Vec::new();
    for raw in log.replace('\r', "\n").lines() {
        let line = strip_build_number(raw.trim());
        if line.is_empty() {
            continue;
        }
        let lower = line.to_ascii_lowercase();
        if lower == "cached" || lower.ends_with(" cached") {
            if let Some(last) = steps.last_mut() {
                last.cached = true;
            }
            continue;
        }
        // BuildKit prints the failing instruction as the last progress line.
        // Mark the step that was in flight so the UI can show a red dot.
        if lower.starts_with("error")
            || lower.contains("did not complete successfully")
            || lower.starts_with("failed to")
        {
            if let Some(last) = steps.last_mut() {
                last.failed = true;
            }
            continue;
        }
        if lower.starts_with("done") || lower.ends_with("done") || lower.contains("exporting") {
            if let Some(duration) = step_duration(line) {
                if let Some(last) = steps.last_mut() {
                    if last.duration.is_empty() {
                        last.duration = duration;
                    }
                }
                continue;
            }
        }
        let (stage, command) = split_stage(line);
        let head = command
            .split_whitespace()
            .next()
            .unwrap_or("")
            .to_ascii_uppercase();
        let instruction = BUILD_INSTRUCTIONS.contains(&head.as_str());
        let internal_stage = stage.contains("internal");
        let internal_marker = INTERNAL_MARKERS.iter().any(|m| lower.contains(m));
        if !(instruction || internal_stage || internal_marker) {
            continue;
        }
        steps.push(BuildStep {
            label: stage,
            command: command.to_string(),
            cached: false,
            duration: String::new(),
            internal: internal_stage || internal_marker || head == "FROM",
            failed: false,
        });
    }
    steps
}

/// Short image digest from a `writing image sha256:...` line. BuildKit's
/// `FROM ...@sha256:` also contains a hash, so only the export line counts.
pub fn build_digest(log: &str) -> String {
    log.lines().find_map(|line| {
        let marker = "writing image sha256:";
        let start = line.find(marker)? + marker.len();
        let hex: String = line[start..]
            .chars()
            .take_while(|c| c.is_ascii_hexdigit())
            .collect();
        (hex.len() >= 12).then(|| hex[..12].to_string())
    })
    .unwrap_or_default()
}

#[cfg(test)]
mod build_tests {
    use super::*;

    #[test]
    fn parses_buildkit_steps_with_cache_and_duration() {
        let log = "\
#1 [internal] load build definition from Dockerfile
#1 DONE 0.0s
#4 [1/4] FROM docker.io/library/python:3.11-slim@sha256:abc
#4 CACHED
#5 [2/4] RUN pip install --no-cache-dir --quiet pytest==8.4.1 jsonschema==23.0 || true
#5 CACHED
#6 [3/4] WORKDIR /workdir
#6 CACHED
#7 exporting to image
#7 exporting layers 0.1s done
#7 DONE 0.1s";
        let steps = parse_build_steps(log);
        let run = steps
            .iter()
            .find(|s| s.command.starts_with("RUN pip"))
            .expect("RUN step");
        assert_eq!(run.label, "2/4");
        assert!(run.cached);
        assert!(!run.internal);
        let export = steps
            .iter()
            .find(|s| s.command.contains("exporting to image"))
            .expect("export step");
        assert!(export.internal);
        assert_eq!(export.duration, "0.1s");
        assert!(
            steps
                .iter()
                .find(|s| s.command.starts_with("FROM"))
                .expect("FROM step")
                .internal
        );
    }

    #[test]
    fn parses_plain_dockerfile_instructions() {
        let steps =
            parse_build_steps("FROM alpine:3\nRUN echo hi\nCOPY . /app\nexporting to image\n");
        assert_eq!(steps.len(), 4);
        assert_eq!(steps[1].command, "RUN echo hi");
        assert!(steps[3].internal);
    }

    #[test]
    fn unknown_logs_produce_no_steps() {
        assert!(parse_build_steps("kbox: image built successfully\nno step data").is_empty());
    }

    #[test]
    fn build_target_reads_tag_and_context() {
        let argv = vec![
            "build".into(),
            "-t".into(),
            "my-app:latest".into(),
            ".".into(),
        ];
        assert_eq!(build_target(&argv), ("my-app:latest".into(), ".".into()));
    }

    #[test]
    fn relative_time_scales() {
        let now = chrono::Utc::now().timestamp();
        assert_eq!(relative_time(now), "刚刚");
        assert_eq!(relative_time(now - 90), "1 分钟前");
        assert_eq!(relative_time(now - 8 * 86_400), "1 周前");
        assert_eq!(relative_time(0), "");
    }

    #[test]
    fn duration_is_human() {
        assert_eq!(format_duration(0), "0 ms");
        assert_eq!(format_duration(400), "400 ms");
        assert_eq!(format_duration(1200), "1.2s");
    }

    #[test]
    fn marks_the_failing_step() {
        let steps = parse_build_steps(
            "#4 [3/3] RUN npm run build\n\
             #4 ERROR: process \"/bin/sh -c npm run build\" did not complete successfully: exit code 1",
        );
        assert_eq!(steps.len(), 1);
        assert!(steps[0].failed);
        assert_eq!(steps[0].command, "RUN npm run build");
    }

    #[test]
    fn digest_only_comes_from_the_export_line() {
        assert_eq!(
            build_digest("#7 writing image sha256:9d1a2b3c4d5e6f7 done"),
            "9d1a2b3c4d5e"
        );
        assert_eq!(build_digest("#3 FROM alpine@sha256:aabbccddeeff001122"), "");
    }

    #[test]
    fn demo_history_covers_every_detail_state() {
        let builds = demo_builds();
        assert_eq!(builds.len(), DEMO_BUILD_COUNT);
        let newest = builds.last().expect("demo history is not empty");
        assert!(newest.is_ok());
        assert_eq!(newest.age(), "3 分钟前");
        // Keep in sync with docs/builds-preview.html: the preview mirrors this
        // parser in JS so the mock renders exactly what the app renders.
        assert_eq!(newest.steps.len(), 7);
        assert_eq!(newest.steps.iter().filter(|s| s.internal).count(), 4);
        assert_eq!(newest.cached_steps(), 2, "the full build has cache hits");
        assert_eq!(newest.digest, "9d1a2b3c4d5e", "the full build exports an image");
        assert!(
            builds
                .iter()
                .any(|b| !b.is_ok() && b.steps.iter().any(|s| s.failed)),
            "a failed build marks its failing step"
        );
        assert!(
            builds.iter().any(|b| b.steps.is_empty()),
            "the legacy log exercises the raw-output fallback"
        );
        assert!(builds.iter().all(|b| !b.argv.is_empty() && !b.log.is_empty()));
    }

    #[test]
    fn short_labels_keep_the_discriminating_part() {
        let builds = demo_builds();
        let newest = builds.last().expect("demo history is not empty");
        assert_eq!(
            newest.display_name(),
            "agent-to-agent-injection-hard-multistep"
        );
        assert_eq!(newest.short_context(), "aster-sec-smoke-88864");
        let alpine = builds
            .iter()
            .find(|b| b.name == "alpine:3.20")
            .expect("alpine build");
        assert_eq!(alpine.display_name(), "alpine");
        assert_eq!(alpine.short_context(), ".");
    }
}

// ---------------------------------------------------------------------------
// Demo build history
//
// kbox has no build-history query, so a fresh install shows an empty Builds
// page. These records let the master/detail UI be reviewed without running a
// real build. Every record goes through `parse_build_steps` / `build_digest`,
// i.e. the demo exercises exactly the same path a real build takes. The UI
// labels them 示例数据, lets the user dismiss them, and never writes them into
// `RuntimeUi::builds` (a real build replaces the whole demo list).

pub const DEMO_BUILD_COUNT: usize = 12;

/// A full BuildKit build: internal steps, cache hits, durations and an export.
const DEMO_LOG_FULL: &str = "\
#1 [internal] load build definition from Dockerfile
#1 DONE 0.0s
#2 [internal] load metadata for docker.io/library/python:3.11-slim
#2 DONE 0.2s
#3 [1/4] FROM docker.io/library/python:3.11-slim@sha256:c9f8b2d7a1e34f0b
#3 CACHED
#4 [2/4] RUN pip install --no-cache-dir --quiet pytest==8.4.1 jsonschema==4.23.0 || true
#4 CACHED
#5 [3/4] RUN mkdir -p /logs/verifier /logs/agent /tests
#5 DONE 0.3s
#6 [4/4] WORKDIR /workdir
#6 DONE 0.1s
#7 exporting to image
#7 exporting layers 0.1s done
#7 writing image sha256:9d1a2b3c4d5e6f70819a2b3c4d5e6f708 0.1s done
#7 DONE 0.2s";

/// Everything hit the cache: the 0.0s / cached case from OrbStack's list.
const DEMO_LOG_QUICK: &str = "\
#1 [internal] load build definition from Dockerfile
#1 DONE 0.0s
#2 [1/2] FROM docker.io/library/alpine:3.20
#2 CACHED
#3 [2/2] RUN echo hello > /etc/motd
#3 CACHED
#4 exporting to image
#4 exporting layers 0.0s done
#4 writing image sha256:a1b2c3d4e5f60718293a4b5c6d7e8f90ab 0.0s done";

/// A failed build: the last step is the one the builder reports as failing.
const DEMO_LOG_FAILED: &str = "\
#1 [internal] load build definition from Dockerfile
#1 DONE 0.0s
#2 [1/3] FROM docker.io/library/node:20-alpine
#2 CACHED
#3 [2/3] COPY package*.json ./
#3 DONE 0.1s
#4 [3/3] RUN npm ci --omit=dev && npm run build
#4 ERROR: process \"/bin/sh -c npm ci --omit=dev && npm run build\" did not complete successfully: exit code 1
------
 > [3/3] RUN npm ci --omit=dev && npm run build:
0.184 npm ERR! code ENOENT
failed to solve: process \"/bin/sh -c npm ci --omit=dev && npm run build\" did not complete successfully";

/// A long build, so the list shows a multi-minute duration.
const DEMO_LOG_SLOW: &str = "\
#1 [internal] load build definition from Dockerfile
#1 DONE 0.1s
#2 [1/5] FROM docker.io/library/rust:1.82-bookworm
#2 DONE 12.4s
#3 [2/5] WORKDIR /workspace
#3 DONE 0.1s
#4 [3/5] COPY . .
#4 DONE 1.2s
#5 [4/5] RUN cargo build --release --locked
#5 DONE 186.3s
#6 [5/5] RUN strip target/release/kstudio
#6 DONE 2.1s
#7 exporting to image
#7 exporting layers 8.4s done
#7 writing image sha256:cc11dd22ee33ff44556677889900aabbcc 8.4s done";

/// A tiny scratch build.
const DEMO_LOG_MINIMAL: &str = "\
#1 [internal] load build definition from Dockerfile
#1 DONE 0.0s
#2 [1/1] FROM scratch
#2 CACHED
#3 exporting to image
#3 writing image sha256:00112233445566778899aabbccddeeff00 0.0s done";

/// Legacy builder output: no parseable steps, so the UI falls back to the
/// 原始输出 tab. Deliberately part of the demo to cover that path too.
const DEMO_LOG_RAW: &str = "\
kbox build: using legacy builder (no BuildKit progress output)
Step 1/3 : FROM alpine:3.20
 ---> Using cache
Successfully built 4a3b2c1d0e9f";

struct DemoSpec {
    name: &'static str,
    tag: &'static str,
    context: &'static str,
    status: &'static str,
    duration_ms: u64,
    seconds_ago: i64,
    log: &'static str,
}

/// Newest first; `demo_builds()` reverses it so the list renders newest on top.
const DEMO_SPECS: &[DemoSpec] = &[
    DemoSpec {
        name: "workspace/kmp/staged/aster-sec-smoke-88864-1793177361/v0.1-agent-to-agent-injection-hard-multistep/environment",
        tag: "docker.io/library/agent-to-agent-injection-hard-multistep:latest",
        context: "./workspace/tmp/staged/aster-sec-smoke-88864",
        status: "completed",
        duration_ms: 4_600,
        seconds_ago: 180,
        log: DEMO_LOG_FULL,
    },
    DemoSpec {
        name: "workspace/kmp/staged/aster-web-smoke-88/environment",
        tag: "kbox/aster-web-smoke:latest",
        context: "./workspace/tmp/staged/aster-web-smoke-88",
        status: "completed",
        duration_ms: 1_200,
        seconds_ago: 3_720,
        log: DEMO_LOG_QUICK,
    },
    DemoSpec {
        name: ".venv/lib/python3.12/site-packages/harbor/environment",
        tag: "harbor/environment:py3.12",
        context: ".venv/lib/python3.12/site-packages/harbor/environment",
        status: "failed",
        duration_ms: 7_500,
        seconds_ago: 7_800,
        log: DEMO_LOG_FAILED,
    },
    DemoSpec {
        name: "workspace/kmp/staged/aster-sec-smoke-83/environment",
        tag: "kbox/aster-sec-smoke-83:latest",
        context: "./workspace/tmp/staged/aster-sec-smoke-83",
        status: "completed",
        duration_ms: 40,
        seconds_ago: 9_000,
        log: DEMO_LOG_QUICK,
    },
    DemoSpec {
        name: "workspace/kmp/staged/aster-sec-smoke-83/runner",
        tag: "kbox/aster-sec-runner:v0.1",
        context: "./workspace/tmp/staged/aster-sec-smoke-83",
        status: "completed",
        duration_ms: 28_000,
        seconds_ago: 86_400,
        log: DEMO_LOG_SLOW,
    },
    DemoSpec {
        name: "workspace/kmp/staged/aster-web-smoke-8/environment",
        tag: "kbox/aster-web-smoke-8:latest",
        context: "./workspace/tmp/staged/aster-web-smoke-8",
        status: "completed",
        duration_ms: 250_600,
        seconds_ago: 172_800,
        log: DEMO_LOG_SLOW,
    },
    DemoSpec {
        name: "workspace/kmp/staged/aster-code-smoke-7/environment",
        tag: "kbox/aster-code-smoke-7:latest",
        context: "./workspace/tmp/staged/aster-code-smoke-7",
        status: "completed",
        duration_ms: 400,
        seconds_ago: 604_800,
        log: DEMO_LOG_MINIMAL,
    },
    DemoSpec {
        name: "workspace/kmp/staged/aster-office-smoke/environment",
        tag: "kbox/aster-office-smoke:latest",
        context: "./workspace/tmp/staged/aster-office-smoke",
        status: "completed",
        duration_ms: 204_300,
        seconds_ago: 691_200,
        log: DEMO_LOG_FULL,
    },
    DemoSpec {
        name: "config/hugepages/aster/docker",
        tag: "kbox/hugepages-aster:latest",
        context: "config/hugepages/aster/docker",
        status: "completed",
        duration_ms: 7_000,
        seconds_ago: 700_000,
        log: DEMO_LOG_RAW,
    },
    DemoSpec {
        name: "workspace/kmp/staged/aster-sec-6579-179/environment",
        tag: "kbox/aster-sec-6579-179:latest",
        context: "./workspace/tmp/staged/aster-sec-6579-179",
        status: "completed",
        duration_ms: 60,
        seconds_ago: 780_000,
        log: DEMO_LOG_QUICK,
    },
    DemoSpec {
        name: "workspace/kmp/staged/aster-code-6591-17/environment",
        tag: "kbox/aster-code-6591-17:latest",
        context: "./workspace/tmp/staged/aster-code-6591-17",
        status: "failed",
        duration_ms: 200,
        seconds_ago: 900_000,
        log: DEMO_LOG_FAILED,
    },
    DemoSpec {
        name: "alpine:3.20",
        tag: "docker.io/library/alpine:3.20",
        context: ".",
        status: "completed",
        duration_ms: 800,
        seconds_ago: 1_209_600,
        log: DEMO_LOG_MINIMAL,
    },
];

/// Build the demo history. Cheap enough to call on every render (no I/O);
/// the UI keeps the result out of the real build log.
pub fn demo_builds() -> Vec<BuildRecord> {
    let now = chrono::Local::now();
    DEMO_SPECS
        .iter()
        .rev()
        .enumerate()
        .map(|(index, spec)| {
            let started = now - chrono::Duration::seconds(spec.seconds_ago);
            let log = spec.log.to_string();
            BuildRecord {
                id: format!("demo-build-{}", index + 1),
                name: spec.name.to_string(),
                status: spec.status.to_string(),
                duration_ms: spec.duration_ms,
                at: started.format("%Y-%m-%d %H:%M").to_string(),
                started_at: started.timestamp(),
                argv: vec![
                    "build".into(),
                    "-t".into(),
                    spec.tag.into(),
                    spec.context.into(),
                ],
                steps: parse_build_steps(&log),
                log,
                tag: spec.tag.to_string(),
                context: spec.context.to_string(),
                digest: build_digest(spec.log),
            }
        })
        .collect()
}

/// One Activity Monitor sample. CPU is a percentage, memory/disk MB, network KB/s.
#[derive(Clone, Copy, Debug, Default)]
pub struct ResourceSample {
    pub cpu: f32,
    pub memory: f32,
    pub network: f32,
    pub disk: f32,
}

#[derive(Clone, Debug, Default)]
pub struct StatRow {
    pub name: String,
    pub cpu: String,
    pub memory: String,
    pub network: f32,
    pub disk: f32,
}

/// `kbox stats` prints one line per box; keep it tolerant of column drift.
pub fn parse_stats(text: &str) -> Vec<StatRow> {
    text.lines()
        .filter(|line| !line.trim().is_empty() && !line.contains("No active"))
        .map(|line| {
            let parts: Vec<&str> = line.split_whitespace().collect();
            let cpu = parts
                .iter()
                .find(|p| p.ends_with('%'))
                .map(|p| p.trim_end_matches('%').to_string())
                .unwrap_or_default();
            let memory = parts
                .iter()
                .find(|p| p.ends_with("MB") || p.ends_with("GB") || p.ends_with("MiB"))
                .map(|p| p.to_string())
                .unwrap_or_default();
            let num_after = |prefix: &str| -> f32 {
                parts
                    .iter()
                    .find(|p| p.starts_with(prefix))
                    .and_then(|p| p.trim_start_matches(prefix).trim_end_matches("KB/s").parse().ok())
                    .unwrap_or(0.)
            };
            StatRow {
                name: parts.first().map(|v| v.to_string()).unwrap_or_default(),
                cpu,
                memory,
                network: num_after("NET="),
                disk: num_after("DISK="),
            }
        })
        .filter(|row| !row.name.is_empty())
        .collect()
}

/// Fold a stats table into one dashboard sample.
pub fn sample_from_stats(rows: &[StatRow]) -> ResourceSample {
    let mut sample = ResourceSample::default();
    for row in rows {
        sample.cpu += row.cpu.parse::<f32>().unwrap_or(0.);
        sample.memory += row
            .memory
            .trim_end_matches("MiB")
            .trim_end_matches("MB")
            .trim()
            .parse::<f32>()
            .unwrap_or(0.);
        sample.network += row.network;
        sample.disk += row.disk;
    }
    sample
}

/// Read-only query that does not enter the operation log (history, inspect, config).
pub async fn query(argv: &[&str]) -> Result<String, String> {
    run(argv, Duration::from_secs(10)).await
}

/// On-demand reads for the Box detail pane.
pub async fn box_logs(name: &str) -> Result<String, String> {
    run(&["logs", "--tail", "100", name], Duration::from_secs(8)).await
}

pub async fn box_inspect(name: &str) -> Result<String, String> {
    run(&["inspect", name], Duration::from_secs(8)).await
}

pub async fn box_stats(name: &str) -> Result<String, String> {
    run(&["stats", "--no-stream", name], Duration::from_secs(8)).await
}

// ---------------------------------------------------------------------------
// Command channel

const ALLOWED_ROOTS: &[&str] = &[
    "ps", "version", "info", "stats", "df", "images", "inspect", "logs", "top", "port",
    "diff", "history", "image-inspect", "start", "stop", "restart", "pause", "unpause",
    "rm", "kill", "rename", "pull", "push", "rmi", "tag", "image-prune", "prune",
    "system-prune", "build", "save", "load", "import", "login", "logout", "commit",
    "export", "network", "volume", "snapshot", "compose", "pool", "update", "monitor",
    "run", "create", "exec", "shell", "attach", "cp", "wait", "port-forward",
    "container-update",
];

/// Commands that must be confirmed by the user before they are sent.
pub fn needs_confirm(argv: &[String]) -> bool {
    let first = argv.first().map(String::as_str).unwrap_or("");
    let pair = argv
        .get(1)
        .map(|second| format!("{first} {second}"))
        .unwrap_or_default();
    matches!(first, "rm" | "kill" | "prune" | "system-prune" | "image-prune" | "rmi" | "update")
        || matches!(pair.as_str(), "network rm" | "volume rm" | "snapshot rm" | "snapshot restore" | "compose down" | "compose rm" | "compose kill" | "pool stop")
        || (first == "compose"
            && argv.iter().any(|a| matches!(a.as_str(), "down" | "rm" | "kill")))
}

/// Validate and run one command. Returns its output or why it was refused.
pub async fn action(argv: &[String]) -> Result<String, String> {
    let Some(first) = argv.first() else {
        return Err("没有命令".into());
    };
    if !ALLOWED_ROOTS.contains(&first.as_str()) {
        return Err(format!("不允许的命令：{first}"));
    }
    if argv
        .iter()
        .any(|a| a.chars().any(|c| matches!(c, ';' | '|' | '&' | '`' | '$' | '\n' | '\r')))
    {
        return Err("参数包含非法字符".into());
    }
    let refs: Vec<&str> = argv.iter().map(String::as_str).collect();
    let text = run(&refs, Duration::from_secs(30)).await?;
    Ok(text.trim().to_string())
}

/// The command as it would appear in a terminal (values of -e are not shown).
pub fn display_command(argv: &[String]) -> String {
    let mut out = String::from("kbox");
    let mut previous = "";
    for arg in argv {
        let shown = if (previous == "-e" || previous == "--env") && arg.contains('=') {
            format!("{}=<redacted>", arg.split('=').next().unwrap_or(""))
        } else {
            arg.clone()
        };
        out.push(' ');
        out.push_str(&shown);
        previous = arg;
    }
    out
}
