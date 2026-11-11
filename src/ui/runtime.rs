//! Runtime: the kbox-backed ActivityBar container.
//!
//! One rail icon switches the sidebar to the runtime menu; the page area keeps
//! using the same Route dispatch as the rest of the app. Inventory is a live
//! projection of `kbox` CLI output; management commands go back through a
//! narrow, whitelisted channel with confirmation and masked secrets. The
//! container is a lightweight management console, not a read-only viewer.
//!
//! Fast state (boxes / pool / stats) is polled every 3s, the slow inventory
//! every 30s, and runtime events arrive over a long-lived `kbox events --json`
//! subscription. Each CLI call fails independently.

use std::collections::{HashMap, HashSet, VecDeque};
use std::process::Stdio;
use std::time::Duration;

use gpui::{
    AnyElement, Context, Focusable, FontWeight, Hsla, MouseButton, PathBuilder, SharedString,
    StatefulInteractiveElement, Task, Window, canvas, div, point, prelude::*, px,
};
use tokio::io::{AsyncBufReadExt, BufReader};

use super::arc;
use super::kit::{self, CodeKind, code_line, log_block, Button, ButtonStyle, card, section_title_with_icon};
use super::overview::page;
use super::root::{NAV_LIST_TOP_PAD, Root, Route, nav_group_label};
use super::theme::{ActiveTheme, Theme};
use crate::ops::kbox::{self, RuntimeData, RuntimePatch};

/// Which navigation list the sidebar shows.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum RailContainer {
    #[default]
    Main,
    Runtime,
}

/// The sidebar pages of the runtime container. Compose, Pool and Snapshots
/// are hidden variants reachable by deep link: they are sections of the
/// 容器 page. Builds is its own sidebar page -- an OrbStack-style history of
/// builds started from the app (kbox has no build-history query), with the
/// step list beside it. Activity, Events and System form the 运维 group.
/// Runtime settings live behind the gear button in the window title bar.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum RuntimePage {
    #[default]
    Overview,
    Boxes,
    Compose,
    Pool,
    Images,
    Snapshots,
    Network,
    Volume,
    Builds,
    Activity,
    Events,
    System,
    Commands,
}

impl RailContainer {
    /// Single source of truth for a container's name: the rail menu tooltips
    /// and the sidebar title band use it. The app's brand mark is not a
    /// container button and shows "KStudio" instead. The first container is 开发.
    pub fn label(self) -> &'static str {
        match self {
            RailContainer::Main => "开发",
            RailContainer::Runtime => "运行时",
        }
    }
}

impl RuntimePage {
    pub const ALL: &'static [RuntimePage] = &[
        RuntimePage::Overview,
        RuntimePage::Boxes,
        // Compose and Pool live inside the 容器 page now; their variants stay
        // for deep links and dialog ownership, not as sidebar entries.
        RuntimePage::Images,
        // Snapshots are container state, so they are a section of the 容器
        // page; the variant stays for deep links and dialog ownership.
        RuntimePage::Network,
        RuntimePage::Volume,
        // KStudio's own recent-build log (kbox has no build-history query),
        // shown as a history list on the left and the steps on the right.
        RuntimePage::Builds,
        // 运维 is back in the sidebar: these pages render data that was
        // otherwise collected but invisible (stats charts, events, info, df).
        RuntimePage::Activity,
        RuntimePage::Events,
        RuntimePage::System,
        RuntimePage::Commands,
    ];

    pub fn title(self) -> &'static str {
        match self {
            RuntimePage::Overview => "概览",
            RuntimePage::Boxes => "容器",
            RuntimePage::Compose => "Compose",
            RuntimePage::Pool => "预热池",
            RuntimePage::Images => "镜像",
            RuntimePage::Snapshots => "快照",
            RuntimePage::Network => "网络",
            RuntimePage::Volume => "卷",
            RuntimePage::Builds => "构建",
            RuntimePage::Activity => "活动监控",
            RuntimePage::Events => "事件",
            RuntimePage::System => "系统",
            RuntimePage::Commands => "命令",
        }
    }

    pub fn icon(self) -> &'static str {
        match self {
            // Every visible entry gets its own silhouette: dial, cube,
            // stacked layers, connected nodes, drive, pulse, lines, gear.
            RuntimePage::Overview => "gauge",
            RuntimePage::Boxes => "box",
            RuntimePage::Images => "layers",
            RuntimePage::Network => "network",
            RuntimePage::Volume => "hard-drive",
            RuntimePage::Activity => "activity",
            RuntimePage::Events => "scroll-text",
            RuntimePage::System => "settings",
            RuntimePage::Commands => "terminal",
            RuntimePage::Builds => "hammer",
            // Hidden variants stay unique too, so a promoted page never
            // collides with a visible one.
            RuntimePage::Compose => "workflow",
            RuntimePage::Pool => "zap",
            RuntimePage::Snapshots => "clock",
        }
    }

    pub fn group(self) -> &'static str {
        match self {
            // Compose and Pool are hidden variants (shown inside 容器), so
            // only Overview / Boxes render this group header.
            RuntimePage::Overview | RuntimePage::Boxes | RuntimePage::Compose | RuntimePage::Pool => {
                "工作负载"
            }
            RuntimePage::Images
            | RuntimePage::Snapshots
            | RuntimePage::Network
            | RuntimePage::Volume
            | RuntimePage::Builds => "资源",
            RuntimePage::Activity
            | RuntimePage::Events
            | RuntimePage::System
            | RuntimePage::Commands => "运维",
        }
    }
}

/// A full-window detail sub-page reached from a runtime table row. Details
/// used to be cramped modals; they now own the whole content area, can be
/// navigated back from, and keep the runtime sidebar visible.
#[derive(Clone, PartialEq, Eq, Debug)]
pub enum RuntimeDetail {
    Box(String),
    Image(String),
    Compose(String),
    Build(String),
    Network(String),
    Volume(String),
}

/// Tabs on the build detail pane: OrbStack's "All Steps" / "Internal Steps",
/// plus the raw builder output for logs that have no parseable steps.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum BuildDetailTab {
    #[default]
    AllSteps,
    InternalSteps,
    RawOutput,
}

impl BuildDetailTab {
    pub const ALL: &'static [(BuildDetailTab, &'static str)] = &[
        (BuildDetailTab::AllSteps, "所有步骤"),
        (BuildDetailTab::InternalSteps, "内部步骤"),
        (BuildDetailTab::RawOutput, "原始输出"),
    ];
}

impl RuntimeDetail {
    pub fn parent(&self) -> RuntimePage {
        match self {
            RuntimeDetail::Box(_) => RuntimePage::Boxes,
            RuntimeDetail::Image(_) => RuntimePage::Images,
            RuntimeDetail::Compose(_) => RuntimePage::Compose,
            RuntimeDetail::Build(_) => RuntimePage::Builds,
            RuntimeDetail::Network(_) => RuntimePage::Network,
            RuntimeDetail::Volume(_) => RuntimePage::Volume,
        }
    }

    pub fn key(&self) -> &str {
        match self {
            RuntimeDetail::Box(k)
            | RuntimeDetail::Image(k)
            | RuntimeDetail::Compose(k)
            | RuntimeDetail::Build(k)
            | RuntimeDetail::Network(k)
            | RuntimeDetail::Volume(k) => k,
        }
    }

    pub fn title(&self) -> &'static str {
        match self {
            RuntimeDetail::Box(_) => "容器详情",
            RuntimeDetail::Image(_) => "镜像详情",
            RuntimeDetail::Compose(_) => "项目服务",
            RuntimeDetail::Build(_) => "构建详情",
            RuntimeDetail::Network(_) => "网络详情",
            RuntimeDetail::Volume(_) => "卷详情",
        }
    }
}

/// Which runtime dialog is open. All dialogs use the app-wide `dialogs::frame`
/// shell and the same modal-layer placement as every other KStudio dialog.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum RuntimeDialog {
    #[default]
    None,
    Run,
    ImageActions,
    NetworkActions,
    VolumeActions,
    SnapshotActions,
    PoolActions,
    ComposeActions,
    Settings,
    Confirm,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum DetailTab {
    #[default]
    Overview,
    Logs,
    Stats,
}

impl DetailTab {
    fn title(self) -> &'static str {
        match self {
            DetailTab::Overview => "概览",
            DetailTab::Logs => "日志",
            DetailTab::Stats => "统计",
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum ImageDetailTab {
    #[default]
    Overview,
    Layers,
    Config,
    Raw,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum BoxFilter {
    #[default]
    All,
    Running,
    Stopped,
}

#[derive(Clone, Debug)]
pub struct RuntimeOp {
    pub command: String,
    pub ok: bool,
    pub detail: String,
    pub at: String,
}

/// Severity lives in the shared action contract, so the runtime card and the
/// window-level toast cannot drift apart.
pub use crate::ops::action_contract::NoticeLevel;

#[derive(Clone, Debug)]
pub struct RuntimeNotice {
    pub level: NoticeLevel,
    pub text: String,
}

pub struct RuntimeUi {
    pub data: RuntimeData,
    pub operations: Vec<RuntimeOp>,
    pub pending: Option<Vec<String>>,
    pub busy: bool,
    pub events: VecDeque<kbox::RuntimeEvent>,
    pub loading: bool,
    /// Timestamp of the last runtime patch that reached the UI. A stalled
    /// inventory must not leave the page spinning forever.
    pub last_refresh: String,
    pub selected_box: Option<String>,
    pub detail_tab: DetailTab,
    pub detail_content: String,
    pub detail_loading: bool,
    pub box_filter: BoxFilter,
    pub query: String,
    pub checked: HashSet<String>,
    pub selected_compose: Option<String>,
    pub services: Vec<kbox::ServiceRecord>,
    pub events_enabled: bool,
    pub form: HashMap<&'static str, String>,
    /// Field-level validation errors, keyed by FORM_FIELDS key.
    pub form_errors: HashMap<&'static str, String>,
    pub dialog: RuntimeDialog,
    pub run_flags: HashSet<&'static str>,
    /// Which enum field's preset list is open in the run dialog.
    pub select_open: Option<&'static str>,
    /// Unit for the numeric memory field ("m" or "g").
    pub memory_unit: &'static str,
    /// The run dialog keeps advanced fields collapsed by default.
    pub run_advanced_open: bool,
    pub selected_image: Option<String>,
    pub image_layers: Vec<kbox::ImageLayer>,
    pub image_inspect: kbox::ImageInspect,
    pub image_detail_tab: ImageDetailTab,
    pub image_detail_loading: bool,
    pub log_lines: VecDeque<String>,
    pub log_follow: bool,
    pub log_generation: u64,
    pub exec_output: String,
    pub builds: Vec<kbox::BuildRecord>,
    pub samples: VecDeque<kbox::ResourceSample>,
    pub selected_build: Option<usize>,
    pub build_detail_tab: BuildDetailTab,
    pub build_steps_expanded: bool,
    /// Build history is always the persisted records; there is no demo mode.
    /// Persisted build history. `builds` is only an in-memory view of it.
    pub build_history: crate::runtime::BuildHistory,
    /// Width of the docked resource list; draggable, double-click resets.
    pub detail_width: f32,
    /// Inline toolbar search collapsed to a magnifier until opened.
    pub search_expanded: bool,
    pub notice: Option<RuntimeNotice>,
    /// Bumped on every toast so a stale dismissal timer cannot clear a newer one.
    pub notice_generation: u64,
    /// Per-table sort (column index, descending) and "show all rows" state.
    pub table_sort: HashMap<&'static str, (usize, bool)>,
    pub table_show_all: HashSet<&'static str>,
    /// Current page (zero-based) for tables that opt into paging.
    pub table_page: HashMap<&'static str, usize>,
    /// Raw `inspect` output for network / volume detail sub-pages.
    pub resource_detail: String,
    pub resource_detail_loading: bool,
    /// Event stream filter: None = all kinds.
    pub event_kind: Option<String>,
    /// Screenshot-only state preset: when set, background kbox patches must
    /// not overwrite injected probe data before the frame is captured.
    pub probe_frozen: bool,
}

impl Default for RuntimeUi {
    fn default() -> Self {
        // Real builds survive a restart; demo records never enter this store.
        let build_history = crate::runtime::BuildHistory::load();
        let builds = build_history.records().to_vec();
        Self {
            data: RuntimeData::default(),
            operations: Vec::new(),
            pending: None,
            busy: false,
            events: VecDeque::new(),
            loading: true,
            last_refresh: String::new(),
            selected_box: None,
            detail_tab: DetailTab::default(),
            detail_content: String::new(),
            detail_loading: false,
            box_filter: BoxFilter::default(),
            query: String::new(),
            checked: HashSet::new(),
            selected_compose: None,
            services: Vec::new(),
            events_enabled: kbox::settings().events_enabled,
            form_errors: HashMap::new(),
            form: HashMap::from([
                ("image", DEFAULT_RUN_IMAGE.to_string()),
                ("command", "echo hello".to_string()),
                ("pool_size", "1".to_string()),
                ("pool_max", "2".to_string()),
                ("pool_ttl", "0".to_string()),
                ("registry", kbox::settings().registry.clone()),
            ]),
            dialog: RuntimeDialog::None,
            run_flags: HashSet::from(["--rm"]),
            select_open: None,
            memory_unit: "g",
            run_advanced_open: false,
            selected_image: None,
            image_layers: Vec::new(),
            image_inspect: kbox::ImageInspect::default(),
            image_detail_tab: ImageDetailTab::default(),
            image_detail_loading: false,
            log_lines: VecDeque::new(),
            log_follow: false,
            log_generation: 0,
            exec_output: String::new(),
            builds,
            samples: VecDeque::new(),
            selected_build: None,
            build_detail_tab: BuildDetailTab::default(),
            build_steps_expanded: false,
            build_history,
            detail_width: 300.,
            search_expanded: false,
            notice: None,
            notice_generation: 0,
            table_sort: HashMap::new(),
            table_show_all: HashSet::new(),
            table_page: HashMap::new(),
            resource_detail: String::new(),
            resource_detail_loading: false,
            event_kind: None,
            probe_frozen: false,
        }
    }
}

impl RuntimeUi {
    /// Apply an incremental patch without discarding data from the other scope.
    pub fn apply(&mut self, patch: RuntimePatch) {
        if self.probe_frozen {
            // A screenshot-only state preset owns the view; a late background
            // poll would otherwise replace the injected rows mid-capture.
            return;
        }
        let (scope, errors, at): (&str, Vec<(String, String)>, String) = match patch {
            RuntimePatch::Core {
                boxes,
                pool,
                stats,
                at,
                errors,
            } => {
                self.data.boxes = boxes;
                self.data.pool = pool;
                self.data.stats = stats;
                self.data.core_at = at.clone();
                ("core", errors, at)
            }
            RuntimePatch::Full {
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
                self.data.version = version;
                self.data.info = info;
                self.data.home = self.data.info_value("Home directory");
                self.data.virtualization = self.data.info_value("Virtualization");
                self.data.platform = self.data.info_value("Host platform");
                self.data.backend = self.data.info_value("VM backend");
                self.data.images = images;
                self.data.snapshots = snapshots;
                self.data.networks = networks;
                self.data.volumes = volumes;
                self.data.compose = compose;
                self.data.df = df;
                self.data.full_at = at.clone();
                ("full", errors, at)
            }
        };
        let prefix = format!("{scope}:");
        self.data.errors.retain(|key, _| !key.starts_with(&prefix));
        for (key, value) in errors {
            self.data.errors.insert(format!("{prefix}{key}"), value);
        }
        self.data.installed = kbox::cli_path().exists();
        if !at.is_empty() {
            self.loading = false;
            self.last_refresh = at.to_string();
        }
    }
}

/// Fast/slow tiered polling. One task owns the schedule; each tier produces a
/// patch, so a slow inventory command never blocks box state refreshes.
/// Fast/slow tiered kbox polling. One task owns the schedule; each tier
/// produces a patch, so a slow inventory command never blocks box state
/// refreshes.
pub fn spawn_polling(cx: &mut Context<Root>) -> Task<()> {
    cx.spawn(async move |this, cx| {
        // A fast core patch must land before the slow inventory. If one of
        // collect_full's commands stalls, the page still renders the data
        // we have (and shows the failing commands) instead of spinning
        // forever with an empty version.
        let core = kbox::collect_core().await;
        let _ = this.update(cx, |this: &mut Root, cx| {
            this.runtime.apply(core);
            cx.notify();
        });
        let full = kbox::collect_full().await;
        let _ = this.update(cx, |this: &mut Root, cx| {
            this.runtime.apply(full);
            cx.notify();
        });
        let mut ticks = 0u32;
        loop {
            let config = kbox::settings();
            let core_secs = config.core_secs.clamp(1, 300);
            let full_every = (config.full_secs.max(core_secs) / core_secs).max(1) as u32;
            let core = kbox::collect_core().await;
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.apply(core);
                let stats = kbox::parse_stats(&this.runtime.data.stats);
                let sample = kbox::sample_from_stats(&stats);
                this.runtime.samples.push_back(sample);
                while this.runtime.samples.len() > 64 {
                    this.runtime.samples.pop_front();
                }
                cx.notify();
            });
            ticks += 1;
            if ticks % full_every == 0 {
                let full = kbox::collect_full().await;
                let _ = this.update(cx, |this: &mut Root, cx| {
                    this.runtime.apply(full);
                    cx.notify();
                });
            }
            cx.background_executor()
                .timer(Duration::from_secs(core_secs))
                .await;
        }
    })
}

/// Follows `kbox logs -f` for the selected Box. Restarts when the target or
/// generation changes, so switching Boxes never leaves a stale stream running.
pub fn spawn_log_follow(cx: &mut Context<Root>) -> Task<()> {
    cx.spawn(async move |this, cx| loop {
        let (follow, target, generation) = this
            .update(cx, |this: &mut Root, _| {
                (
                    this.runtime.log_follow,
                    this.runtime.selected_box.clone(),
                    this.runtime.log_generation,
                )
            })
            .unwrap_or((false, None, 0));
        let Some(name) = target.filter(|_| follow) else {
            cx.background_executor()
                .timer(Duration::from_secs(1))
                .await;
            continue;
        };
        let mut command = tokio::process::Command::new(kbox::cli_path());
        command.args(["logs", "-f", "--tail", "50", &name]);
        command
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .env("NO_COLOR", "1");
        if let Ok(mut child) = command.spawn() {
            if let Some(stdout) = child.stdout.take() {
                let mut lines = BufReader::new(stdout).lines();
                loop {
                    let state = this
                        .update(cx, |this: &mut Root, _| {
                            (this.runtime.log_follow, this.runtime.log_generation)
                        })
                        .unwrap_or((false, 0));
                    if !state.0 || state.1 != generation {
                        break;
                    }
                    match tokio::time::timeout(Duration::from_millis(600), lines.next_line()).await {
                        Ok(Ok(Some(line))) => {
                            let _ = this.update(cx, |this: &mut Root, cx| {
                                this.runtime.log_lines.push_back(line);
                                while this.runtime.log_lines.len() > 300 {
                                    this.runtime.log_lines.pop_front();
                                }
                                cx.notify();
                            });
                        }
                        Ok(Ok(None)) | Ok(Err(_)) => break,
                        Err(_) => continue,
                    }
                }
            }
            let _ = child.kill().await;
        }
        cx.background_executor()
            .timer(Duration::from_secs(1))
            .await;
    })
}

/// Long-lived runtime event subscription. Reconnects if the stream ends.
pub fn spawn_events(cx: &mut Context<Root>) -> Task<()> {
    cx.spawn(async move |this, cx| loop {
        if !kbox::settings().events_enabled {
            cx.background_executor()
                .timer(Duration::from_secs(3))
                .await;
            continue;
        }
        let mut command = tokio::process::Command::new(kbox::cli_path());
        command.args(["events", "--json"]);
        command
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .kill_on_drop(true)
            .env("NO_COLOR", "1");
        if let Ok(mut child) = command.spawn() {
            if let Some(stdout) = child.stdout.take() {
                let mut lines = BufReader::new(stdout).lines();
                loop {
                    match lines.next_line().await {
                        Ok(Some(line)) => {
                            let parsed = kbox::parse_event(&line);
                            if let Some(event) = parsed {
                                let _ = this.update(cx, |this: &mut Root, cx| {
                                    this.runtime.events.push_back(event);
                                    while this.runtime.events.len() > super::limits::MAX_LOG_ENTRIES {
                                        this.runtime.events.pop_front();
                                    }
                                    cx.notify();
                                });
                            }
                        }
                        _ => break,
                    }
                }
            }
            let _ = child.wait().await;
        }
        cx.background_executor()
            .timer(Duration::from_secs(3))
            .await;
    })
}

/// Multi-value run fields: edited as removable chips, stored comma-separated
/// so `build_run_argv` and every existing deep link keep working unchanged.
pub const TAG_KEYS: &[&str] = &["volumes", "ports", "env", "labels"];

pub fn is_tag_field(key: &str) -> bool {
    TAG_KEYS.contains(&key)
}

/// A committed multi-value field is still a comma-separated string, so the
/// command builder and every deep link keep working. These helpers are the
/// only place that parses or mutates it.
/// A chip that cannot be turned into a valid kbox argument is marked red
/// instead of silently producing a broken command.
/// Icons for multi-value chips. Kept out of the icon() call so the icon
/// whitelist gate does not mistake field keys for icon names.
pub fn tag_icon(key: &str) -> &'static str {
    match key {
        "volumes" => "hard-drive",
        "ports" => "network",
        "env" => "code",
        _ => "layers",
    }
}

pub fn tag_error(key: &str, value: &str) -> Option<&'static str> {
    match key {
        "volumes" if !value.contains(':') => Some("需要 宿主路径:容器路径"),
        "ports" => {
            let base = value.split('/').next().unwrap_or("");
            if base.is_empty()
                || base
                    .split(':')
                    .any(|part| part.parse::<u16>().is_err())
            {
                Some("端口需为数字，如 8080:80/tcp")
            } else {
                None
            }
        }
        "env" | "labels" if !value.contains('=') => Some("需要 KEY=value 形式"),
        _ => None,
    }
}

pub fn parse_tags(value: &str) -> Vec<String> {
    value
        .split(',')
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(String::from)
        .collect()
}

pub fn commit_tags(current: &str, draft: &str) -> String {
    let mut parts = parse_tags(current);
    for part in parse_tags(draft) {
        if !parts.iter().any(|p| p == &part) {
            parts.push(part);
        }
    }
    parts.join(",")
}

pub fn remove_tag(current: &str, index: usize) -> String {
    let mut parts = parse_tags(current);
    if index < parts.len() {
        parts.remove(index);
    }
    parts.join(",")
}

#[cfg(test)]
mod tag_input_tests {
    use super::*;
    #[test]
    fn tag_validation_catches_bad_shapes() {
        assert!(tag_error("volumes", "/data:/app:ro").is_none());
        assert_eq!(
            tag_error("volumes", "data"),
            Some("需要 宿主路径:容器路径")
        );
        assert!(tag_error("ports", "8080:80/tcp").is_none());
        assert!(tag_error("ports", "80").is_none());
        assert!(tag_error("ports", "abc").is_some());
        assert!(tag_error("env", "LOG_LEVEL=info").is_none());
        assert_eq!(tag_error("labels", "x"), Some("需要 KEY=value 形式"));
    }

    #[test]
    fn tag_commit_and_remove_round_trip() {
        let committed = commit_tags("a,b", "b,c");
        assert_eq!(parse_tags(&committed), vec!["a", "b", "c"]);
        assert_eq!(remove_tag(&committed, 1), "a,c");
    }


    #[test]
    fn run_flag_values_apply_units_and_exclusions() {
        assert_eq!(
            Root::run_flag_value("memory", " 512 ", "g", false),
            Some("512g".into())
        );
        assert_eq!(
            Root::run_flag_value("memory", "512", "m", false),
            Some("512m".into())
        );
        assert_eq!(
            Root::run_flag_value("cpus", "1.5", "g", false),
            Some("1.5".into())
        );
        assert_eq!(Root::run_flag_value("restart", "always", "g", true), None);
        assert_eq!(
            Root::run_flag_value("restart", "always", "g", false),
            Some("always".into())
        );
        assert_eq!(Root::run_flag_value("user", "  ", "g", false), None);
    }

    #[test]
    fn parsing_ignores_blank_entries_and_trims() {
        assert_eq!(parse_tags(" a , ,b,  "), vec!["a", "b"]);
        assert!(parse_tags("").is_empty());
    }

    #[test]
    fn committing_a_draft_dedupes_and_accepts_comma_separated_values() {
        assert_eq!(commit_tags("a,b", " b , c , d "), "a,b,c,d");
        assert_eq!(commit_tags("", "a,a"), "a");
        assert_eq!(commit_tags("a", "  "), "a");
    }

    #[test]
    fn removing_a_chip_keeps_the_other_values() {
        assert_eq!(remove_tag("a,b,c", 1), "a,c");
        assert_eq!(remove_tag("a,b", 9), "a,b");
        assert_eq!(remove_tag("a", 0), "");
    }
}

/// Semantic icon for a runtime action button. One mapping keeps every detail
/// page, batch bar and action dialog on the same visual language.
pub fn action_icon(label: &str) -> Option<&'static str> {
    let icon = if label.contains("删除") || label.contains("移除") {
        "trash-2"
    } else if label.contains("强制停止") {
        "circle-stop"
    } else if label.contains("暂停") {
        "pause"
    } else if label.contains("恢复") {
        "play"
    } else if label.contains("重启") {
        "rotate-ccw"
    } else if label.contains("停止") {
        "square"
    } else if label.contains("启动") || label.contains("运行") {
        "play"
    } else if label.contains("执行") {
        "terminal"
    } else if label.contains("端口转发") {
        "network"
    } else if label.contains("更新") {
        "refresh-cw"
    } else if label.contains("清理") {
        "trash-2"
    } else if label.contains("标签") {
        "pencil"
    } else if label.contains("登出") {
        "user-x"
    } else if label.contains("创建") {
        "plus"
    } else if label.contains("拉取") {
        "arrow-down"
    } else if label.contains("导出") {
        "external-link"
    } else if label.contains("推送") {
        "arrow-up"
    } else if label.contains("构建") {
        "hammer"
    } else if label.contains("校验") {
        "circle-check"
    } else if label.contains("断开") {
        "unplug"
    } else if label.contains("连接") {
        "plug"
    } else if label.contains("登录") {
        "user-check"
    } else if label.contains("刷新") {
        "refresh-cw"
    } else if label.contains("日志") {
        "scroll-text"
    } else {
        return None;
    };
    Some(icon)
}

/// Shared by the run form's initial value, its empty-field fallback and the
/// dialog's TextInput, so the three can never disagree about the default image.
pub const DEFAULT_RUN_IMAGE: &str = "docker.io/library/alpine:latest";

/// Form fields shared by runtime actions. `(key, placeholder)`.
pub const FORM_FIELDS: &[(&str, &str)] = &[
    ("image", "镜像，例如 docker.io/library/alpine:latest"),
    ("name", "容器名称（可选）"),
    ("command", "启动命令（可选）"),
    ("memory", "内存，例如 2g"),
    ("cpus", "CPU 核数"),
    ("user", "用户"),
    ("workdir", "工作目录"),
    ("volumes", "例如 /data:/app:ro"),
    ("ports", "例如 8080:80/tcp"),
    ("env", "例如 LOG_LEVEL=info"),
    ("network", "网络名"),
    ("labels", "例如 team=platform"),
    ("pull_image", "要拉取的镜像"),
    ("build_tag", "构建标签"),
    ("build_path", "Dockerfile 目录"),
    ("net_name", "网络名"),
    ("net_subnet", "子网，例如 10.90.0.0/16"),
    ("net_driver", "驱动"),
    ("net_isolation", "隔离级别"),
    ("vol_name", "卷名"),
    ("connect_box", "容器名"),
    ("snap_name", "快照名"),
    ("snap_box", "来源容器"),
    ("pool_image", "预热镜像"),
    ("pool_size", "size"),
    ("pool_max", "max"),
    ("pool_ttl", "ttl，0 不回收"),
    ("exec_cmd", "在容器内执行的命令"),
    ("host_port", "宿主端口"),
    ("guest_port", "容器端口"),
    ("limit_memory", "内存上限"),
    ("limit_cpus", "CPU 上限"),
    ("registry", "Registry 地址"),
    ("image_tag", "新标签，例如 alpine:dev"),
    ("restart", "重启策略，例如 unless-stopped"),
    ("entrypoint", "覆盖 entrypoint（可选）"),
    ("platform", "平台，例如 linux/arm64"),
    ("hostname", "主机名（可选）"),
];

fn valid_memory(value: &str) -> bool {
    let value = value.trim();
    value.chars().next().is_some_and(|c| c.is_ascii_digit())
        && value
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '.')
}

fn matches_query(query: &str, fields: &[&str]) -> bool {
    let needle = query.trim().to_lowercase();
    needle.is_empty() || fields.iter().any(|f| f.to_lowercase().contains(&needle))
}

fn text(value: impl Into<SharedString>) -> gpui::Div {
    div().child(value.into())
}

fn row(theme: &Theme, label: String, value: String) -> AnyElement {
    div()
        .flex()
        .items_center()
        .justify_between()
        .gap(px(12.))
        .py(px(5.))
        .border_b_1()
        .border_color(theme.border_variant)
        .child(
            text(SharedString::from(label))
                .text_size(px(arc::TEXT_XS))
                .text_color(theme.text_muted)
                .flex_none(),
        )
        .child(
            text(SharedString::from(value))
                .flex_1()
                .min_w(px(0.))
                .truncate()
                .overflow_hidden()
                .text_size(px(arc::TEXT_XS))
                .text_color(theme.text),
        )
        .into_any_element()
}

/// A compact fact chip in the image detail header.
fn detail_chip(theme: &Theme, label: impl Into<SharedString>) -> impl IntoElement {
    div()
        .flex_none()
        .max_w(px(160.))
        .overflow_hidden()
        .px(px(8.))
        .py(px(3.))
        .rounded(kit::corner(6.))
        .bg(theme.element)
        .text_size(px(arc::TEXT_XS))
        .text_color(theme.text_muted)
        .child(kit::chip_text(label.into()))
}

/// Key/value rows. Values use the same Fira Code line renderer as the rest of
/// the runtime container, so long digests and env values wrap without spilling.
fn kv_list(theme: &Theme, rows: &[(String, String)]) -> AnyElement {
    if rows.is_empty() {
        // no-cta: generic key/value component; the calling page owns the action.
        return kit::empty_state(theme, "info", "暂无数据").into_any_element();
    }
    div()
        .flex()
        .flex_col()
        .children(rows.iter().map(|(k, v)| {
            div()
                .flex()
                .gap(px(10.))
                .py(px(5.))
                .border_b_1()
                .border_color(theme.border_variant)
                .child(
                    div()
                        .w(px(96.))
                        .flex_none()
                        .truncate()
                        .text_size(px(arc::TEXT_XS))
                        .text_color(theme.text_muted)
                        .child(k.clone()),
                )
                .child(
                    div()
                        .flex_1()
                        .min_w(px(0.))
                        .children(
                            v.lines()
                                .map(|line| code_line(theme, line, CodeKind::Plain))
                                .collect::<Vec<_>>(),
                        ),
                )
                .into_any_element()
        }))
        .into_any_element()
}

/// Layers as cards: a Dockerfile instruction is far more readable than a
/// fixed-width table squeezed into a 500px dialog.
fn layers_list(theme: &Theme, layers: &[kbox::ImageLayer]) -> AnyElement {
    if layers.is_empty() {
        // no-cta: layer history comes from image metadata, nothing to create.
        return kit::empty_state(theme, "layers", "暂无层历史").into_any_element();
    }
    let total = layers.len();
    div()
        .flex()
        .flex_col()
        .gap(px(8.))
        .children(layers.iter().enumerate().map(|(i, l)| {
            div()
                .p(px(10.))
                .rounded(kit::corner(8.))
                .border_1()
                .border_color(theme.border_variant)
                .bg(theme.element)
                .flex()
                .flex_col()
                .gap(px(5.))
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(8.))
                        .child(
                            div()
                                .flex_1()
                                .min_w(px(0.))
                                .truncate()
                                .text_size(px(arc::TEXT_XS))
                                .text_color(theme.text_muted)
                                .child(format!("#{} · {}", total - i, l.created)),
                        )
                        .child(detail_chip(theme, l.size.clone())),
                )
                .child(code_line(theme, &l.created_by, CodeKind::Plain))
                .when(!l.comment.is_empty(), |d| {
                    d.child(
                        div()
                            .min_w(px(0.))
                            .whitespace_normal()
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_placeholder)
                            .child(l.comment.clone()),
                    )
                })
                .into_any_element()
        }))
        .into_any_element()
}

/// Semantic icon for a metric card, keyed by its label so every call site
/// (overview and activity monitor) gets one without extra parameters.
fn metric_icon(label: &str) -> &'static str {
    match label {
        "运行中容器" => "box",
        "镜像" => "layers",
        "网络 / 卷" | "网络" => "network",
        "需关注" => "triangle-alert",
        "CPU" => "cpu",
        "内存" => "memory-stick",
        "磁盘" => "hard-drive",
        _ => "gauge",
    }
}

/// The command cheat sheet's three groups each get their own glyph.
fn command_group_icon(title: &str) -> &'static str {
    match title {
        "KStudio CLI" => "terminal",
        "kbox 清单与运行" => "list",
        "诊断与排查" => "search",
        _ => "activity",
    }
}

/// Toast severity glyphs: the color is already there, the shape keeps the
/// level readable without relying on color alone.
fn notice_icon(level: NoticeLevel) -> &'static str {
    match level {
        NoticeLevel::Info => "info",
        NoticeLevel::Success => "circle-check",
        NoticeLevel::Error => "triangle-alert",
    }
}

/// One glyph per runtime dialog, matching the page/action that opened it.
fn dialog_icon(kind: RuntimeDialog) -> &'static str {
    match kind {
        RuntimeDialog::Run => "play",
        RuntimeDialog::ImageActions => "layers",
        RuntimeDialog::NetworkActions => "network",
        RuntimeDialog::VolumeActions => "hard-drive",
        RuntimeDialog::SnapshotActions => "clock",
        RuntimeDialog::PoolActions => "zap",
        RuntimeDialog::ComposeActions => "workflow",
        RuntimeDialog::Settings => "settings",
        RuntimeDialog::Confirm => "triangle-alert",
        RuntimeDialog::None => "info",
    }
}

/// Event-stream kind chips: "all" is a list, the rest map to their subject.
fn event_kind_icon(kind: Option<&str>) -> &'static str {
    let Some(kind) = kind else { return "list" };
    if kind.contains("container") || kind.contains("box") {
        "box"
    } else if kind.contains("image") {
        "layers"
    } else if kind.contains("network") {
        "network"
    } else if kind.contains("volume") {
        "hard-drive"
    } else if kind.contains("error") || kind.contains("fail") {
        "triangle-alert"
    } else {
        "info"
    }
}

/// A small labelled section heading ("命令预览", form groups) with an icon.
fn label_with_icon(theme: &Theme, icon_name: &'static str, title: &'static str) -> AnyElement {
    div()
        .flex()
        .items_center()
        .gap(px(6.))
        .child(kit::icon(icon_name, 12., theme.text_muted))
        .child(kit::label(theme, title))
        .into_any_element()
}

/// Tab glyphs on the image detail pane.
fn image_detail_tab_icon(tab: ImageDetailTab) -> &'static str {
    match tab {
        ImageDetailTab::Overview => "info",
        ImageDetailTab::Layers => "layers",
        ImageDetailTab::Config => "sliders-horizontal",
        ImageDetailTab::Raw => "code",
    }
}

fn metric(theme: &Theme, label: &'static str, value: String, foot: impl Into<SharedString>) -> AnyElement {
    let icon_name = metric_icon(label);
    div()
        .flex()
        .flex_col()
        .gap(px(2.))
        .p(px(14.))
        .rounded(kit::corner(8.))
        .bg(theme.element)
        .child(
            div()
                .flex()
                .items_center()
                .gap(px(6.))
                .child(kit::icon(icon_name, 12., theme.text_muted))
                .child(text(label).text_size(px(arc::TEXT_XS)).text_color(theme.text_muted)),
        )
        .child(
            text(SharedString::from(value))
                .text_size(px(arc::TEXT_XL))
                .font_weight(FontWeight::MEDIUM)
                .text_color(theme.text),
        )
        .child(text(foot).text_size(px(arc::TEXT_XS)).text_color(theme.text_placeholder))
        .into_any_element()
}

/// A metric card that drills into its destination page.
fn metric_link(
    theme: &Theme,
    label: &'static str,
    value: String,
    foot: impl Into<SharedString>,
    page: RuntimePage,
    cx: &mut Context<Root>,
) -> AnyElement {
    div()
        .id(SharedString::from(format!("metric-link-{:?}", page)))
        .cursor_pointer()
        .child(metric(theme, label, value, foot))
        .on_click(cx.listener(move |this, _, window, cx| {
            this.navigate(Route::Runtime(page), window, cx)
        }))
        .into_any_element()
}

/// Rows per page for the volume table, the one inventory that routinely runs
/// into the hundreds on a busy machine.
const VOLUME_PAGE_SIZE: usize = 25;

/// Generic typed-record table. Values are materialised once so headers can
/// sort without re-running `cells`, and rows can navigate to a detail page.
fn table_card<T>(
    theme: &Theme,
    title: &'static str,
    headers: &'static [&'static str],
    records: &[T],
    empty: &'static str,
    cells: impl Fn(&T) -> Vec<String>,
    detail: Option<fn(&T) -> RuntimeDetail>,
    sort: Option<(usize, bool)>,
    show_all: bool,
    cx: &mut Context<Root>,
) -> AnyElement {
    table_card_action(
        theme, title, headers, records, empty, cells, None, detail, sort, show_all, cx,
    )
}

/// The same table with explicit column widths: `Some(px)` pins a narrow
/// metadata column, `None` shares the remaining width with the other columns.
/// Long identifiers stay on a single line and show their full value on hover.
fn table_card_widths<T>(
    theme: &Theme,
    title: &'static str,
    headers: &'static [&'static str],
    records: &[T],
    empty: &'static str,
    cells: impl Fn(&T) -> Vec<String>,
    detail: Option<fn(&T) -> RuntimeDetail>,
    sort: Option<(usize, bool)>,
    show_all: bool,
    widths: &'static [Option<f32>],
    // Current page and rows per page. `Some` opts the table into paging
    // instead of the default "first 40 + show the rest" behaviour.
    page: usize,
    page_size: Option<usize>,
    cx: &mut Context<Root>,
) -> AnyElement {
    table_card_impl(
        theme,
        title,
        headers,
        records,
        empty,
        cells,
        None,
        detail,
        sort,
        show_all,
        Some(widths),
        page,
        page_size,
        cx,
    )
}

/// The same table with an optional action in its title row. Every table now
/// supports column sorting, row navigation and an explicit "show the rest"
/// affordance instead of silently dropping everything after 40 rows.
fn table_card_action<T>(
    theme: &Theme,
    title: &'static str,
    headers: &'static [&'static str],
    records: &[T],
    empty: &'static str,
    cells: impl Fn(&T) -> Vec<String>,
    action: Option<AnyElement>,
    detail: Option<fn(&T) -> RuntimeDetail>,
    sort: Option<(usize, bool)>,
    show_all: bool,
    cx: &mut Context<Root>,
) -> AnyElement {
    table_card_impl(
        theme, title, headers, records, empty, cells, action, detail, sort, show_all, None, 0,
        None, cx,
    )
}

fn table_card_impl<T>(
    theme: &Theme,
    title: &'static str,
    headers: &'static [&'static str],
    records: &[T],
    empty: &'static str,
    cells: impl Fn(&T) -> Vec<String>,
    action: Option<AnyElement>,
    detail: Option<fn(&T) -> RuntimeDetail>,
    sort: Option<(usize, bool)>,
    show_all: bool,
    widths: Option<&'static [Option<f32>]>,
    page: usize,
    page_size: Option<usize>,
    cx: &mut Context<Root>,
) -> AnyElement {
    let mut body = card(theme).p(px(14.)).flex().flex_col().gap(px(8.));
    body = body.child(super::table::title_row(theme, title, records.len(), action));
    if records.is_empty() {
        // no-cta: shared table; each caller adds its own CTA after the card.
        body = body.child(kit::empty_state(theme, super::table::table_icon(title), empty));
        return body.into_any_element();
    }

    let values: Vec<Vec<String>> = records.iter().map(cells).collect();
    let mut order: Vec<usize> = (0..records.len()).collect();
    if let Some((col, desc)) = sort {
        order.sort_by(|a, b| {
            let va = values[*a].get(col).map(String::as_str).unwrap_or("");
            let vb = values[*b].get(col).map(String::as_str).unwrap_or("");
            let cmp = va.to_lowercase().cmp(&vb.to_lowercase());
            if desc { cmp.reverse() } else { cmp }
        });
    }

    // Column geometry, header cells and row cells all come from super::table.

    let header = div()
        .flex()
        .gap(px(10.))
        .pb(px(6.))
        .border_b_1()
        .border_color(theme.border_variant)
        .children(headers.iter().enumerate().map(|(i, h)| {
            let active = sort.is_some_and(|(c, _)| c == i);
            let mark = match (active, sort.map(|(_, d)| d)) {
                (true, Some(true)) => " ↓",
                (true, _) => " ↑",
                _ => "",
            };
            let sort_column = i;
            super::table::header_cell(theme, title, i, h, mark, active, widths)
                .on_click(cx.listener(move |this, _, _, cx| {
                    let entry = this
                        .runtime
                        .table_sort
                        .entry(title)
                        .or_insert((sort_column, false));
                    if entry.0 == sort_column {
                        entry.1 = !entry.1;
                    } else {
                        *entry = (sort_column, false);
                    }
                    cx.notify();
                }))
                .into_any_element()
        }));

    // Tables with many rows (139 volumes is common) page instead of mounting
    // everything: 25 rows per page keeps the DOM shallow and scroll stable.
    // "Show all" still wins, and other tables keep the 40-row cap.
    let total = order.len();
    let paged = page_size.filter(|&size| size > 0 && !show_all);
    let (start, limit, page_count, current_page) = match paged {
        Some(size) => {
            let page_count = total.div_ceil(size).max(1);
            let current = page.min(page_count - 1);
            (current * size, size, page_count, current)
        }
        None => (0, if show_all { usize::MAX } else { 40 }, 0, 0),
    };
    let shown = total.saturating_sub(start).min(limit);
    let lines: Vec<AnyElement> = order
        .iter()
        .skip(start)
        .take(limit)
        .map(|&idx| {
            let vals = &values[idx];
            let mut line = super::table::row_container(theme, title, idx, detail.is_some());
            line = line.children(super::table::data_cells(theme, title, idx, vals, widths));
            if let Some(make) = detail {
                let route = make(&records[idx]);
                line = line.on_click(cx.listener(move |this, _, _, cx| {
                    this.open_detail_route(route.clone(), cx);
                }));
            }
            // Every resource table shares the same right-click actions: copy
            // the row's name or a ready-to-run inspect / logs command.
            let row_name = vals.first().cloned().unwrap_or_default();
            let row_kind = match title {
                "容器" => "container",
                "镜像" | "全部镜像" => "image",
                "网络" => "network",
                "卷" => "volume",
                "构建历史" | "构建" => "build",
                _ => "resource",
            }
            .to_string();
            let menu_kind = row_kind.clone();
            let menu_name = row_name.clone();
            line = line.on_mouse_down(MouseButton::Right, {
                super::menu::on_right_click(
                    move || super::menu::MenuTarget::RuntimeResource {
                        kind: row_kind.clone(),
                        name: row_name.clone(),
                    },
                    cx,
                )
            });
            // A visible affordance for the same menu: right-click alone is not
            // discoverable, so every row gets a "..." button as well.
            line = line.child(
                div()
                    .id(SharedString::from(format!("table-{}-row-menu-{}", title, idx)))
                    .flex_none()
                    .w(px(22.))
                    .h(px(20.))
                    .flex()
                    .items_center()
                    .justify_center()
                    .rounded(kit::corner(4.))
                    .cursor_pointer()
                    .child(kit::icon("ellipsis", 13., theme.text))
                    .on_mouse_down(MouseButton::Left, {
                        super::menu::on_right_click(
                            move || super::menu::MenuTarget::RuntimeResource {
                                kind: menu_kind.clone(),
                                name: menu_name.clone(),
                            },
                            cx,
                        )
                    })
                    .into_any_element(),
            );
            line.into_any_element()
        })
        .collect();
    if paged.is_some() && page_count > 1 {
        let max_page = page_count - 1;
        let prev = Button::new(
            SharedString::from(format!("table-{}-prev-page", title)),
            "上一页",
        )
        .icon("arrow-left")
        .style(ButtonStyle::Ghost)
        .disabled(current_page == 0)
        .on_click(cx.listener(move |this, _, _, cx| {
            let entry = this.runtime.table_page.entry(title).or_insert(0);
            *entry = entry.saturating_sub(1);
            cx.notify();
        }));
        let next = Button::new(
            SharedString::from(format!("table-{}-next-page", title)),
            "下一页",
        )
        .icon("arrow-right")
        .style(ButtonStyle::Ghost)
        .disabled(current_page >= max_page)
        .on_click(cx.listener(move |this, _, _, cx| {
            let entry = this.runtime.table_page.entry(title).or_insert(0);
            *entry = (*entry + 1).min(max_page);
            cx.notify();
        }));
        body = body.child(
            div()
                .flex()
                .items_center()
                .gap(px(8.))
                .child(prev)
                .child(
                    div()
                        .text_size(px(arc::TEXT_XS))
                        .text_color(theme.text_muted)
                        .child(format!(
                            "第 {} / {} 页 · 共 {} 条",
                            current_page + 1,
                            page_count,
                            total
                        )),
                )
                .child(next)
                .child(
                    Button::new(
                        SharedString::from(format!("table-{}-show-all", title)),
                        "显示全部",
                    )
                    .icon("list")
                    .style(ButtonStyle::Ghost)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.runtime.table_show_all.insert(title);
                        cx.notify();
                    })),
                ),
        );
    } else if total > shown {
        body = body.child(
            Button::new(
                SharedString::from(format!("table-{}-show-all", title)),
                format!("显示其余 {} 条", total - shown),
            )
            .icon("chevron-down")
            .style(ButtonStyle::Ghost)
            .on_click(cx.listener(move |this, _, _, cx| {
                this.runtime.table_show_all.insert(title);
                cx.notify();
            })),
        );
    }
    body = body.child(header).children(lines);
    body.into_any_element()
}

fn sparkline(values: Vec<f32>, color: Hsla, track: Hsla, width: f32, height: f32) -> AnyElement {
    let (w, h) = (width, height);
    div()
        .relative()
        .w(px(width))
        .h(px(height))
        .child(
            canvas(
                |_, _, _| {},
                move |bounds, _, window, _| {
                    let o = bounds.origin;
                    let at = |x: f32, y: f32| point(o.x + px(x), o.y + px(y));
                    let mut baseline = PathBuilder::stroke(px(1.));
                    baseline.move_to(at(0., h - 1.));
                    baseline.line_to(at(w, h - 1.));
                    if let Ok(p) = baseline.build() {
                        window.paint_path(p, track.opacity(0.55));
                    }
                    let mut grid = PathBuilder::stroke(px(0.5));
                    grid.move_to(at(0., h / 2.));
                    grid.line_to(at(w, h / 2.));
                    if let Ok(p) = grid.build() {
                        window.paint_path(p, track.opacity(0.22));
                    }
                    if values.is_empty() {
                        return;
                    }
                    let max = values.iter().copied().fold(0.0_f32, f32::max).max(1.0);
                    let step = if values.len() > 1 {
                        w / (values.len() - 1) as f32
                    } else {
                        0.
                    };
                    // Smooth Catmull-Rom spline expressed as cubic Beziers.
                    // Control Ys are clamped to each segment's range so a
                    // spike cannot overshoot into a misleading peak.
                    let points: Vec<(f32, f32)> = values
                        .iter()
                        .enumerate()
                        .map(|(i, value)| {
                            let x = i as f32 * step;
                            let y = (h - 4.) - (value / max) * (h - 8.);
                            (x, y)
                        })
                        .collect();
                    let tension = 0.85_f32;
                    let segments: Vec<((f32, f32), (f32, f32), (f32, f32))> = (0..points
                        .len()
                        .saturating_sub(1))
                        .map(|i| {
                            let (x1, y1) = points[i];
                            let (x2, y2) = points[i + 1];
                            let (x0, y0) = if i > 0 {
                                points[i - 1]
                            } else {
                                (x1 - (x2 - x1), y1)
                            };
                            let (x3, y3) = if i + 2 < points.len() {
                                points[i + 2]
                            } else {
                                (x2 + (x2 - x1), y2)
                            };
                            let lo = y1.min(y2);
                            let hi = y1.max(y2);
                            let c1 = (
                                x1 + (x2 - x0) / 6. * tension,
                                (y1 + (y2 - y0) / 6. * tension).clamp(lo, hi),
                            );
                            let c2 = (
                                x2 - (x3 - x1) / 6. * tension,
                                (y2 - (y3 - y1) / 6. * tension).clamp(lo, hi),
                            );
                            ((x2, y2), c1, c2)
                        })
                        .collect();
                    let last = *points.last().unwrap();

                    // A soft area under the curve makes this a chart rather
                    // than a bare line, while keeping the flat design language.
                    let mut area = PathBuilder::fill();
                    area.move_to(at(points[0].0, h - 1.));
                    area.line_to(at(points[0].0, points[0].1));
                    for &((x2, y2), c1, c2) in &segments {
                        area.cubic_bezier_to(at(x2, y2), at(c1.0, c1.1), at(c2.0, c2.1));
                    }
                    area.line_to(at(last.0, h - 1.));
                    area.close();
                    if let Ok(p) = area.build() {
                        window.paint_path(p, color.opacity(0.14));
                    }

                    let mut path = PathBuilder::stroke(px(1.5));
                    path.move_to(at(points[0].0, points[0].1));
                    for &((x2, y2), c1, c2) in &segments {
                        path.cubic_bezier_to(at(x2, y2), at(c1.0, c1.1), at(c2.0, c2.1));
                    }
                    if let Ok(p) = path.build() {
                        window.paint_path(p, color);
                    }
                    let mut dot = PathBuilder::fill();
                    dot.move_to(at(last.0, last.1 - 2.5));
                    dot.line_to(at(last.0 + 2.5, last.1));
                    dot.line_to(at(last.0, last.1 + 2.5));
                    dot.line_to(at(last.0 - 2.5, last.1));
                    dot.close();
                    if let Ok(p) = dot.build() {
                        window.paint_path(p, color);
                    }
                },
            )
            .absolute()
            .top_0()
            .left_0()
            .w(px(width))
            .h(px(height)),
        )
        .into_any_element()
}

impl Root {
    /// Single entry point for every runtime toast: severity drives colour and
    /// lifetime, and a generation counter keeps stale timers from clearing a
    /// newer message. Error toasts stay until the user dismisses them.
    fn set_notice(
        &mut self,
        level: NoticeLevel,
        message: impl Into<String>,
        cx: &mut Context<Self>,
    ) {
        self.runtime.notice_generation = self.runtime.notice_generation.wrapping_add(1);
        let generation = self.runtime.notice_generation;
        self.runtime.notice = Some(RuntimeNotice {
            level,
            text: message.into(),
        });
        cx.notify();
        if level == NoticeLevel::Error {
            return;
        }
        let task = cx.spawn(async move |this, cx| {
            cx.background_executor()
                .timer(super::limits::NOTICE_TTL)
                .await;
            let _ = this.update(cx, |this: &mut Root, cx| {
                if this.runtime.notice_generation == generation {
                    this.runtime.notice = None;
                    cx.notify();
                }
            });
        });
        task.detach();
    }

    fn runtime_collect(&mut self, cx: &mut Context<Self>) {
        let task = cx.spawn(async move |this, cx| {
            let core = kbox::collect_core().await;
            let full = kbox::collect_full().await;
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.apply(core);
                this.runtime.apply(full);
                cx.notify();
            });
        });
        task.detach();
    }

    pub(super) fn runtime_refresh(&mut self, cx: &mut Context<Self>) {
        self.runtime.loading = true;
        self.runtime_collect(cx);
        cx.notify();
    }

    /// A user action runs straight away; only irreversible operations ask first.
    pub(super) fn runtime_start(&mut self, argv: Vec<String>, cx: &mut Context<Self>) {
        // The shared contract owns the "does this need a confirmation"
        // decision; kbox::needs_confirm is only a fallback for argv shapes
        // that have no registered action yet.
        let needs = Self::runtime_action_id(&argv)
            .map(|(id, _)| crate::ops::action_contract::needs_confirm(id))
            .unwrap_or_else(|| kbox::needs_confirm(&argv));
        if needs {
            self.runtime.pending = Some(argv);
            self.runtime.dialog = RuntimeDialog::Confirm;
            cx.notify();
        } else {
            self.runtime.pending = Some(argv);
            self.runtime_execute(cx);
        }
    }

    pub(super) fn runtime_execute(&mut self, cx: &mut Context<Self>) {
        let Some(argv) = self.runtime.pending.take() else {
            return;
        };
        let label = kbox::display_command(&argv);
        let engine = self.engine.clone();
        let op = engine.begin_op("kbox", label.clone(), None, None);
        let is_build = argv.first().is_some_and(|v| v == "build");
        let started = std::time::Instant::now();
        self.runtime.busy = true;
        let task = cx.spawn(async move |this, cx| {
            let result = kbox::action(&argv).await;
            let ok = result.is_ok();
            let detail = match &result {
                Ok(out) if out.is_empty() => "完成".to_string(),
                Ok(out) => out.chars().take(300).collect(),
                Err(error) => error.clone(),
            };
            engine.op_log(op, detail.clone());
            engine.op_finish(op, if ok { Ok(()) } else { Err(detail.clone()) });
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.operations.push(RuntimeOp {
                    command: label.clone(),
                    ok,
                    detail: detail.clone(),
                    at: chrono::Local::now().format("%H:%M:%S").to_string(),
                });
                // The in-memory log is unbounded otherwise; the card shows 12.
                if this.runtime.operations.len() > super::limits::MAX_LOG_ENTRIES {
                    let drain = this.runtime.operations.len() - super::limits::MAX_LOG_ENTRIES;
                    this.runtime.operations.drain(..drain);
                }
                if is_build {
                    this.record_build(&argv, ok, started.elapsed().as_millis() as u64, &detail);
                }
                this.runtime.busy = false;
                this.runtime.dialog = RuntimeDialog::None;
                let level = if ok { NoticeLevel::Success } else { NoticeLevel::Error };
                let message = if ok {
                    "操作完成".to_string()
                } else {
                    format!("操作失败：{detail}")
                };
                this.set_notice(level, message, cx);
            });
            let core = kbox::collect_core().await;
            let full = kbox::collect_full().await;
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.apply(core);
                this.runtime.apply(full);
                cx.notify();
            });
        });
        task.detach();
    }

    fn select_box(&mut self, name: String, cx: &mut Context<Self>) {
        self.runtime.selected_box = Some(name.clone());
        self.runtime.dialog = RuntimeDialog::None;
        self.runtime.detail_tab = DetailTab::Overview;
        self.runtime.detail_content.clear();
        self.load_detail(cx);
        self.show(Route::RuntimeDetail(RuntimeDetail::Box(name)), cx);
    }

    pub(super) fn load_detail(&mut self, cx: &mut Context<Self>) {
        let Some(name) = self.runtime.selected_box.clone() else {
            return;
        };
        let tab = self.runtime.detail_tab;
        self.runtime.detail_loading = true;
        let task = cx.spawn(async move |this, cx| {
            let result = match tab {
                DetailTab::Overview => kbox::box_inspect(&name).await,
                DetailTab::Logs => kbox::box_logs(&name).await,
                DetailTab::Stats => kbox::box_stats(&name).await,
            };
            let content = match result {
                Ok(value) if !value.trim().is_empty() => value,
                Ok(_) => "无输出".to_string(),
                Err(error) => error,
            };
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.detail_content = content;
                this.runtime.detail_loading = false;
                cx.notify();
            });
        });
        task.detach();
    }

    /// Keyboard navigation between runtime pages (GPUI has no AX bridge).
    pub(super) fn runtime_step_page(
        &mut self,
        delta: i32,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if self.active_container != RailContainer::Runtime {
            return;
        }
        let current = match &self.route {
            Route::Runtime(page) => *page,
            _ => return,
        };
        let pages = RuntimePage::ALL;
        let index = pages.iter().position(|p| *p == current).unwrap_or(0) as i32;
        let next = (index + delta).rem_euclid(pages.len() as i32) as usize;
        self.navigate(Route::Runtime(pages[next]), window, cx);
    }

    /// The sidebar shown while the Runtime rail icon is active.
    pub(super) fn render_runtime_sidebar(&mut self, cx: &mut Context<Self>) -> AnyElement {
        let theme = cx.theme();
        let data = &self.runtime.data;
        let active = match &self.route {
            Route::Runtime(page) => Some(*page),
            Route::RuntimeDetail(detail) => Some(detail.parent()),
            _ => None,
        };
        let mut items: Vec<AnyElement> = Vec::new();
        let mut last_group = "";
        let build_count = self.runtime.builds.len();
        for item in RuntimePage::ALL {
            if item.group() != last_group {
                let first = items.is_empty();
                items.push(nav_group_label(&theme, item.group(), first).into_any_element());
                last_group = item.group();
            }
            let selected = active == Some(*item);
            let count = match item {
                RuntimePage::Boxes if !data.boxes.is_empty() => Some(data.boxes.len()),
                RuntimePage::Images if !data.images.is_empty() => Some(data.images.len()),
                RuntimePage::Snapshots if !data.snapshots.is_empty() => Some(data.snapshots.len()),
                RuntimePage::Compose if !data.compose.is_empty() => Some(data.compose.len()),
                RuntimePage::Pool if !data.pool.is_empty() => Some(data.pool.len()),
                RuntimePage::Network if !data.networks.is_empty() => Some(data.networks.len()),
                RuntimePage::Volume if !data.volumes.is_empty() => Some(data.volumes.len()),
                RuntimePage::Builds if build_count > 0 => Some(build_count),
                _ => None,
            };
            let page = *item;
            let mut line = div()
                .id(SharedString::from(format!("runtime-nav-{}", page.title())))
                .flex()
                .items_center()
                .gap(px(10.))
                .h(px(30.))
                .px(px(10.))
                .rounded(kit::corner(8.))
                .cursor_pointer()
                .text_size(px(13.))
                .text_color(if selected { theme.text } else { theme.text_muted })
                .when(selected, |d| d.bg(theme.element_selected))
                .when(!selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
                .child(kit::icon(page.icon(), arc::ICON_SM, theme.text_muted))
                .child(page.title())
                .child(div().flex_1());
            if let Some(n) = count {
                line = line.child(
                    div()
                        .text_size(px(arc::TEXT_XS))
                        .font_family(arc::mono())
                        .text_color(theme.text_placeholder)
                        .child(SharedString::from(n.to_string())),
                );
            }
            line = line.on_click(cx.listener(move |this, _, window, cx| {
                this.navigate(Route::Runtime(page), window, cx);
            }));
            items.push(line.into_any_element());
        }

        div()
            .id("runtime-sidebar")
            .flex()
            .flex_col()
            .flex_none()
            .w(px(self.sidebar_width))
            .h_full()
            .min_h(px(0.))
            .bg(theme.sidebar)
            .border_r_1()
            .border_color(theme.border_variant)
            // Same title band as the 开发 sidebar: fixed height, a separator
            // and window dragging, so switching containers doesn't move the
            // navigation underneath by a few pixels.
            .child(
                div()
                    .id("runtime-sidebar-header")
                    .flex_none()
                    .flex()
                    .items_center()
                    .h(px(super::activity_bar::TITLEBAR_HEIGHT))
                    .px(px(16.))
                    .border_b_1()
                    .border_color(theme.border_variant)
                    .on_mouse_down(MouseButton::Left, |e, window, cx| {
                        super::title_bar_press(e, window, cx)
                    })
                    .child(
                        div()
                            .flex_1()
                            .min_w(px(0.))
                            .truncate()
                            .text_size(px(14.))
                            .font_weight(FontWeight::SEMIBOLD)
                            .text_color(theme.text)
                            .child(RailContainer::Runtime.label()),
                    ),
            )
            .child(
                div()
                    .id("runtime-nav-list")
                    .flex()
                    .flex_col()
                    .gap(px(2.))
                    .px(px(10.))
                    .pt(px(NAV_LIST_TOP_PAD))
                    .flex_1()
                    .min_h(px(0.))
                    .overflow_y_scroll()
                    .children(items),
            )
            .into_any_element()
    }

    /// Health of the kbox CLI behind this container. It lives in the window
    /// title bar (the shared `render_toolbar`), not in each page's header, so
    /// there is one fixed place for the version on every runtime page.
    pub(super) fn kbox_status(&self, theme: &Theme) -> AnyElement {
        let data = &self.runtime.data;
        let engine = crate::runtime::BACKEND_LABEL;
        let (status_color, status_text) = if !data.installed {
            (
                theme.error,
                format!("{engine} 未安装：请安装运行时或设置 KBOX_BIN"),
            )
        } else if data.version.is_empty() {
            (
                theme.text_placeholder,
                format!("正在检查 {engine} 运行时…"),
            )
        } else if !data.errors.is_empty() {
            (
                theme.warning,
                format!("{engine} 可用，但有 {} 个采集命令失败", data.errors.len()),
            )
        } else {
            (theme.success, format!("{engine} 可用"))
        };
        let caption = if data.version.is_empty() {
            engine.to_string()
        } else {
            format!("{engine} {}", data.version)
        };
        div()
            .id("runtime-status")
            .flex_none()
            .flex()
            .items_center()
            .gap(px(6.))
            .px(px(8.))
            .tooltip(move |window, cx| {
                kit::Tooltip::view(SharedString::from(status_text.clone()), window, cx)
            })
            // A control in the title bar must not start a window drag.
            .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
            .child(kit::dot(status_color, 7.))
            .child(
                text(SharedString::from(caption))
                    .text_size(px(arc::TEXT_XS))
                    .font_family(arc::mono())
                    .text_color(theme.text_muted),
            )
            .into_any_element()
    }

    pub(super) fn render_runtime_page(
        &mut self,
        which: RuntimePage,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let theme = cx.theme();
        let data = self.runtime.data.clone();
        let query = self.runtime.query.clone();
        let mut sections: Vec<AnyElement> = Vec::new();

        // Runtime settings live in the window title bar as an icon-only
        // button (see Root::render_toolbar), so the System page has no
        // page-level action button here.
        // Each action carries the icon that matches its object, not a generic
        // settings gear (the previous behaviour made every page look alike).
        let dialog_action: Option<(&'static str, &'static str, &'static str, RuntimeDialog)> =
            match which {
                RuntimePage::Overview | RuntimePage::Boxes => Some((
                    "runtime-run-box", "运行容器", "play", RuntimeDialog::Run,
                )),
                RuntimePage::Compose => Some((
                    "runtime-compose-actions", "项目操作", "workflow",
                    RuntimeDialog::ComposeActions,
                )),
                RuntimePage::Pool => Some((
                    "runtime-pool-actions", "预热池操作", "zap", RuntimeDialog::PoolActions,
                )),
                RuntimePage::Images => Some((
                    "runtime-image-actions", "镜像操作", "layers", RuntimeDialog::ImageActions,
                )),
                RuntimePage::Snapshots => Some((
                    "runtime-snapshot-actions", "快照操作", "clock",
                    RuntimeDialog::SnapshotActions,
                )),
                RuntimePage::Network => Some((
                    "runtime-network-actions", "网络操作", "network",
                    RuntimeDialog::NetworkActions,
                )),
                RuntimePage::Volume => Some((
                    "runtime-volume-actions", "卷操作", "hard-drive",
                    RuntimeDialog::VolumeActions,
                )),
                RuntimePage::System
                | RuntimePage::Events
                | RuntimePage::Builds
                | RuntimePage::Activity
                | RuntimePage::Commands => None,
            };
        let primary_action = dialog_action.map(|(id, label, icon, kind)| {
            Button::new(id, label)
                .icon(icon)
                .style(ButtonStyle::Primary)
                .on_click(cx.listener(move |this, _, _, cx| {
                    this.runtime.dialog = kind;
                    cx.notify();
                }))
                .into_any_element()
        });
        // Progressive disclosure: a magnifier until the user asks to search,
        // then a 190pt field. A non-empty query always keeps the field open.
        let search_open = self.runtime.search_expanded || !query.is_empty();
        let search_control: AnyElement = if search_open {
            div()
                .flex()
                .items_center()
                .gap(px(4.))
                .child(
                    div()
                        .w(px(190.))
                        .flex_none()
                        .child(self.runtime_filter.clone()),
                )
                .child(
                    Button::new("runtime-search-collapse", "收起")
                        .icon("arrow-left")
                        .style(ButtonStyle::Ghost)
                        .on_click(cx.listener(|this, _, _, cx| {
                            this.runtime.search_expanded = false;
                            this.runtime.query.clear();
                            this.runtime_filter
                                .update(cx, |field, cx| field.set_text("", cx));
                            cx.notify();
                        })),
                )
                .into_any_element()
        } else {
            Button::new("runtime-search-open", "搜索")
                .icon("search")
                .style(ButtonStyle::Ghost)
                .on_click(cx.listener(|this, _, window, cx| {
                    this.runtime.search_expanded = true;
                    window.focus(&this.runtime_filter.read(cx).focus_handle(cx));
                    cx.notify();
                }))
                .into_any_element()
        };
        // OrbStack-style Sort & Filter menu. Column labels match the headers
        // of the shared table; the container page also toggles stopped boxes.
        let sort_target: Option<(&'static str, &'static [&'static str], Option<bool>)> =
            match which {
                RuntimePage::Network => Some((
                    "网络",
                    &["名称", "驱动", "子网", "网关", "隔离", "端点"],
                    None,
                )),
                RuntimePage::Volume => Some(("卷", &["卷名", "驱动", "挂载点", "使用方"], None)),
                RuntimePage::Snapshots => {
                    Some(("快照", &["名称", "来源", "大小", "创建"], None))
                }
                RuntimePage::System => Some((
                    "磁盘占用",
                    &["类型", "总数", "活动", "大小", "可回收"],
                    None,
                )),
                RuntimePage::Boxes => Some((
                    "容器",
                    &[],
                    Some(self.runtime.box_filter == BoxFilter::All),
                )),
                _ => None,
            };
        let sort_button: Option<AnyElement> =
            sort_target.map(|(title, columns, show_stopped)| {
                div()
                    .id("runtime-sort-menu")
                    .px(px(10.))
                    .h(px(28.))
                    .flex()
                    .items_center()
                    .cursor_pointer()
                    .rounded(kit::corner(6.))
                    .border_1()
                    .border_color(theme.border)
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_muted)
                    .gap(px(6.))
                    .child(kit::icon("sliders-horizontal", 12., theme.text_muted))
                    .child("排序 / 筛选")
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(
                            move |this, e: &gpui::MouseDownEvent, _, cx| {
                                this.open_menu(
                                    super::menu::MenuTarget::RuntimeSort {
                                        title,
                                        columns,
                                        show_stopped,
                                    },
                                    e.position,
                                    cx,
                                );
                            },
                        ),
                    )
                    .into_any_element()
            });
        let mut toolbar = div().flex().items_center().gap(px(10.));
        toolbar = toolbar
            .child(
                div()
                    .flex()
                    .flex_col()
                    .child(
                        text(which.title())
                            .font_family(arc::body_font())
                            .text_size(px(arc::TEXT_LG))
                            .font_weight(FontWeight::MEDIUM)
                            .text_color(theme.text),
                    )
                    .child(
                        text(SharedString::from(self.page_subtitle(which)))
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_muted),
                    )
                    .when(!self.runtime.last_refresh.is_empty(), |d| {
                        d.child(
                            text(format!("最后更新 {}", self.runtime.last_refresh))
                                .text_size(px(arc::TEXT_XS))
                                .text_color(theme.text_placeholder),
                        )
                    }),
            )
            .child(div().flex_1())
            .child(search_control)
            .children(sort_button)
            .children((!query.is_empty()).then(|| {
                Button::new("runtime-clear-search", "清除")
                    .icon("x")
                    .style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.runtime_filter
                            .update(cx, |field, cx| field.set_text("", cx));
                        this.runtime.query.clear();
                        cx.notify();
                    }))
                    .into_any_element()
            }))
            .children(primary_action)
            .child(
                Button::new("runtime-refresh", "刷新")
                    .icon("refresh-cw")
                    .style(ButtonStyle::Outlined)
                    .on_click(cx.listener(|this, _, _, cx| this.runtime_refresh(cx))),
            );
        sections.push(toolbar.into_any_element());

        if self.runtime.loading
            && data.version.is_empty()
            && self.runtime.last_refresh.is_empty()
        {
            sections.push(
                card(&theme)
                    .p(px(16.))
                    .flex()
                    .items_center()
                    .gap(px(10.))
                    .child(kit::spinner(SharedString::from("runtime-loading"), arc::ICON_SM, theme.accent))
                    .child(text("正在读取运行时").text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
                    .into_any_element(),
            );
        }

        if !data.errors.is_empty() {
            let errors: Vec<AnyElement> = data
                .errors
                .iter()
                .take(3)
                .map(|(key, value)| {
                    row(&theme, key.clone(), value.clone())
                })
                .collect();
            sections.push(
                card(&theme)
                    .p(px(14.))
                    .flex()
                    .flex_col()
                    .gap(px(4.))
                    .bg(theme.error.opacity(0.06))
                    .child(section_title_with_icon(&theme, "部分数据读取失败", Some(data.errors.len()), "triangle-alert"))
                    .children(errors)
                    .child(
                        div()
                            .flex()
                            .pt(px(8.))
                            .child(div().flex_1())
                            .child(
                                Button::new("runtime-retry", "重试")
                                    .icon("refresh-cw")
                                    .style(ButtonStyle::Outlined)
                                    .on_click(cx.listener(|this, _, _, cx| {
                                        this.runtime_collect(cx)
                                    })),
                            ),
                    )
                    .into_any_element(),
            );
        }

        match which {
            RuntimePage::Overview => {
                sections.push(
                    div()
                        .grid()
                        .grid_cols(4)
                        .gap(px(12.))
                        .child(metric_link(
                            &theme,
                            "运行中容器",
                            data.running_boxes().to_string(),
                            format!("共 {} 个 →", data.boxes.len()),
                            RuntimePage::Boxes,
                            cx,
                        ))
                        .child(metric_link(
                            &theme,
                            "镜像",
                            data.images.len().to_string(),
                            "缓存镜像 →",
                            RuntimePage::Images,
                            cx,
                        ))
                        .child(metric_link(
                            &theme,
                            "网络 / 卷",
                            format!("{} / {}", data.networks.len(), data.volumes.len()),
                            "资源明细 →",
                            RuntimePage::Network,
                            cx,
                        ))
                        .child(metric_link(
                            &theme,
                            "需关注",
                            data.boxes.iter().filter(|b| !b.running()).count().to_string(),
                            "非运行中 · 查看活动 →",
                            RuntimePage::Activity,
                            cx,
                        ))
                        .into_any_element(),
                );
                let cpu: Vec<f32> = self.runtime.samples.iter().map(|s| s.cpu).collect();
                let memory: Vec<f32> = self.runtime.samples.iter().map(|s| s.memory).collect();
                if !cpu.is_empty() {
                    sections.push(
                        card(&theme)
                            .p(px(14.))
                            .flex()
                            .flex_col()
                            .gap(px(8.))
                            .child(
                                div()
                                    .flex()
                                    .items_center()
                                    .gap(px(8.))
                                    .child(section_title_with_icon(&theme, "资源趋势", Some(cpu.len()), "activity").flex_1())
                                    .child(
                                        Button::new("overview-activity-link", "活动监控")
                                            .icon("activity")
                                            .style(ButtonStyle::Ghost)
                                            .on_click(cx.listener(|this, _, window, cx| {
                                                this.navigate(Route::Runtime(RuntimePage::Activity), window, cx)
                                            })),
                                    ),
                            )
                            .child(
                                div()
                                    .flex()
                                    .gap(px(16.))
                                    .child(sparkline(cpu, theme.accent, theme.text_muted, 260., 46.))
                                    .child(sparkline(memory, theme.success, theme.text_muted, 260., 46.)),
                            )
                            .into_any_element(),
                    );
                }
                let info = vec![
                    row(&theme, "版本".into(), data.version.clone()),
                    row(&theme, "虚拟化".into(), data.virtualization.clone()),
                    row(&theme, "平台".into(), data.platform.clone()),
                    row(&theme, "VM backend".into(), data.backend.clone()),
                    row(&theme, "Home".into(), data.home.clone()),
                ];
                sections.push(
                    card(&theme)
                        .p(px(14.))
                        .flex()
                        .flex_col()
                        .gap(px(4.))
                        .child(section_title_with_icon(&theme, "运行时状态", None, "info"))
                        .children(info)
                        .into_any_element(),
                );
                sections.push(self.runtime_events_card(&theme, 5));
            }
            RuntimePage::Boxes => {
                sections.push(self.box_filter_bar(&theme, cx));
                sections.push(self.box_table(&theme, cx));
                // Multi-container projects are a second view of containers,
                // not a separate top-level destination.
                let compose: Vec<_> = data
                    .compose
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.name, &r.status]))
                    .cloned()
                    .collect();
                sections.push(self.compose_table(&theme, &compose, cx));
                sections.push(self.pool_card(&theme, cx));
                // Snapshots used to have their own sidebar entry; they are a
                // view of container state, so they sit with the other folded-in
                // sections (Compose, 预热池) instead.
                let snapshots: Vec<_> = data
                    .snapshots
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.name, &r.source]))
                    .cloned()
                    .collect();
                sections.push(table_card_action(
                    &theme,
                    "快照",
                    &["名称", "来源", "大小", "创建"],
                    &snapshots,
                    "暂无快照",
                    |r| vec![r.name.clone(), r.source.clone(), r.size.clone(), r.created.clone()],
                    Some(
                        Button::new("runtime-snapshot-inline-actions", "快照操作")
                            .icon("clock")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.runtime.dialog = RuntimeDialog::SnapshotActions;
                                cx.notify();
                            }))
                            .into_any_element(),
                    ),
                    None,
                    self.runtime.table_sort.get("快照").copied(),
                    self.runtime.table_show_all.contains("快照"),
                    cx,
                ));
            }
            RuntimePage::Compose => {
                let compose: Vec<_> = data
                    .compose
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.name, &r.status]))
                    .cloned()
                    .collect();
                sections.push(self.compose_table(&theme, &compose, cx));
            }
            RuntimePage::Pool => {
                sections.push(self.pool_card(&theme, cx));
            }
            RuntimePage::Images => {
                let images: Vec<_> = data
                    .images
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.repository, &r.tag, &r.digest]))
                    .cloned()
                    .collect();
                sections.push(self.image_table(&theme, &images, cx));
                // The full master/detail history has its own page now; keep a
                // small pointer here so a build started from 镜像 is findable.
                sections.push(self.builds_teaser_card(&theme, cx));
            }
            RuntimePage::Snapshots => {
                let snapshots: Vec<_> = data
                    .snapshots
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.name, &r.source]))
                    .cloned()
                    .collect();
                if snapshots.is_empty() {
                    sections.push(self.empty_cta(&theme, "创建快照", "snapshot_cta", cx));
                }
                sections.push(table_card(
                    &theme,
                    "全部快照",
                    &["名称", "来源", "大小", "创建"],
                    &snapshots,
                    "暂无快照",
                    |r| vec![r.name.clone(), r.source.clone(), r.size.clone(), r.created.clone()],
                    None,
                    self.runtime.table_sort.get("全部快照").copied(),
                    self.runtime.table_show_all.contains("全部快照"),
                    cx,
                ));
            }
            RuntimePage::Network => {
                let networks: Vec<_> = data
                    .networks
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.name, &r.driver, &r.subnet]))
                    .cloned()
                    .collect();
                if networks.is_empty() {
                    sections.push(self.empty_cta(&theme, "创建网络", "network_cta", cx));
                }
                sections.push(table_card(
                    &theme,
                    "网络",
                    &["名称", "驱动", "子网", "网关", "隔离", "端点"],
                    &networks,
                    "暂无网络",
                    |r| vec![r.name.clone(), r.driver.clone(), r.subnet.clone(), r.gateway.clone(), r.isolation.clone(), r.endpoints.clone()],
                    Some(|r: &kbox::NetworkRecord| RuntimeDetail::Network(r.name.clone())),
                    self.runtime.table_sort.get("网络").copied(),
                    self.runtime.table_show_all.contains("网络"),
                    cx,
                ));
            }
            RuntimePage::Volume => {
                let volumes: Vec<_> = data
                    .volumes
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.name, &r.driver, &r.in_use_by]))
                    .cloned()
                    .collect();
                if volumes.is_empty() {
                    sections.push(self.empty_cta(&theme, "创建卷", "volume_cta", cx));
                }
                sections.push(table_card_widths(
                    &theme,
                    "卷",
                    // The identifier is the primary key, so it leads. Driver
                    // and usage are short metadata: pin them, let the two long
                    // columns take the remaining width.
                    &["卷名", "驱动", "挂载点", "使用方"],
                    &volumes,
                    "暂无卷",
                    |r| vec![r.name.clone(), r.driver.clone(), r.mount_point.clone(), r.in_use_by.clone()],
                    Some(|r: &kbox::VolumeRecord| RuntimeDetail::Volume(r.name.clone())),
                    self.runtime.table_sort.get("卷").copied(),
                    self.runtime.table_show_all.contains("卷"),
                    &[None, Some(72.), None, Some(104.)],
                    self.runtime.table_page.get("卷").copied().unwrap_or(0),
                    Some(VOLUME_PAGE_SIZE),
                    cx,
                ));
            }
            RuntimePage::Builds => {
                sections.push(self.builds_page(&theme, cx));
            }
            RuntimePage::Activity => {
                sections.push(self.activity_page(&theme, cx));
            }
            RuntimePage::Events => {
                sections.push(self.event_filter_bar(&theme, cx));
                sections.push(self.runtime_events_card(&theme, 40));
                sections.push(
                    card(&theme)
                        .p(px(14.))
                        .flex()
                        .flex_col()
                        .gap(px(6.))
                        .child(section_title_with_icon(&theme, "资源统计", None, "gauge"))
                        .child(log_block(&theme, &data.stats, "无活动容器", CodeKind::Plain))
                        .into_any_element(),
                );
            }
            RuntimePage::Commands => {
                sections.push(self.commands_page(&theme, cx));
            }
            RuntimePage::System => {
                let info: Vec<AnyElement> = data
                    .info
                    .iter()
                    .filter(|(key, value)| {
                        matches_query(&query, &[key.as_str(), value.as_str()])
                    })
                    .map(|(key, value)| row(&theme, key.clone(), value.clone()))
                    .collect();
                sections.push(
                    card(&theme)
                        .p(px(14.))
                        .flex()
                        .flex_col()
                        .gap(px(4.))
                        .child(section_title_with_icon(&theme, "运行时信息", Some(data.info.len()), "info"))
                        .children(info)
                        .child(row(
                            &theme,
                            "CLI".into(),
                            kbox::cli_path().to_string_lossy().to_string(),
                        ))
                        .child(row(&theme, "核心刷新".into(), data.core_at.clone()))
                        .child(row(&theme, "清单刷新".into(), data.full_at.clone()))
                        .into_any_element(),
                );
                let df: Vec<_> = data
                    .df
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.kind]))
                    .cloned()
                    .collect();
                sections.push(table_card(
                    &theme,
                    "磁盘占用",
                    &["类型", "总数", "活动", "大小", "可回收"],
                    &df,
                    "无磁盘数据",
                    |r| vec![r.kind.clone(), r.total.clone(), r.active.clone(), r.size.clone(), r.reclaimable.clone()],
                    None,
                    self.runtime.table_sort.get("磁盘占用").copied(),
                    self.runtime.table_show_all.contains("磁盘占用"),
                    cx,
                ));
                sections.push(
                    card(&theme)
                        .p(px(14.))
                        .flex()
                        .items_center()
                        .gap(px(10.))
                        .child(text("运行时探测").text_size(px(arc::TEXT_XS)).text_color(theme.text_muted).flex_1())
                        .child(
                            Button::new("runtime-reprobe", "重新探测")
                                .icon("refresh-cw")
                                .style(ButtonStyle::Outlined)
                                .on_click(cx.listener(|this, _, _, cx| {
                                    this.runtime_collect(cx)
                                })),
                        )
                        .into_any_element(),
                );
            }
        }

        sections.push(self.runtime_ops_card(&theme));
        if let Some(notice) = self.runtime.notice.clone() {
            let (bg, ink) = match notice.level {
                NoticeLevel::Info => (theme.text_muted.opacity(0.08), theme.text),
                NoticeLevel::Success => (theme.success.opacity(0.08), theme.text),
                NoticeLevel::Error => (theme.error.opacity(0.08), theme.error),
            };
            // Feedback belongs at the top of the page, not after the operation
            // log where a long page pushes it out of the viewport.
            sections.insert(
                0,
                card(&theme)
                    .p(px(10.))
                    .bg(bg)
                    // card() is flex_col by default; without an explicit row
                    // the text and the dismiss button stack into two centred
                    // lines instead of one action bar.
                    .flex()
                    .flex_row()
                    .items_center()
                    .gap(px(8.))
                    .child(kit::icon(notice_icon(notice.level), 14., ink))
                    .child(
                        text(SharedString::from(notice.text))
                            .text_size(px(arc::TEXT_XS))
                            .text_color(ink)
                            .flex_1(),
                    )
                    .child(
                        Button::new("runtime-notice-dismiss", "关闭")
                            .icon("x")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.runtime.notice_generation =
                                    this.runtime.notice_generation.wrapping_add(1);
                                this.runtime.notice = None;
                                cx.notify();
                            })),
                    )
                    .into_any_element(),
            );
        }

        // The floating batch bar overlays the bottom edge; leave room so the
        // last card can be scrolled fully into view instead of being covered.
        let batch_visible = !self.runtime.checked.is_empty()
            && matches!(self.route, Route::Runtime(RuntimePage::Boxes));
        page("runtime-page", &self.page_scroll)
            .when(batch_visible, |d| d.pb(px(96.)))
            .children(sections)
            .into_any_element()
    }

    fn box_filter_bar(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let current = self.runtime.box_filter;
        // Status chips use state glyphs, not the action glyphs (play/square)
        // already used by the batch start/stop buttons above.
        let options = [
            ("全部", BoxFilter::All, "list"),
            ("运行中", BoxFilter::Running, "circle-check"),
            ("已停止", BoxFilter::Stopped, "circle-stop"),
        ];
        let buttons: Vec<AnyElement> = options
            .iter()
            .map(|(label, value, glyph)| {
                let selected = current == *value;
                let next = *value;
                let ink = if selected { theme.text } else { theme.text_muted };
                div()
                    .id(SharedString::from(format!("box-filter-{label}")))
                    .px(px(10.))
                    .h(px(26.))
                    .flex()
                    .items_center()
                    .gap(px(5.))
                    .rounded(kit::corner(6.))
                    .cursor_pointer()
                    .text_size(px(arc::TEXT_XS))
                    .text_color(ink)
                    .when(selected, |d| d.bg(theme.element_selected))
                    .child(kit::icon(*glyph, 12., ink))
                    .child(*label)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.runtime.box_filter = next;
                        cx.notify();
                    }))
                    .into_any_element()
            })
            .collect();
        div()
            .flex()
            .items_center()
            .gap(px(4.))
            .child(text("状态").text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
            .child(div().w(px(8.)))
            .children(buttons)
            .child(div().flex_1())
            .into_any_element()
    }

    /// A context action bar that floats at the bottom centre of the window,
    /// independent of the page's scroll position (mounted by Root::render).
    pub(super) fn box_batch_bar(
        &mut self,
        theme: &Theme,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let count = self.runtime.checked.len();
        if count == 0
            || !matches!(self.route, Route::Runtime(RuntimePage::Boxes))
        {
            return div().into_any_element();
        }
        let names: Vec<String> = self.runtime.checked.iter().cloned().collect();
        let query = self.runtime.query.clone();
        let filter = self.runtime.box_filter;
        let visible: HashSet<String> = self
            .runtime
            .data
            .boxes
            .iter()
            .filter(|b| matches_query(&query, &[&b.name, &b.image, &b.status]))
            .filter(|b| match filter {
                BoxFilter::All => true,
                BoxFilter::Running => b.running(),
                BoxFilter::Stopped => !b.running(),
            })
            .map(|b| b.label().to_string())
            .collect();
        let hidden = names.iter().filter(|n| !visible.contains(*n)).count();
        let mut bar = div()
            .id("runtime-batch-bar")
            .flex()
            .items_center()
            .gap(px(8.))
            .px(px(14.))
            .py(px(10.))
            .rounded(kit::corner(10.))
            .border_1()
            .border_color(theme.border)
            .bg(theme.elevated)
            .when(!kit::square(), |d| d.shadow_lg())
            .child(
                text(SharedString::from(if hidden > 0 {
                    format!("已选 {} 个（{} 个当前不可见）", count, hidden)
                } else {
                    format!("已选 {} 个", count)
                }))
                .text_size(px(arc::TEXT_XS))
                .text_color(theme.text),
            )
            .child(div().w(px(8.)));
        for (label, verb) in [
            ("启动", "start"),
            ("停止", "stop"),
            ("重启", "restart"),
            ("删除", "rm"),
        ] {
            let mut argv = vec![verb.to_string()];
            argv.extend(names.clone());
            let mut button = Button::new(SharedString::from(format!("batch-{verb}")), label)
                .style(if verb == "rm" {
                    ButtonStyle::Danger
                } else {
                    ButtonStyle::Outlined
                });
            if let Some(icon) = action_icon(label) {
                button = button.icon(icon);
            }
            let batch_label = label;
            bar = bar.child(button.on_click(cx.listener(move |this, _, _, cx| {
                let targets = argv.len().saturating_sub(1);
                this.runtime_start(argv.clone(), cx);
                this.set_notice(
                    NoticeLevel::Info,
                    format!("已提交 {} 个{batch_label}操作", targets),
                    cx,
                );
            })));
        }
        let bar = bar.child(div().flex_1()).child(
            Button::new("batch-clear", "取消选择")
                .icon("x")
                .style(ButtonStyle::Ghost)
                .on_click(cx.listener(|this, _, _, cx| {
                    this.runtime.checked.clear();
                    cx.notify();
                })),
        );
        div()
            .absolute()
            .bottom(px(20.))
            .left(px(0.))
            .right(px(0.))
            .flex()
            .justify_center()
            .px(px(16.))
            .child(bar)
            .into_any_element()
    }

    fn box_table(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let filter = self.runtime.box_filter;
        let query = self.runtime.query.clone();
        let selected = self.runtime.selected_box.clone();
        let checked = self.runtime.checked.clone();
        let boxes: Vec<kbox::BoxRecord> = self
            .runtime
            .data
            .boxes
            .iter()
            .filter(|b| match filter {
                BoxFilter::All => true,
                BoxFilter::Running => b.running(),
                BoxFilter::Stopped => !b.running(),
            })
            .filter(|b| matches_query(&query, &[&b.name, &b.id, &b.image, &b.status]))
            .cloned()
            .collect();
        let headers = ["名称", "镜像", "状态", "创建", "端口"];
        let mut body = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(section_title_with_icon(theme, "全部容器", Some(boxes.len()), "box"));
        if boxes.is_empty() {
            // "No data" and "no search hit" are different states; only the
            // former invites the user to create their first container.
            let searching = !query.trim().is_empty();
            body = body.child(kit::empty_state(
                theme,
                "box",
                if searching { "没有匹配的容器" } else { "暂无容器" },
            ));
            if !searching {
                body = body
                    .child(
                        div()
                            .flex()
                            .justify_center()
                            .child(code_line(
                                theme,
                                "kbox run -it --rm -p 80:80 alpine:latest",
                                CodeKind::Command,
                            )),
                    )
                    .child(self.empty_cta(theme, "运行第一个容器", "box_cta_run", cx));
            } else {
                body = body.child(
                    self.empty_cta(theme, "清除搜索", "box_cta_clear", cx),
                );
            }
            return body.into_any_element();
        }
        let header = div()
            .flex()
            .gap(px(10.))
            .pb(px(6.))
            .border_b_1()
            .border_color(theme.border_variant)
            .child(div().w(px(20.)).flex_none())
            .children(headers.iter().map(|h| {
                div()
                    .flex_1()
                    .min_w(px(0.))
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_muted)
                    .child(*h)
                    .into_any_element()
            }));
        let rows: Vec<AnyElement> = boxes
            .iter()
            .map(|record| {
                let name = record.label().to_string();
                let is_selected = selected.as_deref() == Some(name.as_str());
                let is_checked = checked.contains(&name);
                let values = vec![
                    name.clone(),
                    record.image.clone(),
                    record.status.clone(),
                    record.created.clone(),
                    record.ports.clone(),
                ];
                let detail_target = name.clone();
                let toggle_target = name.clone();
                let menu_name = name.clone();
                div()
                    .id(SharedString::from(format!("box-row-{name}")))
                    .flex()
                    .items_center()
                    .gap(px(10.))
                    .py(px(7.))
                    .px(px(6.))
                    .rounded(kit::corner(6.))
                    .cursor_pointer()
                    .border_b_1()
                    .border_color(theme.border_variant)
                    .when(is_selected, |d| d.bg(theme.element_selected))
                    .when(!is_selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
                    // A selected row also gets a tint, so "已选 N 个" is
                    // visible on the row itself, not only in the small box.
                    .when(is_checked, |d| d.bg(theme.accent.opacity(0.10)))
                    .child(
                        kit::checkbox_box(theme, is_checked, 20.)
                            .id(SharedString::from(format!("box-check-{name}")))
                            .cursor_pointer()
                            .on_click(cx.listener(move |this, _, _, cx| {
                                cx.stop_propagation();
                                if !this.runtime.checked.insert(toggle_target.clone()) {
                                    this.runtime.checked.remove(&toggle_target);
                                }
                                cx.notify();
                            })),
                    )
                    .children(values.iter().map(|value| {
                        div()
                            .flex_1()
                            .min_w(px(0.))
                            .overflow_hidden()
                            .text_size(px(arc::TEXT_XS))
                            .font_family(arc::mono())
                            .text_color(theme.text)
                            .child(SharedString::from(value.clone()))
                            .into_any_element()
                    }))
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.select_box(detail_target.clone(), cx);
                    }))
                    .on_mouse_down(MouseButton::Right, {
                        super::menu::on_right_click(
                            move || super::menu::MenuTarget::RuntimeResource {
                                kind: "container".to_string(),
                                name: menu_name.clone(),
                            },
                            cx,
                        )
                    })
                    .into_any_element()
            })
            .collect();
        body = body.child(header).children(rows);
        body.into_any_element()
    }

    fn box_detail_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let name = self.runtime.selected_box.clone().unwrap_or_default();
        let record = self
            .runtime
            .data
            .boxes
            .iter()
            .find(|b| b.label() == name)
            .cloned();
        let tab = self.runtime.detail_tab;
        let facts = vec![
            row(theme, "名称".into(), name.clone()),
            row(
                theme,
                "镜像".into(),
                record.as_ref().map(|r| r.image.clone()).unwrap_or_default(),
            ),
            row(
                theme,
                "状态".into(),
                record.as_ref().map(|r| r.status.clone()).unwrap_or_default(),
            ),
            row(
                theme,
                "端口".into(),
                record.as_ref().map(|r| r.ports.clone()).unwrap_or_default(),
            ),
            row(
                theme,
                "命令".into(),
                record.as_ref().map(|r| r.command.clone()).unwrap_or_default(),
            ),
        ];
        // Every detail tab is backed by kbox; there is no capability-gated
        // tab that only works with another engine.
        let tabs: Vec<AnyElement> = [DetailTab::Overview, DetailTab::Logs, DetailTab::Stats]
            .iter()
            .map(|item| {
                let selected = tab == *item;
                let target = *item;
                let color = if selected { theme.text } else { theme.text_muted };
                let tab_icon = match target {
                    DetailTab::Overview => "info",
                    DetailTab::Logs => "scroll-text",
                    DetailTab::Stats => "activity",
                };
                div()
                    .id(SharedString::from(format!("detail-tab-{:?}", item)))
                    .px(px(12.))
                    .h(px(26.))
                    .flex()
                    .items_center()
                    .gap(px(6.))
                    .cursor_pointer()
                    .rounded(kit::corner(6.))
                    .text_size(px(arc::TEXT_XS))
                    .text_color(color)
                    .when(selected, |d| d.bg(theme.element_selected))
                    .child(kit::icon(tab_icon, 12., color))
                    .child(text(target.title()))
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.runtime.detail_tab = target;
                        this.load_detail(cx);
                        cx.notify();
                    }))
                    .into_any_element()
            })
            .collect();
        let content = self.runtime.detail_content.clone();
        let log_text = if tab == DetailTab::Logs && self.runtime.log_follow {
            self.runtime
                .log_lines
                .iter()
                .rev()
                .take(120)
                .cloned()
                .collect::<Vec<_>>()
                .into_iter()
                .rev()
                .collect::<Vec<_>>()
                .join("\n")
        } else {
            content
        };
        let needle = self.runtime.query.trim().to_lowercase();
        let log_text = if needle.is_empty() {
            log_text
        } else {
            let matched: Vec<&str> = log_text
                .lines()
                .filter(|line| line.to_lowercase().contains(&needle))
                .collect();
            if matched.is_empty() {
                format!("没有匹配「{}」的日志行", self.runtime.query)
            } else {
                matched.join("\n")
            }
        };
        let target = name.clone();
        let mut actions = div().flex().gap(px(8.)).child(div().flex_1());
        for (label, verb) in [
            ("启动", "start"),
            ("停止", "stop"),
            ("重启", "restart"),
            ("暂停", "pause"),
            ("恢复", "unpause"),
            ("强制停止", "kill"),
        ] {
            let argv = vec![verb.to_string(), target.clone()];
            let mut button = Button::new(SharedString::from(format!("detail-{verb}")), label)
                .style(ButtonStyle::Outlined);
            if let Some(icon) = action_icon(label) {
                button = button.icon(icon);
            }
            actions = actions.child(button.on_click(cx.listener(move |this, _, _, cx| {
                this.runtime_start(argv.clone(), cx)
            })));
        }
        let remove_argv = vec!["rm".to_string(), "-f".to_string(), target.clone()];
        actions = actions.child(
            Button::new("detail-remove", "删除")
                .icon("trash-2")
                .style(ButtonStyle::Danger)
                .on_click(cx.listener(move |this, _, _, cx| {
                    this.runtime_start(remove_argv.clone(), cx)
                })),
        );

        div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .children(facts)
            .child(div().flex().gap(px(4.)).children(tabs))
            .child(self.log_toolbar(theme, cx))
            .child(match tab {
                _ => log_block(
                    theme,
                    &log_text,
                    if self.runtime.detail_loading {
                        "读取中"
                    } else if self.runtime.log_follow {
                        "等待日志"
                    } else {
                        "无输出"
                    },
                    CodeKind::Log,
                )
                .into_any_element(),
            })
            .child(self.exec_panel(theme, cx))
            .child(self.box_extras_card(theme, cx))
            .child(actions)
            .into_any_element()
    }

    /// The runtime container is a kbox product: the cheat sheet lists only
    /// kbox's own CLI and this app's CLI. No other engine's command line
    /// belongs here, so a copied command always runs on the kbox engine.
    fn runtime_command_groups() -> Vec<(&'static str, &'static [(&'static str, &'static str)])> {
        const KSTUDIO: &[(&str, &str)] = &[
            ("kstudio runtime", "打印容器/镜像/卷/网络清单与能力"),
            ("kstudio runtime --json", "JSON 输出，供脚本与智能体使用"),
            ("kstudio mcp", "启动 MCP 服务，供智能体调用工具"),
        ];
        const KBOX_LIST: &[(&str, &str)] = &[
            ("kbox ps -a --format json", "列出所有容器（JSON）"),
            ("kbox images", "列出本地镜像"),
            ("kbox volume ls", "列出卷"),
            ("kbox network ls", "列出网络"),
            ("kbox run -it --rm -p 80:80 alpine:latest", "启动临时容器"),
            ("kbox build -t my-app:latest .", "从当前目录构建镜像"),
        ];
        const KBOX_DIAG: &[(&str, &str)] = &[
            ("kbox info", "运行时与虚拟化信息"),
            ("kbox stats", "查看资源占用"),
            ("kbox logs -f --tail 50 <box>", "跟随容器日志"),
            ("kbox exec <box> -- sh -c \"uname -a\"", "在容器内执行命令"),
            ("kbox events --json", "订阅运行时事件"),
        ];
        vec![
            ("KStudio CLI", KSTUDIO),
            ("kbox 清单与运行", KBOX_LIST),
            ("诊断与排查", KBOX_DIAG),
        ]
    }

    /// CLI cheat sheet: the same "explain + one-click copy" pattern as
    /// OrbStack's Commands page, but strictly for kbox and KStudio itself.
    fn commands_page(&self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        // The toolbar search filters this page too; previously the commands
        // cheat sheet ignored `runtime.query` entirely.
        let query = self.runtime.query.clone();
        let groups = Self::filter_command_groups(&query);
        let matches: usize = groups.iter().map(|(_, c)| c.len()).sum();
        let mut column = div().flex().flex_col().gap(px(12.));
        if !query.trim().is_empty() {
            column = column.child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .child(kit::label(theme, format!("找到 {matches} 条命令")))
                    .child(
                        text(format!("关键字「{}」", self.runtime.query.trim()))
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_muted),
                    ),
            );
        }
        if matches == 0 {
            return column
                .child(kit::empty_state(theme, "search", "没有匹配的命令"))
                .child(
                    div()
                        .flex()
                        .justify_center()
                        .pt(px(8.))
                        .child(
                            Button::new("cmd-cta-clear", "清除搜索")
                                .icon("rotate-ccw")
                                .style(ButtonStyle::Ghost)
                                .on_click(cx.listener(|this, _, _, cx| {
                                    this.runtime.query.clear();
                                    this.runtime_filter
                                        .update(cx, |f, cx| f.set_text("", cx));
                                    cx.notify();
                                })),
                        ),
                )
                .into_any_element();
        }
        for (title, commands) in groups {
            let mut block = card(theme)
                .p(px(14.))
                .flex()
                .flex_col()
                .gap(px(8.))
                .child(section_title_with_icon(theme, title, Some(commands.len()), command_group_icon(title)));
            for (index, (command, description)) in commands.iter().enumerate() {
                let copy = command.to_string();
                block = block.child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(10.))
                        .child(
                            text(*description)
                                .w(px(220.))
                                .flex_none()
                                .text_size(px(arc::TEXT_XS))
                                .text_color(theme.text_muted),
                        )
                        .child(code_line(theme, *command, CodeKind::Command))
                        .child(
                            Button::new(
                                SharedString::from(format!("cmd-copy-{title}-{index}")),
                                "复制",
                            )
                            .icon("copy")
                            .style(ButtonStyle::Outlined)
                            .on_click(cx.listener(move |_, _, _, cx| {
                                cx.write_to_clipboard(gpui::ClipboardItem::new_string(
                                    copy.clone(),
                                ));
                                crate::ui::toast::toast(cx, "已复制命令");
                            })),
                        ),
                );
            }
            column = column.child(block.into_any_element());
        }
        column.into_any_element()
    }

    /// Kind chips for the event stream, derived from what actually arrived.
    fn event_filter_bar(&self, theme: &Theme, cx: &mut Context<Root>) -> AnyElement {
        let mut kinds: Vec<String> = self
            .runtime
            .events
            .iter()
            .map(|e| e.kind.clone())
            .collect();
        kinds.sort();
        kinds.dedup();
        let chips: Vec<AnyElement> = std::iter::once(None)
            .chain(kinds.into_iter().map(Some))
            .map(|kind| {
                let selected = self.runtime.event_kind == kind;
                let label = kind.clone().unwrap_or_else(|| "全部".to_string());
                let value = kind.clone();
                let chip_icon = event_kind_icon(kind.as_deref());
                div()
                    .id(SharedString::from(format!(
                        "event-kind-{}",
                        kind.as_deref().unwrap_or("all")
                    )))
                    .px(px(10.))
                    .h(px(26.))
                    .flex()
                    .items_center()
                    .gap(px(6.))
                    .cursor_pointer()
                    .rounded(kit::corner(6.))
                    .text_size(px(arc::TEXT_XS))
                    .text_color(if selected { theme.text } else { theme.text_muted })
                    .when(selected, |d| d.bg(theme.element_selected))
                    .child(kit::icon(
                        chip_icon,
                        11.,
                        if selected { theme.text } else { theme.text_muted },
                    ))
                    .child(label)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.runtime.event_kind = value.clone();
                        cx.notify();
                    }))
                    .into_any_element()
            })
            .collect();
        div()
            .flex()
            .items_center()
            .gap(px(6.))
            .child(kit::label(theme, "事件类型"))
            .children(chips)
            .child(div().flex_1())
            .child(
                text("用上方搜索框过滤目标与详情")
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_placeholder),
            )
            .into_any_element()
    }

    fn runtime_events_card(&self, theme: &Theme, limit: usize) -> AnyElement {
        let needle = self.runtime.query.trim().to_lowercase();
        let events: Vec<&kbox::RuntimeEvent> = self
            .runtime
            .events
            .iter()
            .rev()
            .filter(|e| {
                self.runtime
                    .event_kind
                    .as_deref()
                    .is_none_or(|kind| e.kind == kind)
            })
            .filter(|e| {
                needle.is_empty()
                    || [&e.kind, &e.target, &e.detail]
                        .iter()
                        .any(|field| field.to_lowercase().contains(&needle))
            })
            .take(limit)
            .collect();
        let rows: Vec<AnyElement> = events
            .iter()
            .map(|event| {
                div()
                    .flex()
                    .gap(px(10.))
                    .py(px(4.))
                    .border_b_1()
                    .border_color(theme.border_variant)
                    .child(
                        text(SharedString::from(event.at.clone()))
                            .font_family(arc::mono())
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_placeholder)
                            .flex_none(),
                    )
                    .child(
                        text(SharedString::from(event.kind.clone()))
                            .font_family(arc::mono())
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text)
                            .flex_none(),
                    )
                    .child(
                        text(SharedString::from(event.target.clone()))
                            .font_family(arc::mono())
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text)
                            .flex_1()
                            .overflow_hidden(),
                    )
                    .child(
                        text(SharedString::from(event.detail.clone()))
                            .font_family(arc::mono())
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_muted)
                            .flex_1()
                            .min_w(px(0.))
                            .truncate(),
                    )
                    .into_any_element()
            })
            .collect();
        let mut body = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(6.))
            .child(section_title_with_icon(theme, "实时事件", Some(self.runtime.events.len()), "scroll-text"));
        if !self.runtime.events_enabled {
            body = body.child(
                text("事件订阅已暂停，以下为此前收到的事件")
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.warning),
            );
        } else if self.runtime.events.len() >= super::limits::MAX_LOG_ENTRIES {
            body = body.child(
                text("仅保留最近 200 条事件，更早的记录已被丢弃")
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_muted),
            );
        }
        if rows.is_empty() {
            // no-cta: events are pushed by the runtime; no user action creates one.
            body = body.child(kit::empty_state(theme, "scroll-text", "暂无事件"));
        } else {
            body = body.children(rows);
        }
        body.into_any_element()
    }

    fn select_compose(&mut self, name: String, cx: &mut Context<Self>) {
        self.runtime.selected_compose = Some(name.clone());
        self.runtime.dialog = RuntimeDialog::None;
        self.runtime.services.clear();
        self.load_compose_services(cx);
        self.show(Route::RuntimeDetail(RuntimeDetail::Compose(name)), cx);
    }

    pub(super) fn load_compose_services(&mut self, cx: &mut Context<Self>) {
        let Some(project) = self.runtime.selected_compose.clone() else {
            return;
        };
        let task = cx.spawn(async move |this, cx| {
            let services = kbox::compose_services(&project).await;
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.services = services;
                cx.notify();
            });
        });
        task.detach();
    }

    /// Warm-pool state and instances, shown inside the 容器 page (the old
    /// standalone 预热池 page was folded into it).
    fn pool_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let query = self.runtime.query.clone();
        let pool: Vec<_> = self
            .runtime
            .data
            .pool
            .iter()
            .filter(|p| matches_query(&query, &[&p.image]))
            .cloned()
            .collect();
        let idle = self.runtime.data.pool_idle();
        let in_use = self.runtime.data.pool_in_use();
        let running = !pool.is_empty();
        let mut body = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .child(
                        section_title_with_icon(theme, "预热池", Some(pool.len()), "zap")
                            .flex_1()
                            .min_w(px(0.)),
                    )
                    .child(
                        Button::new("runtime-pool-inline-actions", "预热池操作")
                            .icon("zap")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.runtime.dialog = RuntimeDialog::PoolActions;
                                cx.notify();
                            }))
                            .into_any_element(),
                    ),
            )
            .child(
                div()
                    .flex()
                    .gap(px(8.))
                    .child(detail_chip(
                        theme,
                        if running { "running" } else { "未启动" },
                    ))
                    .child(detail_chip(theme, format!("idle {idle}")))
                    .child(detail_chip(theme, format!("in-use {in_use}"))),
            );
        if pool.is_empty() {
            body = body
                .child(kit::empty_state(theme, "zap", "预热池未启动"))
                .child(self.empty_cta(theme, "配置预热池", "pool_cta", cx));
        } else {
            body = body.children(pool.iter().map(|p| {
                row(
                    theme,
                    if p.image.is_empty() {
                        "pool".into()
                    } else {
                        p.image.clone()
                    },
                    format!("idle {} · in-use {} · max {}", p.idle, p.in_use, p.max),
                )
            }));
        }
        body.into_any_element()
    }

    fn compose_table(
        &mut self,
        theme: &Theme,
        projects: &[kbox::ComposeRecord],
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let selected = self.runtime.selected_compose.clone();
        let mut body = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .child(
                        section_title_with_icon(theme, "Compose 项目", Some(projects.len()), "workflow")
                            .flex_1()
                            .min_w(px(0.)),
                    )
                    .child(
                        Button::new("runtime-compose-inline-actions", "项目操作")
                            .icon("workflow")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.runtime.dialog = RuntimeDialog::ComposeActions;
                                cx.notify();
                            }))
                            .into_any_element(),
                    ),
            );
        if projects.is_empty() {
            return body
                .child(kit::empty_state(theme, "workflow", "暂无 Compose 项目"))
                .child(self.empty_cta(theme, "新建项目", "compose_cta", cx))
                .into_any_element();
        }
        let rows: Vec<AnyElement> = projects
            .iter()
            .map(|project| {
                let name = project.name.clone();
                let is_selected = selected.as_deref() == Some(name.as_str());
                let target = name.clone();
                div()
                    .id(SharedString::from(format!("compose-row-{name}")))
                    .flex()
                    .items_center()
                    .gap(px(10.))
                    .py(px(7.))
                    .px(px(6.))
                    .rounded(kit::corner(6.))
                    .cursor_pointer()
                    .border_b_1()
                    .border_color(theme.border_variant)
                    .when(is_selected, |d| d.bg(theme.element_selected))
                    .when(!is_selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
                    .child(
                        text(SharedString::from(name.clone()))
                            .flex_1()
                            .min_w(px(0.))
                            .truncate()
                            .text_size(px(arc::TEXT_XS))
                            .font_family(arc::mono())
                            .text_color(theme.text),
                    )
                    .child(
                        text(SharedString::from(project.status.clone()))
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_muted),
                    )
                    .child(
                        text(SharedString::from(format!("{} 服务", project.services)))
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_placeholder),
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.select_compose(target.clone(), cx);
                    }))
                    .into_any_element()
            })
            .collect();
        body = body.children(rows);
        body.into_any_element()
    }

    fn compose_services_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let project = self.runtime.selected_compose.clone().unwrap_or_default();
        let services = self.runtime.services.clone();
        let mut body = div()
            .flex()
            .flex_col()
            .gap(px(10.))
            ;
        if services.is_empty() {
            // no-cta: services belong to the selected project; pick one on the left.
            body = body.child(kit::empty_state(theme, "box", "该项目暂无服务"));
        } else {
            let rows: Vec<AnyElement> = services
                .iter()
                .map(|s| {
                    row(
                        theme,
                        format!("{} · {}", s.name, s.service),
                        format!("{} · {} · {}", s.image, s.status, s.ports),
                    )
                })
                .collect();
            body = body.children(rows);
        }
        let mut actions = div().flex().gap(px(8.)).child(div().flex_1());
        for (label, verb, extra) in [
            ("启动", "up", Some("-d")),
            ("停止", "down", None),
            ("重启", "restart", None),
            ("日志", "logs", None),
        ] {
            let mut argv = vec!["compose".to_string(), "-p".to_string(), project.clone(), verb.to_string()];
            if let Some(flag) = extra {
                argv.push(flag.to_string());
            }
            actions = actions.child(
                Button::new(SharedString::from(format!("compose-{verb}")), label)
                    .icon(action_icon(label).unwrap_or("workflow"))
                    .style(if verb == "down" {
                        ButtonStyle::Danger
                    } else {
                        ButtonStyle::Outlined
                    })
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.runtime_start(argv.clone(), cx)
                    })),
            );
        }
        body.child(actions).into_any_element()
    }

    /// Expand a template like `["pull", "@pull_image"]` with live form values.
    fn run_action_template(&mut self, parts: &[&str], cx: &mut Context<Self>) {
        match Self::expand_action_argv(
            parts,
            &self.runtime.form,
            self.runtime.selected_box.as_deref(),
            &kbox::settings().registry,
        ) {
            Ok(argv) => self.runtime_start(argv, cx),
            Err(key) => {
                let label = if key == "!box" {
                    "请先在列表中选择一个容器".to_string()
                } else {
                    let field = FORM_FIELDS
                        .iter()
                        .find(|(k, _)| *k == key.as_str())
                        .map(|(_, placeholder)| placeholder.to_string())
                        .unwrap_or_else(|| key.clone());
                    format!("请先填写「{field}」再执行")
                };
                self.set_notice(NoticeLevel::Error, label, cx);
            }
        }
    }

    fn toggle_log_follow(&mut self, cx: &mut Context<Self>) {
        self.runtime.log_follow = !self.runtime.log_follow;
        self.runtime.log_generation = self.runtime.log_generation.wrapping_add(1);
        self.runtime.log_lines.clear();
        cx.notify();
    }

    fn exec_in_box(&mut self, cx: &mut Context<Self>) {
        let Some(name) = self.runtime.selected_box.clone() else {
            return;
        };
        let command = self.form_value("exec_cmd");
        if command.trim().is_empty() {
            return;
        }
        let mut argv = vec!["exec".to_string(), name, "--".to_string()];
        argv.extend(command.split_whitespace().map(str::to_string));
        let label = kbox::display_command(&argv);
        let engine = self.engine.clone();
        let op = engine.begin_op("kbox", label, None, None);
        let task = cx.spawn(async move |this, cx| {
            let result = kbox::action(&argv).await;
            let text = match result {
                Ok(value) if value.trim().is_empty() => "完成".to_string(),
                Ok(value) => value,
                Err(error) => error,
            };
            engine.op_log(op, text.clone());
            engine.op_finish(op, Ok(()));
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.exec_output = text;
                cx.notify();
            });
        });
        task.detach();
    }

    fn form_value(&self, key: &str) -> String {
        self.runtime.form.get(key).cloned().unwrap_or_default()
    }

    /// Validate every field before submitting; errors are shown inline by
    /// form_field and surfaced by the run button's error toast.
    fn validate_run_form(&mut self) -> bool {
        self.runtime.form_errors.clear();
        let image = self.form_value("image");
        if image.trim().is_empty() {
            self.runtime
                .form_errors
                .insert("image", "请填写镜像名".into());
        }
        let memory = self.form_value("memory");
        if !memory.trim().is_empty() && !valid_memory(&memory) {
            self.runtime.form_errors.insert(
                "memory",
                "内存格式应为 512m / 2g 这类数字加单位".into(),
            );
        }
        let cpus = self.form_value("cpus");
        if !cpus.trim().is_empty() && cpus.trim().parse::<f32>().is_err() {
            self.runtime
                .form_errors
                .insert("cpus", "CPU 核数必须是数字".into());
        }
        let subnet = self.form_value("net_subnet");
        if !subnet.trim().is_empty() && !subnet.contains('/') {
            self.runtime
                .form_errors
                .insert("net_subnet", "子网需带掩码，例如 10.90.0.0/16".into());
        }
        self.runtime.form_errors.is_empty()
    }

    fn form_field(&self, theme: &Theme, key: &'static str, label: &'static str) -> AnyElement {
        let input = self
            .runtime_inputs
            .get(key)
            .cloned()
            .map(|entity| entity.into_any_element());
        let error = self.runtime.form_errors.get(key).cloned();
        div()
            .flex()
            .items_start()
            .gap(px(10.))
            .child(
                text(label)
                    .w(px(110.))
                    .flex_none()
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_muted),
            )
            .child(
                div()
                    .flex_1()
                    .min_w(px(0.))
                    .flex()
                    .flex_col()
                    .gap(px(2.))
                    .child(div().children(input))
                    .children(error.map(|message| {
                        text(message)
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.error)
                            .into_any_element()
                    })),
            )
            .into_any_element()
    }

    /// Enum-ish field: a text input (custom values still allowed) plus a
    /// preset picker driven by live resources / fixed engine values.
    fn enum_field(
        &mut self,
        theme: &Theme,
        key: &'static str,
        label: &'static str,
        options: Vec<(String, String)>,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let open = self.runtime.select_open == Some(key);
        let input = self
            .runtime_inputs
            .get(key)
            .cloned()
            .map(|entity| entity.into_any_element());
        let mut rhs = div()
            .flex_1()
            .min_w(px(0.))
            .flex()
            .flex_col()
            .gap(px(4.))
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(6.))
                    .child(div().flex_1().min_w(px(0.)).children(input))
                    .child(
                        Button::new(
                            SharedString::from(format!("enum-toggle-{key}")),
                            if open { "▴" } else { "▾" },
                        )
                        .style(ButtonStyle::Ghost)
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.runtime.select_open =
                                if this.runtime.select_open == Some(key) {
                                    None
                                } else {
                                    Some(key)
                                };
                            cx.notify();
                        })),
                    ),
            );
        if open {
            let rows: Vec<AnyElement> = options
                .into_iter()
                .map(|(value, hint)| {
                    let picked = value.clone();
                    let id = value
                        .replace('/', "-")
                        .replace(':', "-")
                        .replace(' ', "-");
                    div()
                        .id(SharedString::from(format!("enum-pick-{key}-{id}")))
                        .px(px(8.))
                        .py(px(5.))
                        .flex()
                        .items_center()
                        .gap(px(8.))
                        .cursor_pointer()
                        .rounded(kit::corner(6.))
                        .hover(|st| st.bg(theme.ghost_hover))
                        .child(
                            text(SharedString::from(value.clone()))
                                .text_size(px(arc::TEXT_XS))
                                .font_family(arc::mono()),
                        )
                        .child(
                            text(SharedString::from(hint))
                                .text_size(px(arc::TEXT_XS))
                                .text_color(theme.text_muted),
                        )
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.runtime.form.insert(key, picked.clone());
                            if let Some(field) = this.runtime_inputs.get(key) {
                                field.update(cx, |f, cx| f.set_text(picked.clone(), cx));
                            }
                            this.runtime.select_open = None;
                            cx.notify();
                        }))
                        .into_any_element()
                })
                .collect();
            rhs = rhs.child(card(theme).p(px(4.)).flex().flex_col().children(rows));
        }
        div()
            .flex()
            .items_start()
            .gap(px(10.))
            .child(
                text(label)
                    .w(px(110.))
                    .flex_none()
                    .pt(px(5.))
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_muted),
            )
            .child(rhs)
            .into_any_element()
    }

    /// Numeric field with a unit (memory) or a stepper (CPU). The backing
    /// value stays a plain number string so `form_value` is unchanged.
    fn number_field(
        &mut self,
        theme: &Theme,
        key: &'static str,
        label: &'static str,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let input = self
            .runtime_inputs
            .get(key)
            .cloned()
            .map(|entity| entity.into_any_element());
        let memory = key == "memory";
        let controls: Vec<AnyElement> = if memory {
            vec![Button::new(
                "memory-unit-toggle",
                if self.runtime.memory_unit == "g" {
                    "GB"
                } else {
                    "MB"
                },
            )
            .icon("memory-stick")
            .style(ButtonStyle::Ghost)
            .on_click(cx.listener(|this, _, _, cx| {
                this.runtime.memory_unit = if this.runtime.memory_unit == "g" {
                    "m"
                } else {
                    "g"
                };
                cx.notify();
            }))
            .into_any_element()]
        } else {
            vec![
                Button::new("cpus-minus", "−")
                    .icon("minus")
                    .style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.step_number("cpus", -0.5, cx)
                    }))
                    .into_any_element(),
                Button::new("cpus-plus", "+")
                    .icon("plus")
                    .style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.step_number("cpus", 0.5, cx)
                    }))
                    .into_any_element(),
            ]
        };
        let hint = if memory {
            "数字 + 单位；留空表示不限制"
        } else {
            "核数，可填小数；−/+ 每次调整 0.5"
        };
        let error = self.runtime.form_errors.get(key).cloned();
        div()
            .flex()
            .items_start()
            .gap(px(10.))
            .child(
                text(label)
                    .w(px(110.))
                    .flex_none()
                    .pt(px(5.))
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_muted),
            )
            .child(
                div()
                    .flex_1()
                    .min_w(px(0.))
                    .flex()
                    .flex_col()
                    .gap(px(4.))
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(6.))
                            .child(div().flex_1().min_w(px(0.)).children(input))
                            .children(controls),
                    )
                    .child(
                        text(hint)
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_placeholder),
                    )
                    .children(error.map(|message| {
                        text(message)
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.error)
                            .into_any_element()
                    })),
            )
            .into_any_element()
    }

    fn step_number(&mut self, key: &'static str, delta: f32, cx: &mut Context<Self>) {
        let current = self.form_value(key).trim().parse::<f32>().unwrap_or(0.);
        let next = (current + delta).max(0.);
        let text = if next.fract() == 0. {
            format!("{}", next as i64)
        } else {
            format!("{next}")
        };
        self.runtime.form.insert(key, text.clone());
        if let Some(field) = self.runtime_inputs.get(key) {
            field.update(cx, |f, cx| f.set_text(text, cx));
        }
        cx.notify();
    }

    /// Render one run-form field into its CLI value. Kept as a pure helper so
    /// unit handling and the --rm / --restart exclusion are testable without
    /// constructing a Root.
    fn run_flag_value(key: &str, value: &str, unit: &str, rm: bool) -> Option<String> {
        let value = value.trim();
        if value.is_empty() || (key == "restart" && rm) {
            return None;
        }
        Some(if key == "memory" {
            format!("{value}{unit}")
        } else {
            value.to_string()
        })
    }

    /// Pure builder for the run form: every field, flag and exclusion is
    /// testable without constructing a Root or touching the engine.
    fn compose_run_argv(
        form: &HashMap<&'static str, String>,
        flags: &HashSet<&'static str>,
        memory_unit: &str,
        registry: &str,
    ) -> Vec<String> {
        let value = |key: &str| form.get(key).cloned().unwrap_or_default();
        let mut argv = vec!["run".to_string()];
        for flag in ["--rm", "-d", "-i"] {
            if flags.contains(flag) {
                argv.push(flag.to_string());
            }
        }
        let name = value("name");
        if !name.trim().is_empty() {
            argv.push("--name".into());
            argv.push(name.trim().into());
        }
        let rm = flags.contains("--rm");
        for (key, flag) in [
            ("memory", "--memory"),
            ("cpus", "--cpus"),
            ("user", "-u"),
            ("workdir", "-w"),
            ("network", "--network"),
            ("restart", "--restart"),
            ("entrypoint", "--entrypoint"),
            ("platform", "--platform"),
            ("hostname", "--hostname"),
        ] {
            if let Some(rendered) = Self::run_flag_value(key, &value(key), memory_unit, rm) {
                argv.push(flag.into());
                argv.push(rendered);
            }
        }
        for (key, flag) in [
            ("volumes", "-v"),
            ("ports", "-p"),
            ("env", "-e"),
            ("labels", "--label"),
        ] {
            for part in value(key).split(',').map(str::trim).filter(|v| !v.is_empty()) {
                argv.push(flag.into());
                argv.push(part.to_string());
            }
        }
        let image = value("image");
        let image = if image.trim().is_empty() {
            DEFAULT_RUN_IMAGE.to_string()
        } else {
            image.trim().to_string()
        };
        argv.push(kbox::with_registry(registry, &image));
        let command = value("command");
        if !command.trim().is_empty() {
            argv.push("--".into());
            argv.extend(command.split_whitespace().map(str::to_string));
        }
        argv
    }

    /// Expand one action-dialog template. `@field` / `@!box` placeholders are
    /// resolved from the form; an empty placeholder aborts the action instead
    /// of sending a malformed command.
    fn expand_action_argv(
        parts: &[&str],
        form: &HashMap<&'static str, String>,
        selected_box: Option<&str>,
        registry: &str,
    ) -> Result<Vec<String>, String> {
        let mut argv = Vec::new();
        for part in parts {
            if let Some(key) = part.strip_prefix('@') {
                let raw = if key == "!box" {
                    selected_box.unwrap_or_default().to_string()
                } else {
                    form.get(key).cloned().unwrap_or_default()
                };
                let value = if key == "pull_image" || key == "image" {
                    kbox::with_registry(registry, &raw)
                } else {
                    raw
                };
                if value.trim().is_empty() {
                    return Err(key.to_string());
                }
                argv.push(value.trim().to_string());
            } else {
                argv.push(part.to_string());
            }
        }
        if argv.is_empty() {
            Err("action".to_string())
        } else {
            Ok(argv)
        }
    }

    /// Filter the CLI cheat sheet by the cross-resource search query.
    fn filter_command_groups(
        query: &str,
    ) -> Vec<(&'static str, Vec<(&'static str, &'static str)>)> {
        let needle = query.trim().to_lowercase();
        Self::runtime_command_groups()
            .into_iter()
            .map(|(title, commands)| {
                let filtered = commands
                    .iter()
                    .copied()
                    .filter(|(command, description)| {
                        needle.is_empty()
                            || command.to_lowercase().contains(&needle)
                            || description.to_lowercase().contains(&needle)
                    })
                    .collect::<Vec<_>>();
                (title, filtered)
            })
            .filter(|(_, commands)| !commands.is_empty())
            .collect()
    }

    fn build_run_argv(&self) -> Vec<String> {
        Self::compose_run_argv(
            &self.runtime.form,
            &self.runtime.run_flags,
            self.runtime.memory_unit,
            &kbox::settings().registry,
        )
    }

    /// A multi-value field: removable chips plus a draft input. The backing
    /// value stays comma-separated, so `build_run_argv` is unchanged.
    /// Commit the draft of a multi-value field. Both Enter (in root.rs) and
    /// the field's + button call this, so they cannot drift apart.
    pub(super) fn commit_tag_draft(
        &mut self,
        key: &'static str,
        cx: &mut Context<Self>,
    ) {
        let draft = self
            .runtime_inputs
            .get(key)
            .map(|field| field.read(cx).text().trim().to_string())
            .unwrap_or_default();
        if draft.is_empty() {
            return;
        }
        let current = self
            .runtime
            .form
            .get(key)
            .cloned()
            .unwrap_or_default();
        self.runtime.form.insert(key, commit_tags(&current, &draft));
        if let Some(field) = self.runtime_inputs.get(key) {
            field.update(cx, |f, cx| f.set_text("", cx));
        }
        cx.notify();
    }

    fn tag_field(
        &mut self,
        theme: &Theme,
        key: &'static str,
        label: &'static str,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let values = parse_tags(&self.form_value(key));
        let errors: Vec<&'static str> = values
            .iter()
            .filter_map(|value| tag_error(key, value))
            .collect();
        let chips: Vec<AnyElement> = values
            .iter()
            .enumerate()
            .map(|(i, value)| {
                let invalid = tag_error(key, value).is_some();
                let ink = if invalid { theme.error } else { theme.text };
                div()
                    .flex_none()
                    .h(px(22.))
                    .flex()
                    .items_center()
                    .gap(px(5.))
                    .px(px(7.))
                    .rounded(kit::corner(4.))
                    .border_1()
                    .border_color(if invalid {
                        theme.error
                    } else {
                        theme.border_variant
                    })
                    .bg(if invalid {
                        theme.error.opacity(0.08)
                    } else {
                        theme.element
                    })
                    .text_size(px(arc::TEXT_XS))
                    .font_family(arc::mono())
                    .text_color(ink)
                    .child(kit::icon(tag_icon(key), 11., ink))
                    .child(
                        div()
                            .min_w(px(0.))
                            .child(SharedString::from(value.clone())),
                    )
                    .child(
                        div()
                            .id(SharedString::from(format!("tag-remove-{key}-{i}")))
                            .cursor_pointer()
                            .child(kit::icon("x", 10., theme.text_placeholder))
                            .on_click(cx.listener(move |this, _, _, cx| {
                                let next = remove_tag(&this.form_value(key), i);
                                this.runtime.form.insert(key, next);
                                cx.notify();
                            })),
                    )
                    .into_any_element()
            })
            .collect();
        let chips_empty = chips.is_empty();
        let draft = self
            .runtime_inputs
            .get(key)
            .cloned()
            .map(|entity| entity.into_any_element());
        let add_id = SharedString::from(format!("tag-add-{key}"));
        let input_row = div()
            .flex()
            .items_center()
            .gap(px(6.))
            .child(div().flex_1().min_w(px(0.)).children(draft))
            .child(
                Button::icon_only(add_id, "plus")
                    .style(ButtonStyle::Ghost)
                    .tooltip("添加这一项")
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.commit_tag_draft(key, cx);
                    })),
            );
        let hint = match key {
            "volumes" => "宿主路径:容器路径[:模式]",
            "ports" => "宿主端口:容器端口[/协议]",
            "env" => "KEY=value",
            "labels" => "key=value",
            _ => "多值输入",
        };
        div()
            .flex()
            .items_start()
            .gap(px(10.))
            .child(
                text(label)
                    .w(px(110.))
                    .flex_none()
                    .pt(px(5.))
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_muted),
            )
            .child(
                div()
                    .flex_1()
                    .min_w(px(0.))
                    .flex()
                    .flex_col()
                    .gap(px(5.))
                    .when(!chips_empty, |d| {
                        d.child(
                            div()
                                .flex()
                                .flex_wrap()
                                .gap(px(4.))
                                .children(chips),
                        )
                    })
                    .child(input_row)
                    .child(
                        text(if chips_empty {
                            format!("尚未添加 · {} · 输入示例后回车或点 + 添加", hint)
                        } else {
                            format!("{} · 回车或点 + 添加，可逗号分隔", hint)
                        })
                        .text_size(px(arc::TEXT_XS))
                        .text_color(theme.text_placeholder),
                    )
                    .children(errors.first().map(|message| {
                        text(*message)
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.error)
                            .into_any_element()
                    })),
            )
            .into_any_element()
    }

    fn group_label(theme: &Theme, title: &'static str, icon_name: &'static str) -> AnyElement {
        div()
            .pt(px(4.))
            .border_t_1()
            .border_color(theme.border_variant)
            .child(label_with_icon(theme, icon_name, title))
            .into_any_element()
    }

    fn run_form_body(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let basic: Vec<AnyElement> = [
            ("image", "镜像（必填）"),
            ("name", "名称"),
            ("command", "命令"),
        ]
        .iter()
        .map(|(key, label)| self.form_field(theme, key, label))
        .collect();
        let resources: Vec<AnyElement> = vec![
            self.number_field(theme, "memory", "内存", cx),
            self.number_field(theme, "cpus", "CPU", cx),
        ];

        let flag_rows: Vec<AnyElement> = ["--rm", "-d", "-i"]
            .iter()
            .map(|flag| {
                let on = self.runtime.run_flags.contains(*flag);
                let f = *flag;
                kit::checkbox_row(theme, on, *flag)
                    .id(SharedString::from(format!("run-flag-{flag}")))
                    .on_click(cx.listener(move |this, _, _, cx| {
                        if !this.runtime.run_flags.insert(f) {
                            this.runtime.run_flags.remove(f);
                        }
                        cx.notify();
                    }))
                    .into_any_element()
            })
            .collect();

        let advanced_open = self.runtime.run_advanced_open;
        let advanced_count = 7 + TAG_KEYS.len();
        let advanced: Vec<AnyElement> = if advanced_open {
            let mut network_options: Vec<(String, String)> = vec![
                ("bridge".into(), "默认桥接网络".into()),
                ("host".into(), "共享宿主机网络".into()),
                ("none".into(), "无网络".into()),
            ];
            for net in &self.runtime.data.networks {
                network_options
                    .push((net.name.clone(), format!("{} · {}", net.driver, net.subnet)));
            }
            let restart_options: Vec<(String, String)> = [
                ("no", "不自动重启"),
                ("always", "总是重启"),
                ("unless-stopped", "除非手动停止"),
                ("on-failure", "仅失败时重启"),
            ]
            .iter()
            .map(|(v, hint)| (v.to_string(), hint.to_string()))
            .collect();
            let platform_options: Vec<(String, String)> = [
                ("linux/arm64", "本机架构"),
                ("linux/amd64", "x86 兼容"),
                ("linux/arm64/v8", "ARM v8"),
            ]
            .iter()
            .map(|(v, hint)| (v.to_string(), hint.to_string()))
            .collect();
            // Mounts / ports / env are the most used advanced options, and a
            // scrollable dialog hides fields at the bottom. Put them first so
            // they are visible as soon as "高级选项" is expanded.
            let mut v: Vec<AnyElement> = Vec::new();
            for (key, label) in [
                ("volumes", "挂载"),
                ("ports", "端口"),
                ("env", "环境变量"),
                ("labels", "标签"),
            ] {
                v.push(self.tag_field(theme, key, label, cx));
            }
            v.extend([
                self.form_field(theme, "user", "用户"),
                self.form_field(theme, "workdir", "工作目录"),
                self.enum_field(theme, "network", "网络", network_options, cx),
                self.enum_field(theme, "restart", "重启策略", restart_options, cx),
                self.form_field(theme, "entrypoint", "Entrypoint"),
                self.enum_field(theme, "platform", "平台", platform_options, cx),
                self.form_field(theme, "hostname", "主机名"),
            ]);
            v
        } else {
            Vec::new()
        };

        let preview = kbox::display_command(&self.build_run_argv());
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .child(Self::group_label(theme, "基础配置", "sliders-horizontal"))
            .children(basic)
            .child(Self::group_label(theme, "资源", "cpu"))
            .children(resources)
            .child(Self::group_label(theme, "选项", "list"))
            .child(div().flex().items_center().gap(px(16.)).children(flag_rows))
            .child(
                text("CLI 等价参数：--rm 停止后自动删除 · -d 后台运行 · -i 交互模式")
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_placeholder),
            )
            .children(
                (self.runtime.run_flags.contains("--rm")
                    && !self.form_value("restart").trim().is_empty())
                .then(|| {
                    text("--rm 与 --restart 互斥：已忽略重启策略，关闭 --rm 后可设置")
                        .text_size(px(arc::TEXT_XS))
                        .text_color(theme.warning)
                        .into_any_element()
                }),
            )
            .child(
                div()
                    .id("run-advanced-toggle")
                    .flex()
                    .items_center()
                    .gap(px(6.))
                    .cursor_pointer()
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_accent)
                    .child(kit::icon(
                        if advanced_open { "chevron-down" } else { "chevron-right" },
                        12.,
                        theme.text_accent,
                    ))
                    .child(format!("高级选项（{advanced_count} 项）"))
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.runtime.run_advanced_open = !this.runtime.run_advanced_open;
                        cx.notify();
                    })),
            )
            .children(advanced)
            .child(label_with_icon(theme, "terminal", "命令预览"))
            .child(code_line(theme, &preview, CodeKind::Command))
            .into_any_element()
    }

    /// Details are full-window sub-pages, not modals: the same card builders
    /// now get all the width/height, a back button and a visible breadcrumb.
    /// Navigate to a detail sub-page. Network and volume details also fetch a
    /// raw `inspect` document through the read-only query channel.
    pub(super) fn open_detail_route(
        &mut self,
        detail: RuntimeDetail,
        cx: &mut Context<Self>,
    ) {
        if matches!(detail, RuntimeDetail::Network(_) | RuntimeDetail::Volume(_)) {
            self.load_resource_detail(&detail, cx);
        }
        self.show(Route::RuntimeDetail(detail), cx);
    }

    fn load_resource_detail(&mut self, detail: &RuntimeDetail, cx: &mut Context<Self>) {
        let owned = detail.clone();
        self.runtime.resource_detail.clear();
        self.runtime.resource_detail_loading = true;
        let task = cx.spawn(async move |this, cx| {
            let argv: Vec<&str> = match &owned {
                RuntimeDetail::Network(n) => vec!["network", "inspect", n.as_str()],
                RuntimeDetail::Volume(n) => vec!["volume", "inspect", n.as_str()],
                _ => Vec::new(),
            };
            let text = if argv.is_empty() {
                String::new()
            } else {
                kbox::query(&argv).await.unwrap_or_default()
            };
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.resource_detail = text;
                this.runtime.resource_detail_loading = false;
                cx.notify();
            });
        });
        task.detach();
    }

    /// Structured facts plus the raw inspect document for a resource object.
    fn resource_detail_card(
        &mut self,
        theme: &Theme,
        detail: &RuntimeDetail,
        _cx: &mut Context<Self>,
    ) -> AnyElement {
        let facts: Vec<(String, String)> = match detail {
            RuntimeDetail::Network(name) => self
                .runtime
                .data
                .networks
                .iter()
                .find(|r| &r.name == name)
                .map(|r| {
                    vec![
                        ("名称".into(), r.name.clone()),
                        ("驱动".into(), r.driver.clone()),
                        ("子网".into(), r.subnet.clone()),
                        ("网关".into(), r.gateway.clone()),
                        ("隔离".into(), r.isolation.clone()),
                        ("端点".into(), r.endpoints.clone()),
                    ]
                })
                .unwrap_or_default(),
            RuntimeDetail::Volume(name) => self
                .runtime
                .data
                .volumes
                .iter()
                .find(|r| &r.name == name)
                .map(|r| {
                    vec![
                        ("卷名".into(), r.name.clone()),
                        ("驱动".into(), r.driver.clone()),
                        ("挂载点".into(), r.mount_point.clone()),
                        ("使用方".into(), r.in_use_by.clone()),
                    ]
                })
                .unwrap_or_default(),
            _ => Vec::new(),
        };
        let raw = if self.runtime.resource_detail_loading {
            "读取中…".to_string()
        } else if self.runtime.resource_detail.is_empty() {
            "无原始数据".to_string()
        } else {
            self.runtime.resource_detail.clone()
        };
        div()
            .flex()
            .flex_col()
            .gap(px(12.))
            .child(card(theme).p(px(14.)).child(kv_list(theme, &facts)))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(6.))
                    .child(label_with_icon(theme, "code", "原始 inspect"))
                    .child(log_block(theme, &raw, "无原始数据", CodeKind::Json)),
            )
            .into_any_element()
    }

    pub(super) fn render_runtime_detail_page(
        &mut self,
        detail: &RuntimeDetail,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let theme = cx.theme();
        // Navigation back lives in the window toolbar (and Escape), so the
        // sub-page header only names what is being shown.
        let header = div()
            .flex()
            .items_center()
            .gap(px(8.))
            .child(
                text(detail.title())
                    .text_size(px(arc::TEXT_LG))
                    .font_weight(FontWeight::MEDIUM)
                    .text_color(theme.text),
            )
            .child(code_line(&theme, detail.key(), CodeKind::Plain))
            .child(div().flex_1())
            .child(
                Button::new("runtime-detail-refresh", "刷新")
                    .icon("refresh-cw")
                    .style(ButtonStyle::Outlined)
                    .on_click(cx.listener(|this, _, _, cx| this.runtime_refresh(cx))),
            );
        let body = match detail {
            RuntimeDetail::Box(_) => self.box_detail_card(&theme, cx),
            RuntimeDetail::Image(_) => self.image_detail_card(&theme, cx),
            RuntimeDetail::Compose(_) => self.compose_services_card(&theme, cx),
            RuntimeDetail::Build(_) => self.build_detail_card(&theme, cx),
            RuntimeDetail::Network(_) | RuntimeDetail::Volume(_) => {
                self.resource_detail_card(&theme, detail, cx)
            }
        };
        let detail_pane = page("runtime-detail-page", &self.page_scroll)
            .gap(px(12.))
            .child(header)
            .child(
                div()
                    .flex_1()
                    .min_h(px(0.))
                    .w_full()
                    .child(body),
            );
        // OrbStack-style docked detail: the resource list stays visible on the
        // left while the selected item's detail occupies the right pane. Root's
        // sidebar is the first column, so the runtime container is three columns.
        let list = self.runtime_detail_list(detail, &theme, cx);
        let handle = div()
            .id("runtime-detail-resize")
            .group("runtime-detail-resize")
            .w(px(6.))
            .flex_none()
            .h_full()
            .cursor_col_resize()
            .flex()
            .justify_center()
            .child(
                div()
                    .w(px(2.))
                    .h_full()
                    .bg(theme.border)
                    .group_hover("runtime-detail-resize", |st| st.bg(theme.accent)),
            )
            .on_drag(super::root::DraggedDetailPane, |_, _, _, cx| {
                cx.new(|_| super::root::DraggedDetailPane)
            })
            .on_click(cx.listener(|this, e: &gpui::ClickEvent, _, cx| {
                if e.click_count() == 2 {
                    this.runtime.detail_width = 300.;
                    cx.notify();
                }
            }));
        div()
            .size_full()
            .flex()
            .gap(px(6.))
            .px(px(12.))
            .pt(px(22.))
            .on_drag_move(cx.listener(Self::resize_detail_pane))
            .on_drop(cx.listener(|_, _: &super::root::DraggedDetailPane, _, cx| {
                cx.notify();
            }))
            .child(list)
            .child(handle)
            .child(div().flex_1().min_w(px(0.)).child(detail_pane))
            .into_any_element()
    }

    /// Follows the docked resource-list divider. `bounds` is the dock itself,
    /// so the pointer's x minus its origin is the list width plus the padding.
    fn resize_detail_pane(
        &mut self,
        e: &gpui::DragMoveEvent<super::root::DraggedDetailPane>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if e.event.pressed_button != Some(MouseButton::Left) {
            cx.stop_active_drag(window);
            return;
        }
        let x = f32::from(e.event.position.x);
        let left = f32::from(e.bounds.origin.x);
        let width = (x - left - 12.).round().clamp(220., 560.);
        if width != self.runtime.detail_width {
            self.runtime.detail_width = width;
            cx.notify();
        }
    }

    /// Compact, always-visible list of the current resource domain. Selecting
    /// an item keeps the same detail route but swaps the resource, so inspecting
    /// something never replaces the list with a full-window page.
    fn runtime_detail_list(
        &mut self,
        detail: &RuntimeDetail,
        theme: &Theme,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let parent = detail.parent();
        let selected = detail.key().to_string();
        let d = &self.runtime.data;
        let items: Vec<(String, RuntimeDetail)> = match parent {
            RuntimePage::Boxes => d
                .boxes
                .iter()
                .map(|b| {
                    let name = b.label().to_string();
                    (name.clone(), RuntimeDetail::Box(name))
                })
                .collect(),
            RuntimePage::Images => d
                .images
                .iter()
                .map(|i| {
                    let name = if i.tag.is_empty() {
                        i.repository.clone()
                    } else {
                        format!("{}:{}", i.repository, i.tag)
                    };
                    (name.clone(), RuntimeDetail::Image(name))
                })
                .collect(),
            RuntimePage::Network => d
                .networks
                .iter()
                .map(|n| {
                    let name = n.name.clone();
                    (name.clone(), RuntimeDetail::Network(name))
                })
                .collect(),
            RuntimePage::Volume => d
                .volumes
                .iter()
                .map(|v| {
                    let name = v.name.clone();
                    (name.clone(), RuntimeDetail::Volume(name))
                })
                .collect(),
            RuntimePage::Compose => d
                .compose
                .iter()
                .map(|c| {
                    let name = c.name.clone();
                    (name.clone(), RuntimeDetail::Compose(name))
                })
                .collect(),
            RuntimePage::Builds => self
                .visible_builds()
                .iter()
                .map(|b| (b.display_name(), RuntimeDetail::Build(b.id.clone())))
                .collect(),
            _ => Vec::new(),
        };
        let mut list = card(theme)
            .w(px(self.runtime.detail_width))
            .flex_none()
            .h_full()
            .p(px(10.))
            .flex()
            .flex_col()
            .gap(px(2.))
            .child(section_title_with_icon(theme, parent.title(), Some(items.len()), parent.icon()));
        if items.is_empty() {
            // no-cta: the docked resource list reflects inventory, not a user task.
            list = list.child(kit::empty_state(theme, parent.icon(), "当前没有可选资源"));
        }
        let dock_icon = parent.icon();
        for (index, (label, target)) in items.into_iter().take(60).enumerate() {
            let is_selected = target.key() == selected.as_str();
            let menu_kind = match parent {
                RuntimePage::Boxes => "container",
                RuntimePage::Images => "image",
                RuntimePage::Network => "network",
                RuntimePage::Volume => "volume",
                RuntimePage::Compose => "compose",
                RuntimePage::Builds => "build",
                _ => "resource",
            }
            .to_string();
            let menu_name = target.key().to_string();
            let click_target = target.clone();
            list = list.child(
                div()
                    .id(SharedString::from(format!("runtime-dock-{index}")))
                    .flex()
                    .items_center()
                    .gap(px(6.))
                    .px(px(10.))
                    .py(px(6.))
                    .rounded(kit::corner(6.))
                    .cursor_pointer()
                    .text_size(px(arc::TEXT_XS))
                    .text_color(if is_selected {
                        theme.text
                    } else {
                        theme.text_muted
                    })
                    .when(is_selected, |d| d.bg(theme.element_selected))
                    .child(kit::icon(
                        dock_icon,
                        12.,
                        if is_selected { theme.text } else { theme.text_muted },
                    ))
                    .child(label)
                    .on_click(cx.listener(move |this, _, _, cx| match &click_target {
                        RuntimeDetail::Box(name) => this.select_box(name.clone(), cx),
                        RuntimeDetail::Image(name) => this.select_image(name.clone(), cx),
                        other => this.open_detail_route(other.clone(), cx),
                    }))
                    .on_mouse_down(MouseButton::Right, {
                        super::menu::on_right_click(
                            move || super::menu::MenuTarget::RuntimeResource {
                                kind: menu_kind.clone(),
                                name: menu_name.clone(),
                            },
                            cx,
                        )
                    }),
            );
        }
        list.into_any_element()
    }

    /// All runtime dialogs share the app-wide `dialogs::frame` shell and the
    /// same modal-layer placement (scrim, top offset, max height, occlusion)
    /// used by every other KStudio dialog.
    pub(super) fn render_runtime_modal(
        &mut self,
        _window: &mut Window,
        cx: &mut Context<Self>,
        modal_top: f32,
        modal_max_height: f32,
    ) -> AnyElement {
        let theme = cx.theme();
        let kind = self.runtime.dialog;
        let confirm_label = if kind == RuntimeDialog::Confirm {
            let pending = self.runtime.pending.clone().unwrap_or_default();
            // Prefer the contract's concrete verb + target over a generic
            // "删除 N 项"; fall back for argv shapes without an action id.
            let contract = Self::runtime_action_id(&pending).and_then(|(id, target)| {
                crate::ops::action_contract::confirm_spec(id, &target)
                    .ok()
                    .map(|spec| spec.confirm_label)
            });
            contract.unwrap_or_else(|| {
                let verb = Self::confirm_verb(&pending);
                let count = Self::confirm_targets(&pending).len();
                if count > 0 {
                    format!("{verb} {count} 项")
                } else {
                    format!("确认{verb}")
                }
            })
        } else {
            "确认".to_string()
        };
        let (title, intro, body): (&'static str, &'static str, AnyElement) = match kind {
            RuntimeDialog::Run => (
                "运行容器",
                "填写参数后立即创建并启动",
                self.run_form_body(&theme, cx),
            ),
            RuntimeDialog::ImageActions => (
                "镜像操作",
                "拉取、构建、推送与仓库登录",
                self.image_actions_card(&theme, cx),
            ),
            RuntimeDialog::NetworkActions => (
                "网络操作",
                "创建、连接与断开",
                self.network_actions_card(&theme, cx),
            ),
            RuntimeDialog::VolumeActions => (
                "卷操作",
                "创建与删除",
                self.volume_actions_card(&theme, cx),
            ),
            RuntimeDialog::SnapshotActions => (
                "快照操作",
                "创建、恢复与清理",
                self.snapshot_actions_card(&theme, cx),
            ),
            RuntimeDialog::PoolActions => (
                "预热池操作",
                "启动、停止与状态",
                self.pool_actions_card(&theme, cx),
            ),
            RuntimeDialog::ComposeActions => (
                "Compose 操作",
                "校验配置与项目生命周期",
                self.compose_actions_card(&theme, cx),
            ),
            RuntimeDialog::Settings => (
                "运行时设置",
                "CLI 路径、镜像源、刷新频率与事件订阅",
                self.runtime_settings_card(&theme, cx),
            ),
            RuntimeDialog::Confirm => (
                "确认操作",
                "以下操作需要你确认",
                self.runtime_confirm_body(&theme, cx),
            ),
            RuntimeDialog::None => return div().into_any_element(),
        };
        div()
            .id("runtime-modal-layer")
            .absolute()
            .inset_0()
            .bg(theme.scrim)
            .flex()
            .justify_center()
            .pt(px(modal_top))
            .occlude()
            .on_mouse_down(MouseButton::Left, super::frame::scrim_title_bar_drag)
            .child({
                // The form scrolls, the action footer does not. With 11
                // advanced fields open, "取消 / 运行" used to sit below the
                // fold with no visible affordance.
                let content = super::dialogs::frame_with_icon(
                    &theme,
                    title,
                    Some(intro.into()),
                    dialog_icon(kind),
                )
                .child(super::dialogs::close_slot(
                    super::dialogs::close_button("runtime-modal-close")
                        .on_click(cx.listener(|this, _, _, cx| {
                            this.runtime.dialog = RuntimeDialog::None;
                            this.runtime.pending = None;
                            cx.notify();
                        }))
                        .into_any_element(),
                ))
                .child(body);
                // Only action dialogs keep a footer; all others close from
                // the top-right icon instead of a bottom button.
                let footer: Vec<AnyElement> = if kind == RuntimeDialog::Run {
                    vec![super::dialogs::footer(vec![
                        Button::new("runtime-modal-cancel", "取消")
                            .icon("x")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.runtime.dialog = RuntimeDialog::None;
                                cx.notify();
                            }))
                            .into_any_element(),
                        Button::new("runtime-modal-run", "运行")
                            .icon("play")
                            .style(ButtonStyle::Primary)
                            .loading(self.runtime.busy)
                            .on_click(cx.listener(|this, _, _, cx| {
                                if !this.validate_run_form() {
                                    let detail = this
                                        .runtime
                                        .form_errors
                                        .values()
                                        .next()
                                        .cloned()
                                        .unwrap_or_else(|| "请检查表单".into());
                                    this.set_notice(NoticeLevel::Error, detail, cx);
                                    return;
                                }
                                let argv = this.build_run_argv();
                                this.runtime_start(argv, cx);
                            }))
                            .into_any_element(),
                    ])
                    .into_any_element()]
                } else if kind == RuntimeDialog::Confirm {
                    vec![super::dialogs::footer(vec![
                        Button::new("runtime-modal-cancel", "取消")
                            .icon("x")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.runtime.dialog = RuntimeDialog::None;
                                this.runtime.pending = None;
                                cx.notify();
                            }))
                            .into_any_element(),
                        Button::new("runtime-modal-confirm", confirm_label.clone())
                            .icon("triangle-alert")
                            .style(ButtonStyle::Danger)
                            .loading(self.runtime.busy)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.runtime_execute(cx)
                            }))
                            .into_any_element(),
                    ])
                    .into_any_element()]
                } else {
                    Vec::new()
                };
                div()
                    .id("runtime-modal")
                    .max_h(px(modal_max_height))
                    .flex()
                    .flex_col()
                    .rounded(kit::corner(10.))
                    .child(
                        div()
                            .id("runtime-modal-scroll")
                            .flex_1()
                            .min_h(px(0.))
                            .overflow_y_scroll()
                            .child(content),
                    )
                    .children(footer)
            })
            .into_any_element()
    }

    fn runtime_confirm_body(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let argv = self.runtime.pending.clone().unwrap_or_default();
        self.runtime_confirm_card(theme, &argv, cx)
    }

    /// A concrete verb for the confirm button, instead of a generic "确认".
    /// Route a kbox argv to the shared action contract, with the concrete
    /// target the confirmation must name. The ids below are the production
    /// wiring; `gen-actions.py` marks them as wired from these literals.
    fn runtime_action_id(argv: &[String]) -> Option<(&'static str, String)> {
        let head = argv.first()?.as_str();
        let sub = argv.get(1).map(String::as_str).unwrap_or("");
        let target = argv.get(2).cloned().unwrap_or_else(|| sub.to_string());
        let id = match (head, sub) {
            ("rm", _) => "box.remove",
            ("rmi", _) => "image.remove",
            ("stop", _) => "box.stop",
            ("start", _) => "box.start",
            ("volume", "rm") => "volume.remove",
            ("network", "rm") => "network.remove",
            ("snapshot", "restore") => "snapshot.restore",
            ("snapshot", "rm") => "snapshot.remove",
            ("compose", "down") => "compose.remove",
            ("pool", "clear") => "pool.clear",
            ("image", "prune") | ("system", "prune") => "image.prune",
            ("pull", _) | ("image", "pull") => "image.pull",
            _ => return None,
        };
        Some((id, target))
    }

    fn confirm_verb(argv: &[String]) -> &'static str {
        match argv.first().map(String::as_str) {
            Some("rm" | "rmi" | "kill") => "删除",
            Some("prune" | "system-prune" | "image-prune") => "清理",
            Some("network" | "volume" | "snapshot" | "compose" | "pool") => {
                match argv.get(1).map(String::as_str) {
                    Some("restore") => "恢复",
                    Some("down" | "stop") => "停止",
                    _ => "删除",
                }
            }
            _ => "执行",
        }
    }

    /// Names a destructive command will affect. Flags, flag values and
    /// subcommand words are stripped; a bare prune legitimately has no names.
    fn confirm_targets(argv: &[String]) -> Vec<String> {
        const SUBCOMMANDS: &[&str] = &[
            "rm", "create", "connect", "disconnect", "restore", "down", "stop",
            "status", "up", "config", "ls", "prune", "start", "kill",
        ];
        let mut targets = Vec::new();
        let mut skip_value = false;
        for (i, token) in argv.iter().enumerate() {
            if i == 0 {
                continue;
            }
            if token.starts_with("--") {
                skip_value = !token.contains('=');
                continue;
            }
            if token.starts_with('-') {
                continue;
            }
            if skip_value {
                skip_value = false;
                continue;
            }
            if SUBCOMMANDS.contains(&token.as_str()) {
                continue;
            }
            targets.push(token.clone());
        }
        targets
    }

    fn image_actions_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let rows = vec![
            self.form_field(theme, "pull_image", "镜像"),
            self.form_field(theme, "build_path", "构建目录"),
            self.form_field(theme, "build_tag", "构建标签"),
            self.form_field(theme, "registry", "Registry"),
            self.form_field(theme, "image_tag", "新标签"),
        ];
        let mut actions = div().flex().flex_wrap().gap(px(8.));
        let buttons: Vec<(&'static str, &'static str, Vec<&'static str>)> = vec![
            ("拉取", "image-pull", vec!["pull", "@pull_image"]),
            ("推送", "image-push", vec!["push", "@pull_image"]),
            ("构建", "image-build", vec!["build", "-t", "@build_tag", "@build_path"]),
            ("清理未使用", "image-prune", vec!["image-prune"]),
            ("登录", "image-login", vec!["login", "@registry"]),
            ("登出", "image-logout", vec!["logout", "@registry"]),
            ("打标签", "image-tag", vec!["tag", "@pull_image", "@image_tag"]),
            ("清理全部未使用", "image-prune-all", vec!["prune"]),
            ("系统清理", "image-system-prune", vec!["system-prune"]),
        ];
        for (label, id, parts) in buttons {
            let mut button = Button::new(id, label).style(if id.contains("prune") {
                ButtonStyle::Danger
            } else {
                ButtonStyle::Outlined
            });
            if let Some(icon) = action_icon(label) {
                button = button.icon(icon);
            }
            actions = actions.child(button.on_click(cx.listener(move |this, _, _, cx| {
                this.run_action_template(&parts, cx);
            })));
        }
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .children(rows)
            .child(actions)
            .into_any_element()
    }

    fn image_table(
        &mut self,
        theme: &Theme,
        images: &[kbox::ImageRecord],
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let selected = self.runtime.selected_image.clone();
        let mut body = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(section_title_with_icon(theme, "本地镜像", Some(images.len()), "layers"));
        if images.is_empty() {
            let searching = !self.runtime.query.trim().is_empty();
            body = body.child(kit::empty_state(
                theme,
                if searching { "search" } else { "layers" },
                if searching { "没有匹配的镜像" } else { "暂无镜像" },
            ));
            if searching {
                body = body.child(self.empty_cta(theme, "清除搜索", "image_cta_clear", cx));
            } else {
                body = body.child(self.empty_cta(theme, "拉取镜像", "image_cta_pull", cx));
            }
            return body.into_any_element();
        }
        let rows: Vec<AnyElement> = images
            .iter()
            .map(|image| {
                let name = format!("{}:{}", image.repository, image.tag);
                // `<none>:<none>` is only a display placeholder: kbox resolves
                // images by reference or digest, so dangling rows must use
                // their short digest for rmi, history and image-inspect.
                let reference = if image.repository == "<none>" || image.tag == "<none>" {
                    image.digest.clone()
                } else {
                    name.clone()
                };
                let is_selected = selected.as_deref() == Some(reference.as_str());
                let target = reference.clone();
                let delete_target = reference.clone();
                let menu_name = reference.clone();
                div()
                    .id(SharedString::from(format!("image-row-{reference}")))
                    .flex()
                    .items_center()
                    .gap(px(10.))
                    .py(px(7.))
                    .px(px(6.))
                    .rounded(kit::corner(6.))
                    .cursor_pointer()
                    .border_b_1()
                    .border_color(theme.border_variant)
                    .when(is_selected, |d| d.bg(theme.element_selected))
                    .when(!is_selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
                    .child(
                        text(SharedString::from(name.clone()))
                            .flex_1()
                            .min_w(px(0.))
                            .truncate()
                            .text_size(px(arc::TEXT_XS))
                            .font_family(arc::mono())
                            .text_color(theme.text),
                    )
                    .child(
                        text(SharedString::from(
                            image
                                .digest
                                .trim_start_matches("sha256:")
                                .chars()
                                .take(12)
                                .collect::<String>(),
                        ))
                            .flex_none()
                            .max_w(px(96.))
                            .truncate()
                            .text_size(px(arc::TEXT_XS))
                            .font_family(arc::mono())
                            .text_color(theme.text_placeholder),
                    )
                    .child(
                        text(SharedString::from(image.size.clone()))
                            .flex_none()
                            .max_w(px(80.))
                            .truncate()
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_muted),
                    )
                    .child(
                        text(SharedString::from(image.pulled.clone()))
                            .flex_none()
                            .max_w(px(110.))
                            .truncate()
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_placeholder),
                    )
                    .child(
                        div()
                            .id(SharedString::from(format!("image-del-{reference}")))
                            .w(px(20.))
                            .h(px(20.))
                            .flex_none()
                            .flex()
                            .items_center()
                            .justify_center()
                            .cursor_pointer()
                            .child(kit::icon("trash-2", arc::ICON_SM, theme.text_muted))
                            .on_click(cx.listener(move |this, _, _, cx| {
                                cx.stop_propagation();
                                this.runtime_start(vec!["rmi".into(), delete_target.clone()], cx);
                            })),
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.select_image(target.clone(), cx);
                    }))
                    .on_mouse_down(MouseButton::Right, {
                        super::menu::on_right_click(
                            move || super::menu::MenuTarget::RuntimeResource {
                                kind: "image".to_string(),
                                name: menu_name.clone(),
                            },
                            cx,
                        )
                    })
                    .into_any_element()
            })
            .collect();
        body = body.children(rows);
        body.into_any_element()
    }

    pub(super) fn select_image(&mut self, name: String, cx: &mut Context<Self>) {
        self.runtime.selected_image = Some(name.clone());
        self.runtime.dialog = RuntimeDialog::None;
        self.runtime.image_layers.clear();
        self.runtime.image_inspect = kbox::ImageInspect::default();
        self.runtime.image_detail_tab = ImageDetailTab::default();
        self.load_image_detail(cx);
        self.show(Route::RuntimeDetail(RuntimeDetail::Image(name)), cx);
    }

    fn load_image_detail(&mut self, cx: &mut Context<Self>) {
        let Some(name) = self.runtime.selected_image.clone() else {
            return;
        };
        self.runtime.image_detail_loading = true;
        let task = cx.spawn(async move |this, cx| {
            let history = kbox::query(&["history", &name]).await.unwrap_or_default();
            let inspect = kbox::query(&["image-inspect", &name]).await.unwrap_or_default();
            let layers = kbox::parse_image_history(&history);
            let parsed = kbox::parse_image_inspect(&inspect);
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.image_layers = layers;
                this.runtime.image_inspect = parsed;
                this.runtime.image_detail_loading = false;
                cx.notify();
            });
        });
        task.detach();
    }

    fn image_detail_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let name = self.runtime.selected_image.clone().unwrap_or_default();
        let inspect = self.runtime.image_inspect.clone();
        let layers = self.runtime.image_layers.clone();
        let tab = self.runtime.image_detail_tab;
        let loading = self.runtime.image_detail_loading;

        let mut chips = Vec::new();
        if let Some((_, size)) = inspect.summary.iter().find(|(k, _)| k == "Size") {
            chips.push(detail_chip(theme, size.clone()));
        }
        chips.push(detail_chip(theme, format!("{} 层", layers.len())));
        let header = div()
            .flex()
            .items_center()
            .gap(px(8.))
            .child(
                div()
                    .flex_1()
                    .min_w(px(0.))
                    .child(code_line(theme, &name, CodeKind::Plain)),
            )
            .children(chips)
            .child(
                Button::new("image-copy-export", "复制导出命令")
                    .icon("copy")
                    .style(ButtonStyle::Outlined)
                    .on_click({
                        let reference = name.clone();
                        cx.listener(move |this, _, _, cx| {
                            let file = reference.replace(['/', ':'], "-");
                            let command = format!(
                                "{} save -o {file}.tar {reference}",
                                crate::runtime::BACKEND_LABEL
                            );
                            cx.write_to_clipboard(gpui::ClipboardItem::new_string(command));
                            this.set_notice(NoticeLevel::Success, "已复制导出命令", cx);
                        })
                    }),
            );

        let tabs = [
            ("概览", ImageDetailTab::Overview),
            ("层历史", ImageDetailTab::Layers),
            ("配置", ImageDetailTab::Config),
            ("原始 JSON", ImageDetailTab::Raw),
        ];
        let tab_buttons: Vec<AnyElement> = tabs
            .iter()
            .map(|(label, which)| {
                let selected = tab == *which;
                let next = *which;
                let caption = if *which == ImageDetailTab::Layers {
                    format!("层历史 {}", layers.len())
                } else {
                    (*label).to_string()
                };
                div()
                    .id(SharedString::from(format!("image-tab-{label}")))
                    .px(px(10.))
                    .h(px(26.))
                    .flex()
                    .items_center()
                    .rounded(kit::corner(6.))
                    .cursor_pointer()
                    .text_size(px(arc::TEXT_XS))
                    .text_color(if selected { theme.text } else { theme.text_muted })
                    .when(selected, |d| d.bg(theme.element_selected))
                    .child(kit::icon(
                        image_detail_tab_icon(*which),
                        12.,
                        if selected { theme.text } else { theme.text_muted },
                    ))
                    .child(caption)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.runtime.image_detail_tab = next;
                        cx.notify();
                    }))
                    .into_any_element()
            })
            .collect();

        let content = if loading {
            div()
                .flex()
                .items_center()
                .gap(px(8.))
                .child(kit::spinner("image-detail-spinner", 14., theme.text_muted))
                .child(
                    text("读取中")
                        .text_size(px(arc::TEXT_XS))
                        .text_color(theme.text_muted),
                )
                .into_any_element()
        } else {
            match tab {
                ImageDetailTab::Overview => kv_list(theme, &inspect.summary),
                ImageDetailTab::Layers => layers_list(theme, &layers),
                ImageDetailTab::Config => kv_list(theme, &inspect.config),
                ImageDetailTab::Raw => {
                    log_block(theme, &inspect.raw, "无元数据", CodeKind::Json)
                }
            }
        };

        div()
            .h_full()
            .min_h(px(0.))
            .flex()
            .flex_col()
            .gap(px(10.))
            .child(header)
            .child(div().flex().gap(px(4.)).children(tab_buttons))
            .child(
                div()
                    .id("image-detail-content")
                    // Fill the whole sub-page instead of the fixed 300/520px
                    // viewport that the old modal needed. min_h(0) lets taffy
                    // shrink this flex item so the inner surface can scroll.
                    .flex_1()
                    .min_h(px(0.))
                    .w_full()
                    .min_w(px(0.))
                    .flex()
                    .flex_col()
                    .justify_start()
                    .overflow_y_scroll()
                    .child(
                        // A flex item's default flex_shrink is 1: without
                        // flex_none the content is squeezed into the viewport
                        // and log_block's overflow_hidden clips the rest,
                        // leaving nothing for the parent to scroll.
                        div()
                            .flex()
                            .flex_col()
                            .flex_none()
                            .w_full()
                            .min_w(px(0.))
                            .child(content),
                    ),
            )
            .into_any_element()
    }

    fn empty_cta(
        &mut self,
        _theme: &Theme,
        label: &'static str,
        action: &'static str,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let kind = action;
        div()
            .flex()
            .justify_center()
            .pt(px(8.))
            .child(
                Button::new(SharedString::from(format!("cta-{kind}")), label)
                    .icon(match kind {
                        "image_cta_clear" => "rotate-ccw",
                        "build_cta_go" => "arrow-right",
                        _ => action_icon(label).unwrap_or("plus"),
                    })
                    .style(ButtonStyle::Primary)
                    .on_click(cx.listener(move |this, _, window, cx| {
                        match kind {
                            "image_cta_pull" => this.runtime.dialog = RuntimeDialog::ImageActions,
                            "box_cta_run" => this.runtime.dialog = RuntimeDialog::Run,
                            "snapshot_cta" => this.runtime.dialog = RuntimeDialog::SnapshotActions,
                            "network_cta" => this.runtime.dialog = RuntimeDialog::NetworkActions,
                            "volume_cta" => this.runtime.dialog = RuntimeDialog::VolumeActions,
                            "pool_cta" => this.runtime.dialog = RuntimeDialog::PoolActions,
                            // A filtered empty state needs an escape hatch,
                            // not just "no matching rows" text.
                            "image_cta_clear" | "box_cta_clear" => {
                                this.runtime.query.clear();
                                this.runtime_filter
                                    .update(cx, |f, cx| f.set_text("", cx));
                            }
                            "compose_cta" => {
                                this.runtime.dialog = RuntimeDialog::ComposeActions;
                            }
                            "build_cta_back" => this.navigate(
                                Route::Runtime(RuntimePage::Builds),
                                window,
                                cx,
                            ),
                            "build_cta_go" => this.navigate(
                                Route::Runtime(RuntimePage::Builds),
                                window,
                                cx,
                            ),
                            _ => this.set_notice(NoticeLevel::Info, "请在上方表单填写参数", cx),
                        }
                        cx.notify();
                    })),
            )
            .into_any_element()
    }

    fn action_buttons(
        &mut self,
        theme: &Theme,
        _title: &'static str,
        fields: &[(&'static str, &'static str)],
        buttons: &[(&'static str, &'static str, &'static [&'static str], bool)],
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let field_rows: Vec<AnyElement> = fields
            .iter()
            .map(|(key, label)| self.form_field(theme, key, label))
            .collect();
        let mut row = div().flex().flex_wrap().gap(px(8.));
        for (label, id, parts, danger) in buttons {
            let template: Vec<&'static str> = parts.to_vec();
            let is_danger = *danger;
            let mut button = Button::new(*id, *label).style(if is_danger {
                ButtonStyle::Danger
            } else {
                ButtonStyle::Outlined
            });
            if let Some(icon) = action_icon(label) {
                button = button.icon(icon);
            }
            row = row.child(button.on_click(cx.listener(move |this, _, _, cx| {
                this.run_action_template(&template, cx)
            })));
        }
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .children(field_rows)
            .child(row)
            .into_any_element()
    }

    fn network_actions_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        self.action_buttons(
            theme,
            "网络操作",
            &[
                ("net_name", "网络名"),
                ("net_subnet", "子网"),
                ("net_driver", "驱动"),
                ("net_isolation", "隔离"),
                ("connect_box", "连接容器"),
            ],
            &[
                (
                    "创建网络",
                    "net-create",
                    &["network", "create", "--subnet", "@net_subnet", "--driver", "@net_driver", "--isolation", "@net_isolation", "@net_name"],
                    false,
                ),
                ("删除网络", "net-rm", &["network", "rm", "@net_name"], true),
                ("连接", "net-connect", &["network", "connect", "@net_name", "@connect_box"], false),
                ("断开", "net-disconnect", &["network", "disconnect", "@net_name", "@connect_box"], false),
            ],
            cx,
        )
    }

    fn volume_actions_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        self.action_buttons(
            theme,
            "卷操作",
            &[("vol_name", "卷名")],
            &[
                ("创建卷", "vol-create", &["volume", "create", "@vol_name"], false),
                ("删除卷", "vol-rm", &["volume", "rm", "@vol_name"], true),
            ],
            cx,
        )
    }

    fn snapshot_actions_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        self.action_buttons(
            theme,
            "快照操作",
            &[("snap_box", "来源容器"), ("snap_name", "快照名")],
            &[
                ("创建", "snap-create", &["snapshot", "create", "--name", "@snap_name", "@snap_box"], false),
                ("恢复", "snap-restore", &["snapshot", "restore", "--name", "@snap_box", "@snap_name"], true),
                ("删除", "snap-rm", &["snapshot", "rm", "@snap_name"], true),
                ("清理", "snap-prune", &["snapshot", "prune"], true),
            ],
            cx,
        )
    }

    fn pool_actions_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        self.action_buttons(
            theme,
            "预热池操作",
            &[
                ("pool_image", "镜像"),
                ("pool_size", "size"),
                ("pool_max", "max"),
                ("pool_ttl", "ttl"),
            ],
            &[
                (
                    "启动",
                    "pool-start",
                    &["pool", "start", "--image", "@pool_image", "--size", "@pool_size", "--max", "@pool_max", "--ttl", "@pool_ttl"],
                    false,
                ),
                ("停止", "pool-stop", &["pool", "stop"], true),
                ("校验配置", "pool-status", &["pool", "status", "--json"], false),
            ],
            cx,
        )
    }

    fn compose_actions_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        self.action_buttons(
            theme,
            "Compose 操作",
            &[],
            &[
                ("校验配置", "compose-config", &["compose", "config"], false),
                ("启动全部", "compose-up", &["compose", "up", "-d"], false),
                ("停止全部", "compose-down", &["compose", "down"], true),
            ],
            cx,
        )
    }

    fn log_toolbar(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        if self.runtime.detail_tab != DetailTab::Logs {
            return div().into_any_element();
        }
        let following = self.runtime.log_follow;
        let follow_label = if following { "停止跟随" } else { "跟随" };
        let follow_icon = if following { "square" } else { "radio" };
        div()
            .flex()
            .items_center()
            .gap(px(8.))
            .child(text("日志流 · 仅显示最近 120 行，超出部分已丢弃").text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
            .child(div().flex_1())
            .child(
                Button::new("log-follow", follow_label)
                    .icon(follow_icon)
                    .style(if following {
                        ButtonStyle::Primary
                    } else {
                        ButtonStyle::Outlined
                    })
                    .on_click(cx.listener(|this, _, _, cx| this.toggle_log_follow(cx))),
            )
            .child(
                Button::new("log-clear", "清空")
                    .icon("x")
                    .style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.runtime.log_lines.clear();
                        cx.notify();
                    })),
            )
            .into_any_element()
    }

    fn exec_panel(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let output = self.runtime.exec_output.clone();
        div()
            .flex()
            .flex_col()
            .gap(px(8.))
            .pt(px(6.))
            .child(section_title_with_icon(theme, "在容器内执行", None, "terminal"))
            .child(self.form_field(theme, "exec_cmd", "命令"))
            .child(
                div()
                    .flex()
                    .gap(px(8.))
                    .child(div().flex_1())
                    .child(
                        Button::new("exec-run", "执行")
                            .icon("terminal")
                            .style(ButtonStyle::Outlined)
                            .on_click(cx.listener(|this, _, _, cx| this.exec_in_box(cx))),
                    ),
            )
            .child(log_block(theme, &output, "无输出", CodeKind::Plain))
            .into_any_element()
    }

    fn box_extras_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        self.action_buttons(
            theme,
            "端口与资源",
            &[
                ("host_port", "宿主端口"),
                ("guest_port", "容器端口"),
                ("limit_memory", "内存上限"),
                ("limit_cpus", "CPU 上限"),
            ],
            &[
                (
                    "端口转发",
                    "box-port-forward",
                    &["port-forward", "--host-port", "@host_port", "--guest-port", "@guest_port", "@!box"],
                    false,
                ),
                (
                    "更新资源",
                    "box-update-limits",
                    &["container-update", "--memory", "@limit_memory", "--cpus", "@limit_cpus", "@!box"],
                    false,
                ),
            ],
            cx,
        )
    }

    /// Only real, persisted builds are shown. There is no demo/fixture mode.
    fn visible_builds(&self) -> Vec<kbox::BuildRecord> {
        self.runtime.build_history.records().to_vec()
    }

    /// The deep-linked / full-window build detail uses the same pane as the
    /// Builds page, so the two never drift apart.
    fn build_detail_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        // A deep link names the build by id; pick it so the shared pane shows
        // the right record instead of whatever the list last selected.
        let builds = self.visible_builds();
        // A deep-linked route is the single source of truth; only the Builds
        // page's own list uses selected_build. Rendering must not write it.
        let build = match &self.route {
            Route::RuntimeDetail(RuntimeDetail::Build(id)) => {
                builds.iter().find(|b| &b.id == id)
            }
            _ => self.runtime.selected_build.and_then(|i| builds.get(i)),
        }
        .cloned();
        let Some(build) = build else {
            return div()
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(kit::empty_state(theme, "hammer", "找不到这条构建记录"))
            .child(self.empty_cta(theme, "返回构建列表", "build_cta_back", cx))
            .into_any_element();
    };
        self.build_detail_pane(theme, &build, cx)
    }

    fn page_subtitle(&self, which: RuntimePage) -> String {
        let d = &self.runtime.data;
        match which {
            RuntimePage::Overview => {
                format!("{} 运行中 · {} 个镜像", d.running_boxes(), d.images.len())
            }
            RuntimePage::Boxes => format!("{} 个容器", d.boxes.len()),
            RuntimePage::Images => {
                // A filtered table shows fewer rows than the inventory total;
                // say so instead of leaving "2 个镜像" next to "本地镜像 0".
                let total = d.images.len();
                let query = self.runtime.query.trim();
                let shown = if query.is_empty() {
                    total
                } else {
                    d.images
                        .iter()
                        .filter(|r| {
                            matches_query(query, &[&r.repository, &r.tag, &r.digest])
                        })
                        .count()
                };
                let count = if query.is_empty() {
                    format!("{} 个镜像", total)
                } else {
                    format!("显示 {}/{} 个镜像", shown, total)
                };
                format!(
                    "{} · {}",
                    count,
                    crate::runtime::human_bytes(
                        d.images
                            .iter()
                            .map(|i| crate::runtime::parse_size(&i.size))
                            .sum()
                    )
                )
            }
            RuntimePage::Network => format!("{} 个网络", d.networks.len()),
            RuntimePage::Volume => format!("{} 个卷", d.volumes.len()),
            RuntimePage::Snapshots => format!("{} 个快照", d.snapshots.len()),
            RuntimePage::Pool => format!("{} 个预热池", d.pool.len()),
            RuntimePage::Compose => format!("{} 个项目", d.compose.len()),
            RuntimePage::Builds => format!("{} 次构建", self.runtime.builds.len()),
            RuntimePage::Activity => format!("{} 个采样", self.runtime.samples.len()),
            RuntimePage::Events => format!("{} 条事件", self.runtime.events.len()),
            RuntimePage::System => format!("{} {}", crate::runtime::BACKEND_LABEL, d.version),
            RuntimePage::Commands => {
                let groups = Self::runtime_command_groups();
                format!(
                    "{} 条命令 · kbox",
                    groups.iter().map(|(_, c)| c.len()).sum::<usize>()
                )
            }
        }
    }

    /// A small pointer from the Images page to the standalone Builds page.
    /// The full master/detail view lives there; this card only shows where the
    /// builds started from 镜像 went.
    fn builds_teaser_card(&self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let builds = self.visible_builds();
        let mut body = card(theme).p(px(14.)).flex().flex_col().gap(px(8.)).child(
            div()
                .flex()
                .items_center()
                .gap(px(8.))
                .child(
                    section_title_with_icon(theme, "最近构建", Some(builds.len()), "hammer").flex_1(),
                )
                .child(
                    Button::new("images-builds-link", "查看全部")
                        .icon("arrow-right")
                        .style(ButtonStyle::Ghost)
                        .on_click(cx.listener(|this, _, window, cx| {
                            this.navigate(Route::Runtime(RuntimePage::Builds), window, cx)
                        })),
                ),
        );
        match builds.last() {
            None => {
                body = body.child(
                    text("在上方点「构建」发起一次 kbox build")
                        .text_size(px(arc::TEXT_XS))
                        .text_color(theme.text_placeholder),
                );
                // This card is built from `&self`, so it cannot call the
                // `&mut self` empty_cta helper; a plain Button is enough.
                body = body.child(
                    div()
                        .flex()
                        .justify_center()
                        .pt(px(8.))
                        .child(
                            Button::new("cta-build_cta_go", "去构建")
                                .icon("arrow-right")
                                .style(ButtonStyle::Ghost)
                                .on_click(cx.listener(|this, _, window, cx| {
                                    this.navigate(
                                        Route::Runtime(RuntimePage::Builds),
                                        window,
                                        cx,
                                    )
                                })),
                        ),
                );
            }
            Some(build) => {
                let id = build.id.clone();
                body = body.child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(8.))
                        .child(kit::dot(
                            if build.is_ok() {
                                theme.success
                            } else {
                                theme.error
                            },
                            7.,
                        ))
                        .child(
                            div().flex_1().min_w(px(0.)).child(
                                text(SharedString::from(kit::clip(&build.name, 42)))
                                    .text_size(px(arc::TEXT_SM))
                                    .text_color(theme.text),
                            ),
                        )
                        .child(
                            text(SharedString::from(format!(
                                "{} · {}",
                                build.duration(),
                                build.age()
                            )))
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_muted),
                        )
                        .child(
                            Button::new("images-latest-build", "详情")
                                .icon("info")
                                .style(ButtonStyle::Ghost)
                                .on_click(cx.listener(move |this, _, _, cx| {
                                    this.show(
                                        Route::RuntimeDetail(RuntimeDetail::Build(id.clone())),
                                        cx,
                                    );
                                    cx.notify();
                                })),
                        ),
                );
            }
        }
        body.into_any_element()
    }

    /// OrbStack-style build history: a scrollable list on the left and the
    /// selected build's steps on the right, in one fixed-height two-pane view.
    /// kbox has no build-history query, so the list is exactly the builds
    /// started from this app and persisted by `BuildHistory`.
    fn builds_page(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let builds = self.visible_builds();
        // Open on the newest build so the detail pane is never blank.
        // `then_some` evaluates eagerly, so `len() - 1` panicked on an empty
        // history in debug builds. `checked_sub` is lazy-safe and returns None.
        let selected = self
            .runtime
            .selected_build
            .or_else(|| builds.len().checked_sub(1));
        let needle = self.runtime.query.trim().to_lowercase();
        let visible: Vec<(usize, &kbox::BuildRecord)> = builds
            .iter()
            .enumerate()
            .rev()
            .filter(|(_, b)| {
                needle.is_empty()
                    || [&b.name, &b.tag, &b.context, &b.status]
                        .iter()
                        .any(|s| s.to_lowercase().contains(&needle))
            })
            .collect();

        let header = div()
            .flex()
            .items_center()
            .gap(px(8.))
            .child(section_title_with_icon(theme, "构建历史", Some(visible.len()), "hammer").flex_1());

        let list = card(theme)
            .w(px(300.))
            .flex_none()
            .h_full()
            .p(px(10.))
            .flex()
            .flex_col()
            .gap(px(2.))
            .child(header);

        let list = if visible.is_empty() {
            let mut body = div()
                .flex_1()
                .min_h(px(0.))
                .flex()
                .flex_col()
                .gap(px(8.))
                .child(kit::empty_state(
                    theme,
                    "hammer",
                    if builds.is_empty() {
                        "暂无构建记录"
                    } else {
                        "没有匹配的构建"
                    },
                ));
            if builds.is_empty() {
                body = body
                    .child(
                        text("在镜像页点「构建」发起一次 kbox build，或直接运行：")
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_placeholder),
                    )
                    .child(code_line(
                        theme,
                        "kbox build -t my-app:latest .",
                        CodeKind::Command,
                    ))
                    .child(
                        Button::new("build-copy-command", "复制命令")
                            .icon("copy")
                            .style(ButtonStyle::Outlined)
                            .on_click(cx.listener(|_, _, _, cx| {
                                cx.write_to_clipboard(gpui::ClipboardItem::new_string(
                                    "kbox build -t my-app:latest .".to_string(),
                                ));
                                crate::ui::toast::toast(cx, "已复制构建命令");
                            })),
                    );
            }
            list.child(body)
        } else {
            let rows: Vec<AnyElement> = visible
                .into_iter()
                .map(|(index, build)| {
                    let is_selected = selected == Some(index);
                    let target = index;
                    div()
                        .id(SharedString::from(format!("build-row-{index}")))
                        .flex()
                        .items_center()
                        .gap(px(8.))
                        .py(px(5.))
                        .px(px(8.))
                        .rounded(kit::corner(6.))
                        .cursor_pointer()
                        .border_b_1()
                        .border_color(theme.border_variant)
                        .when(is_selected, |d| d.bg(theme.accent.opacity(0.12)))
                        .when(!is_selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
                        .child(kit::dot(
                            if build.is_ok() {
                                theme.success
                            } else {
                                theme.error
                            },
                            7.,
                        ))
                        .child(
                            div()
                                .flex_1()
                                .min_w(px(0.))
                                .flex()
                                .flex_col()
                                .gap(px(1.))
                                // GPUI's truncate() on a nested flex child
                                // collapses long labels to a bare ellipsis.
                                // Cap by display width before rendering.
                                .child(
                                    text(SharedString::from(kit::clip(&build.name, 34)))
                                        .text_size(px(arc::TEXT_SM))
                                        .text_color(if is_selected {
                                            theme.text_accent
                                        } else {
                                            theme.text
                                        }),
                                )
                                .child(
                                    text(SharedString::from(format!(
                                        "{} · {} · {}",
                                        build.duration(),
                                        build.age(),
                                        kit::clip(&build.short_context(), 18),
                                    )))
                                    .text_size(px(arc::TEXT_XS))
                                    .text_color(theme.text_muted),
                                ),
                        )
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.runtime.selected_build = Some(target);
                            cx.notify();
                        }))
                        .into_any_element()
                })
                .collect();
            list.child(
                div()
                    .id("build-history-scroll")
                    .flex_1()
                    .min_h(px(0.))
                    .overflow_y_scroll()
                    .children(rows),
            )
        };

        let detail = match selected.and_then(|i| builds.get(i)) {
            Some(build) => self.build_detail_pane(theme, build, cx),
            None => card(theme)
                .flex_1()
                .h_full()
                .p(px(16.))
                .flex()
                .items_center()
                .justify_center()
                .child(kit::empty_state(
                    theme,
                    "hammer",
                    // no-cta: a prompt to pick a row, not a dead end.
                    "选择左侧的一条构建查看详情",
                ))
                .into_any_element(),
        };

        div()
            .flex()
            .gap(px(12.))
            .h(px(540.))
            .child(list.into_any_element())
            .child(detail)
            .into_any_element()
    }

    /// The right-hand pane: status, metadata, tabs and a step list. Shared
    /// by the Builds page and the deep-linked build detail sub-page.
    fn build_detail_pane(
        &mut self,
        theme: &Theme,
        build: &kbox::BuildRecord,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let tab = self.runtime.build_detail_tab;
        let expanded = self.runtime.build_steps_expanded;
        let ok = build.is_ok();
        let detail_id = build.id.clone();

        let meta_item = |icon_name: &'static str, value: String| {
            div()
                .flex()
                .items_center()
                .gap(px(4.))
                .child(kit::icon(icon_name, 12., theme.text_muted))
                .child(
                    text(SharedString::from(value))
                        .text_size(px(arc::TEXT_XS))
                        .text_color(theme.text_muted),
                )
                .into_any_element()
        };
        // Two short rows instead of one wrapping run of mixed long values.
        // Every value is capped by display width so a long image tag cannot
        // push the rest of the metadata onto an arbitrary second line.
        let mut meta = div().flex().flex_col().gap(px(5.)).child(
            div()
                .flex()
                .flex_wrap()
                .gap(px(12.))
                .items_center()
                .child(meta_item("clock", build.duration()))
                .child(meta_item("info", build.at.clone()))
                .child(meta_item(
                    "layers",
                    format!("{} 步骤 · {} 缓存", build.steps.len(), build.cached_steps()),
                )),
        );
        let mut refs = div().flex().flex_wrap().gap(px(12.)).items_center();
        if !build.tag.is_empty() {
            refs = refs.child(meta_item("box", kit::clip(&build.tag, 40)));
        }
        if !build.context.is_empty() {
            refs = refs.child(meta_item("folder", kit::clip(&build.context, 36)));
        }
        if !build.digest.is_empty() {
            refs = refs.child(
                text(SharedString::from(format!("@{}", build.digest)))
                    .font_family(arc::mono())
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_placeholder),
            );
        }
        meta = meta.child(refs);

        let internal_steps = build.steps.iter().filter(|s| s.internal).count();
        let mut tabs = div().flex().items_center().gap(px(6.));
        for (kind, label) in BuildDetailTab::ALL {
            let k = *kind;
            let id = match k {
                BuildDetailTab::AllSteps => "build-tab-all",
                BuildDetailTab::InternalSteps => "build-tab-internal",
                BuildDetailTab::RawOutput => "build-tab-raw",
            };
            // OrbStack puts the step count on the tab itself.
            let label = match k {
                BuildDetailTab::AllSteps => format!("{label} ({})", build.steps.len()),
                BuildDetailTab::InternalSteps => format!("{label} ({internal_steps})"),
                BuildDetailTab::RawOutput => (*label).to_string(),
            };
            tabs = tabs.child(
                Button::new(id, label)
                    .icon(match k {
                        BuildDetailTab::AllSteps => "list",
                        BuildDetailTab::InternalSteps => "layers",
                        BuildDetailTab::RawOutput => "scroll-text",
                    })
                    .style(if k == tab {
                        ButtonStyle::Primary
                    } else {
                        ButtonStyle::Ghost
                    })
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.runtime.build_detail_tab = k;
                        cx.notify();
                    }))
                    .into_any_element(),
            );
        }
        tabs = tabs.child(div().flex_1()).child(
            Button::new(
                "build-expand-all",
                if expanded { "收起" } else { "展开全部" },
            )
            .icon("chevron-down")
            .style(ButtonStyle::Ghost)
            .on_click(cx.listener(|this, _, _, cx| {
                this.runtime.build_steps_expanded = !this.runtime.build_steps_expanded;
                cx.notify();
            }))
            .into_any_element(),
        );

        let body: AnyElement = match tab {
            BuildDetailTab::RawOutput => log_block(theme, &build.log, "无输出", CodeKind::Log),
            _ => {
                let steps: Vec<&kbox::BuildStep> = build
                    .steps
                    .iter()
                    .filter(|s| tab == BuildDetailTab::AllSteps || s.internal)
                    .collect();
                if steps.is_empty() {
                    div()
                        .flex()
                        .flex_col()
                        .gap(px(8.))
                        .child(kit::empty_state(
                            theme,
                            "scroll-text",
                            if build.steps.is_empty() {
                                // no-cta: the tab strip above already offers raw output.
                                "此构建没有可解析的步骤，请查看原始输出"
                            } else {
                                "没有内部步骤"
                            },
                        ))
                        .child(
                            Button::new("build-show-raw", "查看原始输出")
                                .icon("code")
                                .style(ButtonStyle::Outlined)
                                .on_click(cx.listener(|this, _, _, cx| {
                                    this.runtime.build_detail_tab = BuildDetailTab::RawOutput;
                                    cx.notify();
                                }))
                                .into_any_element(),
                        )
                        .into_any_element()
                } else {
                    let rows: Vec<AnyElement> = steps
                        .into_iter()
                        .map(|step| {
                            // A blank stage (e.g. "exporting to image") gets no
                            // bracketed number: mixing [3/4] and [7] reads like
                            // two different numbering schemes.
                            let label = if step.label.is_empty() {
                                String::new()
                            } else {
                                format!("[{}]", step.label)
                            };
                            let is_export = step.command.to_lowercase().contains("exporting");
                            // Truncate before rendering: GPUI's truncate() on a
                            // nested text child collapses to a bare ellipsis.
                            // This also makes 展开全部 actually reveal something.
                            let command = if expanded {
                                step.command.clone()
                            } else {
                                kit::clip(&step.command, 66)
                            };
                            // A cached step has no duration: showing both
                            // "cached" and "—" is just noise.
                            let duration = if step.duration.is_empty() {
                                if step.cached {
                                    String::new()
                                } else {
                                    "—".to_string()
                                }
                            } else {
                                step.duration.clone()
                            };
                            let line = div()
                                .flex()
                                .items_center()
                                .gap(px(8.))
                                .py(px(6.))
                                .border_b_1()
                                .border_color(theme.border_variant)
                                .child(
                                    div().flex_none().w(px(10.)).child(kit::dot(
                                        if step.failed {
                                            theme.error
                                        } else {
                                            theme.success
                                        },
                                        6.,
                                    )),
                                )
                                .child(
                                    // Wide enough for [internal] to stay on one
                                    // line instead of breaking into [inter nal].
                                    div().flex_none().w(px(76.)).child(
                                        text(SharedString::from(label))
                                            .font_family(arc::mono())
                                            .text_size(px(arc::TEXT_XS))
                                            .text_color(theme.text_placeholder),
                                    ),
                                )
                                .child(
                                    div()
                                        .flex_1()
                                        .min_w(px(0.))
                                        .child(
                                            text(SharedString::from(command))
                                                .font_family(arc::mono())
                                                .text_size(px(arc::TEXT_XS))
                                                .text_color(theme.text),
                                        ),
                                )
                                .when(step.cached, |d| {
                                    d.child(
                                        text("cached")
                                            .text_size(px(arc::TEXT_XS))
                                            .text_color(theme.text_placeholder),
                                    )
                                })
                                .child(
                                    div().flex_none().w(px(52.)).flex().justify_end().child(
                                        text(SharedString::from(duration))
                                            .text_size(px(arc::TEXT_XS))
                                            .text_color(theme.text_muted),
                                    ),
                                );
                            if is_export {
                                div()
                                    .flex()
                                    .flex_col()
                                    .child(line)
                                    .child(
                                        div()
                                            .ml(px(102.))
                                            .mt(px(2.))
                                            .mb(px(4.))
                                            .w(px(120.))
                                            .h(px(4.))
                                            .rounded_full()
                                            .bg(theme.border_variant)
                                            // A track + fill reads as a progress
                                            // bar; a bare solid line reads as an
                                            // underline.
                                            .child(
                                                div()
                                                    .w(px(104.))
                                                    .h(px(4.))
                                                    .rounded_full()
                                                    .bg(theme.accent),
                                            ),
                                    )
                                    .into_any_element()
                            } else {
                                line.into_any_element()
                            }
                        })
                        .collect();
                    div().flex().flex_col().children(rows).into_any_element()
                }
            }
        };

        card(theme)
            .flex_1()
            .min_w(px(0.))
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(10.))
            .child(
                div()
                    .flex()
                    .items_start()
                    .gap(px(10.))
                    .child(
                        div()
                            .flex_1()
                            .min_w(px(0.))
                            .flex()
                            .flex_col()
                            .gap(px(2.))
                            // A short repository name is the title; the full
                            // build root is secondary context, never a
                            // two-line 100-character headline.
                            .child(
                                text(SharedString::from(kit::clip(
                                    &build.display_name(),
                                    46,
                                )))
                                .text_size(px(arc::TEXT_BASE))
                                .font_weight(FontWeight::MEDIUM)
                                .text_color(theme.text),
                            )
                            .child(
                                text(SharedString::from(kit::clip(&build.name, 88)))
                                    .text_size(px(arc::TEXT_XS))
                                    .text_color(theme.text_placeholder),
                            ),
                    )
                    .child(kit::pill(
                        if ok { "已完成" } else { "失败" },
                        if ok { theme.success } else { theme.error },
                    ))
                    .child(
                        Button::new("build-open-detail", "全窗口详情")
                            .icon("maximize")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(move |this, _, _, cx| {
                                this.show(
                                    Route::RuntimeDetail(RuntimeDetail::Build(detail_id.clone())),
                                    cx,
                                );
                                cx.notify();
                            }))
                            .into_any_element(),
                    ),
            )
            .child(meta)
            .child(
                // A command is a bounded code block, not coloured text floating
                // on the card: give it a surface so wrapped lines stay grouped.
                div()
                    .w_full()
                    .min_w(px(0.))
                    .p(px(8.))
                    .rounded(kit::corner(6.))
                    .border_1()
                    .border_color(theme.border_variant)
                    .bg(theme.element)
                    .child(code_line(
                        theme,
                        &kbox::display_command(&build.argv),
                        CodeKind::Command,
                    )),
            )
            .child(tabs)
            .child(body)
            .into_any_element()
    }

    /// Activity Monitor: CPU / memory / network / disk sampled every core tick,
    /// with time-series sparklines like OrbStack's bottom strip.
    fn activity_page(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let query = self.runtime.query.clone();
        let rows: Vec<_> = kbox::parse_stats(&self.runtime.data.stats)
            .into_iter()
            .filter(|r| matches_query(&query, &[&r.name, &r.cpu, &r.memory]))
            .collect();
        let latest = self.runtime.samples.back().copied().unwrap_or_default();
        let metrics = div()
            .grid()
            .grid_cols(4)
            .gap(px(12.))
            .child(metric(&theme, "CPU", format!("{:.1} %", latest.cpu), "全部容器"))
            .child(metric(&theme, "内存", format!("{:.0} MB", latest.memory), "常驻"))
            .child(metric(&theme, "网络", format!("{:.1} KB/s", latest.network), "吞吐"))
            .child(metric(&theme, "磁盘", format!("{:.1} KB/s", latest.disk), "IO"));
        let mut table = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(section_title_with_icon(theme, "进程", Some(rows.len()), "cpu"));
        if rows.is_empty() {
            table = table
                .child(kit::empty_state(theme, "cpu", "暂无活动容器"))
                .child(self.empty_cta(theme, "运行容器", "box_cta_run", cx));
        } else {
            let lines: Vec<AnyElement> = rows
                .iter()
                .map(|stat_row| {
                    row(
                        theme,
                        stat_row.name.clone(),
                        format!("{} %   {}", stat_row.cpu, stat_row.memory),
                    )
                })
                .collect();
            table = table.children(lines);
        }
        let history: Vec<kbox::ResourceSample> = self.runtime.samples.iter().copied().collect();
        let series: [(&'static str, String, Hsla, Vec<f32>); 4] = [
            (
                "CPU",
                format!("{:.1} %", latest.cpu),
                theme.error,
                history.iter().map(|v| v.cpu).collect(),
            ),
            (
                "内存",
                format!("{:.0} MB", latest.memory),
                theme.accent,
                history.iter().map(|v| v.memory).collect(),
            ),
            (
                "网络",
                format!("{:.1} KB/s", latest.network),
                theme.success,
                history.iter().map(|v| v.network).collect(),
            ),
            (
                "磁盘",
                format!("{:.1} KB/s", latest.disk),
                theme.warning,
                history.iter().map(|v| v.disk).collect(),
            ),
        ];
        let charts: Vec<AnyElement> = series
            .iter()
            .map(|(label, value, color, points)| {
                div()
                    .w(px(150.))
                    .flex()
                    .flex_col()
                    .gap(px(6.))
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .justify_between()
                            .child(text(*label).text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
                            .child(
                                text(SharedString::from(value.clone()))
                                    .text_size(px(arc::TEXT_XS))
                                    .text_color(theme.text),
                            ),
                    )
                    .child(sparkline(points.clone(), *color, theme.text_muted, 150., 46.))
                    .into_any_element()
            })
            .collect();
        div()
            .flex()
            .flex_col()
            .gap(px(12.))
            .child(metrics)
            .child(table)
            .child(
                card(theme)
                    .p(px(14.))
                    .flex()
                    .flex_col()
                    .gap(px(8.))
                    .child(
                        div()
                            .flex()
                            .justify_between()
                            .children(charts),
                    )
                    .child(
                        text("最近 64 次采样 · 每个核心刷新周期一个点")
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_placeholder),
                    ),
            )
            .into_any_element()
    }

    fn record_build(&mut self, argv: &[String], ok: bool, duration_ms: u64, output: &str) {
        let (tag, context) = kbox::build_target(argv);
        let name = if tag.is_empty() {
            "build".to_string()
        } else {
            tag.clone()
        };
        let log: String = output.chars().take(16_000).collect();
        let steps = kbox::parse_build_steps(&log);
        let now = chrono::Local::now();
        let record = kbox::BuildRecord {
            id: format!("build-{}", self.runtime.build_history.records().len() + 1),
            name,
            status: if ok { "completed".into() } else { "failed".into() },
            duration_ms,
            at: now.format("%Y-%m-%d %H:%M:%S").to_string(),
            started_at: now.timestamp(),
            argv: argv.to_vec(),
            log,
            steps,
            tag,
            context,
            digest: kbox::build_digest(output),
        };
        if let Err(e) = self.runtime.build_history.append(record) {
            self.runtime.notice = Some(RuntimeNotice {
                level: NoticeLevel::Error,
                text: format!("构建历史写入失败：{e:#}"),
            });
        }
        self.runtime.builds = self.runtime.build_history.records().to_vec();
        // Keep the newest build selected so the detail pane is never blank.
        self.runtime.selected_build = self.runtime.builds.len().checked_sub(1);
    }

    fn runtime_settings_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let field = |label: &'static str, input: gpui::Entity<super::input::TextInput>| {
            div()
                .flex()
                .items_center()
                .gap(px(10.))
                .child(
                    text(label)
                        .w(px(120.))
                        .flex_none()
                        .text_size(px(arc::TEXT_XS))
                        .text_color(theme.text_muted),
                )
                .child(div().flex_1().min_w(px(0.)).child(input.clone()))
                .into_any_element()
        };
        let enabled = self.runtime.events_enabled;
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .child(field("CLI 路径", self.runtime_cli_input.clone()))
            .child(field("镜像源", self.runtime_registry_input.clone()))
            .child(field("核心刷新（秒）", self.runtime_core_input.clone()))
            .child(field("清单刷新（秒）", self.runtime_full_input.clone()))
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(10.))
                    .child(
                        text("事件订阅")
                            .w(px(120.))
                            .flex_none()
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_muted),
                    )
                    .child(
                        kit::switch(
                            theme,
                            enabled,
                            if enabled { "已开启" } else { "已关闭" },
                        )
                        .id("runtime-toggle-events")
                        .on_click(cx.listener(|this, _, _, cx| {
                            this.runtime.events_enabled = !this.runtime.events_enabled;
                            // Persist immediately: the event loop reads the
                            // on-disk setting, so a toggle must not wait for
                            // the "save" button to take effect.
                            let mut settings = kbox::settings();
                            settings.events_enabled = this.runtime.events_enabled;
                            kbox::save_settings(settings);
                            let message = if this.runtime.events_enabled {
                                "事件订阅已开启"
                            } else {
                                "事件订阅已暂停，列表仍显示此前收到的事件"
                            };
                            this.set_notice(NoticeLevel::Info, message, cx);
                        }))
                        .into_any_element(),
                    ),
            )
            .child(
                div()
                    .flex()
                    .gap(px(8.))
                    .child(div().flex_1())
                    .child(
                        Button::new("runtime-reset-settings", "恢复默认")
                            .icon("rotate-ccw")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, _, cx| {
                                kbox::reset_settings();
                                let defaults = kbox::settings();
                                this.runtime_cli_input.update(cx, |f, cx| {
                                    f.set_text(defaults.cli_path.clone(), cx)
                                });
                                this.runtime_core_input.update(cx, |f, cx| {
                                    f.set_text(defaults.core_secs.to_string(), cx)
                                });
                                this.runtime_full_input.update(cx, |f, cx| {
                                    f.set_text(defaults.full_secs.to_string(), cx)
                                });
                                this.runtime_registry_input.update(cx, |f, cx| {
                                    f.set_text(defaults.registry.clone(), cx)
                                });
                                this.runtime.events_enabled = defaults.events_enabled;
                                this.set_notice(NoticeLevel::Success, "已恢复默认设置", cx);
                            })),
                    )
                    .child(
                        Button::new("runtime-save-settings", "保存")
                            .icon("check")
                            .style(ButtonStyle::Primary)
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.runtime_save_settings(cx)
                            })),
                    ),
            )
            .into_any_element()
    }

    fn runtime_save_settings(&mut self, cx: &mut Context<Self>) {
        let cli_path = self.runtime_cli_input.read(cx).text().trim().to_string();
        let registry = self.runtime_registry_input.read(cx).text().trim().to_string();
        let core_secs = self
            .runtime_core_input
            .read(cx)
            .text()
            .trim()
            .parse::<u64>()
            .unwrap_or(3)
            .clamp(1, 300);
        let full_secs = self
            .runtime_full_input
            .read(cx)
            .text()
            .trim()
            .parse::<u64>()
            .unwrap_or(30)
            .clamp(core_secs, 600);
        kbox::save_settings(kbox::RuntimeSettings {
            cli_path,
            core_secs,
            full_secs,
            events_enabled: self.runtime.events_enabled,
            registry,
        });
        self.set_notice(NoticeLevel::Success, "设置已保存", cx);
    }

    fn runtime_confirm_card(
        &mut self,
        theme: &Theme,
        argv: &[String],
        _cx: &mut Context<Self>,
    ) -> AnyElement {
        let command = kbox::display_command(argv);
        let dangerous = kbox::needs_confirm(argv);
        let verb = Self::confirm_verb(argv);
        let targets = Self::confirm_targets(argv);
        let mut body = div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .when(dangerous, |d| d.bg(theme.error.opacity(0.05)))
            .child(code_line(theme, &command, CodeKind::Command));
        if targets.is_empty() {
            body = body.child(
                text(format!("将{verb}所有匹配的资源，范围不限于当前列表"))
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.error),
            );
        } else {
            let preview = targets.iter().take(5).cloned().collect::<Vec<_>>().join("、");
            let more = if targets.len() > 5 { " …" } else { "" };
            body = body.child(
                text(format!("即将{verb} {} 项：{preview}{more}", targets.len()))
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text),
            );
        }
        body = body.when(dangerous, |d| {
            d.child(
                text("此操作不可撤销")
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.error),
            )
        });
        body.into_any_element()
    }

    fn runtime_ops_card(&mut self, theme: &Theme) -> AnyElement {
        let ops = self.runtime.operations.clone();
        let rows: Vec<AnyElement> = ops
            .iter()
            .rev()
            .take(12)
            .map(|op| {
                div()
                    .flex()
                    .gap(px(10.))
                    .py(px(4.))
                    .border_b_1()
                    .border_color(theme.border_variant)
                    .child(
                        text(SharedString::from(op.at.clone()))
                            .font_family(arc::mono())
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_placeholder)
                            .flex_none(),
                    )
                    .child(
                        div()
                            .flex_1()
                            .gap(px(8.))
                            .overflow_hidden()
                            .child(code_line(theme, &op.command, CodeKind::Command))
                            .child(
                                text(SharedString::from(
                                    op.detail.chars().take(60).collect::<String>(),
                                ))
                                .font_family(arc::mono())
                                .text_size(px(arc::TEXT_XS))
                                .text_color(theme.text_muted)
                                .min_w(px(0.))
                                .truncate(),
                            ),
                    )
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(4.))
                            .flex_none()
                            .child(kit::icon(
                                if op.ok { "circle-check" } else { "circle-x" },
                                11.,
                                if op.ok { theme.success } else { theme.error },
                            ))
                            .child(
                                text(if op.ok { "exit 0" } else { "failed" })
                                    .font_family(arc::mono())
                                    .text_size(px(arc::TEXT_XS))
                                    .text_color(if op.ok { theme.success } else { theme.error }),
                            ),
                    )
                    .into_any_element()
            })
            .collect();
        let mut body = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(6.))
            .child(section_title_with_icon(theme, "操作日志", Some(ops.len()), "scroll-text"));
        if rows.is_empty() {
            // no-cta: an empty operation log is a normal fresh state.
            body = body.child(kit::empty_state(theme, "scroll-text", "暂无操作"));
        } else {
            body = body.children(rows);
        }
        body.into_any_element()
    }
}


#[cfg(test)]
mod runtime_feature_tests {
    use super::*;
    use serde_json::Value;
    use std::collections::{HashMap, HashSet};

    /// The same manifest drives gen-features.py, these tests and
    /// check-coverage.py. A new action in the UI is picked up automatically.
    const FEATURES: &str = include_str!("../../scripts/e2e/runtime-features.json");

    fn manifest() -> Vec<Value> {
        serde_json::from_str::<Value>(FEATURES)
            .expect("runtime-features.json parses")["features"]
            .as_array()
            .expect("features array")
            .clone()
    }

    fn form(entries: &[(&'static str, &str)]) -> HashMap<&'static str, String> {
        entries
            .iter()
            .map(|(key, value)| (*key, (*value).to_string()))
            .collect()
    }

    #[test]
    fn feature_run_form_all_fields() {
        let f = form(&[
            ("image", "alpine:latest"),
            ("name", "web"),
            ("command", "echo hello"),
            ("memory", "512"),
            ("cpus", "1.5"),
            ("user", "root"),
            ("workdir", "/app"),
            ("network", "bridge"),
            ("entrypoint", "/bin/sh"),
            ("platform", "linux/arm64"),
            ("hostname", "web"),
            ("volumes", "/data:/data,/logs:/logs"),
            ("ports", "8080:80,443:443"),
            ("env", "A=1,B=2"),
            ("labels", "app=web,tier=dev"),
        ]);
        let flags: HashSet<&'static str> = ["-d", "-i"].iter().copied().collect();
        let argv = Root::compose_run_argv(&f, &flags, "g", "");
        assert_eq!(argv[0], "run");
        for needle in [
            "-d", "-i", "--name", "web", "--memory", "512g", "--cpus", "1.5", "-u",
            "root", "-w", "/app", "--network", "bridge", "--entrypoint", "/bin/sh",
            "--platform", "linux/arm64", "--hostname", "web", "-v", "/data:/data",
            "-p", "8080:80", "-e", "A=1", "--label", "app=web", "alpine:latest",
            "--", "echo", "hello",
        ] {
            assert!(argv.contains(&needle.to_string()), "missing {needle} in {argv:?}");
        }
        let all = manifest();
        let fields: Vec<&str> = all
            .iter()
            .filter(|f| f["category"] == "run_field")
            .filter_map(|f| f["label"].as_str())
            .collect();
        assert_eq!(fields.len(), 16, "run-field manifest changed");
    }

    #[test]
    fn feature_run_form_flags_units_and_exclusions() {
        let f = form(&[("image", "alpine"), ("memory", "256"), ("restart", "always")]);
        let rm: HashSet<&'static str> = ["--rm"].iter().copied().collect();
        let argv = Root::compose_run_argv(&f, &rm, "m", "");
        assert!(argv.contains(&"--rm".to_string()));
        assert!(argv.contains(&"256m".to_string()));
        assert!(!argv.contains(&"--restart".to_string()), "--rm excludes --restart");
        let no_rm: HashSet<&'static str> = HashSet::new();
        let argv = Root::compose_run_argv(&f, &no_rm, "g", "");
        assert!(argv.contains(&"always".to_string()));
        assert!(argv.contains(&"256g".to_string()));
    }

    #[test]
    fn feature_run_form_default_image_and_registry() {
        let empty: HashMap<&'static str, String> = HashMap::new();
        let flags: HashSet<&'static str> = HashSet::new();
        let argv = Root::compose_run_argv(&empty, &flags, "g", "mirror.example/");
        assert_eq!(
            argv.last().map(String::as_str),
            Some("mirror.example/alpine:latest")
        );
        assert!(!argv.iter().any(|a| a.starts_with("--")), "no optional flags");
    }

    #[test]
    fn feature_action_templates_all() {
        let actions: Vec<Value> = manifest()
            .into_iter()
            .filter(|f| f["category"] == "action")
            .collect();
        assert!(actions.len() >= 25, "action manifest shrank: {}", actions.len());
        for action in actions {
            let id = action["id"].as_str().unwrap();
            let parts: Vec<&str> = action["template"]
                .as_array()
                .expect("template")
                .iter()
                .map(|v| v.as_str().unwrap())
                .collect();
            let mut f: HashMap<&'static str, String> = HashMap::new();
            for part in &parts {
                if let Some(key) = part.strip_prefix('@') {
                    // Leak is fine in a test: keys are &'static str in the UI too.
                    let key: &'static str = Box::leak(key.to_string().into_boxed_str());
                    f.insert(key, "sample".to_string());
                }
            }
            let argv = Root::expand_action_argv(&parts, &f, Some("box-1"), "")
                .unwrap_or_else(|e| panic!("{id} did not expand: {e}"));
            assert_eq!(argv[0], parts[0], "{id} root verb");
            assert!(
                kbox::validate_action_argv(&argv).is_ok(),
                "{id} produced an invalid argv: {argv:?}"
            );
            assert!(action_icon(action["label"].as_str().unwrap()).is_some(), "{id} has no icon");
        }
    }

    #[test]
    fn feature_action_template_empty_field_aborts() {
        let parts = ["pull", "@pull_image"];
        let empty: HashMap<&'static str, String> = HashMap::new();
        assert!(Root::expand_action_argv(&parts, &empty, None, "").is_err());
        let filled = form(&[("pull_image", " alpine:latest ")]);
        let argv = Root::expand_action_argv(&parts, &filled, None, "reg/").unwrap();
        assert_eq!(argv, vec!["pull", "reg/alpine:latest"]);
        assert_eq!(
            Root::expand_action_argv(&["inspect", "@!box"], &empty, Some("web"), "").unwrap(),
            vec!["inspect", "web"]
        );
        assert!(Root::expand_action_argv(&["inspect", "@!box"], &empty, None, "").is_err());
    }

    #[test]
    fn feature_action_validation_allowlist() {
        let all = manifest();
        let verbs: Vec<&str> = all
            .iter()
            .filter(|f| f["category"] == "verb")
            .filter_map(|f| f["label"].as_str())
            .collect();
        assert_eq!(verbs.len(), 52, "ALLOWED_ROOTS changed");
        for verb in verbs {
            let argv = vec![verb.to_string(), "target".to_string()];
            assert!(kbox::validate_action_argv(&argv).is_ok(), "{verb} rejected");
        }
    }

    #[test]
    fn feature_action_validation_rejects_unsafe() {
        let empty: Vec<String> = Vec::new();
        assert!(kbox::validate_action_argv(&empty).is_err());
        assert!(kbox::validate_action_argv(&["sudo".into(), "rm".into()]).is_err());
        for bad in ["a;rm", "a|b", "a&b", "a`b", "a$b", "a\nb"] {
            assert!(kbox::validate_action_argv(&["rm".into(), bad.into()]).is_err(), "{bad}");
        }
        assert!(kbox::validate_action_argv(&["ps".into(), "-a".into()]).is_ok());
    }

    #[test]
    fn feature_action_needs_confirm() {
        for dangerous in [
            vec!["rm", "web"], vec!["kill", "web"], vec!["rmi", "img"],
            vec!["prune"], vec!["system-prune"], vec!["image-prune"],
            vec!["update", "3.4.3"], vec!["network", "rm", "net"],
            vec!["volume", "rm", "vol"], vec!["snapshot", "restore", "--name", "s"],
            vec!["compose", "down"], vec!["pool", "stop"],
        ] {
            let argv: Vec<String> = dangerous.iter().map(|s| s.to_string()).collect();
            assert!(kbox::needs_confirm(&argv), "{argv:?} must ask first");
        }
        for safe in [
            vec!["ps", "-a"], vec!["images"], vec!["logs", "web"],
            vec!["network", "ls"], vec!["volume", "create", "v"],
        ] {
            let argv: Vec<String> = safe.iter().map(|s| s.to_string()).collect();
            assert!(!kbox::needs_confirm(&argv), "{argv:?} should not ask");
        }
    }

    #[test]
    fn feature_command_search_filter() {
        let all = Root::filter_command_groups("");
        assert_eq!(all.len(), 3);
        assert_eq!(all.iter().map(|(_, c)| c.len()).sum::<usize>(), 14);
        let hits = Root::filter_command_groups("build");
        assert_eq!(hits.iter().map(|(_, c)| c.len()).sum::<usize>(), 1);
        assert!(hits[0].1[0].0.contains("kbox build"));
        assert!(Root::filter_command_groups("zzz-no-such").is_empty());
        assert_eq!(
            Root::filter_command_groups("KSTUDIO")
                .iter()
                .map(|(_, c)| c.len())
                .sum::<usize>(),
            3
        );
    }
}

#[cfg(test)]
mod runtime_ux_tests {
    use super::*;

    #[test]
    fn missing_action_field_names_the_field() {
        let empty: HashMap<&'static str, String> = HashMap::new();
        let err = Root::expand_action_argv(&["pull", "@pull_image"], &empty, None, "")
            .unwrap_err();
        assert_eq!(err, "pull_image");
    }

    #[test]
    fn confirm_lists_every_batch_target() {
        let argv = vec!["rm".into(), "-f".into(), "web".into(), "api".into(), "db".into()];
        assert_eq!(Root::confirm_targets(&argv), vec!["web", "api", "db"]);
        assert_eq!(Root::confirm_verb(&argv), "删除");
    }

    #[test]
    fn confirm_prune_has_no_invented_targets() {
        let argv = vec!["prune".into()];
        assert!(Root::confirm_targets(&argv).is_empty());
        assert_eq!(Root::confirm_verb(&argv), "清理");
    }

    #[test]
    fn confirm_skips_flag_values() {
        let argv = vec![
            "snapshot".into(), "restore".into(), "--name".into(), "s1".into(), "web".into(),
        ];
        assert_eq!(Root::confirm_targets(&argv), vec!["web"]);
    }
}
