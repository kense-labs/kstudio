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
// User settings (persisted alongside KStudio's config.toml)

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
    crate::config::dir_from_env().join("runtime.json")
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

pub fn save_settings(value: RuntimeSettings) -> Result<(), String> {
    let mut guard = state().write().map_err(|e| format!("无法更新运行时设置：{e}"))?;
    let bytes = serde_json::to_vec_pretty(&value).map_err(|e| e.to_string())?;
    crate::config::write_atomic(&settings_path(), &bytes).map_err(|e| format!("运行时设置保存失败：{e}"))?;
    *guard = value;
    Ok(())
}

pub fn reset_settings() -> Result<(), String> {
    save_settings(RuntimeSettings::default())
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

impl ImageRecord {
    pub fn reference(&self) -> String {
        if self.repository == "<none>" || self.tag == "<none>" { self.digest.clone() }
        else if self.tag.is_empty() { self.repository.clone() }
        else { format!("{}:{}", self.repository, self.tag) }
    }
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
    pub pool_running: Option<bool>,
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
        pool_running: Option<bool>,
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
    run_cli(&cli_path(), argv, timeout).await
}

async fn run_cli(cli: &std::path::Path, argv: &[&str], timeout: Duration) -> Result<String, String> {
    run_command(cli, argv, timeout, false).await
}

async fn run_command(cli: &std::path::Path, argv: &[&str], timeout: Duration, include_stderr: bool) -> Result<String, String> {
    let mut command = Command::new(cli);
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
        .map_err(|_| if include_stderr { "命令超时，资源可能已部分变化，请刷新状态后检查".to_string() } else { "命令超时".to_string() })?
        .map_err(|e| format!("无法执行 kbox：{e}"))?;
    if output.status.success() {
        let mut text = String::from_utf8_lossy(&output.stdout).to_string();
        if include_stderr && !output.stderr.is_empty() {
            if !text.is_empty() && !text.ends_with('\n') { text.push('\n'); }
            text.push_str(&String::from_utf8_lossy(&output.stderr));
        }
        Ok(text)
    } else {
        let text = [String::from_utf8_lossy(&output.stdout), String::from_utf8_lossy(&output.stderr)]
            .iter().map(|s| s.trim()).filter(|s| !s.is_empty()).collect::<Vec<_>>().join("\n");
        Err(if text.is_empty() {
            format!("退出码 {}", output.status.code().unwrap_or(-1))
        } else {
            // kbox prints the real reason on the lines after the first one
            // (e.g. "Failed to remove image(s):" then "<ref>: Image not found").
            // Keeping only line one made every failure look identical.
            if include_stderr { text } else { text.lines().take(4).collect::<Vec<_>>().join(" | ") }
        })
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
                in_use: num(&["in_use", "in-use", "used", "leased", "active"]),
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
    // All reads run concurrently: a single stalled kbox command must not
    // stall the whole page (the old serial loop could take 3 x 10s).
    let timeout = Duration::from_secs(5);
    let cli = cli_path();
    let (boxes_result, pool_result, stats_result) = tokio::join!(
        run(&["ps", "-a", "--format", "json"], timeout),
        pool_status(&cli),
        run(&["stats", "--no-stream", "--format", "json"], timeout),
    );
    let mut errors = Vec::new();
    let (pool, pool_running) = match pool_result {
        Ok((pool, running)) => (pool, Some(running)),
        Err(error) => { errors.push(("pool".into(), error)); (Vec::new(), None) }
    };
    let mut take = |label: &str, result: Result<String, String>| -> String {
        match result {
            Ok(text) => text,
            Err(error) => {
                errors.push((label.to_string(), error));
                String::new()
            }
        }
    };
    let boxes = parse_boxes(&take("boxes", boxes_result));
    let stats_result = stats_result.and_then(validate_stats_output);
    let stats = take("stats", stats_result).trim().to_string();
    RuntimePatch::Core {
        boxes,
        pool,
        pool_running,
        stats,
        at: chrono::Local::now().format("%H:%M:%S").to_string(),
        errors,
    }
}

async fn pool_status(cli: &std::path::Path) -> Result<(Vec<PoolRecord>, bool), String> {
    let output = run_cli(cli, &["pool", "status", "--json"], Duration::from_secs(5)).await?;
    let pool = parse_pool(&output);
    if !pool.is_empty() { return Ok((pool, true)); }
    // An empty JSON array also means a live daemon with no warmed images.
    let status = run_cli(cli, &["pool", "status"], Duration::from_secs(5)).await?;
    Ok((pool, status.contains("No warm pools yet") || status.contains("POOL")))
}

pub async fn collect_full() -> RuntimePatch {
    // Slow inventory, but all commands start together: one failure costs one
    // timeout, not eight. Failures are collected per command so a broken
    // engine record degrades gracefully instead of blanking the page.
    let timeout = Duration::from_secs(5);
    let (version_r, info_r, images_r, snapshots_r, networks_r, volumes_r, compose_r, df_r) =
        tokio::join!(
            run(&["version"], timeout),
            run(&["info"], timeout),
            run(&["images"], timeout),
            run(&["snapshot", "ls", "--json"], timeout),
            run(&["network", "ls"], timeout),
            run(&["volume", "ls"], timeout),
            run(&["compose", "ls"], timeout),
            run(&["df"], timeout),
        );
    let mut errors = Vec::new();
    let mut take = |label: &str, result: Result<String, String>| -> String {
        match result {
            Ok(text) => text,
            Err(error) => {
                errors.push((label.to_string(), error));
                String::new()
            }
        }
    };
    let version = take("version", version_r)
        .trim()
        .trim_start_matches("kbox version ")
        .to_string();
    let info = parse_info(&take("info", info_r));
    let images = table_rows(&take("images", images_r))
        .iter()
        .map(|r| ImageRecord {
            repository: cell(r, 0),
            tag: cell(r, 1),
            digest: cell(r, 2),
            size: cell(r, 3),
            pulled: cell(r, 4),
        })
        .collect();
    let snapshots = parse_snapshots(&take("snapshots", snapshots_r));
    let networks = table_rows(&take("networks", networks_r))
        .iter()
        .map(|r| NetworkRecord {
            name: cell(r, 0),
            driver: cell(r, 1),
            subnet: cell(r, 2),
            gateway: cell(r, 3),
            isolation: cell(r, 4),
            endpoints: cell(r, 5),
        })
        .collect();
    let volumes = table_rows(&take("volumes", volumes_r))
        .iter()
        .map(|r| VolumeRecord {
            driver: cell(r, 0),
            name: cell(r, 1),
            mount_point: cell(r, 2),
            in_use_by: cell(r, 3),
        })
        .collect();
    let compose = table_rows(&take("compose", compose_r))
        .iter()
        .map(|r| ComposeRecord {
            name: cell(r, 0),
            status: cell(r, 1),
            services: cell(r, 2),
        })
        .collect();
    let df = table_rows(&take("df", df_r))
        .iter()
        .map(|r| DiskRow {
            kind: cell(r, 0),
            total: cell(r, 1),
            active: cell(r, 2),
            size: cell(r, 3),
            reclaimable: cell(r, 4),
        })
        .collect();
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
pub async fn compose_services(project: &str, file: &str) -> Result<Vec<ServiceRecord>, String> {
    let text = run(&["compose", "-p", project, "-f", file, "ps"], Duration::from_secs(10)).await?;
    Ok(table_rows(&text)
        .iter()
        .map(|r| ServiceRecord {
            name: cell(r, 0),
            image: cell(r, 1),
            service: cell(r, 2),
            status: cell(r, 3),
            ports: cell(r, 4),
        })
        .collect())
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

}

/// One Activity Monitor sample. CPU is percent of one core; memory and cumulative I/O are MiB.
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

fn validate_stats_output(text: String) -> Result<String, String> {
    if text.trim().is_empty() { return Ok("[]".into()); }
    let rows: Vec<Value> = serde_json::from_str(&text).map_err(|e| format!("统计输出不是有效 JSON：{e}"))?;
    for (index, row) in rows.iter().enumerate() {
        if field(row, &["name", "id"]).trim().is_empty() {
            return Err(format!("第 {} 条统计缺少容器名称", index + 1));
        }
        for key in ["cpu_percent", "memory_bytes", "network_rx_bytes", "network_tx_bytes", "block_read_bytes", "block_write_bytes"] {
            if !row.get(key).and_then(Value::as_f64).is_some_and(|v| v.is_finite() && v >= 0. && v <= f32::MAX as f64) {
                return Err(format!("第 {} 条容器统计缺少有效的 {key}", index + 1));
            }
        }
    }
    Ok(text)
}

/// Structured kbox samples; network and disk counters are cumulative MiB.
pub fn parse_stats(text: &str) -> Vec<StatRow> {
    json_array(text).iter().filter(|item| item.is_object()).map(|item| {
        let value = |key: &str| item.get(key).and_then(Value::as_f64).unwrap_or(0.0) as f32;
        StatRow {
            name: field(item, &["name", "id"]),
            cpu: format!("{:.2}", value("cpu_percent")),
            memory: format!("{:.1} MiB", value("memory_bytes") / 1_048_576.),
            network: (value("network_rx_bytes") + value("network_tx_bytes")) / 1_048_576.,
            disk: (value("block_read_bytes") + value("block_write_bytes")) / 1_048_576.,
        }
    }).filter(|row| !row.name.is_empty()).collect()
}

/// Fold a stats table into one dashboard sample.
pub fn sample_from_stats(rows: &[StatRow]) -> ResourceSample {
    let mut sample = ResourceSample::default();
    for row in rows {
        sample.cpu += row.cpu.parse::<f32>().unwrap_or(0.);
        sample.memory += crate::runtime::parse_size(&row.memory) as f32 / 1_048_576.;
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
pub fn subcommand(argv: &[String]) -> &str {
    if argv.first().is_some_and(|a| a == "compose") {
        let mut skip = false;
        for arg in argv.iter().skip(1) {
            if skip { skip = false; continue; }
            if matches!(arg.as_str(), "-p" | "--project-name" | "-f" | "--file") { skip = true; continue; }
            if !arg.starts_with('-') { return arg; }
        }
        ""
    } else { argv.get(1).map(String::as_str).unwrap_or_default() }
}

pub fn needs_confirm(argv: &[String]) -> bool {
    let first = argv.first().map(String::as_str).unwrap_or("");
    let pair = format!("{first} {}", subcommand(argv));
    matches!(first, "rm" | "kill" | "prune" | "system-prune" | "image-prune" | "rmi" | "update")
        || matches!(pair.as_str(), "network rm" | "network disconnect" | "volume rm" | "snapshot rm" | "snapshot restore" | "snapshot prune" | "compose down" | "compose stop" | "compose rm" | "compose kill" | "pool stop")
}

/// Validate one action without running it. Split out so the entire command
/// surface can be covered by unit tests with no engine side effects.
pub fn validate_action_argv(argv: &[String]) -> Result<(), String> {
    let Some(first) = argv.first() else {
        return Err("没有命令".into());
    };
    if !ALLOWED_ROOTS.contains(&first.as_str()) {
        return Err(format!("不允许的命令：{first}"));
    }
    if argv.iter().any(|arg| arg.contains('\0')) {
        return Err("参数不能包含 NUL 字符".into());
    }
    // Guest argv is passed literally; keep management arguments under the
    // existing restriction without rejecting printf formats or literal '$'.
    let management_end = if matches!(first.as_str(), "exec" | "run") {
        argv.iter().position(|arg| arg == "--").unwrap_or(argv.len())
    } else {
        argv.len()
    };
    if argv[..management_end]
        .iter()
        .any(|a| a.chars().any(|c| matches!(c, ';' | '|' | '&' | '`' | '$' | '\n' | '\r')))
    {
        return Err("参数包含非法字符".into());
    }
    Ok(())
}

/// POSIX quoting/escaping only: no expansions, pipes, or shell invocation.
pub fn parse_command(input: &str) -> Result<Vec<String>, String> {
    if input.contains('\0') {
        return Err("命令不能包含 NUL 字符".into());
    }
    let argv = shlex::split(input)
        .ok_or("命令格式无效：请闭合单/双引号，并补全末尾反斜线后的字符")?;
    if argv.first().is_none_or(String::is_empty) {
        return Err("请填写要执行的命令（程序名不能为空）".into());
    }
    Ok(argv)
}

pub fn exec_argv(name: &str, command: &str) -> Result<Vec<String>, String> {
    let mut argv = vec!["exec".into(), name.into(), "--".into()];
    argv.extend(parse_command(command)?);
    validate_action_argv(&argv)?;
    Ok(argv)
}

/// Validate and run one command. Returns its output or why it was refused.
pub async fn action(argv: &[String]) -> Result<String, String> {
    action_with_cli(&cli_path(), argv).await
}

async fn action_with_cli(cli: &std::path::Path, argv: &[String]) -> Result<String, String> {
    validate_action_argv(argv)?;
    if argv.first().is_some_and(|a| a == "pool") && argv.get(1).is_some_and(|a| a == "start") {
        return start_pool(cli, argv, Duration::from_secs(120)).await;
    }
    let refs: Vec<&str> = argv.iter().map(String::as_str).collect();
    let text = run_command(cli, &refs, action_timeout(&argv[0]), true).await?;
    Ok(text.trim().to_string())
}

/// Only commands whose repetition is safe get an immediate retry button.
pub fn retry_safe(argv: &[String]) -> bool {
    let head = argv.first().map(String::as_str).unwrap_or_default();
    matches!(head, "pull" | "push" | "build" | "ps" | "version" | "info" | "stats" | "df" | "images" | "inspect" | "logs" | "top" | "port" | "diff" | "history" | "image-inspect")
        || (matches!(head, "network" | "volume" | "snapshot" | "pool") && argv.get(1).is_some_and(|a| matches!(a.as_str(), "ls" | "inspect" | "status")))
        || (head == "compose" && matches!(subcommand(argv), "config" | "logs" | "ps" | "ls"))
}

async fn start_pool(cli: &std::path::Path, argv: &[String], timeout: Duration) -> Result<String, String> {
    if pool_status(cli).await?.1 {
        return Err("预热池已在运行，请先停止再更改配置".into());
    }
    let stamp = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_nanos();
    let log_path = std::env::temp_dir().join(format!("kstudio-pool-{}-{stamp}.log", std::process::id()));
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    { use std::os::unix::fs::OpenOptionsExt; options.mode(0o600); }
    let log = options.open(&log_path).map_err(|e| format!("无法创建预热池日志：{e}"))?;
    let stderr = log.try_clone().map_err(|e| format!("无法创建预热池日志：{e}"))?;
    // pool start serves in the foreground. It must keep its own output file
    // and survive the task handle once the daemon starts answering status.
    let mut child = Command::new(cli).args(argv).stdin(Stdio::null())
        .stdout(log).stderr(stderr).kill_on_drop(false).env("NO_COLOR", "1")
        .spawn().map_err(|e| format!("无法启动预热池：{e}"))?;
    let started = std::time::Instant::now();
    loop {
        if let Some(status) = child.try_wait().map_err(|e| e.to_string())? {
            let output = std::fs::read_to_string(&log_path).unwrap_or_default();
            return Err(format!("预热池进程已退出（{status}）：{output}\n日志：{}", log_path.display()));
        }
        if let Ok((_, true)) = pool_status(cli).await {
            return Ok(format!("预热池已启动。可在预热池视图查看实例数量。\n进程日志：{}", log_path.display()));
        }
        if started.elapsed() >= timeout {
            // A timeout is not cancellation: keep the process and its log so
            // a late warm-up does not lose its VMs or leave misleading success.
            return Err(format!("等待预热池就绪超时，启动进程仍在运行。请刷新状态，必要时使用 kbox pool stop 停止。\n日志：{}", log_path.display()));
        }
        tokio::time::sleep(Duration::from_millis(250)).await;
    }
}

fn action_timeout(command: &str) -> Duration {
    Duration::from_secs(if matches!(command, "build" | "pull" | "push" | "compose" | "snapshot") { 30 * 60 } else { 30 })
}

#[cfg(test)]
mod action_timeout_tests {
    use super::*;

    #[test]
    fn command_parser_preserves_words_quotes_empty_arguments_and_escapes() {
        for (input, expected) in [
            ("  echo   hello\t中文  ", vec!["echo", "hello", "中文"]),
            ("printf '%s|%s' 'hello world' ''", vec!["printf", "%s|%s", "hello world", ""]),
            (r#"printf "%s" "双引号 参数" """#, vec!["printf", "%s", "双引号 参数", ""]),
            (r#"echo hello\ world 'C:\tmp' \"quoted\""#, vec!["echo", "hello world", r"C:\tmp", "\"quoted\""]),
            (r#"echo '$HOME' '$(id)' `id` * | ; &&"#, vec!["echo", "$HOME", "$(id)", "`id`", "*", "|", ";", "&&"]),
        ] {
            assert_eq!(parse_command(input).unwrap(), expected, "{input}");
        }
    }

    #[test]
    fn command_parser_rejects_incomplete_or_invalid_commands() {
        for input in ["", " \t", "'' arg", "\"\"", "echo 'unfinished", "echo \"unfinished", "echo \\", "echo a\0b"] {
            assert!(parse_command(input).is_err(), "accepted {input:?}");
            assert!(exec_argv("test", input).is_err(), "built partial exec for {input:?}");
        }
    }

    #[test]
    fn guest_arguments_are_literal_but_management_arguments_stay_validated() {
        for verb in ["exec", "run"] {
            let argv = [verb, "target", "--", "printf", "%s|%s", "$(id); & `id`\n", ""].map(String::from);
            assert!(validate_action_argv(&argv).is_ok());
            let display = display_command(&argv);
            assert_eq!(shlex::split(display.strip_prefix("kbox ").unwrap()).unwrap(), argv);
            assert!(validate_action_argv(&[verb.into(), "bad$name".into(), "--".into(), "true".into()]).is_err());
            assert!(validate_action_argv(&[verb.into(), "target".into(), "--".into(), "a\0b".into()]).is_err());
        }
        assert!(validate_action_argv(&["rm".into(), "--".into(), "bad$name".into()]).is_err());
        let shown = display_command(&["run".into(), "-e".into(), "TOKEN=secret value".into(), "alpine".into()]);
        assert!(shown.contains("TOKEN=<redacted>") && !shown.contains("secret value"));
    }

    #[test]
    fn image_transfers_and_builds_have_time_to_finish() {
        for command in ["build", "pull", "push", "compose", "snapshot"] {
            assert_eq!(action_timeout(command), Duration::from_secs(1800));
        }
        assert_eq!(action_timeout("stop"), Duration::from_secs(30));
    }

    #[test]
    fn retries_exclude_operations_that_may_have_created_or_deleted_resources() {
        for args in [vec!["pull", "alpine"], vec!["build", "-t", "app", "."], vec!["pool", "status"], vec!["network", "inspect", "net"], vec!["compose", "-p", "down", "-f", "/tmp/compose.yaml", "config"], vec!["compose", "logs", "--tail", "100"]] {
            assert!(retry_safe(&args.into_iter().map(String::from).collect::<Vec<_>>()));
        }
        for args in [vec!["run", "alpine"], vec!["snapshot", "restore", "snap"], vec!["volume", "rm", "data"], vec!["pool", "start"], vec!["compose", "up"], vec!["compose", "-p", "logs", "down"]] {
            assert!(!retry_safe(&args.into_iter().map(String::from).collect::<Vec<_>>()));
        }
    }

    #[test]
    fn statistics_reject_missing_or_invalid_metrics_without_rejecting_real_zeroes() {
        let valid = serde_json::json!([{"name":"web", "cpu_percent":0, "memory_bytes":0,
            "network_rx_bytes":0,"network_tx_bytes":0,"block_read_bytes":0,"block_write_bytes":0}]);
        assert!(validate_stats_output(valid.to_string()).is_ok());
        assert!(validate_stats_output("[]".into()).is_ok());
        for key in ["cpu_percent", "memory_bytes", "network_rx_bytes", "network_tx_bytes", "block_read_bytes", "block_write_bytes"] {
            for value in [None, Some(Value::Null), Some(Value::String("0".into())), Some(serde_json::json!(-1))] {
                let mut broken = valid.clone();
                if let Some(value) = value { broken[0][key] = value; } else { broken[0].as_object_mut().unwrap().remove(key); }
                assert!(validate_stats_output(broken.to_string()).unwrap_err().contains(key));
            }
        }
        for invalid in ["{}", "not json", "[null]", "[{}]"] {
            assert!(validate_stats_output(invalid.into()).is_err());
        }
    }

    #[test]
    fn statistics_use_reported_percent_bytes_and_cumulative_io() {
        let rows = parse_stats(r#"[{"name":"web","cpu_percent":250.5,"memory_bytes":2147483648,"network_rx_bytes":1048576,"network_tx_bytes":2097152,"block_read_bytes":4194304,"block_write_bytes":0}]"#);
        assert_eq!(rows.len(), 1);
        let sample = sample_from_stats(&rows);
        assert_eq!(sample.cpu, 250.5);
        assert_eq!(sample.memory, 2048.);
        assert_eq!(sample.network, 3.);
        assert_eq!(sample.disk, 4.);
        assert!(parse_stats("BOX ID  NAME  CPU %").is_empty());
        assert!(parse_stats("[]").is_empty());
        let pool = parse_pool(r#"[{"image":"alpine","idle":2,"leased":3,"active":1,"max":8}]"#);
        assert_eq!(pool[0].in_use, 3);
    }

    #[test]
    fn compose_flags_and_project_names_do_not_change_the_operation() {
        let query = ["compose", "-p", "down", "-f", "/tmp/stop/compose.yaml", "config"].map(String::from);
        assert_eq!(subcommand(&query), "config");
        assert!(!needs_confirm(&query));
        let stop = ["compose", "--project-name=shop", "--file=/tmp/compose.yaml", "stop"].map(String::from);
        assert_eq!(subcommand(&stop), "stop");
        assert!(needs_confirm(&stop));
    }

    #[cfg(unix)]
    struct MockCli(PathBuf);

    #[cfg(unix)]
    impl MockCli {
        fn new() -> Self {
            use std::os::unix::fs::PermissionsExt;
            use std::sync::atomic::{AtomicU64, Ordering};
            static NEXT: AtomicU64 = AtomicU64::new(0);
            let stamp = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_nanos();
            let dir = std::env::temp_dir().join(format!("kstudio-cli-mock-{}-{stamp}-{}", std::process::id(), NEXT.fetch_add(1, Ordering::Relaxed)));
            std::fs::create_dir(&dir).unwrap();
            let cli = dir.join("kbox");
            std::fs::write(&cli, r#"#!/bin/sh
work=$(dirname "$0")
case "$1:$2" in
pool:status)
    if [ "$3" != --json ] && [ -f "$work/live-empty" ]; then echo 'No warm pools yet';
    elif [ -f "$work/status" ]; then cat "$work/status"; else echo '[]'; fi ;;
pool:start)
    if [ "$4" = fail ]; then echo 'boot failed' >&2; exit 7; fi
    touch "$work/running"
    if [ "$4" = empty ]; then touch "$work/live-empty";
    elif [ "$4" != pending ]; then echo '[{"image":"alpine","idle":1,"leased":0,"max":2}]' > "$work/status"; fi
    echo 'warming' >&2
    while [ -f "$work/running" ]; do sleep 0.05; done ;;
pool:stop) rm -f "$work/running" "$work/status" "$work/live-empty"; echo stopped ;;
pull:fail) echo download-step; echo network-error >&2; exit 7 ;;
exec:*) printf 'arg=<%s>\n' "$@" ;;
*) printf '%s\n' "$@"; echo diagnostic >&2 ;;
esac
"#).unwrap();
            std::fs::set_permissions(&cli, std::fs::Permissions::from_mode(0o700)).unwrap();
            Self(cli)
        }
    }

    #[cfg(unix)]
    impl Drop for MockCli {
        fn drop(&mut self) { let _ = std::fs::remove_dir_all(self.0.parent().unwrap()); }
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn exec_arguments_reach_the_process_unchanged_without_evaluation() {
        let cli = MockCli::new();
        let argv = exec_argv("test box", r#"printf '%s|%s' 'hello world' '' 中文 '$(id)' a\ b"#).unwrap();
        assert_eq!(argv, ["exec", "test box", "--", "printf", "%s|%s", "hello world", "", "中文", "$(id)", "a b"]);
        let expected = argv.iter().map(|arg| format!("arg=<{arg}>")).collect::<Vec<_>>().join("\n");
        assert_eq!(action_with_cli(&cli.0, &argv).await.unwrap(), expected);
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn resource_commands_preserve_arguments_and_both_output_streams() {
        let cli = MockCli::new();
        for args in [vec!["volume", "create", "data with spaces"], vec!["network", "connect", "net", "web"], vec!["snapshot", "restore", "--name", "restored", "snap"], vec!["compose", "-f", "/tmp/project with spaces/compose.yaml", "up", "-d"]] {
            let expected = format!("{}\ndiagnostic", args.join("\n"));
            let argv = args.into_iter().map(String::from).collect::<Vec<_>>();
            assert_eq!(action_with_cli(&cli.0, &argv).await.unwrap(), expected);
        }
        let error = action_with_cli(&cli.0, &["pull".into(), "fail".into()]).await.unwrap_err();
        assert!(error.contains("download-step") && error.contains("network-error"));
        // Inventory JSON remains uncontaminated by stderr diagnostics.
        assert_eq!(run_cli(&cli.0, &["images"], Duration::from_secs(1)).await.unwrap().trim(), "images");
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn pool_start_finishes_on_readiness_and_reports_exit_or_unconfirmed_start() {
        let cli = MockCli::new();
        let argv = vec!["pool".into(), "start".into(), "--image".into(), "alpine".into()];
        let result = start_pool(&cli.0, &argv, Duration::from_secs(3)).await.unwrap();
        assert!(result.contains("预热池已启动"));
        assert!(cli.0.parent().unwrap().join("running").exists());
        assert!(start_pool(&cli.0, &argv, Duration::from_secs(1)).await.unwrap_err().contains("已在运行"));
        action_with_cli(&cli.0, &["pool".into(), "stop".into()]).await.unwrap();
        let mut failed = argv.clone();
        failed[3] = "fail".into();
        assert!(start_pool(&cli.0, &failed, Duration::from_secs(1)).await.unwrap_err().contains("boot failed"));
        failed[3] = "pending".into();
        assert!(start_pool(&cli.0, &failed, Duration::from_millis(100)).await.unwrap_err().contains("进程仍在运行"));
        action_with_cli(&cli.0, &["pool".into(), "stop".into()]).await.unwrap();
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn a_live_empty_pool_is_ready_and_can_be_stopped() {
        let cli = MockCli::new();
        assert!(!pool_status(&cli.0).await.unwrap().1);
        let argv = ["pool", "start", "--image", "empty"].map(String::from);
        let result = start_pool(&cli.0, &argv, Duration::from_millis(400)).await;
        assert!(pool_status(&cli.0).await.unwrap().1);
        action_with_cli(&cli.0, &["pool".into(), "stop".into()]).await.unwrap();
        assert!(!pool_status(&cli.0).await.unwrap().1);
        assert!(result.is_ok(), "{result:?}");
    }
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
        out.push_str(&shlex::try_quote(&shown).unwrap_or_else(|_| "<invalid NUL>".into()));
        previous = arg;
    }
    out
}
