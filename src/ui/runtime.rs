//! Runtime: the kbox-backed ActivityBar container.
//!
//! One rail icon switches the sidebar to the runtime menu; the page area keeps
//! using the same Route dispatch as the rest of the app. All data is a read-only
//! projection of `kbox` CLI output; commands go back through a narrow channel.
//!
//! Fast state (boxes / pool / stats) is polled every 3s, the slow inventory
//! every 30s, and runtime events arrive over a long-lived `kbox events --json`
//! subscription. Each CLI call fails independently.

use std::collections::{HashMap, HashSet, VecDeque};
use std::process::Stdio;
use std::time::Duration;

use gpui::{
    AnyElement, Context, FontWeight, Hsla, PathBuilder, SharedString, Task, Window, canvas, div,
    point, prelude::*, px,
};
use tokio::io::{AsyncBufReadExt, BufReader};

use super::arc;
use super::kit::{self, Button, ButtonStyle, card, section_title};
use super::overview::page;
use super::root::{Root, Route};
use super::theme::{ActiveTheme, Theme};
use crate::ops::kbox::{self, RuntimeData, RuntimePatch};

/// Which navigation list the sidebar shows.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum RailContainer {
    #[default]
    Main,
    Runtime,
}

/// The nine pages of the runtime container.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum RuntimePage {
    #[default]
    Overview,
    Boxes,
    Compose,
    Pool,
    Images,
    Snapshots,
    NetworkVol,
    Builds,
    Activity,
    Events,
    System,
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
        RuntimePage::Compose,
        RuntimePage::Pool,
        RuntimePage::Images,
        RuntimePage::Snapshots,
        RuntimePage::NetworkVol,
        RuntimePage::Builds,
        RuntimePage::Activity,
        RuntimePage::Events,
        RuntimePage::System,
    ];

    pub fn title(self) -> &'static str {
        match self {
            RuntimePage::Overview => "概览",
            RuntimePage::Boxes => "Box",
            RuntimePage::Compose => "Compose",
            RuntimePage::Pool => "预热池",
            RuntimePage::Images => "镜像",
            RuntimePage::Snapshots => "快照",
            RuntimePage::NetworkVol => "网络 · 卷",
            RuntimePage::Builds => "构建",
            RuntimePage::Activity => "活动监控",
            RuntimePage::Events => "事件",
            RuntimePage::System => "系统",
        }
    }

    pub fn icon(self) -> &'static str {
        match self {
            RuntimePage::Overview => "gauge",
            RuntimePage::Boxes => "box",
            RuntimePage::Compose => "layers",
            RuntimePage::Pool => "zap",
            RuntimePage::Images => "hard-drive",
            RuntimePage::Snapshots => "clock",
            RuntimePage::NetworkVol => "server",
            RuntimePage::Builds => "layers",
            RuntimePage::Activity => "gauge",
            RuntimePage::Events => "activity",
            RuntimePage::System => "settings",
        }
    }

    pub fn group(self) -> &'static str {
        match self {
            RuntimePage::Overview | RuntimePage::Boxes | RuntimePage::Compose | RuntimePage::Pool => {
                "工作负载"
            }
            RuntimePage::Images | RuntimePage::Snapshots | RuntimePage::NetworkVol => "资源",
            RuntimePage::Builds => "资源",
            RuntimePage::Events | RuntimePage::System | RuntimePage::Activity => "运维",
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
    BoxDetail,
    ImageActions,
    ImageDetail,
    NetworkActions,
    SnapshotActions,
    PoolActions,
    ComposeActions,
    ComposeServices,
    BuildDetail,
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

pub struct RuntimeUi {
    pub data: RuntimeData,
    pub operations: Vec<RuntimeOp>,
    pub pending: Option<Vec<String>>,
    pub busy: bool,
    pub events: VecDeque<kbox::RuntimeEvent>,
    pub loading: bool,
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
    pub dialog: RuntimeDialog,
    pub run_flags: HashSet<&'static str>,
    pub selected_image: Option<String>,
    pub image_detail: String,
    pub image_detail_loading: bool,
    pub log_lines: VecDeque<String>,
    pub log_follow: bool,
    pub log_generation: u64,
    pub exec_output: String,
    pub builds: Vec<kbox::BuildRecord>,
    pub samples: VecDeque<kbox::ResourceSample>,
    pub selected_build: Option<usize>,
    pub notice: Option<String>,
}

impl Default for RuntimeUi {
    fn default() -> Self {
        Self {
            data: RuntimeData::default(),
            operations: Vec::new(),
            pending: None,
            busy: false,
            events: VecDeque::new(),
            loading: true,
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
            form: HashMap::from([
                ("image", "docker.io/library/alpine:latest".to_string()),
                ("command", "echo hello".to_string()),
                ("pool_size", "1".to_string()),
                ("pool_max", "2".to_string()),
                ("pool_ttl", "0".to_string()),
            ]),
            dialog: RuntimeDialog::None,
            run_flags: HashSet::from(["--rm"]),
            selected_image: None,
            image_detail: String::new(),
            image_detail_loading: false,
            log_lines: VecDeque::new(),
            log_follow: false,
            log_generation: 0,
            exec_output: String::new(),
            builds: Vec::new(),
            samples: VecDeque::new(),
            selected_build: None,
            notice: None,
        }
    }
}

impl RuntimeUi {
    /// Apply an incremental patch without discarding data from the other scope.
    pub fn apply(&mut self, patch: RuntimePatch) {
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
        }
    }
}

/// Fast/slow tiered polling. One task owns the schedule; each tier produces a
/// patch, so a slow inventory command never blocks box state refreshes.
pub fn spawn_polling(cx: &mut Context<Root>) -> Task<()> {
    cx.spawn(async move |this, cx| {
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
        command
            .args(["logs", "-f", "--tail", "50", &name])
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
        command
            .args(["events", "--json"])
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
                            if let Some(event) = kbox::parse_event(&line) {
                                let _ = this.update(cx, |this: &mut Root, cx| {
                                    this.runtime.events.push_back(event);
                                    while this.runtime.events.len() > 200 {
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

/// Form fields shared by runtime actions. `(key, placeholder)`.
pub const FORM_FIELDS: &[(&str, &str)] = &[
    ("image", "镜像，例如 docker.io/library/alpine:latest"),
    ("name", "Box 名称（可选）"),
    ("command", "启动命令（可选）"),
    ("memory", "内存，例如 2g"),
    ("cpus", "CPU 核数"),
    ("user", "用户"),
    ("workdir", "工作目录"),
    ("volumes", "挂载，逗号分隔"),
    ("ports", "端口映射，逗号分隔"),
    ("env", "环境变量名，逗号分隔（只传引用）"),
    ("network", "网络名"),
    ("labels", "标签，逗号分隔"),
    ("pull_image", "要拉取的镜像"),
    ("build_tag", "构建标签"),
    ("build_path", "Dockerfile 目录"),
    ("net_name", "网络名"),
    ("net_subnet", "子网，例如 10.90.0.0/16"),
    ("net_driver", "驱动"),
    ("net_isolation", "隔离级别"),
    ("vol_name", "卷名"),
    ("connect_box", "Box 名"),
    ("snap_name", "快照名"),
    ("snap_box", "来源 Box"),
    ("pool_image", "预热镜像"),
    ("pool_size", "size"),
    ("pool_max", "max"),
    ("pool_ttl", "ttl，0 不回收"),
    ("exec_cmd", "在 Box 内执行的命令"),
    ("host_port", "宿主端口"),
    ("guest_port", "Box 端口"),
    ("limit_memory", "内存上限"),
    ("limit_cpus", "CPU 上限"),
    ("registry", "Registry 地址"),
];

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
                .text_size(px(arc::TEXT_XS))
                .text_color(theme.text)
                .overflow_hidden(),
        )
        .into_any_element()
}

fn metric(theme: &Theme, label: &'static str, value: String, foot: impl Into<SharedString>) -> AnyElement {
    div()
        .flex()
        .flex_col()
        .gap(px(2.))
        .p(px(14.))
        .rounded(kit::corner(8.))
        .bg(theme.element)
        .child(text(label).text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
        .child(
            text(SharedString::from(value))
                .text_size(px(arc::TEXT_XL))
                .font_weight(FontWeight::MEDIUM)
                .text_color(theme.text),
        )
        .child(text(foot).text_size(px(arc::TEXT_XS)).text_color(theme.text_placeholder))
        .into_any_element()
}

/// Generic typed-record table. `cells` converts a record to display columns.
fn table_card<T>(
    theme: &Theme,
    title: &'static str,
    headers: &'static [&'static str],
    records: &[T],
    empty: &'static str,
    cells: impl Fn(&T) -> Vec<String>,
) -> AnyElement {
    let mut body = card(theme).p(px(14.)).flex().flex_col().gap(px(8.));
    body = body.child(section_title(theme, title, Some(records.len())));
    if records.is_empty() {
        body = body.child(kit::empty_state(theme, "box", empty));
        return body.into_any_element();
    }
    let header = div()
        .flex()
        .gap(px(10.))
        .pb(px(6.))
        .border_b_1()
        .border_color(theme.border_variant)
        .children(headers.iter().map(|h| {
            div()
                .flex_1()
                .min_w(px(0.))
                .text_size(px(arc::TEXT_XS))
                .text_color(theme.text_muted)
                .child(*h)
                .into_any_element()
        }));
    let lines: Vec<AnyElement> = records
        .iter()
        .take(40)
        .map(|record| {
            let values = cells(record);
            div()
                .flex()
                .gap(px(10.))
                .py(px(6.))
                .border_b_1()
                .border_color(theme.border_variant)
                .children(headers.iter().enumerate().map(|(i, _)| {
                    div()
                        .flex_1()
                        .min_w(px(0.))
                        .overflow_hidden()
                        .text_size(px(arc::TEXT_XS))
                        .font_family(arc::mono())
                        .text_color(theme.text)
                        .child(SharedString::from(values.get(i).cloned().unwrap_or_default()))
                        .into_any_element()
                }))
                .into_any_element()
        })
        .collect();
    body.child(header).children(lines).into_any_element()
}

#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
enum CodeKind {
    #[default]
    Plain,
    Command,
    Json,
    Log,
}

/// Restrained semantic colours: enough to read structure, never a rainbow.
fn code_color(raw: &str, kind: CodeKind, t: &Theme) -> Hsla {
    let tok = raw.trim_matches(|c: char| {
        !c.is_alphanumeric() && !matches!(c, '-' | '_' | '.' | '/' | ':' | '=')
    });
    let low = tok.to_lowercase();
    if tok.is_empty() {
        return t.text_muted;
    }
    match kind {
        CodeKind::Plain => t.text_muted,
        CodeKind::Command => {
            if low == "kbox" {
                t.accent
            } else if tok == "--" {
                t.text_placeholder
            } else if tok.starts_with('-') {
                t.warning
            } else if matches!(
                low.as_str(),
                "run" | "create" | "build" | "pull" | "push" | "start" | "stop" | "restart"
                    | "rm" | "kill" | "exec" | "logs" | "inspect" | "ps" | "images" | "compose"
                    | "snapshot" | "network" | "volume" | "pool" | "config" | "up" | "down"
                    | "status" | "history" | "prune" | "update" | "attach" | "port-forward"
                    | "container-update" | "login" | "logout" | "tag" | "save" | "load"
                    | "import" | "export" | "commit" | "diff" | "cp" | "top" | "wait" | "rename"
                    | "system-prune" | "image-prune" | "image-inspect" | "port" | "shell"
                    | "monitor" | "scale-api" | "unpause" | "pause" | "rmi" | "stats" | "events"
                    | "version" | "info" | "df" | "restore" | "ls" | "connect"
                    | "disconnect" | "install" | "list"
            ) {
                t.accent2
            } else if tok.starts_with('"') || tok.starts_with('\'') {
                t.success
            } else if tok.contains('/') || tok.contains(':') {
                t.success
            } else if tok.chars().next().is_some_and(|c| c.is_ascii_digit()) {
                t.info
            } else {
                t.text
            }
        }
        CodeKind::Json => {
            if tok.starts_with('"') && tok.ends_with(':') {
                t.accent
            } else if tok.starts_with('"') {
                t.success
            } else if matches!(low.as_str(), "true" | "false" | "null") {
                t.error
            } else if tok.chars().any(|c| c.is_ascii_digit()) {
                t.info
            } else if matches!(tok, "{" | "}" | "[" | "]" | "," | ":") {
                t.text_placeholder
            } else {
                t.text
            }
        }
        CodeKind::Log => {
            if low.contains("error") || low.contains("failed") || low.contains("fatal") {
                t.error
            } else if low.contains("warn") {
                t.warning
            } else if low.contains("ok") || low.contains("done") || low.contains("ready")
                || low.contains("success") || low.contains("cached")
            {
                t.success
            } else if tok.starts_with('[') {
                t.accent
            } else if tok.contains(':') && tok.chars().next().is_some_and(|c| c.is_ascii_digit()) {
                t.text_muted
            } else {
                t.text
            }
        }
    }
}

/// One line of highlighted code. Spaces become non-breaking spaces so GPUI
/// keeps the indentation and token separation.
fn code_line(theme: &Theme, line: &str, kind: CodeKind) -> AnyElement {
    let spans: Vec<AnyElement> = line
        .split_inclusive(' ')
        .map(|chunk| {
            let color = code_color(chunk.trim(), kind, theme);
            text(SharedString::from(chunk.replace(' ', "\u{a0}")))
                .font_family(arc::mono())
                .text_size(px(arc::TEXT_XS))
                .text_color(color)
                .into_any_element()
        })
        .collect();
    div().flex().children(spans).into_any_element()
}

fn log_block(theme: &Theme, content: &str, empty: &'static str, kind: CodeKind) -> AnyElement {
    let lines: Vec<AnyElement> = content
        .lines()
        .take(200)
        .map(|line| code_line(theme, line, kind))
        .collect();
    div()
        .w_full()
        .p(px(12.))
        .rounded(kit::corner(8.))
        .bg(theme.element)
        .flex()
        .flex_col()
        .gap(px(2.))
        .children(if lines.is_empty() {
            vec![code_line(theme, empty, CodeKind::Plain)]
        } else {
            lines
        })
        .into_any_element()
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
                    let mut path = PathBuilder::stroke(px(1.5));
                    let mut last = (0., 0.);
                    for (i, value) in values.iter().enumerate() {
                        let x = i as f32 * step;
                        let y = (h - 4.) - (value / max) * (h - 8.);
                        if i == 0 {
                            path.move_to(at(x, y));
                        } else {
                            path.line_to(at(x, y));
                        }
                        last = (x, y);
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
        if kbox::needs_confirm(&argv) {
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
                if is_build {
                    this.record_build(&argv, ok, started.elapsed().as_millis() as u64, &detail);
                }
                this.runtime.busy = false;
                this.runtime.dialog = RuntimeDialog::None;
                this.runtime.notice = Some(if ok {
                    "操作完成".to_string()
                } else {
                    format!("操作失败：{detail}")
                });
                cx.notify();
            });
            let core = kbox::collect_core().await;
            let full = kbox::collect_full().await;
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.apply(core);
                this.runtime.apply(full);
                cx.notify();
            });
            cx.background_executor()
                .timer(Duration::from_secs(4))
                .await;
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.notice = None;
                cx.notify();
            });
        });
        task.detach();
    }

    fn select_box(&mut self, name: String, cx: &mut Context<Self>) {
        self.runtime.selected_box = Some(name);
        self.runtime.dialog = RuntimeDialog::BoxDetail;
        self.runtime.detail_tab = DetailTab::Overview;
        self.runtime.detail_content.clear();
        self.load_detail(cx);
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
            _ => None,
        };
        let mut items: Vec<AnyElement> = Vec::new();
        let mut last_group = "";
        for item in RuntimePage::ALL {
            if item.group() != last_group {
                items.push(
                    div()
                        .px(px(10.))
                        .pt(px(14.))
                        .pb(px(4.))
                        .text_size(px(arc::TEXT_XS))
                        .text_color(theme.text_placeholder)
                        .child(item.group())
                        .into_any_element(),
                );
                last_group = item.group();
            }
            let selected = active == Some(*item);
            let count = match item {
                RuntimePage::Boxes if !data.boxes.is_empty() => Some(data.boxes.len()),
                RuntimePage::Images if !data.images.is_empty() => Some(data.images.len()),
                RuntimePage::Snapshots if !data.snapshots.is_empty() => Some(data.snapshots.len()),
                RuntimePage::Compose if !data.compose.is_empty() => Some(data.compose.len()),
                RuntimePage::Pool if !data.pool.is_empty() => Some(data.pool.len()),
                RuntimePage::NetworkVol
                    if !data.networks.is_empty() || !data.volumes.is_empty() =>
                {
                    Some(data.networks.len() + data.volumes.len())
                }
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
                .mx(px(10.))
                .rounded(kit::corner(8.))
                .cursor_pointer()
                .text_size(px(arc::TEXT_SM))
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
            .child(
                div()
                    .flex()
                    .items_center()
                    .px(px(16.))
                    .pt(px(16.))
                    .pb(px(10.))
                    .child(
                        text(RailContainer::Runtime.label())
                            .text_size(px(arc::TEXT_SM))
                            .font_weight(FontWeight::MEDIUM)
                            .text_color(theme.text),
                    ),
            )
            .child(
                div()
                    .id("runtime-nav-list")
                    .flex_1()
                    .min_h(px(0.))
                    .overflow_y_scroll()
                    .children(items),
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

        let dialog_action: Option<(&'static str, &'static str, RuntimeDialog)> = match which {
            RuntimePage::Overview | RuntimePage::Boxes => {
                Some(("runtime-run-box", "运行 Box", RuntimeDialog::Run))
            }
            RuntimePage::Compose => Some((
                "runtime-compose-actions",
                "项目操作",
                RuntimeDialog::ComposeActions,
            )),
            RuntimePage::Pool => Some((
                "runtime-pool-actions",
                "预热池操作",
                RuntimeDialog::PoolActions,
            )),
            RuntimePage::Images => Some((
                "runtime-image-actions",
                "镜像操作",
                RuntimeDialog::ImageActions,
            )),
            RuntimePage::Snapshots => Some((
                "runtime-snapshot-actions",
                "快照操作",
                RuntimeDialog::SnapshotActions,
            )),
            RuntimePage::NetworkVol => Some((
                "runtime-network-actions",
                "网络与卷",
                RuntimeDialog::NetworkActions,
            )),
            RuntimePage::System => Some((
                "runtime-settings-open",
                "运行时设置",
                RuntimeDialog::Settings,
            )),
            RuntimePage::Events | RuntimePage::Builds | RuntimePage::Activity => None,
        };
        let primary_action = dialog_action.map(|(id, label, kind)| {
            Button::new(id, label)
                .icon("settings")
                .style(ButtonStyle::Primary)
                .on_click(cx.listener(move |this, _, _, cx| {
                    this.runtime.dialog = kind;
                    cx.notify();
                }))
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
                    ),
            )
            .child(div().flex_1())
            .child(div().w(px(190.)).flex_none().child(self.runtime_filter.clone()))
            .children((!query.is_empty()).then(|| {
                Button::new("runtime-clear-search", "清除")
                    .style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.runtime_filter
                            .update(cx, |field, cx| field.set_text("", cx));
                        this.runtime.query.clear();
                        cx.notify();
                    }))
                    .into_any_element()
            }))
            .child(
                text(SharedString::from(format!("kbox {}", data.version)))
                    .text_size(px(arc::TEXT_XS))
                    .font_family(arc::mono())
                    .text_color(theme.text_muted),
            )
            .children(primary_action)
            .child(
                Button::new("runtime-refresh", "刷新")
                    .icon("refresh-cw")
                    .style(ButtonStyle::Outlined)
                    .on_click(cx.listener(|this, _, _, cx| this.runtime_refresh(cx))),
            );
        sections.push(toolbar.into_any_element());

        if self.runtime.loading && data.version.is_empty() {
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
                    .child(section_title(&theme, "部分数据读取失败", Some(data.errors.len())))
                    .children(errors)
                    .child(
                        div()
                            .flex()
                            .pt(px(8.))
                            .child(div().flex_1())
                            .child(
                                Button::new("runtime-retry", "重试")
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
                        .child(metric(
                            &theme,
                            "运行中 Box",
                            data.running_boxes().to_string(),
                            format!("共 {} 个", data.boxes.len()),
                        ))
                        .child(metric(
                            &theme,
                            "镜像",
                            data.images.len().to_string(),
                            "缓存镜像",
                        ))
                        .child(metric(
                            &theme,
                            "预热池 idle",
                            data.pool_idle().to_string(),
                            "ready 实例",
                        ))
                        .child(metric(
                            &theme,
                            "需关注",
                            data.boxes.iter().filter(|b| !b.running()).count().to_string(),
                            "非运行中",
                        ))
                        .into_any_element(),
                );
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
                        .child(section_title(&theme, "运行时状态", None))
                        .children(info)
                        .into_any_element(),
                );
                sections.push(self.runtime_events_card(&theme, 5));
            }
            RuntimePage::Boxes => {
                sections.push(self.box_filter_bar(&theme, cx));
                sections.push(self.box_batch_bar(&theme, cx));
                sections.push(self.box_table(&theme, cx));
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
                sections.push(
                    div()
                        .grid()
                        .grid_cols(3)
                        .gap(px(12.))
                        .child(metric(
                            &theme,
                            "状态",
                            if data.pool.is_empty() { "未启动" } else { "running" }.into(),
                            "守护进程",
                        ))
                        .child(metric(&theme, "idle", data.pool_idle().to_string(), "≥1 才可 attach"))
                        .child(metric(&theme, "in-use", data.pool_in_use().to_string(), "占用的 VM"))
                        .into_any_element(),
                );
                sections.push(
                    card(&theme)
                        .p(px(14.))
                        .flex()
                        .flex_col()
                        .gap(px(6.))
                        .child(section_title(&theme, "实例", Some(data.pool.len())))
                        .children(if data.pool.is_empty() {
                            vec![
                                kit::empty_state(&theme, "zap", "预热池未启动").into_any_element(),
                                self.empty_cta(&theme, "启动预热池", "pool_cta", cx),
                            ]
                        } else {
                            data.pool
                                .iter()
                                .map(|p| {
                                    row(
                                        &theme,
                                        if p.image.is_empty() { "pool".into() } else { p.image.clone() },
                                        format!("idle {} · in-use {} · max {}", p.idle, p.in_use, p.max),
                                    )
                                })
                                .collect()
                        })
                        .into_any_element(),
                );
            }
            RuntimePage::Images => {
                let images: Vec<_> = data
                    .images
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.repository, &r.tag, &r.digest]))
                    .cloned()
                    .collect();
                sections.push(self.image_table(&theme, &images, cx));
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
                ));
            }
            RuntimePage::NetworkVol => {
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
                ));
                let volumes: Vec<_> = data
                    .volumes
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.name, &r.driver, &r.in_use_by]))
                    .cloned()
                    .collect();
                sections.push(table_card(
                    &theme,
                    "卷",
                    &["驱动", "卷名", "挂载点", "使用方"],
                    &volumes,
                    "暂无卷",
                    |r| vec![r.driver.clone(), r.name.clone(), r.mount_point.clone(), r.in_use_by.clone()],
                ));
            }
            RuntimePage::Builds => {
                sections.push(self.builds_page(&theme, cx));
            }
            RuntimePage::Activity => {
                sections.push(self.activity_page(&theme, cx));
            }
            RuntimePage::Events => {
                sections.push(self.runtime_events_card(&theme, 40));
                sections.push(
                    card(&theme)
                        .p(px(14.))
                        .flex()
                        .flex_col()
                        .gap(px(6.))
                        .child(section_title(&theme, "资源统计", None))
                        .child(log_block(&theme, &data.stats, "无活动 Box", CodeKind::Plain))
                        .into_any_element(),
                );
            }
            RuntimePage::System => {
                let info: Vec<AnyElement> = data
                    .info
                    .iter()
                    .map(|(key, value)| row(&theme, key.clone(), value.clone()))
                    .collect();
                sections.push(
                    card(&theme)
                        .p(px(14.))
                        .flex()
                        .flex_col()
                        .gap(px(4.))
                        .child(section_title(&theme, "运行时信息", Some(data.info.len())))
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
            sections.push(
                card(&theme)
                    .p(px(10.))
                    .bg(theme.success.opacity(0.08))
                    .child(text(SharedString::from(notice)).text_size(px(arc::TEXT_XS)).text_color(theme.text))
                    .into_any_element(),
            );
        }

        page("runtime-page", &self.page_scroll)
            .children(sections)
            .into_any_element()
    }

    fn box_filter_bar(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let current = self.runtime.box_filter;
        let options = [
            ("全部", BoxFilter::All),
            ("运行中", BoxFilter::Running),
            ("已停止", BoxFilter::Stopped),
        ];
        let buttons: Vec<AnyElement> = options
            .iter()
            .map(|(label, value)| {
                let selected = current == *value;
                let next = *value;
                div()
                    .id(SharedString::from(format!("box-filter-{label}")))
                    .px(px(12.))
                    .h(px(26.))
                    .flex()
                    .items_center()
                    .rounded(kit::corner(6.))
                    .cursor_pointer()
                    .text_size(px(arc::TEXT_XS))
                    .text_color(if selected { theme.text } else { theme.text_muted })
                    .when(selected, |d| d.bg(theme.element_selected))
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

    fn box_batch_bar(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let count = self.runtime.checked.len();
        if count == 0 {
            return div().into_any_element();
        }
        let names: Vec<String> = self.runtime.checked.iter().cloned().collect();
        let mut bar = div()
            .flex()
            .items_center()
            .gap(px(8.))
            .p(px(10.))
            .rounded(kit::corner(8.))
            .bg(theme.element)
            .child(
                text(SharedString::from(format!("已选 {} 个", count)))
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
            bar = bar.child(
                Button::new(SharedString::from(format!("batch-{verb}")), label)
                    .style(if verb == "rm" {
                        ButtonStyle::Danger
                    } else {
                        ButtonStyle::Outlined
                    })
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.runtime_start(argv.clone(), cx)
                    })),
            );
        }
        bar.child(div().flex_1())
            .child(
                Button::new("batch-clear", "取消选择")
                    .style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.runtime.checked.clear();
                        cx.notify();
                    })),
            )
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
            .child(section_title(theme, "全部 Box", Some(boxes.len())));
        if boxes.is_empty() {
            return body
                .child(kit::empty_state(theme, "box", "暂无匹配的 Box"))
                .child(
                    div()
                        .flex()
                        .justify_center()
                        .child(code_line(theme, "kbox run -it --rm -p 80:80 alpine:latest", CodeKind::Command)),
                )
                .child(self.empty_cta(theme, "运行第一个 Box", "box_cta_run", cx))
                .into_any_element();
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
                    .child(
                        div()
                            .id(SharedString::from(format!("box-check-{name}")))
                            .w(px(20.))
                            .h(px(20.))
                            .flex_none()
                            .flex()
                            .items_center()
                            .justify_center()
                            .rounded(kit::corner(4.))
                            .border_1()
                            .border_color(theme.border_variant)
                            .cursor_pointer()
                            .when(is_checked, |d| d.bg(theme.accent))
                            .child(if is_checked { "✓" } else { "" })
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
        let tabs: Vec<AnyElement> = [DetailTab::Overview, DetailTab::Logs, DetailTab::Stats]
            .iter()
            .map(|item| {
                let selected = tab == *item;
                let target = *item;
                div()
                    .id(SharedString::from(format!("detail-tab-{:?}", item)))
                    .px(px(12.))
                    .h(px(26.))
                    .flex()
                    .items_center()
                    .cursor_pointer()
                    .rounded(kit::corner(6.))
                    .text_size(px(arc::TEXT_XS))
                    .text_color(if selected { theme.text } else { theme.text_muted })
                    .when(selected, |d| d.bg(theme.element_selected))
                    .child(item.title())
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
        let target = name.clone();
        let mut actions = div().flex().gap(px(8.)).child(div().flex_1());
        for (label, verb) in [("启动", "start"), ("停止", "stop"), ("重启", "restart")] {
            let argv = vec![verb.to_string(), target.clone()];
            actions = actions.child(
                Button::new(SharedString::from(format!("detail-{verb}")), label)
                    .style(ButtonStyle::Outlined)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.runtime_start(argv.clone(), cx)
                    })),
            );
        }
        let remove_argv = vec!["rm".to_string(), "-f".to_string(), target.clone()];
        actions = actions.child(
            Button::new("detail-remove", "删除")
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
            .child(log_block(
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
            ))
            .child(self.exec_panel(theme, cx))
            .child(self.box_extras_card(theme, cx))
            .child(actions)
            .into_any_element()
    }

    fn runtime_events_card(&self, theme: &Theme, limit: usize) -> AnyElement {
        let events: Vec<&kbox::RuntimeEvent> =
            self.runtime.events.iter().rev().take(limit).collect();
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
                            .flex_none(),
                    )
                    .into_any_element()
            })
            .collect();
        let mut body = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(6.))
            .child(section_title(theme, "实时事件", Some(self.runtime.events.len())));
        if rows.is_empty() {
            body = body.child(kit::empty_state(theme, "activity", "暂无事件"));
        } else {
            body = body.children(rows);
        }
        body.into_any_element()
    }

    fn select_compose(&mut self, name: String, cx: &mut Context<Self>) {
        self.runtime.selected_compose = Some(name);
        self.runtime.dialog = RuntimeDialog::ComposeServices;
        self.runtime.services.clear();
        self.load_compose_services(cx);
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
            .child(section_title(theme, "项目", Some(projects.len())));
        if projects.is_empty() {
            return body
                .child(kit::empty_state(theme, "layers", "暂无 Compose 项目"))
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
            body = body.child(kit::empty_state(theme, "layers", "该项目暂无服务"));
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
        let mut argv = Vec::new();
        for part in parts {
            if let Some(key) = part.strip_prefix('@') {
                let value = if key == "!box" {
                    self.runtime.selected_box.clone().unwrap_or_default()
                } else {
                    self.form_value(key)
                };
                if value.trim().is_empty() {
                    return;
                }
                argv.push(value.trim().to_string());
            } else {
                argv.push(part.to_string());
            }
        }
        if !argv.is_empty() {
            self.runtime_start(argv, cx);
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

    fn form_field(&self, theme: &Theme, key: &'static str, label: &'static str) -> AnyElement {
        let input = self
            .runtime_inputs
            .get(key)
            .cloned()
            .map(|entity| entity.into_any_element());
        div()
            .flex()
            .items_center()
            .gap(px(10.))
            .child(
                text(label)
                    .w(px(110.))
                    .flex_none()
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_muted),
            )
            .child(div().flex_1().min_w(px(0.)).children(input))
            .into_any_element()
    }

    fn build_run_argv(&self) -> Vec<String> {
        let mut argv = vec!["run".to_string()];
        for flag in ["--rm", "-d", "-i"] {
            if self.runtime.run_flags.contains(flag) {
                argv.push(flag.to_string());
            }
        }
        let name = self.form_value("name");
        if !name.trim().is_empty() {
            argv.push("--name".into());
            argv.push(name.trim().into());
        }
        for (key, flag) in [
            ("memory", "--memory"),
            ("cpus", "--cpus"),
            ("user", "-u"),
            ("workdir", "-w"),
            ("network", "--network"),
        ] {
            let value = self.form_value(key);
            if !value.trim().is_empty() {
                argv.push(flag.into());
                argv.push(value.trim().into());
            }
        }
        for (key, flag) in [
            ("volumes", "-v"),
            ("ports", "-p"),
            ("env", "-e"),
            ("labels", "--label"),
        ] {
            for part in self.form_value(key).split(',').map(str::trim).filter(|v| !v.is_empty()) {
                argv.push(flag.into());
                argv.push(part.to_string());
            }
        }
        let image = self.form_value("image");
        argv.push(if image.trim().is_empty() {
            "docker.io/library/alpine:latest".into()
        } else {
            image.trim().into()
        });
        let command = self.form_value("command");
        if !command.trim().is_empty() {
            argv.push("--".into());
            argv.extend(command.split_whitespace().map(str::to_string));
        }
        argv
    }

    fn run_form_body(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let fields: Vec<(&'static str, &'static str)> = vec![
            ("image", "镜像"),
            ("name", "名称"),
            ("command", "命令"),
            ("memory", "内存"),
            ("cpus", "CPU"),
            ("user", "用户"),
            ("workdir", "工作目录"),
            ("volumes", "挂载"),
            ("ports", "端口"),
            ("env", "环境变量"),
            ("network", "网络"),
            ("labels", "标签"),
        ];
        let rows: Vec<AnyElement> = fields
            .iter()
            .map(|(key, label)| self.form_field(theme, key, label))
            .collect();
        let flag_states: Vec<(&'static str, bool)> = ["--rm", "-d", "-i"]
            .iter()
            .map(|flag| (*flag, self.runtime.run_flags.contains(*flag)))
            .collect();
        let flags = div().flex().items_center().gap(px(8.)).children(
            flag_states.into_iter().map(|(flag, on)| {
                div()
                    .id(SharedString::from(format!("run-flag-{flag}")))
                    .px(px(10.))
                    .h(px(26.))
                    .flex()
                    .items_center()
                    .rounded(kit::corner(6.))
                    .cursor_pointer()
                    .text_size(px(arc::TEXT_XS))
                    .text_color(if on { theme.text } else { theme.text_muted })
                    .when(on, |d| d.bg(theme.element_selected))
                    .child(flag)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        if !this.runtime.run_flags.insert(flag) {
                            this.runtime.run_flags.remove(flag);
                        }
                        cx.notify();
                    }))
                    .into_any_element()
            }),
        );
        let preview = kbox::display_command(&self.build_run_argv());
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
                        .children(rows)
            .child(flags)
            .child(code_line(theme, &preview, CodeKind::Command))
            .child(
                div()
                    .flex()
                    .gap(px(8.))
                    .child(div().flex_1())
                                )
            .into_any_element()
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
        let (title, intro, body): (&'static str, &'static str, AnyElement) = match kind {
            RuntimeDialog::Run => (
                "运行 Box",
                "填写参数后立即创建并启动",
                self.run_form_body(&theme, cx),
            ),
            RuntimeDialog::BoxDetail => (
                "Box 详情",
                "日志、统计与生命周期操作",
                self.box_detail_card(&theme, cx),
            ),
            RuntimeDialog::ImageActions => (
                "镜像操作",
                "拉取、构建、推送与仓库登录",
                self.image_actions_card(&theme, cx),
            ),
            RuntimeDialog::ImageDetail => (
                "镜像详情",
                "层历史与镜像元数据",
                self.image_detail_card(&theme, cx),
            ),
            RuntimeDialog::NetworkActions => (
                "网络与卷",
                "创建、连接与删除",
                self.resource_actions_card(&theme, cx),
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
            RuntimeDialog::ComposeServices => (
                "服务",
                "项目内的服务与操作",
                self.compose_services_card(&theme, cx),
            ),
            RuntimeDialog::BuildDetail => (
                "构建详情",
                "命令、状态与步骤输出",
                self.build_detail_card(&theme),
            ),
            RuntimeDialog::Settings => (
                "运行时设置",
                "CLI 路径、刷新频率与事件订阅",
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
            .child(
                div()
                    .id("runtime-modal")
                    .max_h(px(modal_max_height))
                    .overflow_y_scroll()
                    .rounded(kit::corner(10.))
                    .child(
                        super::dialogs::frame(&theme, title, Some(intro.into()))
                            .child(body)
                            .child(super::dialogs::footer(if kind == RuntimeDialog::Run {
                                vec![
                                    Button::new("runtime-modal-cancel", "取消")
                                        .style(ButtonStyle::Ghost)
                                        .on_click(cx.listener(|this, _, _, cx| {
                                            this.runtime.dialog = RuntimeDialog::None;
                                            cx.notify();
                                        }))
                                        .into_any_element(),
                                    Button::new("runtime-modal-run", "运行")
                                        .style(ButtonStyle::Primary)
                                        .loading(self.runtime.busy)
                                        .on_click(cx.listener(|this, _, _, cx| {
                                            let argv = this.build_run_argv();
                                            this.runtime_start(argv, cx);
                                        }))
                                        .into_any_element(),
                                ]
                            } else if kind == RuntimeDialog::Confirm {
                                vec![
                                    Button::new("runtime-modal-cancel", "取消")
                                        .style(ButtonStyle::Ghost)
                                        .on_click(cx.listener(|this, _, _, cx| {
                                            this.runtime.dialog = RuntimeDialog::None;
                                            this.runtime.pending = None;
                                            cx.notify();
                                        }))
                                        .into_any_element(),
                                    Button::new("runtime-modal-confirm", "确认")
                                        .style(ButtonStyle::Danger)
                                        .loading(self.runtime.busy)
                                        .on_click(cx.listener(|this, _, _, cx| {
                                            this.runtime_execute(cx)
                                        }))
                                        .into_any_element(),
                                ]
                            } else {
                                vec![Button::new("runtime-modal-close", "关闭")
                                    .style(ButtonStyle::Ghost)
                                    .on_click(cx.listener(|this, _, _, cx| {
                                        this.runtime.dialog = RuntimeDialog::None;
                                        this.runtime.pending = None;
                                        cx.notify();
                                    }))
                                    .into_any_element()]
                            })),
                    ),
            )
            .into_any_element()
    }

    fn runtime_confirm_body(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let argv = self.runtime.pending.clone().unwrap_or_default();
        self.runtime_confirm_card(theme, &argv, cx)
    }

    fn image_actions_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let rows = vec![
            self.form_field(theme, "pull_image", "镜像"),
            self.form_field(theme, "build_path", "构建目录"),
            self.form_field(theme, "build_tag", "构建标签"),
            self.form_field(theme, "registry", "Registry"),
        ];
        let mut actions = div().flex().flex_wrap().gap(px(8.));
        let buttons: Vec<(&'static str, &'static str, Vec<&'static str>)> = vec![
            ("拉取", "image-pull", vec!["pull", "@pull_image"]),
            ("推送", "image-push", vec!["push", "@pull_image"]),
            ("构建", "image-build", vec!["build", "-t", "@build_tag", "@build_path"]),
            ("清理未使用", "image-prune", vec!["image-prune"]),
            ("登录", "image-login", vec!["login", "@registry"]),
            ("登出", "image-logout", vec!["logout", "@registry"]),
        ];
        for (label, id, parts) in buttons {
            actions = actions.child(
                Button::new(id, label)
                    .style(if id == "image-prune" {
                        ButtonStyle::Danger
                    } else {
                        ButtonStyle::Outlined
                    })
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.run_action_template(&parts, cx);
                    })),
            );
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
            .child(section_title(theme, "本地镜像", Some(images.len())));
        if images.is_empty() {
            return body
                .child(kit::empty_state(theme, "hard-drive", "暂无镜像"))
                .child(self.empty_cta(theme, "拉取镜像", "image_cta_pull", cx))
                .into_any_element();
        }
        let rows: Vec<AnyElement> = images
            .iter()
            .map(|image| {
                let name = format!("{}:{}", image.repository, image.tag);
                let is_selected = selected.as_deref() == Some(name.as_str());
                let target = name.clone();
                let delete_target = name.clone();
                div()
                    .id(SharedString::from(format!("image-row-{name}")))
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
                            .text_size(px(arc::TEXT_XS))
                            .font_family(arc::mono())
                            .text_color(theme.text),
                    )
                    .child(text(SharedString::from(image.size.clone())).text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
                    .child(text(SharedString::from(image.pulled.clone())).text_size(px(arc::TEXT_XS)).text_color(theme.text_placeholder))
                    .child(
                        div()
                            .id(SharedString::from(format!("image-del-{name}")))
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
                    .into_any_element()
            })
            .collect();
        body = body.children(rows);
        body.into_any_element()
    }

    fn select_image(&mut self, name: String, cx: &mut Context<Self>) {
        self.runtime.selected_image = Some(name);
        self.runtime.dialog = RuntimeDialog::ImageDetail;
        self.runtime.image_detail.clear();
        self.load_image_detail(cx);
    }

    fn load_image_detail(&mut self, cx: &mut Context<Self>) {
        let Some(name) = self.runtime.selected_image.clone() else {
            return;
        };
        self.runtime.image_detail_loading = true;
        let task = cx.spawn(async move |this, cx| {
            let history = kbox::query(&["history", &name]).await.unwrap_or_default();
            let inspect = kbox::query(&["image-inspect", &name]).await.unwrap_or_default();
            let content = format!("层历史\n{}\n镜像详情\n{}", history.trim(), inspect.trim());
            let _ = this.update(cx, |this: &mut Root, cx| {
                this.runtime.image_detail = content;
                this.runtime.image_detail_loading = false;
                cx.notify();
            });
        });
        task.detach();
    }

    fn image_detail_card(&mut self, theme: &Theme, _cx: &mut Context<Self>) -> AnyElement {
        let content = self.runtime.image_detail.clone();
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
                        .child(log_block(
                theme,
                &content,
                if self.runtime.image_detail_loading { "读取中" } else { "无输出" },
                CodeKind::Json,
            ))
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
                    .style(ButtonStyle::Primary)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        match kind {
                            "image_cta_pull" => this.runtime.dialog = RuntimeDialog::ImageActions,
                            "box_cta_run" => this.runtime.dialog = RuntimeDialog::Run,
                            "snapshot_cta" => this.runtime.dialog = RuntimeDialog::SnapshotActions,
                            "network_cta" => this.runtime.dialog = RuntimeDialog::NetworkActions,
                            "pool_cta" => this.runtime.dialog = RuntimeDialog::PoolActions,
                            _ => this.runtime.notice = Some("请在上方表单填写参数".into()),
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
            row = row.child(
                Button::new(*id, *label)
                    .style(if is_danger {
                        ButtonStyle::Danger
                    } else {
                        ButtonStyle::Outlined
                    })
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.run_action_template(&template, cx)
                    })),
            );
        }
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .children(field_rows)
            .child(row)
            .into_any_element()
    }

    fn resource_actions_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        self.action_buttons(
            theme,
            "网络与卷",
            &[
                ("net_name", "网络名"),
                ("net_subnet", "子网"),
                ("net_driver", "驱动"),
                ("net_isolation", "隔离"),
                ("connect_box", "连接 Box"),
                ("vol_name", "卷名"),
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
            &[("snap_box", "来源 Box"), ("snap_name", "快照名")],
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
        div()
            .flex()
            .items_center()
            .gap(px(8.))
            .child(text("日志流").text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
            .child(div().flex_1())
            .child(
                Button::new("log-follow", if following { "停止跟随" } else { "跟随" })
                    .style(if following {
                        ButtonStyle::Primary
                    } else {
                        ButtonStyle::Outlined
                    })
                    .on_click(cx.listener(|this, _, _, cx| this.toggle_log_follow(cx))),
            )
            .child(
                Button::new("log-clear", "清空")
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
            .child(section_title(theme, "在 Box 内执行", None))
            .child(self.form_field(theme, "exec_cmd", "命令"))
            .child(
                div()
                    .flex()
                    .gap(px(8.))
                    .child(div().flex_1())
                    .child(
                        Button::new("exec-run", "执行")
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
                ("guest_port", "Box 端口"),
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

    fn build_detail_card(&self, theme: &Theme) -> AnyElement {
        let Some(index) = self.runtime.selected_build else {
            return div().into_any_element();
        };
        let Some(build) = self.runtime.builds.get(index) else {
            return div().into_any_element();
        };
        let command = kbox::display_command(&build.argv);
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .child(row(theme, "ID".into(), build.id.clone()))
            .child(row(theme, "名称".into(), build.name.clone()))
            .child(row(theme, "状态".into(), build.status.clone()))
            .child(row(theme, "耗时".into(), format!("{} ms", build.duration_ms)))
            .child(code_line(theme, &command, CodeKind::Command))
            .child(log_block(theme, &build.log, "无输出", CodeKind::Log))
            .into_any_element()
    }

    fn page_subtitle(&self, which: RuntimePage) -> String {
        let d = &self.runtime.data;
        match which {
            RuntimePage::Overview => format!("{} 运行中 · {} 镜像", d.running_boxes(), d.images.len()),
            RuntimePage::Boxes => format!("{} total", d.boxes.len()),
            RuntimePage::Images => format!("{} images", d.images.len()),
            RuntimePage::NetworkVol => format!("{} networks · {} volumes", d.networks.len(), d.volumes.len()),
            RuntimePage::Snapshots => format!("{} snapshots", d.snapshots.len()),
            RuntimePage::Pool => format!("{} pools", d.pool.len()),
            RuntimePage::Compose => format!("{} projects", d.compose.len()),
            RuntimePage::Builds => format!("{} builds", self.runtime.builds.len()),
            RuntimePage::Activity => format!("{} samples", self.runtime.samples.len()),
            RuntimePage::Events => format!("{} events", self.runtime.events.len()),
            RuntimePage::System => format!("kbox {}", d.version),
        }
    }

    /// OrbStack-style build history: one row per GUI-initiated `kbox build`,
    /// grouped by outcome, with the command and step log in a detail dialog.
    fn builds_page(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let builds = self.runtime.builds.clone();
        let selected = self.runtime.selected_build;
        let mut body = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(section_title(theme, "构建历史", Some(builds.len())));
        if builds.is_empty() {
            return body
                .child(kit::empty_state(theme, "layers", "暂无构建记录"))
                .child(
                    div()
                        .flex()
                        .justify_center()
                        .gap(px(8.))
                        .child(
                            text("kbox build -t my-app:latest .")
                                .font_family(arc::mono())
                                .text_size(px(arc::TEXT_XS))
                                .text_color(theme.text_muted),
                        ),
                )
                .into_any_element();
        }
        let rows: Vec<AnyElement> = builds
            .iter()
            .enumerate()
            .rev()
            .map(|(index, build)| {
                let is_selected = selected == Some(index);
                let target = index;
                div()
                    .id(SharedString::from(format!("build-row-{index}")))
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
                    .child(kit::dot(
                        if build.status == "completed" { theme.success } else { theme.error },
                        7.,
                    ))
                    .child(
                        text(SharedString::from(build.name.clone()))
                            .flex_1()
                            .text_size(px(arc::TEXT_SM))
                            .text_color(theme.text),
                    )
                    .child(
                        text(SharedString::from(format!("{} ms", build.duration_ms)))
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_muted),
                    )
                    .child(
                        text(SharedString::from(build.at.clone()))
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_placeholder),
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.runtime.selected_build = Some(target);
                        this.runtime.dialog = RuntimeDialog::BuildDetail;
                        cx.notify();
                    }))
                    .into_any_element()
            })
            .collect();
        body = body.children(rows);
        body.into_any_element()
    }

    /// Activity Monitor: CPU / memory / network / disk sampled every core tick,
    /// with time-series sparklines like OrbStack's bottom strip.
    fn activity_page(&mut self, theme: &Theme, _cx: &mut Context<Self>) -> AnyElement {
        let rows = kbox::parse_stats(&self.runtime.data.stats);
        let latest = self.runtime.samples.back().copied().unwrap_or_default();
        let metrics = div()
            .grid()
            .grid_cols(4)
            .gap(px(12.))
            .child(metric(&theme, "CPU", format!("{:.1} %", latest.cpu), "全部 Box"))
            .child(metric(&theme, "内存", format!("{:.0} MB", latest.memory), "常驻"))
            .child(metric(&theme, "网络", format!("{:.1} KB/s", latest.network), "吞吐"))
            .child(metric(&theme, "磁盘", format!("{:.1} KB/s", latest.disk), "IO"));
        let mut table = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(section_title(theme, "进程", Some(rows.len())));
        if rows.is_empty() {
            table = table.child(kit::empty_state(theme, "gauge", "暂无活动 Box"));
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
        let name = argv
            .iter()
            .skip_while(|a| a.as_str() != "-t")
            .nth(1)
            .cloned()
            .unwrap_or_else(|| "build".to_string());
        self.runtime.builds.push(kbox::BuildRecord {
            id: format!("build-{}", self.runtime.builds.len() + 1),
            name,
            status: if ok { "completed".into() } else { "failed".into() },
            duration_ms,
            at: chrono::Local::now().format("%H:%M:%S").to_string(),
            argv: argv.to_vec(),
            log: output.chars().take(4000).collect(),
        });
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
                        Button::new(
                            "runtime-toggle-events",
                            if enabled { "已开启" } else { "已关闭" },
                        )
                        .style(if enabled {
                            ButtonStyle::Primary
                        } else {
                            ButtonStyle::Outlined
                        })
                        .on_click(cx.listener(|this, _, _, cx| {
                            this.runtime.events_enabled = !this.runtime.events_enabled;
                            cx.notify();
                        })),
                    ),
            )
            .child(
                div()
                    .flex()
                    .gap(px(8.))
                    .child(div().flex_1())
                    .child(
                        Button::new("runtime-reset-settings", "恢复默认")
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
                                this.runtime.events_enabled = defaults.events_enabled;
                                this.runtime.notice = Some("已恢复默认设置".into());
                                cx.notify();
                            })),
                    )
                    .child(
                        Button::new("runtime-save-settings", "保存")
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
        });
        self.runtime.notice = Some("设置已保存".into());
        cx.notify();
    }

    fn runtime_confirm_card(
        &mut self,
        theme: &Theme,
        argv: &[String],
        _cx: &mut Context<Self>,
    ) -> AnyElement {
        let command = kbox::display_command(argv);
        let dangerous = kbox::needs_confirm(argv);
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .when(dangerous, |d| d.bg(theme.error.opacity(0.05)))
            .child(code_line(theme, &command, CodeKind::Command))
            .when(dangerous, |d| {
                d.child(
                    text("此操作不可撤销")
                        .text_size(px(arc::TEXT_XS))
                        .text_color(theme.error),
                )
            })
            .into_any_element()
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
                                .text_color(theme.text_muted),
                            ),
                    )
                    .child(
                        text(if op.ok { "exit 0" } else { "failed" })
                            .font_family(arc::mono())
                            .text_size(px(arc::TEXT_XS))
                            .text_color(if op.ok { theme.success } else { theme.error })
                            .flex_none(),
                    )
                    .into_any_element()
            })
            .collect();
        let mut body = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(6.))
            .child(section_title(theme, "操作日志", Some(ops.len())));
        if rows.is_empty() {
            body = body.child(kit::empty_state(theme, "activity", "暂无操作"));
        } else {
            body = body.children(rows);
        }
        body.into_any_element()
    }
}
