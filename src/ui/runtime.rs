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
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use gpui::{
    AnyElement, Context, Focusable, FontWeight, Hsla, MouseButton, PathBuilder, SharedString,
    ScrollHandle, StatefulInteractiveElement, Task, Window, canvas, div, point, prelude::*, px,
};
use tokio::io::{AsyncBufReadExt, AsyncReadExt, BufReader};

use super::arc;
use super::kit::{self, CodeKind, code_line, log_block, Button, ButtonStyle, card, section_title_with_icon};
use super::overview::page;
use super::root::{NAV_LIST_TOP_PAD, Root, Route, nav_group_label};
use super::theme::{ActiveTheme, Theme};
use crate::ops::kbox::{self, RuntimeData, RuntimePatch};

fn detail_width_at(x: f32, left: f32) -> f32 {
    (x - left - 12.).round().clamp(220., 560.)
}

/// Which navigation list the sidebar shows.
#[derive(Clone, Copy, PartialEq, Eq, Debug, Default)]
pub enum RailContainer {
    #[default]
    Main,
    Runtime,
    Workflow,
    Browser,
}

/// The sidebar pages of the runtime container. Compose, Pool and Snapshots
/// are hidden variants reachable by deep link: they are sections of the
/// 容器 page. Builds is its own sidebar page -- an OrbStack-style history of
/// builds started from the app (kbox has no build-history query), with the
/// step list beside it. Activity, Events and System form the 运维 group.
/// Runtime settings live behind the gear button in the window title bar.
#[derive(Clone, Copy, PartialEq, Eq, Hash, Debug, Default)]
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
            RailContainer::Workflow => "工作流",
            RailContainer::Browser => "浏览器",
        }
    }
}

impl RuntimePage {
    pub fn key(self) -> &'static str {
        match self {
            Self::Overview => "overview", Self::Boxes => "boxes", Self::Compose => "compose",
            Self::Pool => "pool", Self::Images => "images", Self::Snapshots => "snapshots",
            Self::Network => "network", Self::Volume => "volume", Self::Builds => "builds",
            Self::Activity => "activity", Self::Events => "events", Self::System => "system", Self::Commands => "commands",
        }
    }

    pub fn from_key(key: &str) -> Self {
        Self::ALL.iter().chain(Self::CONTAINER_VIEWS).copied().find(|page| page.key() == key).unwrap_or_default()
    }

    pub(super) fn sources(self) -> &'static [&'static str] {
        match self {
            Self::Overview => &["boxes", "images", "networks", "volumes", "info", "stats", "version"],
            Self::Boxes => &["boxes"], Self::Compose => &["compose"], Self::Pool => &["pool"],
            Self::Images => &["images"], Self::Snapshots => &["snapshots"], Self::Network => &["networks"], Self::Volume => &["volumes"],
            Self::Activity => &["stats"], Self::System => &["version", "info", "df"],
            Self::Builds | Self::Commands | Self::Events => &[],
        }
    }
    pub const CONTAINER_VIEWS: &'static [Self] = &[Self::Boxes, Self::Compose, Self::Pool, Self::Snapshots];

    pub fn sidebar_page(self) -> Self {
        if Self::CONTAINER_VIEWS.contains(&self) { Self::Boxes } else { self }
    }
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

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(super) enum ImageTask {
    #[default]
    Pull,
    Build,
    Push,
    Tag,
    Login,
    Logout,
    Prune,
    PruneAll,
    PruneContainers,
    SystemPrune,
}

impl ImageTask {
    pub(super) fn icon(self) -> &'static str {
        match self {
            Self::Pull => "arrow-down",
            Self::Build => "hammer",
            Self::Push => "arrow-up",
            Self::Tag => "tag",
            Self::Login => "user-check",
            Self::Logout => "user-x",
            Self::Prune => "eraser",
            Self::PruneAll => "brush-cleaning",
            Self::PruneContainers => "package-x",
            Self::SystemPrune => "shredder",
        }
    }

    pub(super) fn action(self) -> (&'static str, &'static str, &'static [&'static str], bool) {
        match self {
            Self::Pull => ("拉取镜像", "image-pull", &["pull", "@pull_image"], false),
            Self::Build => ("构建镜像", "image-build", &["build", "-t", "@build_tag", "@build_path"], false),
            Self::Push => ("推送镜像", "image-push", &["push", "@pull_image"], false),
            Self::Tag => ("添加镜像标签", "image-tag", &["tag", "@pull_image", "@image_tag"], false),
            Self::Login => ("登录镜像仓库", "image-login", &["login", "@registry"], false),
            Self::Logout => ("登出镜像仓库", "image-logout", &["logout", "@registry"], false),
            Self::Prune => ("清理无标签镜像", "image-prune", &["image-prune", "--force"], true),
            Self::PruneAll => ("清理未使用镜像", "image-prune-all", &["image-prune", "--all", "--force"], true),
            Self::PruneContainers => ("清理已停止容器", "container-prune", &["prune", "--force"], true),
            Self::SystemPrune => ("系统清理", "image-system-prune", &["system-prune", "--force"], true),
        }
    }

    fn fields(self) -> &'static [(&'static str, &'static str)] {
        match self {
            Self::Pull => &[("pull_image", "镜像地址")],
            Self::Build => &[("build_path", "构建目录"), ("build_tag", "镜像标签")],
            Self::Push => &[("pull_image", "镜像")],
            Self::Tag => &[("pull_image", "源镜像"), ("image_tag", "新标签")],
            Self::Login | Self::Logout => &[("registry", "仓库地址")],
            _ => &[],
        }
    }

    fn description(self) -> &'static str {
        match self {
            Self::Pull => "输入镜像名称或完整仓库地址，下载到本机。",
            Self::Build => "输入包含 Dockerfile 的目录，为构建结果设置镜像标签。",
            Self::Push => "推送当前镜像。镜像名称需要包含目标仓库地址。",
            Self::Tag => "为当前镜像添加名称与标签，源镜像保留。",
            Self::Login => "登录需要用户名和令牌。复制命令到终端，填写用户名后通过标准输入提供令牌。",
            Self::Logout => "移除指定镜像仓库的本地登录信息。",
            _ => "",
        }
    }
}

/// Each resource form describes one CLI operation. Menus and dialog footers
/// share this definition so the target, label and icon cannot drift apart.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub(super) enum ResourceTask {
    #[default]
    NetworkCreate,
    NetworkRemove,
    NetworkConnect,
    NetworkDisconnect,
    VolumeCreate,
    VolumeRemove,
    SnapshotCreate,
    SnapshotRestore,
    SnapshotRemove,
    SnapshotPrune,
    PoolStart,
    PoolStop,
    ComposeUp,
    ComposeConfig,
    ComposeStop,
    ComposeDown,
    ComposeRestart,
    ComposeLogs,
}

impl ResourceTask {
    fn from_empty_action(action: &str) -> Option<Self> {
        match action {
            "snapshot_cta" => Some(Self::SnapshotCreate),
            "network_cta" => Some(Self::NetworkCreate),
            "volume_cta" => Some(Self::VolumeCreate),
            "pool_cta" => Some(Self::PoolStart),
            "compose_cta" => Some(Self::ComposeUp),
            _ => None,
        }
    }

    pub(super) const ALL: &'static [Self] = &[
        Self::NetworkCreate, Self::NetworkRemove, Self::NetworkConnect, Self::NetworkDisconnect,
        Self::VolumeCreate, Self::VolumeRemove, Self::SnapshotCreate, Self::SnapshotRestore,
        Self::SnapshotRemove, Self::SnapshotPrune, Self::PoolStart, Self::PoolStop,
        Self::ComposeUp, Self::ComposeConfig, Self::ComposeStop, Self::ComposeDown, Self::ComposeRestart, Self::ComposeLogs,
    ];
    pub(super) fn action(self) -> (&'static str, &'static str, &'static [&'static str], bool) {
        match self {
            Self::NetworkCreate => ("创建网络", "net-create", &["network", "create", "--subnet", "@net_subnet", "--driver", "@net_driver", "--isolation", "@net_isolation", "@net_name"], false),
            Self::NetworkRemove => ("删除网络", "net-rm", &["network", "rm", "@net_name"], true),
            Self::NetworkConnect => ("连接容器", "net-connect", &["network", "connect", "@net_name", "@connect_box"], false),
            Self::NetworkDisconnect => ("断开容器", "net-disconnect", &["network", "disconnect", "@net_name", "@connect_box"], true),
            Self::VolumeCreate => ("创建卷", "vol-create", &["volume", "create", "@vol_name"], false),
            Self::VolumeRemove => ("删除卷", "vol-rm", &["volume", "rm", "@vol_name"], true),
            Self::SnapshotCreate => ("创建快照", "snap-create", &["snapshot", "create", "--name", "@snap_name", "@snap_box"], false),
            Self::SnapshotRestore => ("恢复快照", "snap-restore", &["snapshot", "restore", "--name", "@restore_name", "@snap_name"], true),
            Self::SnapshotRemove => ("删除快照", "snap-rm", &["snapshot", "rm", "@snap_name"], true),
            Self::SnapshotPrune => ("清理旧快照", "snap-prune", &["snapshot", "prune", "--keep", "@snap_keep"], true),
            Self::PoolStart => ("启动预热池", "pool-start", &["pool", "start", "--image", "@pool_image", "--size", "@pool_size", "--max", "@pool_max", "--ttl", "@pool_ttl"], false),
            Self::PoolStop => ("停止预热池", "pool-stop", &["pool", "stop"], true),
            Self::ComposeUp => ("启动项目", "compose-up", &["compose", "-f", "@compose_file", "up", "-d"], false),
            Self::ComposeConfig => ("校验配置", "compose-config", &["compose", "-f", "@compose_file", "config"], false),
            Self::ComposeStop => ("停止项目", "compose-stop", &["compose", "-f", "@compose_file", "stop"], true),
            Self::ComposeDown => ("移除项目容器", "compose-down", &["compose", "-f", "@compose_file", "down"], true),
            Self::ComposeRestart => ("重启项目", "compose-restart", &["compose", "-f", "@compose_file", "restart"], false),
            Self::ComposeLogs => ("读取项目日志", "compose-logs", &["compose", "-f", "@compose_file", "logs", "--tail", "100"], false),
        }
    }

    pub(super) fn icon(self) -> &'static str {
        match self {
            Self::NetworkCreate => "network",
            Self::NetworkConnect => "plug",
            Self::NetworkDisconnect => "unplug",
            Self::VolumeCreate => "hard-drive",
            Self::SnapshotCreate => "clock",
            Self::SnapshotRestore => "undo-2",
            Self::SnapshotPrune => "eraser",
            Self::NetworkRemove | Self::VolumeRemove | Self::SnapshotRemove | Self::ComposeDown => "trash-2",
            Self::PoolStart => "zap",
            Self::PoolStop | Self::ComposeStop => "square",
            Self::ComposeUp => "play",
            Self::ComposeConfig => "circle-check",
            Self::ComposeRestart => "rotate-ccw",
            Self::ComposeLogs => "scroll-text",
        }
    }

    pub(super) fn dialog(self) -> RuntimeDialog {
        match self {
            Self::NetworkCreate | Self::NetworkRemove | Self::NetworkConnect | Self::NetworkDisconnect => RuntimeDialog::NetworkActions,
            Self::VolumeCreate | Self::VolumeRemove => RuntimeDialog::VolumeActions,
            Self::SnapshotCreate | Self::SnapshotRestore | Self::SnapshotRemove | Self::SnapshotPrune => RuntimeDialog::SnapshotActions,
            Self::PoolStart | Self::PoolStop => RuntimeDialog::PoolActions,
            _ => RuntimeDialog::ComposeActions,
        }
    }

    fn fields(self) -> &'static [(&'static str, &'static str)] {
        match self {
            Self::NetworkCreate => &[("net_name", "网络名称"), ("net_subnet", "子网"), ("net_driver", "驱动"), ("net_isolation", "隔离模式")],
            Self::NetworkRemove => &[("net_name", "网络")],
            Self::NetworkConnect | Self::NetworkDisconnect => &[("net_name", "网络"), ("connect_box", "容器")],
            Self::VolumeCreate | Self::VolumeRemove => &[("vol_name", "卷名称")],
            Self::SnapshotCreate => &[("snap_box", "已停止的来源容器"), ("snap_name", "快照名称")],
            Self::SnapshotRestore => &[("snap_name", "快照"), ("restore_name", "新容器名称")],
            Self::SnapshotRemove => &[("snap_name", "快照")],
            Self::SnapshotPrune => &[("snap_keep", "保留最新快照数")],
            Self::PoolStart => &[("pool_image", "预热镜像"), ("pool_size", "最少空闲实例"), ("pool_max", "最大容量"), ("pool_ttl", "空闲回收（秒）")],
            Self::PoolStop => &[],
            _ => &[("compose_file", "配置文件路径"), ("compose_project", "项目名称（可选）")],
        }
    }

    fn description(self) -> &'static str {
        match self {
            Self::NetworkCreate => "创建容器网络。默认 bridge 驱动，隔离模式为 none。",
            Self::NetworkConnect => "把指定容器连接到当前网络。",
            Self::NetworkDisconnect => "断开当前网络连接，可能中断容器通信。",
            Self::NetworkRemove => "删除当前网络。仍有端点的网络需要先断开连接。",
            Self::VolumeCreate => "创建可由容器挂载的持久卷。",
            Self::VolumeRemove => "删除当前卷及其数据，操作不可撤销。",
            Self::SnapshotCreate => "从已停止的容器保存快照。请先停止运行中的容器。",
            Self::SnapshotRestore => "从当前快照创建一个新容器；请使用未占用的容器名称。",
            Self::SnapshotRemove => "删除当前快照。仍被恢复容器引用的快照不能删除。",
            Self::SnapshotPrune => "保留最新的指定数量快照，清理更早且未被引用的快照。",
            Self::PoolStart => "在后台启动本机预热池；空闲回收设为 0 表示不回收。就绪后可离开本页。",
            Self::PoolStop => "排空并停止本机预热池，正在使用的实例由 kbox 处理。",
            Self::ComposeUp => "从本机的 compose.yaml、compose.yml 或 compose.kcl 创建并启动项目。",
            Self::ComposeConfig => "只校验并显示配置，不启动服务。",
            Self::ComposeStop => "停止项目服务，保留容器和卷。",
            Self::ComposeDown => "停止并删除项目容器，保留命名卷。",
            Self::ComposeRestart => "重启当前项目的服务。",
            Self::ComposeLogs => "读取当前项目最近 100 行日志。",
        }
    }

    fn argv(self, form: &HashMap<&'static str, String>) -> Result<Vec<String>, String> {
        let mut argv = Root::expand_action_argv(self.action().2, form, None, "")?;
        if self.dialog() == RuntimeDialog::ComposeActions {
            if let Some(project) = form.get("compose_project").filter(|p| !p.trim().is_empty()) {
                argv.splice(1..1, ["-p".to_string(), project.trim().to_string()]);
            }
        }
        Ok(argv)
    }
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
    pub id: u64,
    pub argv: Vec<String>,
    pub command: String,
    pub ok: Option<bool>,
    pub detail: String,
    pub at: String,
    pub started: Instant,
    pub duration_ms: Option<u64>,
}

/// Severity lives in the shared action contract, so the runtime card and the
/// window-level toast cannot drift apart.
pub use crate::ops::action_contract::NoticeLevel;

#[derive(Clone, Debug)]
pub struct RuntimeNotice {
    pub level: NoticeLevel,
    pub text: String,
}

#[derive(Clone, Default)]
pub struct RuntimeListState {
    pub scroll: ScrollHandle,
    pub query: String,
    pub search_expanded: bool,
}

type StreamChild = Arc<Mutex<Option<tokio::process::Child>>>;

fn stop_stream_child(handle: &StreamChild) -> Option<tokio::process::Child> {
    let mut child = handle.lock().ok()?.take()?;
    let _ = child.start_kill();
    Some(child)
}

// Display labels stay local; only these stable IDs cross the persistence boundary.
const SORT_KEYS: &[(&str, &str, &[&str])] = &[
    ("容器", "boxes", &["name", "image", "status", "created", "ports"]),
    ("镜像", "images", &["reference", "digest", "size", "pulled"]),
    ("网络", "networks", &["name", "driver", "subnet", "gateway", "isolation", "endpoints"]),
    ("卷", "volumes", &["name", "driver", "mount_point", "in_use_by"]),
    ("快照", "snapshots", &["name", "source", "size", "created"]),
    ("Compose 项目", "compose", &["name", "status", "services"]),
    ("磁盘占用", "disk", &["kind", "total", "active", "size", "reclaimable"]),
    ("容器用量", "stats", &["name", "cpu", "memory", "network", "disk"]),
];

pub struct RuntimeUi {
    pub last_page: RuntimePage,
    pub container_view: RuntimePage,
    preferences: Option<crate::runtime::preferences::PreferenceStore>,
    pub data: RuntimeData,
    refresh_versions: [u64; 2],
    pub streams_suspended: bool,
    pub operations: Vec<RuntimeOp>,
    pub selected_operation: Option<u64>,
    pub operations_expanded: bool,
    pub pending: Option<Vec<String>>,
    pub busy: bool,
    pub events: VecDeque<kbox::RuntimeEvent>,
    pub loading: bool,
    pub refreshing: bool,
    pub updated_at: HashMap<&'static str, String>,
    /// Timestamp of the last runtime patch that reached the UI. A stalled
    /// inventory must not leave the page spinning forever.
    pub last_refresh: String,
    pub selected_box: Option<String>,
    pub detail_tab: DetailTab,
    pub detail_content: String,
    pub detail_loading: bool,
    pub detail_error: Option<String>,
    pub detail_generation: u64,
    pub box_filter: BoxFilter,
    pub query: String,
    pub lists: HashMap<RuntimePage, RuntimeListState>,
    pub detail_origin: Option<RuntimePage>,
    pub table_selected: HashMap<&'static str, String>,
    pub checked: HashSet<String>,
    pub selected_compose: Option<String>,
    pub services: Vec<kbox::ServiceRecord>,
    pub services_loading: bool,
    pub services_error: Option<String>,
    pub events_enabled: bool,
    pub events_connected: bool,
    pub events_error: Option<String>,
    pub events_connected_at: String,
    pub events_received_at: String,
    pub events_generation: u64,
    events_child: Option<StreamChild>,
    logs_child: Option<StreamChild>,
    pub form: HashMap<&'static str, String>,
    pub run_source_image: Option<String>,
    /// Field-level validation errors, keyed by FORM_FIELDS key.
    pub form_errors: HashMap<&'static str, String>,
    pub dialog: RuntimeDialog,
    pub image_task: ImageTask,
    pub resource_task: ResourceTask,
    pub compose_files: HashMap<String, String>,
    pub run_flags: HashSet<&'static str>,
    /// Which enum field's preset list is open in the run dialog.
    pub select_open: Option<&'static str>,
    /// Unit for the numeric memory field ("m" or "g").
    pub memory_unit: &'static str,
    /// The run dialog keeps advanced fields collapsed by default.
    pub run_advanced_open: bool,
    pub modal_scroll: ScrollHandle,
    pub selected_image: Option<String>,
    pub image_layers: Vec<kbox::ImageLayer>,
    pub image_inspect: kbox::ImageInspect,
    pub image_detail_tab: ImageDetailTab,
    pub image_detail_loading: bool,
    pub image_detail_error: Option<String>,
    pub log_lines: VecDeque<String>,
    pub log_follow: bool,
    pub log_generation: u64,
    pub exec_output: String,
    pub builds: Vec<kbox::BuildRecord>,
    pub samples: VecDeque<kbox::ResourceSample>,
    sample_times: VecDeque<(Instant, String)>,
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
    pub resource_detail_error: Option<String>,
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
            last_page: RuntimePage::default(),
            container_view: RuntimePage::Boxes,
            preferences: None,
            data: RuntimeData::default(),
            refresh_versions: [0; 2],
            streams_suspended: false,
            operations: Vec::new(),
            selected_operation: None,
            operations_expanded: false,
            pending: None,
            busy: false,
            events: VecDeque::new(),
            loading: true,
            refreshing: false,
            updated_at: HashMap::new(),
            last_refresh: String::new(),
            selected_box: None,
            detail_tab: DetailTab::default(),
            detail_content: String::new(),
            detail_loading: false,
            detail_error: None,
            detail_generation: 0,
            box_filter: BoxFilter::default(),
            query: String::new(),
            lists: HashMap::new(),
            detail_origin: None,
            table_selected: HashMap::new(),
            checked: HashSet::new(),
            selected_compose: None,
            services: Vec::new(),
            services_loading: false,
            services_error: None,
            events_enabled: kbox::settings().events_enabled,
            events_connected: false,
            events_error: None,
            events_connected_at: String::new(),
            events_received_at: String::new(),
            events_generation: 0,
            events_child: None,
            logs_child: None,
            form_errors: HashMap::new(),
            run_source_image: None,
            form: HashMap::from([
                ("image", DEFAULT_RUN_IMAGE.to_string()),
                ("pool_size", "1".to_string()),
                ("pool_max", "2".to_string()),
                ("pool_ttl", "0".to_string()),
                ("registry", kbox::settings().registry.clone()),
            ]),
            dialog: RuntimeDialog::None,
            image_task: ImageTask::default(),
            resource_task: ResourceTask::default(),
            compose_files: HashMap::new(),
            run_flags: HashSet::from(["--rm"]),
            select_open: None,
            memory_unit: "g",
            run_advanced_open: false,
            modal_scroll: ScrollHandle::new(),
            selected_image: None,
            image_layers: Vec::new(),
            image_inspect: kbox::ImageInspect::default(),
            image_detail_tab: ImageDetailTab::default(),
            image_detail_loading: false,
            image_detail_error: None,
            log_lines: VecDeque::new(),
            log_follow: false,
            log_generation: 0,
            exec_output: String::new(),
            builds,
            samples: VecDeque::new(),
            sample_times: VecDeque::new(),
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
            resource_detail_error: None,
            event_kind: None,
            probe_frozen: false,
        }
    }
}

impl RuntimeUi {
    pub(super) fn preferences_loaded(&self)->bool {self.preferences.as_ref().is_some_and(|p|p.load_error.is_none())}
    pub fn load_preferences(path: std::path::PathBuf) -> Self {
        let store = crate::runtime::preferences::PreferenceStore::load(path);
        let mut ui = Self::default();
        ui.apply_preferences(&store.value);
        ui.preferences = Some(store);
        ui
    }

    fn apply_preferences(&mut self, value: &crate::runtime::preferences::Preferences) {
        self.last_page = RuntimePage::from_key(&value.last_view);
        let container = RuntimePage::from_key(&value.container_view);
        self.container_view = if RuntimePage::CONTAINER_VIEWS.contains(&container) { container } else { RuntimePage::Boxes };
        self.box_filter = match value.box_filter.as_str() { "running" => BoxFilter::Running, "stopped" => BoxFilter::Stopped, _ => BoxFilter::All };
        self.detail_width = value.detail_width.clamp(220., 560.);
        self.table_sort.clear();
        for &(title, key, columns) in SORT_KEYS {
            if let Some(sort) = value.table_sort.get(key) {
                if let Some(column) = columns.iter().position(|column| *column == sort.column) {
                    self.table_sort.insert(title, (column, sort.descending));
                }
            }
        }
    }

    fn reload_preferences(&mut self) -> anyhow::Result<()> {
        let value = self.preferences.as_mut()
            .ok_or_else(|| anyhow::anyhow!("当前预览没有可读取的偏好文件"))?.reload()?;
        self.apply_preferences(&value);
        Ok(())
    }

    fn save_preferences(&mut self) -> anyhow::Result<()> {
        use crate::runtime::preferences::{Preferences, Sort};
        if self.probe_frozen { return Ok(()); }
        let Some(store) = &mut self.preferences else { return Ok(()); };
        let table_sort = SORT_KEYS.iter().filter_map(|&(title, key, columns)| {
            let &(column, descending) = self.table_sort.get(title)?;
            Some((key.into(), Sort { column: columns.get(column)?.to_string(), descending }))
        }).collect();
        store.save(Preferences {
            last_view: self.last_page.key().into(), container_view: self.container_view.key().into(),
            box_filter: match self.box_filter { BoxFilter::All => "all", BoxFilter::Running => "running", BoxFilter::Stopped => "stopped" }.into(),
            table_sort, detail_width: self.detail_width, ..Default::default()
        })
    }

    fn dismiss_dialog(&mut self) {
        self.dialog = RuntimeDialog::None;
        self.pending = None;
    }

    pub(super) fn stop_streams(&mut self) -> Vec<tokio::process::Child> {
        [&mut self.events_child, &mut self.logs_child].into_iter()
            .filter_map(Option::take)
            .filter_map(|handle| stop_stream_child(&handle))
            .collect()
    }

    fn run_registry<'a>(&self, registry: &'a str) -> &'a str {
        if self.run_source_image.as_ref().is_some_and(|image| self.form.get("image") == Some(image)) { "" } else { registry }
    }
    fn receive_event(&mut self, generation: u64, event: kbox::RuntimeEvent) {
        if !self.events_enabled || self.streams_suspended || self.probe_frozen || self.events_generation != generation { return; }
        self.events_received_at = chrono::Local::now().format("%H:%M:%S").to_string();
        self.events.push_back(event);
        while self.events.len() > super::limits::MAX_LOG_ENTRIES { self.events.pop_front(); }
    }
    fn page_errors(&self, page: RuntimePage) -> Vec<(String, String)> {
        if page == RuntimePage::System { return self.data.errors.iter().map(|(k, v)| (k.clone(), v.clone())).collect(); }
        self.data.errors.iter().filter(|(key, _)| page.sources().contains(&key.rsplit(':').next().unwrap_or(key))).map(|(k, v)| (k.clone(), v.clone())).collect()
    }

    fn page_loading(&self, page: RuntimePage) -> bool {
        if page.sources().is_empty() { return false; }
        if self.probe_frozen { return self.loading; }
        !page.sources().is_empty() && self.page_errors(page).is_empty()
            && page.sources().iter().all(|key| !self.updated_at.contains_key(key))
    }

    fn stamp(&self, source: &str) -> &str {
        self.updated_at.get(source).map(String::as_str).filter(|s| !s.is_empty()).unwrap_or("尚未获取")
    }

    fn sample_caption(&self) -> String {
        let count = self.samples.len();
        if count == 0 { return "尚无容器用量采样".into(); }
        match (self.sample_times.front(), self.sample_times.back()) {
            (Some((first, _)), Some((last, at))) => format!("最近 {count} 次容器用量采样 · 覆盖 {} s · 最新 {at}（{} s 前）", last.duration_since(*first).as_secs(), last.elapsed().as_secs()),
            _ => format!("最近 {count} 次容器用量采样 · 采样时间范围不可用"),
        }
    }

    fn selected_build_from<'a>(&self, visible: &[(usize, &'a kbox::BuildRecord)]) -> Option<&'a kbox::BuildRecord> {
        visible.iter().find(|(index, _)| Some(*index) == self.selected_build)
            .or_else(|| visible.first()).map(|(_, build)| *build)
    }

    fn page_stamp(&self, page: RuntimePage) -> String {
        match page {
            RuntimePage::Overview => format!("容器 {} · 资源清单 {}", self.stamp("boxes"), self.stamp("images")),
            RuntimePage::System => format!("系统信息 {} · 磁盘 {}", self.stamp("info"), self.stamp("df")),
            RuntimePage::Events => if self.events_received_at.is_empty() { "尚未收到事件".into() } else { format!("最近接收 {}", self.events_received_at) },
            RuntimePage::Builds => self.builds.last().map(|b| format!("最近构建 {}", b.at)).unwrap_or_else(|| "仅记录从 KStudio 发起的构建".into()),
            RuntimePage::Commands => "命令参考 · 复制后在终端执行".into(),
            _ => format!("最后更新 {}", self.stamp(page.sources().first().copied().unwrap_or(""))),
        }
    }
    pub fn begin_operation(&mut self, id: u64, argv: Vec<String>) -> bool {
        if self.busy { return false; }
        self.busy = true;
        self.pending = None;
        self.dialog = RuntimeDialog::None;
        self.operations.push(RuntimeOp {
            id, command: kbox::display_command(&argv), argv, ok: None, detail: String::new(),
            at: chrono::Local::now().format("%H:%M:%S").to_string(), started: Instant::now(), duration_ms: None,
        });
        if self.operations.len() > super::limits::MAX_LOG_ENTRIES {
            self.operations.drain(..self.operations.len() - super::limits::MAX_LOG_ENTRIES);
        }
        self.selected_operation = Some(id);
        self.operations_expanded = false;
        true
    }

    pub fn finish_operation(&mut self, id: u64, result: &Result<String, String>) -> bool {
        let Some(op) = self.operations.iter_mut().find(|op| op.id == id && op.ok.is_none()) else { return false; };
        op.duration_ms = Some(op.started.elapsed().as_millis() as u64);
        op.ok = Some(result.is_ok());
        op.detail = match result { Ok(output) if output.trim().is_empty() => "命令执行完成，无输出".into(), Ok(output) | Err(output) => output.clone() };
        self.busy = self.operations.iter().any(|op| op.ok.is_none());
        true
    }
    pub fn remember_list(&mut self, page: RuntimePage, scroll: ScrollHandle) {
        self.lists.insert(page, RuntimeListState { scroll, query: self.query.clone(), search_expanded: self.search_expanded });
    }

    pub fn restore_list(&mut self, page: RuntimePage) -> ScrollHandle {
        let state = self.lists.entry(page).or_default();
        self.query = state.query.clone();
        self.search_expanded = state.search_expanded;
        state.scroll.clone()
    }
    fn select_resource_task(&mut self, task: ResourceTask, target: Option<&str>, key: &str) -> bool {
        let keep = self.resource_task == task && target.is_none_or(|name| self.form.get(key).is_some_and(|value| value == name));
        self.resource_task = task;
        keep
    }

    pub fn sort_table(&mut self, title: &'static str, column: usize) {
        let next = match self.table_sort.get(title) {
            Some(&(current, descending)) if current == column => (column, !descending),
            _ => (column, false),
        };
        self.table_sort.insert(title, next);
        self.table_page.remove(title);
    }

    pub(super) fn task_reason(&self, task: ResourceTask, target: Option<&str>) -> Option<&'static str> {
        if self.busy { return Some("另一个运行时任务正在执行"); }
        if !self.data.installed { return Some("请先安装 kbox 或在设置中指定 CLI 路径"); }
        if cfg!(windows) && task.dialog() == RuntimeDialog::PoolActions { return Some("当前平台不支持 kbox 预热池"); }
        let data = &self.data;
        if let Some(name) = target {
            let missing = match task {
                ResourceTask::NetworkRemove | ResourceTask::NetworkConnect | ResourceTask::NetworkDisconnect => !data.networks.iter().any(|r| r.name == name),
                ResourceTask::VolumeRemove => !data.volumes.iter().any(|r| r.name == name),
                ResourceTask::SnapshotRestore | ResourceTask::SnapshotRemove => !data.snapshots.iter().any(|r| r.name == name),
                ResourceTask::ComposeStop | ResourceTask::ComposeDown | ResourceTask::ComposeRestart | ResourceTask::ComposeLogs => !data.compose.iter().any(|r| r.name == name),
                _ => false,
            };
            if missing { return Some("操作对象已不存在，请刷新列表"); }
        }
        match task {
            ResourceTask::SnapshotCreate => {
                if let Some(name) = target {
                    box_action_reason(data.boxes.iter().find(|b| b.label() == name), "snapshot", false)
                } else if !data.boxes.iter().any(|b| box_action_reason(Some(b), "snapshot", false).is_none()) {
                    Some("请先准备一个已停止的容器")
                } else { None }
            }
            ResourceTask::NetworkRemove if target.is_some_and(|name| matches!(name, "bridge" | "host" | "none")) => Some("默认网络不能删除"),
            ResourceTask::NetworkRemove if data.networks.iter().any(|n| Some(n.name.as_str()) == target && n.endpoints.parse::<u64>().unwrap_or(0) > 0) => Some("网络仍有容器连接，请先断开"),
            ResourceTask::NetworkConnect if data.boxes.is_empty() => Some("请先创建一个容器"),
            ResourceTask::NetworkDisconnect if data.networks.iter().any(|n| Some(n.name.as_str()) == target && n.endpoints == "0") => Some("此网络没有已连接的容器"),
            ResourceTask::VolumeRemove if data.volumes.iter().any(|v| Some(v.name.as_str()) == target && !matches!(v.in_use_by.trim(), "" | "-" | "none" | "0")) => Some("卷仍被容器使用，请先解除挂载"),
            ResourceTask::SnapshotPrune if data.snapshots.is_empty() => Some("没有可清理的快照"),
            ResourceTask::PoolStart if data.pool_running == Some(true) || !data.pool.is_empty() => Some("预热池已经启动，请先停止再更改配置"),
            ResourceTask::PoolStop if data.pool_running != Some(true) && data.pool.is_empty() => Some("预热池尚未启动"),
            ResourceTask::ComposeStop | ResourceTask::ComposeRestart if target.is_some_and(|name| data.compose.iter().any(|c| c.name == name && c.status == "stopped")) => Some("项目已经停止，请先启动"),
            ResourceTask::ComposeUp if target.is_some_and(|name| data.compose.iter().any(|c| c.name == name && c.status == "running")) => Some("项目已经运行"),
            _ => None,
        }
    }

    fn begin_refresh(&mut self, full: bool) -> u64 {
        let version = &mut self.refresh_versions[usize::from(full)];
        *version = version.wrapping_add(1);
        *version
    }

    fn apply_refresh(&mut self, version: u64, patch: RuntimePatch) -> bool {
        let full = matches!(patch, RuntimePatch::Full { .. });
        if self.refresh_versions[usize::from(full)] != version || self.probe_frozen { return false; }
        self.apply(patch);
        true
    }

    fn clamp_volume_page(&mut self, query: &str) {
        let count = self.data.volumes.iter().filter(|r| matches_query(query, &[&r.name, &r.driver, &r.in_use_by])).count();
        if let Some(page) = self.table_page.get_mut("卷") { *page = (*page).min(count.div_ceil(VOLUME_PAGE_SIZE).saturating_sub(1)); }
    }

    fn replace_build_records(&mut self, records: Vec<kbox::BuildRecord>) {
        let selected = self.selected_build.and_then(|index| self.builds.get(index)).map(|b| b.id.clone());
        self.selected_build = match selected {
            Some(id) => records.iter().position(|b| b.id == id),
            None => records.len().checked_sub(1),
        };
        self.builds = records;
    }

    fn log_active(&self, name: &str, generation: u64) -> bool {
        self.log_follow && !self.streams_suspended && !self.probe_frozen
            && self.log_generation == generation && self.selected_box.as_deref() == Some(name)
    }

    fn receive_log(&mut self, name: &str, generation: u64, line: String) {
        if !self.log_active(name, generation) { return; }
        self.log_lines.push_back(line);
        while self.log_lines.len() > 300 { self.log_lines.pop_front(); }
    }

    fn action_reason(&self, argv: &[String]) -> Option<String> {
        let verb = argv.first()?.as_str();
        let sub = argv.get(1).map(String::as_str).unwrap_or_default();
        let stale = |source: &str| self.data.errors.keys().any(|key| key.ends_with(&format!(":{source}")))
            .then(|| format!("无法核对{source}的最新状态，请刷新成功后重试"));
        if matches!(verb, "start" | "stop" | "restart" | "pause" | "unpause" | "kill" | "rm" | "exec") {
            if let Some(error) = stale("boxes") { return Some(error); }
            let names: Vec<&str> = if verb == "exec" { vec![sub] } else { argv.iter().skip(1).filter(|arg| !arg.starts_with('-')).map(String::as_str).collect() };
            for name in names {
                if let Some(reason) = box_action_reason(self.data.boxes.iter().find(|b| b.label() == name), verb, false) {
                    return Some(format!("{name}：{reason}"));
                }
            }
        }
        if matches!(verb, "rmi" | "push" | "tag") {
            if let Some(error) = stale("images") { return Some(error); }
            let names: Vec<&str> = if verb == "rmi" { argv.iter().skip(1).filter(|arg| !arg.starts_with('-')).map(String::as_str).collect() } else { vec![sub] };
            for name in names {
                if !self.data.images.iter().any(|image| image.reference() == name) { return Some(format!("镜像 {name} 已不存在，请刷新后重试")); }
            }
        }
        let task = match (verb, sub) {
            ("network", "rm") => Some((ResourceTask::NetworkRemove, argv.get(2))),
            ("network", "connect") => Some((ResourceTask::NetworkConnect, argv.get(2))),
            ("network", "disconnect") => Some((ResourceTask::NetworkDisconnect, argv.get(2))),
            ("volume", "rm") => Some((ResourceTask::VolumeRemove, argv.get(2))),
            ("snapshot", "create") => Some((ResourceTask::SnapshotCreate, argv.last())),
            ("snapshot", "restore") => Some((ResourceTask::SnapshotRestore, argv.last())),
            ("snapshot", "rm") => Some((ResourceTask::SnapshotRemove, argv.get(2))),
            ("pool", "start") => Some((ResourceTask::PoolStart, None)),
            ("pool", "stop") => Some((ResourceTask::PoolStop, None)),
            _ => None,
        };
        if let Some((task, target)) = task {
            let source = match task.dialog() { RuntimeDialog::NetworkActions => "networks", RuntimeDialog::VolumeActions => "volumes", RuntimeDialog::PoolActions => "pool", _ if task == ResourceTask::SnapshotCreate => "boxes", _ => "snapshots" };
            if let Some(error) = stale(source) { return Some(error); }
            if let Some(reason) = self.task_reason(task, target.map(String::as_str)) { return Some(reason.into()); }
            if matches!(task, ResourceTask::NetworkConnect | ResourceTask::NetworkDisconnect) {
                if let Some(error) = stale("boxes") { return Some(error); }
                let name = argv.get(3)?;
                if !self.data.boxes.iter().any(|b| b.label() == name) { return Some(format!("容器 {name} 已不存在，请刷新后重试")); }
            }
            if task == ResourceTask::SnapshotRestore {
                if let Some(error) = stale("boxes") { return Some(error); }
                if let Some(name) = argv.iter().position(|arg| arg == "--name").and_then(|i| argv.get(i + 1)) {
                    if self.data.boxes.iter().any(|b| b.label() == name) { return Some(format!("容器名称 {name} 已被占用，请使用新名称")); }
                }
            }
        }
        if verb == "compose" {
            if let Some(name) = argv.iter().position(|arg| arg == "-p").and_then(|i| argv.get(i + 1)) {
                let command = argv.iter().position(|arg| arg == "-f").and_then(|i| argv.get(i + 2)).map(String::as_str);
                let task = match command {
                    Some("up") => Some(ResourceTask::ComposeUp), Some("stop") => Some(ResourceTask::ComposeStop),
                    Some("down") => Some(ResourceTask::ComposeDown), Some("restart") => Some(ResourceTask::ComposeRestart),
                    Some("logs") => Some(ResourceTask::ComposeLogs), _ => None,
                };
                if let Some(task) = task {
                    if let Some(error) = stale("compose") { return Some(error); }
                    if let Some(reason) = self.task_reason(task, Some(name)) { return Some(reason.into()); }
                }
            }
        }
        None
    }

    /// Apply an incremental patch without discarding data from the other scope.
    pub fn apply(&mut self, patch: RuntimePatch) {
        if self.probe_frozen {
            // A screenshot-only state preset owns the view; a late background
            // poll would otherwise replace the injected rows mid-capture.
            return;
        }
        let (scope, errors, at): (&str, Vec<(String, String)>, String) = match patch {
            RuntimePatch::Core { boxes, pool, pool_running, stats, at, errors } => {
                let failed: HashSet<&str> = errors.iter().map(|(key, _)| key.as_str()).collect();
                if !failed.contains("boxes") {
                    self.checked.retain(|name| boxes.iter().any(|b| b.label() == name));
                    if self.selected_box.as_ref().is_some_and(|name| !boxes.iter().any(|b| b.label() == name)) { self.selected_box = None; }
                    self.data.boxes = boxes;
                }
                if !failed.contains("pool") { self.data.pool = pool; self.data.pool_running = pool_running; }
                if !failed.contains("stats") {
                    self.data.stats = stats;
                    let rows = kbox::parse_stats(&self.data.stats);
                    if !rows.is_empty() {
                        self.samples.push_back(kbox::sample_from_stats(&rows));
                        self.sample_times.push_back((Instant::now(), at.clone()));
                        while self.samples.len() > 64 { self.samples.pop_front(); }
                        while self.sample_times.len() > 64 { self.sample_times.pop_front(); }
                    }
                }
                for key in ["boxes", "pool", "stats"] {
                    if !failed.contains(key) { self.updated_at.insert(key, at.clone()); }
                }
                self.data.core_at = at.clone();
                ("core", errors, at)
            }
            RuntimePatch::Full { version, info, images, snapshots, networks, volumes, compose, df, at, errors } => {
                let failed: HashSet<&str> = errors.iter().map(|(key, _)| key.as_str()).collect();
                if !failed.contains("version") { self.data.version = version; }
                if !failed.contains("info") {
                    self.data.info = info;
                    self.data.home = self.data.info_value("Home directory");
                    self.data.virtualization = self.data.info_value("Virtualization");
                    self.data.platform = self.data.info_value("Host platform");
                    self.data.backend = self.data.info_value("VM backend");
                }
                if !failed.contains("images") {
                    if self.selected_image.as_ref().is_some_and(|name| !images.iter().any(|r| r.reference() == *name)) { self.selected_image = None; }
                    self.data.images = images;
                }
                if !failed.contains("snapshots") {
                    if self.table_selected.get("快照").is_some_and(|name| !snapshots.iter().any(|r| r.name == *name)) { self.table_selected.remove("快照"); }
                    self.data.snapshots = snapshots;
                }
                if !failed.contains("networks") {
                    if self.table_selected.get("网络").is_some_and(|name| !networks.iter().any(|r| r.name == *name)) { self.table_selected.remove("网络"); }
                    self.data.networks = networks;
                }
                if !failed.contains("volumes") {
                    if self.table_selected.get("卷").is_some_and(|name| !volumes.iter().any(|r| r.name == *name)) { self.table_selected.remove("卷"); }
                    self.data.volumes = volumes;
                    self.clamp_volume_page("");
                }
                if !failed.contains("compose") {
                    if self.selected_compose.as_ref().is_some_and(|name| !compose.iter().any(|r| r.name == *name)) { self.selected_compose = None; }
                    self.data.compose = compose;
                }
                if !failed.contains("df") { self.data.df = df; }
                for key in ["version", "info", "images", "snapshots", "networks", "volumes", "compose", "df"] {
                    if !failed.contains(key) { self.updated_at.insert(key, at.clone()); }
                }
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

async fn refresh_runtime(this: &gpui::WeakEntity<Root>, cx: &mut gpui::AsyncApp, full: bool) -> bool {
    let Ok(version) = this.update(cx, |this, _| this.runtime.begin_refresh(full)) else { return false; };
    let patch = if full { kbox::collect_full().await } else { kbox::collect_core().await };
    this.update(cx, |this, cx| {
        if this.runtime.apply_refresh(version, patch) { this.reconcile_runtime(cx); cx.notify(); }
    }).is_ok()
}

/// One schedule, independently versioned core/full responses, shared with manual/task refresh.
pub fn spawn_polling(cx: &mut Context<Root>) -> Task<()> {
    cx.spawn(async move |this, cx| {
        if !refresh_runtime(&this, cx, false).await || !refresh_runtime(&this, cx, true).await { return; }
        let mut ticks = 0u32;
        loop {
            let config = kbox::settings();
            let core_secs = config.core_secs.clamp(1, 300);
            let full_every = (config.full_secs.max(core_secs) / core_secs).max(1) as u32;
            if !refresh_runtime(&this, cx, false).await { break; }
            ticks += 1;
            if ticks % full_every == 0 && !refresh_runtime(&this, cx, true).await { break; }
            cx.background_executor().timer(Duration::from_secs(core_secs)).await;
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
                    this.runtime.log_follow && !this.runtime.streams_suspended && !this.runtime.probe_frozen
                        && this.runtime.detail_tab == DetailTab::Logs && matches!(this.route, Route::RuntimeDetail(RuntimeDetail::Box(_))),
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
            let stdout = child.stdout.take();
            let process = Arc::new(Mutex::new(Some(child)));
            let _ = this.update(cx, |this: &mut Root, _| this.runtime.logs_child = Some(process.clone()));
            if let Some(stdout) = stdout {
                let mut lines = BufReader::new(stdout).lines();
                loop {
                    let active = this.update(cx, |this: &mut Root, _| {
                        this.runtime.log_active(&name, generation) && this.runtime.detail_tab == DetailTab::Logs
                            && this.route == Route::RuntimeDetail(RuntimeDetail::Box(name.clone()))
                    }).unwrap_or(false);
                    if !active {
                        break;
                    }
                    match tokio::time::timeout(Duration::from_millis(600), lines.next_line()).await {
                        Ok(Ok(Some(line))) => {
                            let _ = this.update(cx, |this: &mut Root, cx| {
                                if this.runtime.detail_tab == DetailTab::Logs && this.route == Route::RuntimeDetail(RuntimeDetail::Box(name.clone())) {
                                    this.runtime.receive_log(&name, generation, line);
                                }
                                cx.notify();
                            });
                        }
                        Ok(Ok(None)) | Ok(Err(_)) => break,
                        Err(_) => continue,
                    }
                }
            }
            if let Some(mut child) = stop_stream_child(&process) { let _ = child.wait().await; }
        }
        cx.background_executor()
            .timer(Duration::from_secs(1))
            .await;
    })
}

/// Long-lived runtime event subscription. Reconnects if the stream ends.
pub fn spawn_events(cx: &mut Context<Root>) -> Task<()> {
    cx.spawn(async move |this, cx| loop {
        let Some((enabled, generation, frozen)) = this.update(cx, |this: &mut Root, _| (this.runtime.events_enabled && !this.runtime.streams_suspended, this.runtime.events_generation, this.runtime.probe_frozen)).ok() else { break; };
        if !enabled || frozen {
            cx.background_executor().timer(Duration::from_secs(1)).await;
            continue;
        }
        let mut command = tokio::process::Command::new(kbox::cli_path());
        command.args(["events", "--json"]).stdin(Stdio::null()).stdout(Stdio::piped()).stderr(Stdio::piped()).kill_on_drop(true).env("NO_COLOR", "1");
        match command.spawn() {
            Ok(mut child) => {
                let stderr = child.stderr.take().map(|mut stderr| tokio::spawn(async move {
                    let mut output = String::new();
                    let _ = stderr.read_to_string(&mut output).await;
                    output
                }));
                let stdout = child.stdout.take();
                let process = Arc::new(Mutex::new(Some(child)));
                let _ = this.update(cx, |this: &mut Root, cx| {
                    this.runtime.events_child = Some(process.clone());
                    if this.runtime.probe_frozen || this.runtime.streams_suspended || !this.runtime.events_enabled || this.runtime.events_generation != generation { return; }
                    this.runtime.events_connected = true;
                    this.runtime.events_error = None;
                    this.runtime.events_connected_at = chrono::Local::now().format("%H:%M:%S").to_string();
                    cx.notify();
                });
                let mut failure = None;
                if let Some(stdout) = stdout {
                    let mut lines = BufReader::new(stdout).lines();
                    loop {
                        let active = this.update(cx, |this: &mut Root, _| this.runtime.events_enabled && !this.runtime.streams_suspended && this.runtime.events_generation == generation && !this.runtime.probe_frozen).unwrap_or(false);
                        if !active { break; }
                        let result = tokio::select! {
                            result = lines.next_line() => result,
                            _ = tokio::time::sleep(Duration::from_secs(1)) => continue,
                        };
                        match result {
                            Ok(Some(line)) => {
                                if let Some(event) = kbox::parse_event(&line) {
                                    let _ = this.update(cx, |this: &mut Root, cx| { this.runtime.receive_event(generation, event); cx.notify(); });
                                }
                            }
                            Ok(None) => { failure = Some("事件进程已结束，正在重新订阅".to_string()); break; }
                            Err(error) => { failure = Some(format!("读取事件失败：{error}")); break; }
                        }
                    }
                }
                if let Some(mut child) = stop_stream_child(&process) { let _ = child.wait().await; }
                let error_output = match stderr { Some(task) => task.await.unwrap_or_default(), None => String::new() };
                if failure.is_some() && !error_output.trim().is_empty() { failure = Some(error_output.trim().to_string()); }
                let _ = this.update(cx, |this: &mut Root, cx| {
                    if this.runtime.probe_frozen || this.runtime.events_generation != generation { return; }
                    this.runtime.events_connected = false;
                    this.runtime.events_error = if this.runtime.events_enabled && this.runtime.events_generation == generation { failure } else { None };
                    cx.notify();
                });
            }
            Err(error) => {
                let _ = this.update(cx, |this: &mut Root, cx| {
                    if this.runtime.probe_frozen || this.runtime.events_generation != generation || this.runtime.streams_suspended { return; }
                    this.runtime.events_connected = false;
                    this.runtime.events_error = Some(format!("无法订阅事件：{error}"));
                    cx.notify();
                });
            }
        }
        cx.background_executor().timer(Duration::from_secs(3)).await;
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
    fn full_patch(volumes: Vec<kbox::VolumeRecord>, errors: Vec<(String, String)>) -> RuntimePatch {
        RuntimePatch::Full { version: "mock".into(), info: vec![], images: vec![], snapshots: vec![], networks: vec![], volumes, compose: vec![], df: vec![], at: "12:00:00".into(), errors }
    }

    fn core_patch(names: &[(&str, &str)], error: bool) -> RuntimePatch {
        RuntimePatch::Core { boxes: names.iter().map(|(name, status)| kbox::BoxRecord { name: (*name).into(), status: (*status).into(), ..Default::default() }).collect(), pool: vec![], pool_running: Some(false), stats: "[]".into(), at: "12:00:00".into(), errors: if error { vec![("boxes".into(), "new failure".into())] } else { vec![] } }
    }

    #[test]
    fn delayed_refresh_cannot_replace_new_inventory_or_clear_new_error() {
        let mut ui = RuntimeUi::default();
        let old = ui.begin_refresh(false); let new = ui.begin_refresh(false);
        assert!(ui.apply_refresh(new, core_patch(&[("new", "running")], false)));
        assert!(!ui.apply_refresh(old, core_patch(&[("old", "stopped")], false)));
        assert_eq!(ui.data.boxes[0].name, "new");
        let old = ui.begin_refresh(false); let new = ui.begin_refresh(false);
        assert!(ui.apply_refresh(new, core_patch(&[], true)));
        assert!(!ui.apply_refresh(old, core_patch(&[("late-success", "running")], false)));
        assert_eq!(ui.data.boxes[0].name, "new");
        assert!(ui.data.errors.contains_key("core:boxes"));
        let full = ui.begin_refresh(true); ui.begin_refresh(false);
        assert!(ui.apply_refresh(full, full_patch(vec![], vec![])), "core/full identities are independent");
    }

    #[test]
    fn live_action_rechecks_identity_state_and_uncertain_inventory() {
        let mut ui = RuntimeUi::default(); ui.data.installed = true;
        ui.apply(core_patch(&[("a", "running"), ("b", "running")], false));
        let stop = vec!["stop".into(), "b".into()];
        assert!(ui.action_reason(&stop).is_none());
        ui.data.boxes.reverse();
        assert!(ui.action_reason(&stop).is_none(), "reordering keeps the named target");
        ui.data.boxes[0].status = "stopped".into();
        assert!(ui.action_reason(&stop).unwrap().contains("已经停止"));
        ui.data.boxes.retain(|b| b.name != "b");
        assert!(ui.action_reason(&["rm".into(), "-f".into(), "b".into()]).unwrap().contains("不存在"));
        ui.data.errors.insert("core:boxes".into(), "timeout".into());
        assert!(ui.action_reason(&["stop".into(), "a".into()]).unwrap().contains("无法核对"));
        ui.data.installed = true;
        assert!(ui.task_reason(ResourceTask::NetworkRemove, Some("gone")).unwrap().contains("不存在"));
        ui.data.errors.clear();
        ui.data.compose.push(kbox::ComposeRecord { name: "stop".into(), status: "stopped".into(), ..Default::default() });
        let form = HashMap::from([("compose_project", "stop".into()), ("compose_file", "/tmp/compose.yml".into())]);
        assert!(ui.action_reason(&ResourceTask::ComposeLogs.argv(&form).unwrap()).is_none(), "a project name must not be parsed as its operation");
        assert!(ui.action_reason(&ResourceTask::ComposeStop.argv(&form).unwrap()).unwrap().contains("已经停止"));
        ui.data.compose[0].status = "running".into();
        assert!(ui.action_reason(&ResourceTask::ComposeUp.argv(&form).unwrap()).unwrap().contains("已经运行"));
    }

    #[test]
    fn build_selection_survives_new_records_and_pruning_by_id() {
        let mut ui = RuntimeUi::default();
        let record = |id: &str| kbox::BuildRecord { id: id.into(), ..Default::default() };
        ui.builds = vec![record("a"), record("b")]; ui.selected_build = Some(1);
        ui.replace_build_records(vec![record("b"), record("c")]);
        assert_eq!(ui.selected_build, Some(0));
        ui.replace_build_records(vec![record("c"), record("d")]);
        assert_eq!(ui.selected_build, None);
    }

    #[test]
    fn stale_stream_lines_are_rejected_and_histories_remain_bounded() {
        let mut ui = RuntimeUi::default(); ui.events_enabled = true;
        ui.events_generation = 2;
        ui.receive_event(1, kbox::RuntimeEvent::default()); assert!(ui.events.is_empty());
        ui.receive_event(2, kbox::RuntimeEvent::default()); assert_eq!(ui.events.len(), 1);
        ui.selected_box = Some("new".into()); ui.log_follow = true; ui.log_generation = 3;
        ui.receive_log("old", 3, "old target".into());
        ui.receive_log("new", 2, "old generation".into()); assert!(ui.log_lines.is_empty());
        for _ in 0..350 { ui.receive_log("new", 3, "line".into()); }
        assert_eq!(ui.log_lines.len(), 300);
        ui.streams_suspended = true;
        ui.receive_event(2, kbox::RuntimeEvent::default()); assert_eq!(ui.events.len(), 1);
        ui.receive_log("new", 3, "hidden window".into()); assert_eq!(ui.log_lines.len(), 300);
    }

    #[test]
    fn shrinking_inventory_prunes_absent_selection_and_page_but_failure_keeps_context() {
        let mut ui = RuntimeUi::default();
        ui.selected_image = Some("deleted-image".into());
        ui.table_selected.insert("卷", "deleted-volume".into());
        ui.table_page.insert("卷", 4);
        ui.apply(full_patch(vec![], vec![("images".into(), "failed".into()), ("volumes".into(), "failed".into())]));
        assert_eq!(ui.selected_image.as_deref(), Some("deleted-image"));
        assert_eq!(ui.table_selected.get("卷").map(String::as_str), Some("deleted-volume"));
        assert_eq!(ui.table_page["卷"], 4);
        ui.apply(full_patch(vec![kbox::VolumeRecord { name: "only-volume".into(), ..Default::default() }], vec![]));
        assert!(ui.selected_image.is_none());
        assert!(!ui.table_selected.contains_key("卷"));
        assert_eq!(ui.table_page["卷"], 0);
    }

    #[test]
    fn reopening_same_task_keeps_draft_but_changing_target_resets_context() {
        let mut ui = RuntimeUi::default();
        ui.resource_task = ResourceTask::NetworkCreate;
        ui.form.insert("net_name", "draft".into());
        ui.dismiss_dialog();
        assert!(ui.select_resource_task(ResourceTask::NetworkCreate, None, "net_name"));
        assert!(!ui.select_resource_task(ResourceTask::NetworkConnect, Some("new-network"), "net_name"));
        ui.form.insert("net_name", "new-network".into());
        assert!(ui.select_resource_task(ResourceTask::NetworkConnect, Some("new-network"), "net_name"));
        assert!(!ui.select_resource_task(ResourceTask::NetworkConnect, Some("other-network"), "net_name"));
    }

    #[test]
    fn preference_mapping_restarts_without_transient_state() {
        use crate::runtime::preferences::{Preferences, Sort};
        let path = std::env::temp_dir().join(format!("kstudio-ui-prefs-{}-{}", std::process::id(), chrono::Utc::now().timestamp_nanos_opt().unwrap()));
        let mut ui = RuntimeUi::load_preferences(path.clone());
        ui.last_page = RuntimePage::Images;
        ui.container_view = RuntimePage::Snapshots;
        ui.box_filter = BoxFilter::Stopped;
        ui.detail_width = 420.;
        ui.sort_table("镜像", 2); ui.sort_table("镜像", 2);
        ui.checked.insert("session-only".into());
        ui.query = "private query".into();
        ui.pending = Some(vec!["rm".into(), "do-not-replay".into()]);
        ui.save_preferences().unwrap();
        let restored = RuntimeUi::load_preferences(path.clone());
        assert_eq!(restored.last_page, RuntimePage::Images);
        assert_eq!(restored.container_view, RuntimePage::Snapshots);
        assert_eq!(restored.box_filter, BoxFilter::Stopped);
        assert_eq!(restored.table_sort["镜像"], (2, true));
        assert_eq!(restored.detail_width, 420.);
        assert!(restored.checked.is_empty() && restored.query.is_empty() && restored.pending.is_none());
        assert!(restored.operations.is_empty() && !restored.busy);
        let json = std::fs::read_to_string(&path).unwrap();
        ui.probe_frozen = true;
        ui.detail_width = 221.;
        ui.save_preferences().unwrap();
        assert_eq!(std::fs::read_to_string(&path).unwrap(), json, "screenshot presets must stay in memory");
        assert!(json.contains("reference") == false && !json.contains("镜像") && !json.contains("session-only") && !json.contains("do-not-replay"));
        std::fs::remove_file(path).unwrap();
        let mut fallback = RuntimeUi::default();
        fallback.apply_preferences(&Preferences {
            last_view: "removed-page".into(), container_view: "images".into(), box_filter: "unknown".into(), detail_width: 10.,
            table_sort: std::collections::BTreeMap::from([("images".into(), Sort { column: "removed-column".into(), descending: true })]), ..Default::default()
        });
        assert_eq!(fallback.last_page, RuntimePage::Overview);
        assert_eq!(fallback.container_view, RuntimePage::Boxes);
        assert_eq!(fallback.box_filter, BoxFilter::All);
        assert_eq!(fallback.detail_width, 220.);
        assert!(fallback.table_sort.is_empty());
    }

    #[test]
    fn preference_reload_applies_only_preferences_and_keeps_live_work() {
        use crate::runtime::preferences::Preferences;
        let path = std::env::temp_dir().join(format!("kstudio-ui-reload-{}-{}", std::process::id(), chrono::Utc::now().timestamp_nanos_opt().unwrap()));
        std::fs::write(&path, "broken json").unwrap();
        let mut ui = RuntimeUi::load_preferences(path.clone());
        ui.query = "keep this query".into();
        ui.form.insert("build_tag", "keep-this-draft".into());
        ui.checked.insert("selected-object".into());
        ui.table_sort.insert("镜像", (2, true));
        assert!(ui.begin_operation(42, vec!["pull".into(), "example/image".into()]));
        let prefs = Preferences { last_view: "images".into(), detail_width: 410., ..Default::default() };
        let bytes = serde_json::to_vec(&prefs).unwrap();
        std::fs::write(&path, &bytes).unwrap();
        ui.reload_preferences().unwrap();
        assert_eq!(ui.last_page, RuntimePage::Images);
        assert_eq!(ui.detail_width, 410.);
        assert!(ui.table_sort.is_empty(), "removed saved sorts must not leave old live sorts");
        assert_eq!(ui.query, "keep this query");
        assert_eq!(ui.form["build_tag"], "keep-this-draft");
        assert!(ui.checked.contains("selected-object"));
        assert!(ui.busy && ui.operations.len() == 1 && ui.operations[0].id == 42);
        assert_eq!(std::fs::read(&path).unwrap(), bytes);
        std::fs::write(&path, "broken again").unwrap();
        assert!(ui.reload_preferences().is_err());
        assert_eq!(ui.last_page, RuntimePage::Images);
        assert_eq!(ui.detail_width, 410.);
        assert!(ui.busy && ui.operations.len() == 1);
        std::fs::remove_file(path).unwrap();
    }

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
    } else if label.contains("恢复快照") {
        "undo-2"
    } else if label.contains("恢复") || label.contains("继续运行") {
        "step-forward"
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
        "tag"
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
    ("restore_name", "恢复后的新容器名称"),
    ("snap_keep", "例如 5"),
    ("compose_file", "本机配置文件的完整路径"),
    ("compose_project", "留空使用配置文件所在目录名"),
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

fn valid_subnet(value: &str) -> bool {
    value.split_once('/').is_some_and(|(address, prefix)| {
        address.parse::<std::net::Ipv4Addr>().is_ok() && prefix.parse::<u8>().is_ok_and(|n| n <= 32)
    })
}

fn resource_menu_button(kind: &str, name: String, cx: &mut Context<Root>) -> Button {
        let kind = kind.to_string();
        Button::icon_only(SharedString::from(format!("resource-menu-{kind}-{name}")), "ellipsis")
            .tooltip("资源操作")
            .on_click(cx.listener(move |this, event: &gpui::ClickEvent, _, cx| {
                cx.stop_propagation();
                this.open_menu(super::menu::MenuTarget::RuntimeResource { kind: kind.clone(), name: name.clone() }, event.position(), cx);
            }))
    }


fn matches_query(query: &str, fields: &[&str]) -> bool {
    let needle = query.trim().to_lowercase();
    needle.is_empty() || fields.iter().any(|f| f.to_lowercase().contains(&needle))
}

pub(super) fn box_action_reason(record: Option<&kbox::BoxRecord>, verb: &str, busy: bool) -> Option<&'static str> {
    if busy { return Some("另一个运行时任务正在执行"); }
    let Some(record) = record else { return Some("容器已不存在，请刷新列表"); };
    let status = record.status.to_lowercase();
    if status.trim().is_empty() || status == "unknown" { return Some("容器状态未知，请先刷新"); }
    let paused = status.contains("paused");
    let running = record.running() && !paused;
    if status.contains("starting") || status.contains("stopping") || status.contains("restarting") {
        return Some("容器正在切换状态，请稍候刷新");
    }
    match verb {
        "start" if running => Some("容器已经运行"),
        "start" if paused => Some("容器已暂停，请继续运行"),
        "stop" | "kill" if !running && !paused => Some("容器已经停止"),
        "restart" | "pause" | "exec" if !running => Some("此操作需要运行中的容器"),
        "unpause" if !paused => Some("容器没有暂停"),
        "snapshot" if running || paused => Some("请先停止容器再创建快照"),
        "update" if running || paused => Some("请先停止容器；CPU 和内存不能在线调整"),
        _ => None,
    }
}

pub(super) fn box_primary(record: &kbox::BoxRecord) -> (&'static str, &'static str, &'static str) {
    if record.status.to_lowercase().contains("paused") { ("unpause", "继续运行", "step-forward") }
    else if record.running() { ("stop", "停止", "square") }
    else { ("start", "启动", "play") }
}

fn text(value: impl Into<SharedString>) -> gpui::Div {
    div().child(value.into())
}

fn row(theme: &Theme, label: String, value: String) -> AnyElement {
    let value_id = SharedString::from(format!("runtime-value-{label}"));
    let full_value = value.clone();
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
                .id(value_id)
                .tooltip(move |window, cx| kit::Tooltip::view(full_value.clone().into(), window, cx))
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
        return kit::empty_state(theme, "info", "暂无数据").text_color(theme.text_muted).into_any_element();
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
        return kit::empty_state(theme, "layers", "暂无层历史").text_color(theme.text_muted).into_any_element();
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
        "网络" => "network",
        "卷" => "hard-drive",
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
        ImageDetailTab::Overview => "eye",
        ImageDetailTab::Layers => "layers",
        ImageDetailTab::Config => "sliders-horizontal",
        ImageDetailTab::Raw => "code",
    }
}

fn metric(theme: &Theme, label: &'static str, value: String, foot: impl Into<SharedString>) -> AnyElement {
    let icon_name = metric_icon(label);
    div()
        .flex_1().flex_basis(px(200.)).min_w(px(0.))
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
        // Foot links/hints are body chrome on cards — use muted, not placeholder
        // (placeholder vs surface is ~2.9:1 and fails the pixel contrast audit).
        .child(text(foot).text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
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
        .flex_1().flex_basis(px(160.)).min_w(px(0.))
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
    selected: Option<&str>,
    cx: &mut Context<Root>,
) -> AnyElement {
    table_card_action(
        theme, title, headers, records, empty, cells, None, detail, sort, show_all, selected, cx,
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
    selected: Option<&str>,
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
        selected,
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
    selected: Option<&str>,
    cx: &mut Context<Root>,
) -> AnyElement {
    table_card_impl(
        theme, title, headers, records, empty, cells, action, detail, sort, show_all, selected, None, 0,
        None, cx,
    )
}

fn table_order(values: &[Vec<String>], sort: Option<(usize, bool)>) -> Vec<usize> {
    let mut order: Vec<usize> = (0..values.len()).collect();
    if let Some((column, descending)) = sort {
        order.sort_by(|a, b| {
            let a = values[*a].get(column).map(String::as_str).unwrap_or("");
            let b = values[*b].get(column).map(String::as_str).unwrap_or("");
            let cmp = match (a.parse::<f64>(), b.parse::<f64>()) {
                (Ok(a), Ok(b)) => a.total_cmp(&b),
                _ => a.to_lowercase().cmp(&b.to_lowercase()),
            };
            if descending { cmp.reverse() } else { cmp }
        });
    }
    order
}

fn table_headers(theme: &Theme, title: &'static str, headers: &[&str], sort: Option<(usize, bool)>, widths: Option<&'static [Option<f32>]>, cx: &mut Context<Root>) -> gpui::Div {
    // Surface strip + border so column labels read as a header, not another data row.
    div().flex().items_center().gap(px(10.)).px(px(6.)).py(px(6.)).border_b_1().border_color(theme.border_variant).bg(theme.surface)
        .children(headers.iter().enumerate().map(|(column, label)| {
            let active = sort.is_some_and(|(c, _)| c == column);
            let mark = if active { if sort.unwrap().1 { " ↓" } else { " ↑" } } else { "" };
            super::table::header_cell(theme, title, column, label, mark, active, widths)
                .on_click(cx.listener(move |this, _, _, cx| {
                    this.runtime.sort_table(title, column);
                    this.save_runtime_preferences(cx);
                    cx.notify();
                })).into_any_element()
        }))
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
    selected: Option<&str>,
    widths: Option<&'static [Option<f32>]>,
    page: usize,
    page_size: Option<usize>,
    cx: &mut Context<Root>,
) -> AnyElement {
    let mut body = card(theme).p(px(14.)).flex().flex_col().gap(px(8.));
    body = body.child(super::table::title_row(theme, title, records.len(), action));
    if records.is_empty() {
        // no-cta: shared table; each caller adds its own CTA after the card.
        body = body.child(kit::empty_state(theme, super::table::table_icon(title), empty).text_color(theme.text_muted));
        return body.into_any_element();
    }

    let values: Vec<Vec<String>> = records.iter().map(cells).collect();
    let order = table_order(&values, sort);
    let header = table_headers(theme, title, headers, sort, widths, cx)
        .child(div().w(px(36.)).flex_none());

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
            let mut line = super::table::row_container(theme, title, idx, detail.is_some())
                .id(SharedString::from(format!("table-{title}-resource-{}", vals.first().map(String::as_str).unwrap_or_default())))
                .focusable().tab_stop(true).focus(|s| s.bg(theme.element_selected))
                .when(selected.is_some_and(|s| vals.first().is_some_and(|v| v == s)), |d| d.bg(theme.element_selected));
            line = line.children(super::table::data_cells(theme, title, idx, vals, widths));
            if let Some(make) = detail {
                let route = make(&records[idx]);
                line = line.on_click(cx.listener(move |this, _, _, cx| {
                    this.open_detail_route(route.clone(), cx);
                }));
            }
            if detail.is_none() {
                let key = vals.first().cloned().unwrap_or_default();
                line = line.on_click(cx.listener(move |this, _, _, cx| {
                    this.runtime.table_selected.insert(title, key.clone());
                    cx.notify();
                }));
            }
            // Every resource table shares the same right-click actions: copy
            // the row's name or a ready-to-run inspect / logs command.
            let row_name = vals.first().cloned().unwrap_or_default();
            let row_kind = match title {
                "容器" | "容器用量" => "container",
                "镜像" | "全部镜像" => "image",
                "网络" => "network",
                "卷" => "volume",
                "快照" => "snapshot",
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
            line = line.child(resource_menu_button(&menu_kind, menu_name, cx));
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
    fn reconcile_runtime(&mut self, cx: &mut Context<Self>) {
        if self.runtime.page_errors(RuntimePage::Volume).is_empty() {
            let query = if self.route == Route::Runtime(RuntimePage::Volume) { self.runtime.query.clone() }
                else { self.runtime.lists.get(&RuntimePage::Volume).map(|s| s.query.clone()).unwrap_or_default() };
            self.runtime.clamp_volume_page(&query);
        }
        if self.runtime.dialog != RuntimeDialog::None { return; }
        let Route::RuntimeDetail(detail) = self.route.clone() else { return; };
        let page = detail.parent();
        let source = page.sources().first().copied().unwrap_or("");
        if !self.runtime.updated_at.contains_key(source) || !self.runtime.page_errors(page).is_empty() { return; }
        let exists = match &detail {
            RuntimeDetail::Box(name) => self.runtime.data.boxes.iter().any(|r| r.label() == name),
            RuntimeDetail::Image(name) => self.runtime.data.images.iter().any(|r| r.reference() == *name),
            RuntimeDetail::Network(name) => self.runtime.data.networks.iter().any(|r| r.name == *name),
            RuntimeDetail::Volume(name) => self.runtime.data.volumes.iter().any(|r| r.name == *name),
            RuntimeDetail::Compose(name) => self.runtime.data.compose.iter().any(|r| r.name == *name),
            RuntimeDetail::Build(name) => self.runtime.builds.iter().any(|r| r.id == *name),
        };
        if !exists {
            self.runtime.detail_generation = self.runtime.detail_generation.wrapping_add(1);
            self.show(Route::Runtime(self.runtime.detail_origin.unwrap_or(page)), cx);
            self.refocus = true;
            self.set_notice(NoticeLevel::Info, format!("{} 已不存在，已返回列表", detail.key()), cx);
        }
    }

    pub(super) fn save_runtime_preferences(&mut self, cx: &mut Context<Self>) {
        if let Err(error) = self.runtime.save_preferences() {
            if self.runtime.preferences.as_ref().is_some_and(|store| store.load_error.is_some()) {
                cx.notify();
            } else {
                self.set_notice(NoticeLevel::Error, format!("{error:#}"), cx);
            }
        }
    }

    fn reload_runtime_preferences(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.runtime.dialog != RuntimeDialog::None || self.modal.is_some()
            || self.settings_popup_open || self.palette.is_some() || self.context_menu.is_some() {
            self.set_notice(NoticeLevel::Info, "先关闭当前表单或浮层，再重新读取偏好；草稿会保留", cx);
            return;
        }
        match self.runtime.reload_preferences() {
            Ok(()) => {
                self.navigate(Route::Runtime(self.runtime.last_page), window, cx);
                self.set_notice(NoticeLevel::Success, "已应用保存的视图与布局，偏好自动保存已恢复", cx);
            }
            Err(_) => cx.notify(),
        }
    }

    fn runtime_preferences_card(&self, theme: &Theme, cx: &mut Context<Self>) -> Option<AnyElement> {
        let error = self.runtime.preferences.as_ref()?.load_error.clone()?;
        Some(card(theme).p(px(14.)).gap(px(10.)).bg(theme.error.opacity(0.08))
            .child(section_title_with_icon(theme, "运行时偏好未载入", None, "triangle-alert"))
            .child(text(error).text_size(px(arc::TEXT_XS)).text_color(theme.error))
            .child(text("修复文件后重新读取，将应用保存的视图与布局；当前任务和表单草稿保留。")
                .text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
            .child(div().flex().flex_wrap().items_center().gap(px(8.))
                .child(Button::new("runtime-preferences-reload", "重新读取偏好")
                    .icon("file").style(ButtonStyle::Outlined)
                    .on_click(cx.listener(|this, _, window, cx| this.reload_runtime_preferences(window, cx)))))
            .into_any_element())
    }

    pub(super) fn reload_runtime_detail(&mut self, cx: &mut Context<Self>) {
        match self.route.clone() {
            Route::RuntimeDetail(RuntimeDetail::Box(_)) => self.load_detail(cx),
            Route::RuntimeDetail(RuntimeDetail::Image(_)) => self.load_image_detail(cx),
            Route::RuntimeDetail(RuntimeDetail::Compose(_)) => self.load_compose_services(cx),
            Route::RuntimeDetail(detail @ (RuntimeDetail::Network(_) | RuntimeDetail::Volume(_))) => self.load_resource_detail(&detail, cx),
            _ => {},
        }
    }

    pub(super) fn prepare_runtime_navigation(&mut self, next: &Route, cx: &mut Context<Self>) {
        if let Route::Runtime(page) = self.route {
            self.runtime.remember_list(page, self.page_scroll.clone());
            if matches!(next, Route::RuntimeDetail(_)) {
                self.runtime.detail_origin = Some(page);
            }
        }
        match next {
            Route::Runtime(page) => {
                self.runtime.last_page = *page;
                if RuntimePage::CONTAINER_VIEWS.contains(page) { self.runtime.container_view = *page; }
                self.save_runtime_preferences(cx);
                self.page_scroll = self.runtime.restore_list(*page);
                let query = self.runtime.query.clone();
                self.runtime_filter.update(cx, |f, cx| f.set_text(query, cx));
            }
            Route::RuntimeDetail(detail) => {
                self.page_scroll = ScrollHandle::new();
                if !matches!(self.route, Route::RuntimeDetail(_)) {
                    self.runtime.query.clear();
                    self.runtime.search_expanded = false;
                    self.runtime_filter.update(cx, |f, cx| f.set_text("", cx));
                }
                // A dock selection must not borrow the previous resource's
                // cached content. The route supplies the selected identity.
                match detail {
                    RuntimeDetail::Box(name) => {
                        if self.runtime.selected_box.as_deref() != Some(name) {
                            self.runtime.log_generation = self.runtime.log_generation.wrapping_add(1);
                            self.runtime.log_lines.clear();
                        }
                        self.runtime.selected_box = Some(name.clone());
                    }
                    RuntimeDetail::Image(name) => self.runtime.selected_image = Some(name.clone()),
                    RuntimeDetail::Compose(name) => self.runtime.selected_compose = Some(name.clone()),
                    _ => {},
                }
                let table = match detail {
                    RuntimeDetail::Network(_) => "网络", RuntimeDetail::Volume(_) => "卷", _ => "",
                };
                if !table.is_empty() { self.runtime.table_selected.insert(table, detail.key().into()); }
            }
            _ => self.page_scroll = ScrollHandle::new(),
        }
        self.runtime.dialog = RuntimeDialog::None;
        self.runtime_dialog_seen = RuntimeDialog::None;
        self.runtime.pending = None;
        self.context_menu = None;
    }

    pub(super) fn resource_task_reason(&self, task: ResourceTask, target: Option<&str>) -> Option<&'static str> {
        self.runtime.task_reason(task, target)
    }

    pub(super) fn open_runtime_dialog(&mut self, dialog: RuntimeDialog, cx: &mut Context<Self>) {
        let task = match dialog {
            RuntimeDialog::NetworkActions => ResourceTask::NetworkCreate,
            RuntimeDialog::VolumeActions => ResourceTask::VolumeCreate,
            RuntimeDialog::SnapshotActions => ResourceTask::SnapshotCreate,
            RuntimeDialog::PoolActions => ResourceTask::PoolStart,
            RuntimeDialog::ComposeActions => ResourceTask::ComposeUp,
            _ => {
                if dialog == RuntimeDialog::Run { self.runtime.run_source_image = None; }
                self.runtime.dialog = dialog;
                cx.notify();
                return;
            }
        };
        self.open_resource_task(task, None, cx);
    }

    pub(super) fn open_resource_task(&mut self, task: ResourceTask, target: Option<&str>, cx: &mut Context<Self>) {
        if let Some(reason) = self.resource_task_reason(task, target) {
            self.set_notice(NoticeLevel::Info, reason, cx);
            return;
        }
        self.runtime.form_errors.clear();
        for (key, value) in [
            ("net_subnet", "10.89.0.0/24"), ("net_driver", "bridge"),
            ("net_isolation", "none"), ("snap_keep", "5"),
        ] {
            if self.form_value(key).is_empty() {
                self.set_run_form_field(key, value, cx);
            }
        }
        let key = match task {
            ResourceTask::NetworkCreate | ResourceTask::NetworkRemove | ResourceTask::NetworkConnect | ResourceTask::NetworkDisconnect => "net_name",
            ResourceTask::VolumeCreate | ResourceTask::VolumeRemove => "vol_name",
            ResourceTask::SnapshotCreate => "snap_box",
            ResourceTask::SnapshotRestore | ResourceTask::SnapshotRemove => "snap_name",
            ResourceTask::PoolStart => "pool_image",
            _ => "compose_project",
        };
        let keep_draft = self.runtime.select_resource_task(task, target, key);
        let default_box = (task == ResourceTask::SnapshotCreate).then(|| self.runtime.data.boxes.iter()
            .find(|b| box_action_reason(Some(b), "snapshot", false).is_none()).map(|b| b.label().to_string())).flatten();
        if !keep_draft || self.form_value(key).is_empty() {
            self.set_run_form_field(key, target.or(default_box.as_deref()).unwrap_or_default(), cx);
        }
        if task == ResourceTask::SnapshotRestore && (!keep_draft || self.form_value("restore_name").is_empty()) {
            let source = target.and_then(|name| self.runtime.data.snapshots.iter().find(|s| s.name == name))
                .map(|s| format!("{}-restored", s.source)).unwrap_or_default();
            self.set_run_form_field("restore_name", &source, cx);
        }
        if !keep_draft && task == ResourceTask::SnapshotCreate { self.set_run_form_field("snap_name", "", cx); }
        if !keep_draft && matches!(task, ResourceTask::NetworkConnect | ResourceTask::NetworkDisconnect) { self.set_run_form_field("connect_box", "", cx); }
        if task.dialog() == RuntimeDialog::ComposeActions && (!keep_draft || self.form_value("compose_file").is_empty()) {
            let file = target.and_then(|p| self.runtime.compose_files.get(p)).cloned().unwrap_or_default();
            self.set_run_form_field("compose_file", &file, cx);
        }
        for (key, _) in task.fields() {
            let value = self.form_value(key);
            self.set_run_form_field(key, &value, cx);
        }
        if task.action().3 && (task.fields().is_empty() || (target.is_some() && task.fields().len() == 1)) {
            if let Ok(argv) = task.argv(&self.runtime.form) {
                self.runtime_start(argv, cx);
                return;
            }
        }
        self.runtime.dialog = task.dialog();
        cx.notify();
    }

    fn resource_task_card(&self, theme: &Theme) -> AnyElement {
        div().flex().flex_col().gap(px(14.))
            .children(self.runtime.resource_task.fields().iter().map(|(key, label)| self.form_field(theme, key, label)))
            .into_any_element()
    }

    fn submit_resource_task(&mut self, cx: &mut Context<Self>) {
        let task = self.runtime.resource_task;
        self.runtime.form_errors.clear();
        for (key, label) in task.fields() {
            let value = self.form_value(key);
            if value.trim().is_empty() && *key != "compose_project" {
                self.runtime.form_errors.insert(key, format!("请填写{label}"));
            } else if value.trim().starts_with('-') {
                self.runtime.form_errors.insert(key, "不能以 - 开头".into());
            }
        }
        match task {
            ResourceTask::NetworkCreate => {
                let value = self.form_value("net_subnet");
                if !valid_subnet(&value) {
                    self.runtime.form_errors.insert("net_subnet", "请填写 IPv4 子网，例如 10.89.0.0/24".into());
                }
                if !matches!(self.form_value("net_isolation").as_str(), "none" | "strict" | "custom") {
                    self.runtime.form_errors.insert("net_isolation", "可选值：none、strict、custom".into());
                }
            }
            ResourceTask::SnapshotCreate => {
                let name = self.form_value("snap_box");
                if !self.runtime.data.boxes.iter().any(|b| b.label() == name && box_action_reason(Some(b), "snapshot", false).is_none()) {
                    self.runtime.form_errors.insert("snap_box", "请选择已停止的容器；运行中和暂停中的容器不能创建快照".into());
                }
            }
            ResourceTask::SnapshotRestore => {
                let name = self.form_value("restore_name");
                if self.runtime.data.boxes.iter().any(|b| b.label() == name) {
                    self.runtime.form_errors.insert("restore_name", "此名称已被容器占用，请使用新名称".into());
                }
            }
            ResourceTask::PoolStart => {
                for key in ["pool_size", "pool_max", "pool_ttl"] {
                    if self.form_value(key).parse::<u64>().is_err() {
                        self.runtime.form_errors.insert(key, "请输入非负整数".into());
                    }
                }
                let size = self.form_value("pool_size").parse::<u64>().unwrap_or(0);
                let max = self.form_value("pool_max").parse::<u64>().unwrap_or(0);
                if max == 0 || size > max {
                    self.runtime.form_errors.insert("pool_max", "最大容量必须大于 0，且不小于空闲实例数".into());
                }
            }
            ResourceTask::SnapshotPrune => {
                if !self.form_value("snap_keep").parse::<usize>().is_ok_and(|v| v > 0) {
                    self.runtime.form_errors.insert("snap_keep", "请输入大于 0 的保留数量".into());
                }
            }
            _ => {}
        }
        if task.dialog() == RuntimeDialog::ComposeActions {
            let file = self.form_value("compose_file");
            let path = std::path::Path::new(file.trim());
            if !path.is_absolute() || !path.is_file() {
                self.runtime.form_errors.insert("compose_file", "请选择本机存在的配置文件，使用完整路径".into());
            }
        }
        if !self.runtime.form_errors.is_empty() {
            cx.notify();
            return;
        }
        match task.argv(&self.runtime.form) {
            Ok(argv) => {
                if task.dialog() == RuntimeDialog::ComposeActions {
                    let file = self.form_value("compose_file");
                    let project = self.form_value("compose_project");
                    let project = if project.trim().is_empty() {
                        std::path::Path::new(&file).parent().and_then(|p| p.file_name()).map(|p| p.to_string_lossy().into_owned()).unwrap_or_default()
                    } else { project.trim().to_string() };
                    self.runtime.compose_files.insert(project, file);
                }
                self.runtime_start(argv, cx);
            }
            Err(key) => {
                self.set_notice(NoticeLevel::Error, format!("请填写 {key}"), cx);
            }
        }
    }

    pub(super) fn open_image_task(
        &mut self,
        task: ImageTask,
        image: Option<&str>,
        cx: &mut Context<Self>,
    ) {
        let (_, _, parts, dangerous) = task.action();
        if dangerous {
            self.runtime_start(parts.iter().map(|part| (*part).into()).collect(), cx);
            return;
        }
        self.runtime.image_task = task;
        self.runtime.form_errors.clear();
        if let Some(image) = image {
            self.set_run_form_field("pull_image", image, cx);
        }
        self.runtime.dialog = RuntimeDialog::ImageActions;
        cx.notify();
    }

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
        if self.runtime.refreshing { return; }
        self.runtime.refreshing = true;
        cx.notify();
        let task = cx.spawn(async move |this, cx| {
            refresh_runtime(&this, cx, false).await;
            refresh_runtime(&this, cx, true).await;
            let _ = this.update(cx, |this, cx| { this.runtime.refreshing = false; cx.notify(); });
        });
        task.detach();
    }

    pub(super) fn runtime_refresh(&mut self, cx: &mut Context<Self>) {
        self.runtime_collect(cx);
    }

    fn runtime_reconnect_events(&mut self, cx: &mut Context<Self>) {
        self.runtime.events_generation = self.runtime.events_generation.wrapping_add(1);
        self.runtime.events_error = None;
        self.runtime.events_connected = false;
        cx.notify();
    }

    fn runtime_set_events(&mut self, enabled: bool, cx: &mut Context<Self>) {
        let mut settings = kbox::settings();
        settings.events_enabled = enabled;
        if let Err(error) = kbox::save_settings(settings) {
            self.set_notice(NoticeLevel::Error, error, cx);
            return;
        }
        self.runtime.events_enabled = enabled;
        self.runtime_reconnect_events(cx);
        self.set_notice(NoticeLevel::Success, if enabled { "事件订阅已开启，正在连接" } else { "事件订阅已暂停，已保留历史记录" }, cx);
    }

    /// A user action runs straight away; only irreversible operations ask first.
    pub(super) fn runtime_start(&mut self, argv: Vec<String>, cx: &mut Context<Self>) {
        if self.runtime.busy {
            self.set_notice(NoticeLevel::Info, "另一个运行时任务正在执行，请等待完成", cx);
            return;
        }
        if let Err(error) = kbox::validate_action_argv(&argv) {
            self.set_notice(NoticeLevel::Error, error, cx);
            return;
        }
        if let Some(reason) = self.runtime.action_reason(&argv) {
            self.set_notice(NoticeLevel::Error, reason, cx); return;
        }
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
        if self.runtime.busy { return; }
        let Some(argv) = self.runtime.pending.take() else { return; };
        if let Some(reason) = self.runtime.action_reason(&argv) {
            self.runtime.pending = Some(argv);
            self.set_notice(NoticeLevel::Error, reason, cx); return;
        }
        let label = kbox::display_command(&argv);
        let engine = self.engine.clone();
        let op = engine.begin_op("kbox", label.clone(), None, None);
        let is_build = argv.first().is_some_and(|v| v == "build");
        self.runtime.begin_operation(op, argv.clone());
        cx.notify();
        let task = cx.spawn(async move |this, cx| {
            let result = kbox::action(&argv).await;
            let output = match &result { Ok(output) | Err(output) => output.as_str() };
            let ok = result.is_ok();
            engine.op_log(op, output.to_string());
            engine.op_finish(op, if ok { Ok(()) } else { Err(output.to_string()) });
            let _ = this.update(cx, |this: &mut Root, cx| {
                if !this.runtime.finish_operation(op, &result) { return; }
                let duration = this.runtime.operations.iter().find(|item| item.id == op).and_then(|item| item.duration_ms).unwrap_or(0);
                if argv.first().is_some_and(|a| a == "exec") && argv.get(1) == this.runtime.selected_box.as_ref() {
                    this.runtime.exec_output = output.to_string();
                }
                let history_error = if is_build { this.record_build(&argv, ok, duration, output).err() } else { None };
                let message = if ok { format!("{label} · 已完成 · {}", kbox::format_duration(duration)) }
                    else { format!("{label} · 失败：{}", output.chars().take(180).collect::<String>()) };
                if let Some(error) = history_error {
                    if let Some(record) = this.runtime.operations.iter_mut().find(|item| item.id == op) { record.detail.push_str(&format!("\n{error}")); }
                    this.set_notice(NoticeLevel::Error, format!("{message}；{error}"), cx);
                } else {
                    this.set_notice(if ok { NoticeLevel::Success } else { NoticeLevel::Error }, message, cx);
                }
            });
            refresh_runtime(&this, cx, false).await;
            refresh_runtime(&this, cx, true).await;
            let _ = this.update(cx, |this, cx| { this.reload_runtime_detail(cx); cx.notify(); });
        });
        task.detach();
    }

    fn select_box(&mut self, name: String, cx: &mut Context<Self>) {
        if self.runtime.selected_box.as_deref() != Some(&name) {
            self.runtime.log_generation = self.runtime.log_generation.wrapping_add(1);
            self.runtime.log_lines.clear();
        }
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
        self.runtime.detail_error = None;
        self.runtime.detail_generation = self.runtime.detail_generation.wrapping_add(1);
        let generation = self.runtime.detail_generation;
        let task = cx.spawn(async move |this, cx| {
            let result = match tab {
                DetailTab::Overview => kbox::box_inspect(&name).await,
                DetailTab::Logs => kbox::box_logs(&name).await,
                DetailTab::Stats => kbox::box_stats(&name).await,
            };
            let error = result.as_ref().err().cloned();
            let content = match result {
                Ok(value) if !value.trim().is_empty() => value,
                Ok(_) => "无输出".to_string(),
                Err(error) => error,
            };
            let _ = this.update(cx, |this: &mut Root, cx| {
                if this.runtime.detail_generation != generation { return; }
                if this.runtime.selected_box.as_deref() != Some(&name) || this.runtime.detail_tab != tab || this.runtime.probe_frozen { return; }
                this.runtime.detail_content = content;
                this.runtime.detail_error = error;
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
        let index = pages.iter().position(|p| *p == current.sidebar_page()).unwrap_or(0) as i32;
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
            let selected = active.map(RuntimePage::sidebar_page) == Some(*item);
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
                .child(kit::icon(
                    page.icon(),
                    arc::ICON_SM + 2.,
                    if selected { theme.text } else { theme.text_muted },
                ))
                .child(page.title())
                .child(div().flex_1());
            if let Some(n) = count {
                line = line.child(
                    div()
                        .text_size(px(arc::TEXT_XS))
                        .font_family(arc::mono())
                        .text_color(theme.text_muted)
                        .child(SharedString::from(n.to_string())),
                );
            }
            line = line.on_click(cx.listener(move |this, _, window, cx| {
                let page = if page == RuntimePage::Boxes { this.runtime.container_view } else { page };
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
        let (status_color, status_text, short_reason) = if !data.installed {
            (
                theme.error,
                format!("{engine} 未安装：请安装运行时或设置 KBOX_BIN"),
                Some("未安装"),
            )
        } else if data.version.is_empty() {
            (
                theme.text_placeholder,
                format!("正在检查 {engine} 运行时…"),
                None,
            )
        } else if !data.errors.is_empty() {
            (
                theme.warning,
                format!("{engine} 可用，但有 {} 个采集命令失败", data.errors.len()),
                Some("采集失败"),
            )
        } else {
            (theme.success, format!("{engine} 可用"), None)
        };
        let caption = if data.version.is_empty() {
            engine.to_string()
        } else {
            format!("{engine} {}", data.version)
        };
        let full_status = SharedString::from(format!("{caption} · {status_text}"));
        // Error/warning: keep a short reason next to the dot (not only tooltip).
        let max_w = if short_reason.is_some() { 220. } else { 160. };
        div()
            .id("runtime-status")
            .flex_none()
            .max_w(px(max_w))
            .flex()
            .items_center()
            .gap(px(6.))
            .px(px(8.))
            .tooltip(move |window, cx| {
                kit::Tooltip::view(full_status.clone(), window, cx)
            })
            // A control in the title bar must not start a window drag.
            .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
            .child(kit::dot(status_color, 7.))
            .child(
                text(SharedString::from(caption))
                    .min_w(px(0.)).truncate()
                    .text_size(px(arc::TEXT_XS))
                    .font_family(arc::mono())
                    .text_color(theme.text_muted),
            )
            .children(short_reason.map(|reason| {
                text(reason)
                    .min_w(px(0.))
                    .truncate()
                    .text_size(px(arc::TEXT_XS))
                    .text_color(status_color)
            }))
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
                    "runtime-compose-actions", "启动项目", ResourceTask::ComposeUp.icon(),
                    RuntimeDialog::ComposeActions,
                )),
                RuntimePage::Pool => Some((
                    "runtime-pool-actions", if data.pool_running != Some(true) && data.pool.is_empty() { "启动预热池" } else { "停止预热池…" },
                    if data.pool_running != Some(true) && data.pool.is_empty() { ResourceTask::PoolStart.icon() } else { ResourceTask::PoolStop.icon() }, RuntimeDialog::PoolActions,
                )),
                RuntimePage::Images => Some((
                    "runtime-image-actions", "拉取镜像", ImageTask::Pull.icon(), RuntimeDialog::ImageActions,
                )),
                RuntimePage::Builds => Some((
                    "runtime-build-image", "构建镜像", ImageTask::Build.icon(), RuntimeDialog::ImageActions,
                )),
                RuntimePage::Snapshots => Some((
                    "runtime-snapshot-actions", "创建快照", ResourceTask::SnapshotCreate.icon(),
                    RuntimeDialog::SnapshotActions,
                )),
                RuntimePage::Network => Some((
                    "runtime-network-actions", "创建网络", ResourceTask::NetworkCreate.icon(),
                    RuntimeDialog::NetworkActions,
                )),
                RuntimePage::Volume => Some((
                    "runtime-volume-actions", "创建卷", ResourceTask::VolumeCreate.icon(),
                    RuntimeDialog::VolumeActions,
                )),
                RuntimePage::System
                | RuntimePage::Events
                | RuntimePage::Activity
                | RuntimePage::Commands => None,
            };
        let primary_action = dialog_action.map(|(id, label, icon, kind)| {
            let resource = match which {
                RuntimePage::Snapshots => Some(ResourceTask::SnapshotCreate),
                RuntimePage::Network => Some(ResourceTask::NetworkCreate),
                RuntimePage::Volume => Some(ResourceTask::VolumeCreate),
                RuntimePage::Compose => Some(ResourceTask::ComposeUp),
                RuntimePage::Pool => Some(if data.pool_running == Some(true) || !data.pool.is_empty() { ResourceTask::PoolStop } else { ResourceTask::PoolStart }),
                _ => None,
            };
            let reason = if let Some(task) = resource { self.resource_task_reason(task, None) }
            else if self.runtime.busy { Some("另一个运行时任务正在执行") }
            else if !data.installed { Some("请先安装 kbox 或在设置中指定 CLI 路径") } else { None };
            Button::new(id, label)
                .icon(icon)
                .style(if kind == RuntimeDialog::PoolActions && (data.pool_running == Some(true) || !data.pool.is_empty()) { ButtonStyle::Danger } else { ButtonStyle::Primary })
                .disabled(reason.is_some()).tooltip(reason.unwrap_or(label))
                .on_click(cx.listener(move |this, _, _, cx| {
                    if kind == RuntimeDialog::ImageActions {
                        let task = if which == RuntimePage::Builds { ImageTask::Build } else { ImageTask::Pull };
                        this.open_image_task(task, None, cx);
                    } else if kind == RuntimeDialog::PoolActions && (this.runtime.data.pool_running == Some(true) || !this.runtime.data.pool.is_empty()) {
                        this.open_resource_task(ResourceTask::PoolStop, None, cx);
                    } else {
                        this.open_runtime_dialog(kind, cx);
                    }
                }))
                .into_any_element()
        });
        // Progressive disclosure: a magnifier until the user asks to search,
        // then a 190pt field. A non-empty query always keeps the field open.
        let search_open = self.runtime.search_expanded || !query.is_empty();
        let search_control: AnyElement = if search_open {
            div()
                .flex()
                .flex_none()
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
                        .on_click(cx.listener(|this, _, window, cx| {
                            this.runtime.search_expanded = false;
                            this.runtime.query.clear();
                            this.runtime_filter
                                .update(cx, |field, cx| field.set_text("", cx));
                            window.focus(&this.focus);
                            cx.notify();
                        })),
                )
                .into_any_element()
        } else {
            Button::new("runtime-search-open", "搜索")
                .icon("search")
                .tooltip("搜索（/）")
                .style(ButtonStyle::Ghost)
                .on_click(cx.listener(|this, _, window, cx| this.focus_runtime_search(window, cx)))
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
                RuntimePage::Images => Some(("镜像", &["镜像", "摘要", "大小", "拉取时间"], None)),
                RuntimePage::Compose => Some(("Compose 项目", &["项目", "状态", "服务"], None)),
                RuntimePage::Boxes => Some((
                    "容器",
                    &["名称", "镜像", "状态", "创建", "端口"],
                    Some(self.runtime.box_filter == BoxFilter::All),
                )),
                _ => None,
            };
        let sort_button: Option<AnyElement> =
            sort_target.map(|(title, columns, show_stopped)| {
                div()
                    .id("runtime-sort-menu")
                    .flex_none()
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
        let heading = div()
            .flex_none()
            .flex()
            .flex_col()
            .child(
                text(which.sidebar_page().title())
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
            .child(text(self.runtime.page_stamp(which))
                .text_size(px(arc::TEXT_XS)).text_color(theme.text_muted));
        // Keep a useful action row before wrapping below the heading; its
        // contents then wrap to the actual content viewport, including search.
        let actions = div()
            .flex()
            .flex_1()
            .flex_basis(px(560.))
            .min_w(px(0.))
            .flex_wrap()
            .items_center()
            .justify_end()
            .gap(px(10.))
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
            .children((which == RuntimePage::Snapshots).then(|| {
                let reason = self.resource_task_reason(ResourceTask::SnapshotPrune, None);
                Button::new("runtime-snapshot-prune", "清理旧快照…")
                    .icon(ResourceTask::SnapshotPrune.icon()).style(ButtonStyle::Ghost)
                    .disabled(reason.is_some()).tooltip(reason.unwrap_or("选择需要保留的最新快照数量"))
                    .on_click(cx.listener(|this, _, _, cx| this.open_resource_task(ResourceTask::SnapshotPrune, None, cx)))
                    .into_any_element()
            }))
            .children((which == RuntimePage::Images).then(|| {
                Button::new("runtime-image-build", "构建镜像")
                    .icon(ImageTask::Build.icon())
                    .style(ButtonStyle::Outlined)
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.open_image_task(ImageTask::Build, None, cx)
                    }))
                    .into_any_element()
            }))
            .children((which == RuntimePage::Images).then(|| {
                Button::icon_only("runtime-image-more", "ellipsis")
                    .tooltip("仓库与镜像清理")
                    .on_click(cx.listener(|this, event: &gpui::ClickEvent, _, cx| {
                        this.open_menu(super::menu::MenuTarget::RuntimeImageActions, event.position(), cx);
                    }))
                    .into_any_element()
            }))
            .children((!matches!(which, RuntimePage::Commands | RuntimePage::Builds)).then(|| {
                Button::new("runtime-refresh", if which == RuntimePage::Events { "重新订阅" } else { "刷新" })
                    .icon(if which == RuntimePage::Events { "radio" } else { "refresh-cw" })
                    .style(ButtonStyle::Outlined).loading(self.runtime.refreshing && which != RuntimePage::Events)
                    .disabled(which == RuntimePage::Events && !self.runtime.events_enabled)
                    .tooltip(if which == RuntimePage::Events && !self.runtime.events_enabled { "请先开启事件订阅" } else { "重新获取本页数据" })
                    .on_click(cx.listener(move |this, _, _, cx| {
                        if which == RuntimePage::Events { this.runtime_reconnect_events(cx); } else { this.runtime_refresh(cx); }
                    })).into_any_element()
            }));
        sections.push(div().flex().flex_none().w_full().flex_wrap().items_center().gap(px(16.))
            .child(heading).child(actions).into_any_element());

        if RuntimePage::CONTAINER_VIEWS.contains(&which) {
            let tabs = RuntimePage::CONTAINER_VIEWS.iter().map(|view| {
                let view = *view;
                let count = match view {
                    RuntimePage::Boxes => data.boxes.len(), RuntimePage::Compose => data.compose.len(),
                    RuntimePage::Pool => data.pool.len(), _ => data.snapshots.len(),
                };
                Button::new(SharedString::from(format!("container-view-{view:?}")), format!("{} {count}", view.title()))
                    .icon(view.icon()).style(if view == which { ButtonStyle::Outlined } else { ButtonStyle::Ghost })
                    .on_click(cx.listener(move |this, _, window, cx| this.navigate(Route::Runtime(view), window, cx)))
                    .into_any_element()
            }).collect::<Vec<_>>();
            sections.push(div().flex().items_center().gap(px(6.)).children(tabs).into_any_element());
        }

        let cached = which.sources().iter().any(|source| self.runtime.updated_at.contains_key(source));
        let page_errors = self.runtime.page_errors(which);
        if self.runtime.page_loading(which)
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

        if !page_errors.is_empty() {
            let errors: Vec<AnyElement> = page_errors.iter()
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
                    .child(section_title_with_icon(&theme, "数据读取失败", Some(page_errors.len()), "triangle-alert"))
                    .children(errors)
                    .child(text(if cached { "正在显示上次成功获取的数据；更新时间表示最后一次成功读取。" } else { "尚未获取到本页数据，请检查运行时后重试。" })
                        .text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
                    .child(
                        div()
                            .flex()
                            .pt(px(8.))
                            .child(div().flex_1())
                            .child(
                                Button::new("runtime-retry", "重试")
                                    .loading(self.runtime.refreshing)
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

        if !self.runtime.page_loading(which) && (page_errors.is_empty() || cached) {
        match which {
            RuntimePage::Overview => {
                sections.push(
                    div()
                        .flex()
                        .flex_wrap()
                        .gap(px(12.))
                        .child(metric_link(
                            &theme,
                            "运行中容器",
                            if self.runtime.updated_at.contains_key("boxes") { data.running_boxes().to_string() } else { "—".into() },
                            if self.runtime.updated_at.contains_key("boxes") { format!("共 {} 个 →", data.boxes.len()) } else { "尚未获取容器 →".into() },
                            RuntimePage::Boxes,
                            cx,
                        ))
                        .child(metric_link(
                            &theme,
                            "镜像",
                            if self.runtime.updated_at.contains_key("images") { data.images.len().to_string() } else { "—".into() },
                            "缓存镜像 →",
                            RuntimePage::Images,
                            cx,
                        ))
                        .child(metric_link(
                            &theme,
                            "网络",
                            if self.runtime.updated_at.contains_key("networks") { data.networks.len().to_string() } else { "—".into() },
                            "网络明细 →",
                            RuntimePage::Network,
                            cx,
                        ))
                        .child(metric_link(
                            &theme,
                            "卷",
                            if self.runtime.updated_at.contains_key("volumes") { data.volumes.len().to_string() } else { "—".into() },
                            "卷明细 →",
                            RuntimePage::Volume,
                            cx,
                        ))
                        .child(metric_link(
                            &theme,
                            "需关注",
                            data.errors.len().to_string(),
                            "读取失败 · 查看系统 →",
                            RuntimePage::System,
                            cx,
                        ))
                        .into_any_element(),
                );
                let cpu: Vec<f32> = self.runtime.samples.iter().map(|s| s.cpu).collect();
                let memory: Vec<f32> = self.runtime.samples.iter().map(|s| s.memory).collect();
                if !cpu.is_empty() {
                    sections.push(
                        card(&theme)
                            .flex_none()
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
                                    .flex_none()
                                    .flex_wrap()
                                    .items_start()
                                    .gap(px(16.))
                                    .child(div().w(px(260.)).h(px(70.)).flex_none().flex().flex_col().gap(px(6.))
                                        .child(
                                            text("CPU（% · 100% 为一个核心）")
                                                .text_size(px(arc::TEXT_XS))
                                                .text_color(theme.text_muted),
                                        )
                                        .child(sparkline(cpu, theme.accent, theme.text_muted, 260., 46.)))
                                    .child(div().w(px(260.)).h(px(70.)).flex_none().flex().flex_col().gap(px(6.))
                                        .child(
                                            text("内存（MiB）")
                                                .text_size(px(arc::TEXT_XS))
                                                .text_color(theme.text_muted),
                                        )
                                        .child(sparkline(memory, theme.success, theme.text_muted, 260., 46.))),
                            )
                            .child(
                                text(self.runtime.sample_caption())
                                    .text_size(px(arc::TEXT_XS))
                                    .text_color(theme.text_muted),
                            )
                            .into_any_element(),
                    );
                }
                sections.push(self.overview_runtime_status_card(&theme, &data, cx));
                sections.push(self.runtime_events_card(&theme, 5, cx));
            }
            RuntimePage::Boxes => {
                sections.push(self.box_filter_bar(&theme, cx));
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
                if !self.runtime.builds.is_empty() {
                    sections.push(self.builds_teaser_card(&theme, cx));
                }
            }
            RuntimePage::Snapshots => {
                let snapshots: Vec<_> = data
                    .snapshots
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.name, &r.source]))
                    .cloned()
                    .collect();
                if snapshots.is_empty() {
                    sections.push(self.resource_empty_card(&theme, "快照", "创建快照", "snapshot_cta", cx));
                } else {
                sections.push(table_card(
                    &theme,
                    "快照",
                    &["名称", "来源", "大小", "创建"],
                    &snapshots,
                    "暂无快照",
                    |r| vec![r.name.clone(), r.source.clone(), r.size.clone(), r.created.clone()],
                    None,
                    self.runtime.table_sort.get("快照").copied(),
                    self.runtime.table_show_all.contains("快照"),
                    self.runtime.table_selected.get("快照").map(String::as_str),
                    cx,
                ));
                }
            }
            RuntimePage::Network => {
                let networks: Vec<_> = data
                    .networks
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.name, &r.driver, &r.subnet]))
                    .cloned()
                    .collect();
                if networks.is_empty() {
                    sections.push(self.resource_empty_card(&theme, "网络", "创建网络", "network_cta", cx));
                } else {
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
                    self.runtime.table_selected.get("网络").map(String::as_str),
                    cx,
                ));
                }
            }
            RuntimePage::Volume => {
                let volumes: Vec<_> = data
                    .volumes
                    .iter()
                    .filter(|r| matches_query(&query, &[&r.name, &r.driver, &r.in_use_by]))
                    .cloned()
                    .collect();
                if volumes.is_empty() {
                    sections.push(self.resource_empty_card(&theme, "卷", "创建卷", "volume_cta", cx));
                } else {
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
                    self.runtime.table_selected.get("卷").map(String::as_str),
                    &[None, Some(72.), None, Some(104.)],
                    self.runtime.table_page.get("卷").copied().unwrap_or(0),
                    Some(VOLUME_PAGE_SIZE),
                    cx,
                ));
                }
            }
            RuntimePage::Builds => {
                sections.push(self.builds_page(&theme, cx));
            }
            RuntimePage::Activity => {
                sections.push(self.activity_page(&theme, cx));
            }
            RuntimePage::Events => {
                sections.push(self.event_filter_bar(&theme, cx));
                sections.push(self.runtime_events_card(&theme, super::limits::MAX_LOG_ENTRIES, cx));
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
                let info_count = info.len();
                sections.push(
                    card(&theme)
                        .p(px(14.))
                        .flex()
                        .flex_col()
                        .gap(px(4.))
                        .child(section_title_with_icon(&theme, "运行时信息", Some(info_count), "info"))
                        .when(info_count == 0 && !query.trim().is_empty(), |d| d.child(
                            kit::label(&theme, "没有匹配的环境信息；以下为诊断上下文。")))
                        .children(info)
                        .child(row(
                            &theme,
                            "CLI".into(),
                            kbox::cli_path().to_string_lossy().to_string(),
                        ))
                        .child(row(&theme, "核心检查".into(), data.core_at.clone()))
                        .child(row(&theme, "清单检查".into(), data.full_at.clone()))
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
                    if query.trim().is_empty() { "无磁盘数据" } else { "没有匹配的磁盘占用" },
                    |r| vec![r.kind.clone(), r.total.clone(), r.active.clone(), r.size.clone(), r.reclaimable.clone()],
                    None,
                    self.runtime.table_sort.get("磁盘占用").copied(),
                    self.runtime.table_show_all.contains("磁盘占用"),
                    self.runtime.table_selected.get("磁盘占用").map(String::as_str),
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
                                .loading(self.runtime.refreshing)
                                .icon("refresh-cw")
                                .style(ButtonStyle::Outlined)
                                .on_click(cx.listener(|this, _, _, cx| {
                                    this.runtime_collect(cx)
                                })),
                        )
                        .into_any_element(),
                );
                sections.push(
                    card(&theme)
                        .p(px(14.))
                        .flex()
                        .flex_col()
                        .gap(px(10.))
                        .child(kit::section_title(&theme, "资源清理", None))
                        .child(text("清理会删除本地资源，执行前会显示确认。")
                            .text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
                        .child(div().flex().flex_wrap().gap(px(8.))
                            .child(Button::new("runtime-container-prune", "清理已停止容器…")
                                .icon(ImageTask::PruneContainers.icon())
                                .style(ButtonStyle::Danger)
                                .on_click(cx.listener(|this, _, _, cx| this.open_image_task(ImageTask::PruneContainers, None, cx))))
                            .child(Button::new("runtime-system-prune", "系统清理…")
                                .icon(ImageTask::SystemPrune.icon())
                                .style(ButtonStyle::Danger)
                                .on_click(cx.listener(|this, _, _, cx| this.open_image_task(ImageTask::SystemPrune, None, cx)))))
                        .into_any_element(),
                );
            }
        }

        }

        if !self.runtime.operations.is_empty() {
            sections.insert(1, self.runtime_ops_card(&theme, cx));
        }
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
                            .flex_1().min_w(px(0.)),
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
        if let Some(warning) = self.runtime_preferences_card(&theme, cx) { sections.insert(0, warning); }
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
                        this.save_runtime_preferences(cx);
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

    /// Floats at the bottom centre of the content viewport, independent of
    /// the page's scroll position (mounted by Root::render).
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
            .flex_wrap()
            .max_w_full()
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
            argv.extend(names.iter().filter(|name| box_action_reason(
                self.runtime.data.boxes.iter().find(|b| b.label() == name.as_str()), verb, self.runtime.busy).is_none()).cloned());
            let eligible = argv.len() - 1;
            let mut button = Button::new(SharedString::from(format!("batch-{verb}")), format!("{label} {eligible}"))
                .disabled(eligible == 0)
                .tooltip(if self.runtime.busy { "另一个运行时任务正在执行" } else if eligible == 0 { "所选容器的状态不适用此操作" } else { "只处理所选容器中状态适用的资源" })
                .style(if verb == "rm" {
                    ButtonStyle::Danger
                } else {
                    ButtonStyle::Outlined
                });
            if let Some(icon) = action_icon(label) {
                button = button.icon(icon);
            }
            bar = bar.child(button.on_click(cx.listener(move |this, _, _, cx| {
                this.runtime_start(argv.clone(), cx);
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
            let searching = !query.trim().is_empty() || filter != BoxFilter::All;
            body = body.child(kit::empty_state(
                theme,
                "box",
                if searching { "没有匹配的容器" } else { "暂无容器" },
            ).text_color(theme.text_muted));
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
                    self.empty_cta(theme, "清除筛选", "box_cta_clear", cx),
                );
            }
            return body.into_any_element();
        }
        let sort = self.runtime.table_sort.get("容器").copied();
        let values: Vec<_> = boxes.iter().map(|b| vec![b.label().into(), b.image.clone(), b.status.clone(), b.created.clone(), b.ports.clone()]).collect();
        let order = table_order(&values, sort);
        let header = div().flex().gap(px(10.)).px(px(6.))
            .child(div().w(px(20.)).flex_none())
            .child(table_headers(theme, "容器", &headers, sort, None, cx).flex_1().px(px(0.)))
            .child(div().w(px(110.)).flex_none());
        let rows: Vec<AnyElement> = order.iter().map(|&index| {
                let record = &boxes[index];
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
                let (verb, label, icon) = box_primary(record);
                let reason = box_action_reason(Some(record), verb, self.runtime.busy);
                let action_target = name.clone();
                div()
                    .id(SharedString::from(format!("box-row-{name}")))
                    .focusable().tab_stop(true).focus(|s| s.bg(theme.element_selected))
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
                    .children(super::table::data_cells(theme, "容器", index, &values, None))
                    .child(div().flex().items_center().gap(px(4.)).w(px(110.)).flex_none()
                        .child(Button::new(SharedString::from(format!("box-primary-{name}")), label)
                            .icon(icon).style(ButtonStyle::Ghost).disabled(reason.is_some())
                            .tooltip(reason.unwrap_or(label))
                            .on_click(cx.listener(move |this, _, _, cx| {
                                cx.stop_propagation();
                                this.runtime_start(vec![verb.into(), action_target.clone()], cx);
                            })))
                        .child(resource_menu_button("container", name.clone(), cx)))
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
        let mut actions = div().flex().flex_wrap().gap(px(8.)).child(div().flex_1());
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
            let reason = box_action_reason(record.as_ref(), verb, self.runtime.busy);
            button = button.disabled(reason.is_some()).tooltip(reason.unwrap_or(label));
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
        let snapshot_target = name.clone();
        let reason = self.resource_task_reason(ResourceTask::SnapshotCreate, Some(&name));
        actions = actions.child(Button::new("detail-snapshot", "创建快照")
            .icon(ResourceTask::SnapshotCreate.icon()).style(ButtonStyle::Outlined)
            .disabled(reason.is_some()).tooltip(reason.unwrap_or("保存容器快照"))
            .on_click(cx.listener(move |this, _, _, cx| this.open_resource_task(ResourceTask::SnapshotCreate, Some(&snapshot_target), cx))));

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
            ("kbox logs -f --tail 50 '<box>'", "跟随容器日志"),
            ("kbox exec '<box>' -- sh -c \"uname -a\"", "在容器内执行命令"),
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
        let mut column = div().flex().flex_col().gap(px(12.))
            .child(text("复制到运行 kbox 的本机终端执行；<box> 替换为容器名称并保留外层引号。构建的 . 表示终端当前目录；资源操作也可从对应列表发起。")
                .text_size(px(arc::TEXT_XS)).text_color(theme.text_muted));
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
                .child(kit::empty_state(theme, "search", "没有匹配的命令").text_color(theme.text_muted))
                .child(
                    div()
                        .flex()
                        .justify_center()
                        .pt(px(8.))
                        .child(
                            Button::new("cmd-cta-clear", "清除搜索")
                                .icon("x")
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
                        .flex_wrap()
                        .items_center()
                        .gap(px(10.))
                        .child(
                            text(*description)
                                .flex_1().flex_basis(px(220.)).min_w(px(0.))
                                .text_size(px(arc::TEXT_XS))
                                .text_color(theme.text_muted),
                        )
                        .child(div().flex_1().flex_basis(px(240.)).min_w(px(0.))
                            .child(code_line(theme, *command, CodeKind::Command)))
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
            .flex_wrap()
            .items_center()
            .gap(px(6.))
            .child(kit::switch(theme, self.runtime.events_enabled, if self.runtime.events_enabled { "订阅已开启" } else { "订阅已暂停" })
                .id("runtime-events-switch").on_click(cx.listener(|this, _, _, cx| this.runtime_set_events(!this.runtime.events_enabled, cx))))
            .child(div().flex().flex_wrap().items_center().gap(px(6.))
                .child(kit::label(theme, "事件类型").flex_none())
                .children(chips))
            .child(
                text("用上方搜索框过滤目标与详情")
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.text_muted),
            )
            .into_any_element()
    }

    /// Overview 「运行时状态」: when disconnected / identity unknown, one line +
    /// CTA — never five blank version/virtualization/platform/backend/home rows.
    fn overview_runtime_status_card(
        &mut self,
        theme: &Theme,
        data: &kbox::RuntimeData,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let disconnected = !data.installed
            || (data.version.is_empty()
                && data.virtualization.is_empty()
                && data.platform.is_empty()
                && data.backend.is_empty()
                && data.home.is_empty());
        let mut card_el = card(theme).p(px(14.)).gap(px(8.)).child(
            div()
                .flex()
                .items_center()
                .child(section_title_with_icon(theme, "运行时状态", None, "info").flex_1())
                .child(
                    Button::new("overview-system-link", "系统详情")
                        .icon("settings")
                        .style(ButtonStyle::Ghost)
                        .on_click(cx.listener(|this, _, window, cx| {
                            this.navigate(Route::Runtime(RuntimePage::System), window, cx)
                        })),
                ),
        );
        if disconnected {
            let reason = if !data.installed {
                format!(
                    "尚未连接 · {} 未安装，请安装运行时或在设置中指定 CLI 路径",
                    crate::runtime::BACKEND_LABEL
                )
            } else if !data.errors.is_empty() {
                format!(
                    "尚未连接 · {} 项读取失败",
                    data.errors.len()
                )
            } else {
                "尚未连接 · 尚未获取运行时信息".into()
            };
            card_el = card_el
                .child(
                    kit::empty_state(theme, "unplug", reason).text_color(theme.text_muted),
                )
                .child(
                    div()
                        .flex()
                        .flex_wrap()
                        .items_center()
                        .justify_center()
                        .gap(px(8.))
                        .pt(px(4.))
                        .child(
                            Button::new("overview-empty-retry", "重试")
                                .loading(self.runtime.refreshing)
                                .icon("refresh-cw")
                                .style(ButtonStyle::Primary)
                                .on_click(cx.listener(|this, _, _, cx| {
                                    this.runtime_collect(cx)
                                })),
                        )
                        .child(
                            Button::new("overview-empty-settings", "打开设置")
                                .icon("settings")
                                .style(ButtonStyle::Outlined)
                                .on_click(cx.listener(|this, _, _, cx| {
                                    this.open_runtime_dialog(RuntimeDialog::Settings, cx);
                                })),
                        ),
                );
            return card_el.into_any_element();
        }
        card_el
            .child(row(theme, "版本".into(), data.version.clone()))
            .child(row(theme, "虚拟化".into(), data.virtualization.clone()))
            .child(row(theme, "平台".into(), data.platform.clone()))
            .child(row(theme, "VM backend".into(), data.backend.clone()))
            .child(row(theme, "Home".into(), data.home.clone()))
            .into_any_element()
    }

    fn runtime_events_card(&self, theme: &Theme, limit: usize, cx: &mut Context<Self>) -> AnyElement {
        let on_events_page = matches!(self.route, Route::Runtime(RuntimePage::Events));
        let query = if on_events_page { self.runtime.query.as_str() } else { "" };
        let kind = if on_events_page { self.runtime.event_kind.as_deref() } else { None };
        let events: Vec<_> = self.runtime.events.iter().rev()
            .filter(|e| kind.is_none_or(|kind| e.kind == kind))
            .filter(|e| matches_query(query, &[&e.kind, &e.target, &e.detail]))
            .take(limit).collect();
        let mut body = card(theme).p(px(14.)).gap(px(8.))
            .child(section_title_with_icon(theme, "实时事件", Some(events.len()), "scroll-text"));
        let status = if !self.runtime.events_enabled { "事件订阅已暂停，保留此前收到的事件".to_string() }
            else if let Some(error) = &self.runtime.events_error { format!("订阅失败：{error} · 将自动重连") }
            else if self.runtime.events_connected { format!("订阅已连接 {} · {}", self.runtime.events_connected_at, self.runtime.page_stamp(RuntimePage::Events)) }
            else { "正在连接事件订阅…".into() };
        body = body.child(text(status).text_size(px(arc::TEXT_XS))
            .text_color(if self.runtime.events_error.is_some() { theme.error } else { theme.text_muted }));
        if self.runtime.events.len() >= super::limits::MAX_LOG_ENTRIES {
            body = body.child(text(format!("仅保留最近 {} 条事件", super::limits::MAX_LOG_ENTRIES))
                .text_size(px(arc::TEXT_XS)).text_color(theme.text_muted));
        }
        if events.is_empty() {
            let filtering = !query.trim().is_empty() || kind.is_some();
            body = body.child(kit::empty_state(theme, "scroll-text", if filtering { "没有匹配的事件" } else { "尚未收到事件；容器与资源变化后会在这里显示" }).text_color(theme.text_muted));
            if filtering {
                body = body.child(Button::new("runtime-events-clear", "清除筛选").icon("x").style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.runtime.event_kind = None;
                        this.runtime.query.clear();
                        this.runtime_filter.update(cx, |f, cx| f.set_text("", cx));
                        cx.notify();
                    })));
            } else if !self.runtime.events_enabled {
                body = body.child(Button::new("runtime-events-enable", "开启事件订阅").icon("radio")
                    .on_click(cx.listener(|this, _, _, cx| this.runtime_set_events(true, cx))));
            } else {
                body = body.child(Button::new("runtime-events-reconnect", "重新订阅").icon("refresh-cw").style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|this, _, _, cx| this.runtime_reconnect_events(cx))));
            }
        } else {
            let rows = events.iter().enumerate().map(|(index, event)| {
                div().flex().gap(px(10.)).py(px(6.)).border_b_1().border_color(theme.border_variant)
                    .child(text(event.at.clone()).w(px(142.)).flex_none().text_color(theme.text_muted))
                    .child(text(event.kind.clone()).w(px(90.)).flex_none().text_color(theme.text))
                    .child(text(event.target.clone()).id(("runtime-event-target", index))
                        .tooltip({ let target = event.target.clone(); move |window, cx| kit::Tooltip::view(target.clone().into(), window, cx) })
                        .flex_1().min_w(px(0.)).truncate().text_color(theme.text))
                    .child(text(event.detail.clone()).flex_1().min_w(px(0.)).text_color(theme.text_muted))
                    .text_size(px(arc::TEXT_XS)).font_family(arc::mono()).into_any_element()
            }).collect::<Vec<_>>();
            body = body.child(div().flex().gap(px(10.)).text_size(px(arc::TEXT_XS)).text_color(theme.text_muted)
                .child(text("时间").w(px(142.)).flex_none()).child(text("类型").w(px(90.)).flex_none())
                .child(text("目标").flex_1()).child(text("详情").flex_1()))
                .child(div().id("runtime-event-rows").max_h(px(360.)).overflow_y_scroll().children(rows));
            if !on_events_page {
                body = body.child(Button::new("overview-events-link", "查看全部事件").icon("scroll-text").style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|this, _, window, cx| this.navigate(Route::Runtime(RuntimePage::Events), window, cx))));
            }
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
        self.runtime.services.clear();
        self.runtime.services_error = None;
        let Some(file) = self.runtime.compose_files.get(&project).cloned() else {
            self.runtime.services_loading = false;
            return;
        };
        self.runtime.services_loading = true;
        self.runtime.detail_generation = self.runtime.detail_generation.wrapping_add(1);
        let generation = self.runtime.detail_generation;
        let task = cx.spawn(async move |this, cx| {
            let result = kbox::compose_services(&project, &file).await;
            let _ = this.update(cx, |this: &mut Root, cx| {
                if this.runtime.detail_generation != generation { return; }
                if this.runtime.selected_compose.as_deref() != Some(&project) || this.runtime.compose_files.get(&project) != Some(&file) || this.runtime.probe_frozen { return; }
                this.runtime.services_loading = false;
                match result {
                    Ok(services) => this.runtime.services = services,
                    Err(error) => this.runtime.services_error = Some(error),
                }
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
        let running = self.runtime.data.pool_running == Some(true) || !self.runtime.data.pool.is_empty();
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
            body = body.child(kit::empty_state(theme, "zap", if !query.trim().is_empty() { "没有匹配的预热镜像" } else if running { "预热池已运行，尚无预热实例" } else { "预热池未启动" }).text_color(theme.text_muted))
                .child(if !query.trim().is_empty() { self.empty_cta(theme, "清除搜索", "box_cta_clear", cx) }
                    else if running { self.empty_cta(theme, "刷新状态", "pool_cta_refresh", cx) }
                    else { self.empty_cta(theme, "配置预热池", "pool_cta", cx) });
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
            );
        if projects.is_empty() {
            return body
                .child(kit::empty_state(theme, "workflow", if self.runtime.query.trim().is_empty() { "暂无 Compose 项目" } else { "没有匹配的 Compose 项目" }).text_color(theme.text_muted))
                .child(if self.runtime.query.trim().is_empty() { self.empty_cta(theme, "启动项目", "compose_cta", cx) } else { self.empty_cta(theme, "清除搜索", "box_cta_clear", cx) })
                .into_any_element();
        }
        let sort = self.runtime.table_sort.get("Compose 项目").copied();
        let values: Vec<_> = projects.iter().map(|p| vec![p.name.clone(), p.status.clone(), p.services.clone()]).collect();
        let order = table_order(&values, sort);
        body = body.child(table_headers(theme, "Compose 项目", &["项目", "状态", "服务"], sort, None, cx)
            .child(div().w(px(147.)).flex_none()));
        let rows: Vec<AnyElement> = order.iter().map(|&index| &projects[index])
            .map(|project| {
                let name = project.name.clone();
                let is_selected = selected.as_deref() == Some(name.as_str());
                let target = name.clone();
                let task = if project.status == "running" { ResourceTask::ComposeStop } else { ResourceTask::ComposeUp };
                let reason = self.resource_task_reason(task, Some(&name));
                let action_name = name.clone();
                div()
                    .id(SharedString::from(format!("compose-row-{name}")))
                    .focusable().tab_stop(true).focus(|s| s.bg(theme.element_selected))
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
                        text(SharedString::from(project.status.clone())).flex_1().min_w(px(0.))
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_muted),
                    )
                    .child(
                        text(SharedString::from(project.services.clone())).flex_1().min_w(px(0.))
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_placeholder),
                    )
                    .child(resource_menu_button("compose", name.clone(), cx))
                    .child(Button::new(SharedString::from(format!("compose-primary-{name}")), task.action().0)
                        .icon(task.icon()).style(ButtonStyle::Ghost).disabled(reason.is_some())
                        .tooltip(reason.unwrap_or(task.description()))
                        .on_click(cx.listener(move |this, _, _, cx| {
                            cx.stop_propagation();
                            this.open_resource_task(task, Some(&action_name), cx);
                        })))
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
        if self.runtime.services_loading {
            body = body.child(text("正在读取项目服务…").text_color(theme.text_muted));
        } else if let Some(error) = &self.runtime.services_error {
            body = body.child(text(error.clone()).text_color(theme.error));
        } else if !self.runtime.compose_files.contains_key(&project) {
            body = body.child(text("先关联此项目的 Compose 配置文件，再读取服务或执行操作。")
                .text_size(px(arc::TEXT_XS)).text_color(theme.text_muted));
        } else if services.is_empty() {
            // no-cta: the explicit project actions below cover empty services.
            body = body.child(kit::empty_state(theme, "box", "该项目暂无服务").text_color(theme.text_muted));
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
        let mut actions = div().flex().flex_wrap().gap(px(8.));
        for task in [ResourceTask::ComposeUp, ResourceTask::ComposeConfig, ResourceTask::ComposeStop,
            ResourceTask::ComposeRestart, ResourceTask::ComposeLogs, ResourceTask::ComposeDown] {
            let target = project.clone();
            let reason = self.resource_task_reason(task, Some(&project));
            actions = actions.child(Button::new(task.action().1, task.action().0)
                .icon(task.icon()).style(if task.action().3 { ButtonStyle::Danger } else { ButtonStyle::Outlined })
                .disabled(reason.is_some()).tooltip(reason.unwrap_or(task.description()))
                .on_click(cx.listener(move |this, _, _, cx| this.open_resource_task(task, Some(&target), cx))));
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
        if let Some(reason) = box_action_reason(self.runtime.data.boxes.iter().find(|b| b.label() == name), "exec", self.runtime.busy) {
            self.set_notice(NoticeLevel::Info, reason, cx);
            return;
        }
        let command = self.form_value("exec_cmd");
        match kbox::exec_argv(&name, &command) {
            Ok(argv) => {
                self.runtime.form_errors.remove("exec_cmd");
                self.runtime_start(argv, cx);
            }
            Err(error) => {
                self.runtime.form_errors.insert("exec_cmd", error);
                cx.notify();
            }
        }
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
        let command = self.form_value("command");
        if !command.trim().is_empty() {
            if let Err(error) = kbox::parse_command(&command) {
                self.runtime.form_errors.insert("command", error);
            }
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
                Button::icon_only("cpus-minus", "minus")
                    .tooltip("减少 0.5 核")
                    .style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.step_number("cpus", -0.5, cx)
                    }))
                    .into_any_element(),
                Button::icon_only("cpus-plus", "plus")
                    .tooltip("增加 0.5 核")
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
    ) -> Result<Vec<String>, String> {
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
            argv.extend(kbox::parse_command(&command)?);
        }
        Ok(argv)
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
                let value = if (key == "pull_image" && parts.first() == Some(&"pull")) || key == "image" {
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

    fn build_run_argv(&self) -> Result<Vec<String>, String> {
        let registry = kbox::settings().registry;
        Self::compose_run_argv(
            &self.runtime.form,
            &self.runtime.run_flags,
            self.runtime.memory_unit,
            self.runtime.run_registry(&registry),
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

        let preview = self.build_run_argv()
            .map(|argv| kbox::display_command(&argv))
            .unwrap_or_else(|error| format!("命令预览不可用：{error}"));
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
                    .id("run-advanced-toggle").focusable().tab_stop(true).focus(|s| s.bg(theme.element_selected))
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
    /// now get all the width/height and the window toolbar's navigation.
    /// Navigate to a detail sub-page. Network and volume details also fetch a
    /// raw `inspect` document through the read-only query channel.
    pub(super) fn open_detail_route(
        &mut self,
        detail: RuntimeDetail,
        cx: &mut Context<Self>,
    ) {
        match &detail {
            RuntimeDetail::Box(name) => { self.select_box(name.clone(), cx); return; }
            RuntimeDetail::Image(name) => { self.select_image(name.clone(), cx); return; }
            RuntimeDetail::Compose(name) => { self.select_compose(name.clone(), cx); return; }
            _ => {},
        }
        if matches!(detail, RuntimeDetail::Network(_) | RuntimeDetail::Volume(_)) {
            self.load_resource_detail(&detail, cx);
        }
        self.show(Route::RuntimeDetail(detail), cx);
    }

    fn load_resource_detail(&mut self, detail: &RuntimeDetail, cx: &mut Context<Self>) {
        let owned = detail.clone();
        self.runtime.resource_detail.clear();
        self.runtime.resource_detail_loading = true;
        self.runtime.resource_detail_error = None;
        self.runtime.detail_generation = self.runtime.detail_generation.wrapping_add(1);
        let generation = self.runtime.detail_generation;
        let task = cx.spawn(async move |this, cx| {
            let argv: Vec<&str> = match &owned {
                RuntimeDetail::Network(n) => vec!["network", "inspect", n.as_str()],
                RuntimeDetail::Volume(n) => vec!["volume", "inspect", n.as_str()],
                _ => Vec::new(),
            };
            let result = if argv.is_empty() { Ok(String::new()) } else { kbox::query(&argv).await };
            let _ = this.update(cx, |this: &mut Root, cx| {
                if this.runtime.detail_generation != generation { return; }
                if this.route != Route::RuntimeDetail(owned) || this.runtime.probe_frozen { return; }
                match result {
                    Ok(text) => this.runtime.resource_detail = text,
                    Err(error) => this.runtime.resource_detail_error = Some(error),
                }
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
            .flex_none()
            .flex_wrap()
            .items_center()
            .gap(px(8.))
            .child(
                div().flex().flex_1().flex_basis(px(320.)).min_w(px(0.))
                    .flex_wrap().items_center().gap(px(8.))
                    .child(text(detail.title()).flex_none()
                        .text_size(px(arc::TEXT_LG))
                        .font_weight(FontWeight::MEDIUM)
                        .text_color(theme.text))
                    .child(div().flex_1().flex_basis(px(180.)).min_w(px(0.))
                        .child(code_line(&theme, detail.key(), CodeKind::Plain))),
            )
            .child(
                Button::new("runtime-detail-refresh", "刷新")
                    .icon("refresh-cw")
                    .style(ButtonStyle::Outlined)
                    .on_click(cx.listener(|this, _, _, cx| {
                        this.runtime_refresh(cx);
                        this.reload_runtime_detail(cx);
                    })),
            );
        let (loading, error) = match detail {
            RuntimeDetail::Box(_) => (self.runtime.detail_loading, self.runtime.detail_error.clone()),
            RuntimeDetail::Image(_) => (self.runtime.image_detail_loading, self.runtime.image_detail_error.clone()),
            RuntimeDetail::Compose(_) => (self.runtime.services_loading, self.runtime.services_error.clone()),
            RuntimeDetail::Network(_) | RuntimeDetail::Volume(_) => (self.runtime.resource_detail_loading, self.runtime.resource_detail_error.clone()),
            RuntimeDetail::Build(_) => (false, None),
        };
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
            .children(self.runtime_preferences_card(&theme, cx))
            .child(header)
            .when(loading, |d| d.child(text("正在读取详情…").text_size(px(arc::TEXT_XS)).text_color(theme.text_muted)))
            .when_some(error, |d, error| d.child(text(format!("读取失败：{error}；可使用上方刷新重试。")).text_size(px(arc::TEXT_XS)).text_color(theme.error)))
            .when(!self.runtime.operations.is_empty(), |d| d.child(self.runtime_ops_card(&theme, cx)))
            .child(
                div()
                    // Image details own an inner viewport; other details need
                    // their natural height so the page can scroll to exec.
                    .when(matches!(detail, RuntimeDetail::Image(_)), |d| d.flex_1().min_h(px(0.)))
                    .when(!matches!(detail, RuntimeDetail::Image(_)), |d| d.flex_none())
                    .w_full()
                    .child(body),
            );
        // OrbStack-style docked detail: the resource list stays visible on the
        // left while the selected item's detail occupies the right pane. Root's
        // sidebar is the first column, so the runtime container is three columns.
        // Keep the detail readable when the window and navigation sidebar leave little room.
        let show_list = self.content_width >= 640.;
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
                    this.save_runtime_preferences(cx);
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
            .on_drop(cx.listener(|this, _: &super::root::DraggedDetailPane, window, cx| {
                // A short drag can reach drop before a second move updates the width.
                let left = super::activity_bar::WIDTH
                    + if this.sidebar_hidden { 0. } else { this.sidebar_width };
                this.runtime.detail_width = detail_width_at(f32::from(window.mouse_position().x), left);
                this.save_runtime_preferences(cx);
                cx.notify();
            }))
            .when(show_list, |d| d.child(list).child(handle))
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
        let width = detail_width_at(x, left);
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
        let query = self.runtime.lists.get(&parent).map(|s| s.query.as_str()).unwrap_or("");
        let d = &self.runtime.data;
        let items: Vec<(String, RuntimeDetail)> = match parent {
            RuntimePage::Boxes => d
                .boxes
                .iter()
                .filter(|b| b.label() == selected || (matches_query(query, &[b.label(), &b.image, &b.status]) && match self.runtime.box_filter {
                    BoxFilter::All => true, BoxFilter::Running => b.running(), BoxFilter::Stopped => !b.running(),
                }))
                .map(|b| {
                    let name = b.label().to_string();
                    (name.clone(), RuntimeDetail::Box(name))
                })
                .collect(),
            RuntimePage::Images => d
                .images
                .iter()
                .filter(|i| i.reference() == selected || matches_query(query, &[&i.repository, &i.tag, &i.digest]))
                .map(|i| {
                    let name = i.reference();
                    (name.clone(), RuntimeDetail::Image(name))
                })
                .collect(),
            RuntimePage::Network => d
                .networks
                .iter()
                .filter(|n| n.name == selected || matches_query(query, &[&n.name, &n.driver, &n.subnet]))
                .map(|n| {
                    let name = n.name.clone();
                    (name.clone(), RuntimeDetail::Network(name))
                })
                .collect(),
            RuntimePage::Volume => d
                .volumes
                .iter()
                .filter(|v| v.name == selected || matches_query(query, &[&v.name, &v.driver, &v.in_use_by]))
                .map(|v| {
                    let name = v.name.clone();
                    (name.clone(), RuntimeDetail::Volume(name))
                })
                .collect(),
            RuntimePage::Compose => d
                .compose
                .iter()
                .filter(|c| c.name == selected || matches_query(query, &[&c.name, &c.status]))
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
            .id("runtime-detail-list")
            .w(px(self.runtime.detail_width.min((self.content_width - 360.).max(220.))))
            .flex_none()
            .h_full()
            .overflow_y_scroll()
            .p(px(10.))
            .flex()
            .flex_col()
            .gap(px(2.))
            .child(section_title_with_icon(theme, parent.title(), Some(items.len()), parent.icon()));
        if items.is_empty() {
            // no-cta: the docked resource list reflects inventory, not a user task.
            list = list.child(kit::empty_state(theme, parent.icon(), "当前没有可选资源").text_color(theme.text_muted));
        }
        let dock_icon = parent.icon();
        for (index, (label, target)) in items.into_iter().enumerate() {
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

    pub(super) fn focus_runtime_search(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.modal.is_some() || self.settings_popup_open || self.palette.is_some()
            || self.runtime.dialog != RuntimeDialog::None || !matches!(self.route, Route::Runtime(_)) { return; }
        self.runtime.search_expanded = true;
        window.focus(&self.runtime_filter.read(cx).focus_handle(cx));
        cx.notify();
    }

    pub(super) fn step_runtime_focus(&mut self, reverse: bool, window: &mut Window, cx: &mut Context<Self>) {
        if self.active_container != RailContainer::Runtime || self.modal.is_some() || self.settings_popup_open || self.palette.is_some() {
            cx.propagate(); return;
        }
        if self.runtime_inputs.values().chain(std::iter::once(&self.runtime_filter)).any(|input| {
            let input = input.read(cx); input.focus_handle(cx).is_focused(window) && input.is_composing()
        }) { return; }
        let scope = self.context_menu.as_ref().map(|menu| menu.focus.clone())
            .or_else(|| (self.runtime.dialog != RuntimeDialog::None).then(|| self.runtime_modal_focus.clone()));
        if reverse { window.focus_prev(); } else { window.focus_next(); }
        let first = window.focused(cx);
        // GPUI's tab order is window-wide. Keep a modal/menu cycle in its own subtree.
        if let Some(scope) = scope {
            while !scope.contains_focused(window, cx) {
                if reverse { window.focus_prev(); } else { window.focus_next(); }
                if window.focused(cx) == first { break; }
            }
        }
        cx.notify();
    }

    fn runtime_dialog_fields(&self) -> Vec<&'static str> {
        match self.runtime.dialog {
            RuntimeDialog::Run => vec!["image", "name", "command", "memory", "cpus", "volumes", "ports", "env", "labels", "user", "workdir", "network", "restart", "entrypoint", "platform", "hostname"],
            RuntimeDialog::ImageActions => self.runtime.image_task.fields().iter().map(|(key, _)| *key).collect(),
            RuntimeDialog::NetworkActions | RuntimeDialog::VolumeActions | RuntimeDialog::SnapshotActions | RuntimeDialog::PoolActions | RuntimeDialog::ComposeActions => self.runtime.resource_task.fields().iter().map(|(key, _)| *key).collect(),
            _ => Vec::new(),
        }
    }

    pub(super) fn submit_runtime_dialog(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.runtime.busy || self.context_menu.is_some() || self.modal.is_some() || self.settings_popup_open || self.palette.is_some() { return; }
        match self.runtime.dialog {
            RuntimeDialog::Run => {
                if self.validate_run_form() {
                    match self.build_run_argv() {
                        Ok(argv) => self.runtime_start(argv, cx),
                        Err(error) => { self.runtime.form_errors.insert("command", error); }
                    }
                }
            }
            RuntimeDialog::ImageActions => self.submit_image_task(cx),
            RuntimeDialog::NetworkActions | RuntimeDialog::VolumeActions | RuntimeDialog::SnapshotActions | RuntimeDialog::PoolActions | RuntimeDialog::ComposeActions => self.submit_resource_task(cx),
            RuntimeDialog::Confirm => self.runtime_execute(cx),
            _ => return,
        }
        if let Some(key) = self.runtime_dialog_fields().into_iter().find(|key| self.runtime.form_errors.contains_key(key)) {
            if self.runtime.dialog == RuntimeDialog::Run && !["image", "name", "command", "memory", "cpus"].contains(&key) { self.runtime.run_advanced_open = true; }
            if let Some(field) = self.runtime_inputs.get(key) { window.focus(&field.read(cx).focus_handle(cx)); }
            if let Some(anchor) = self.runtime_field_anchors.get(key) { anchor.scroll_to(window, cx); }
        } else {
            window.focus(&self.focus);
        }
        cx.notify();
    }

    pub(super) fn close_runtime_dialog(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.runtime.dismiss_dialog();
        self.runtime_dialog_seen = RuntimeDialog::None;
        window.focus(&self.focus);
        cx.notify();
    }

    /// All runtime dialogs share the app-wide `dialogs::frame` shell and the
    /// same modal-layer placement (scrim, top offset, max height, occlusion)
    /// used by every other KStudio dialog.
    pub(super) fn render_runtime_modal(
        &mut self,
        window: &mut Window,
        cx: &mut Context<Self>,
        modal_top: f32,
        modal_max_height: f32,
    ) -> AnyElement {
        let theme = cx.theme();
        let kind = self.runtime.dialog;
        if self.runtime_dialog_seen != kind {
            self.runtime_dialog_seen = kind;
            self.runtime.modal_scroll.set_offset(point(px(0.), px(0.)));
            if let Some(field) = self.runtime_dialog_fields().first().and_then(|key| self.runtime_inputs.get(key)) {
                window.focus(&field.read(cx).focus_handle(cx));
            } else { window.focus(&self.runtime_modal_focus); }
        }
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
                self.runtime.image_task.action().0,
                self.runtime.image_task.description(),
                self.image_actions_card(&theme, cx),
            ),
            RuntimeDialog::NetworkActions | RuntimeDialog::VolumeActions
            | RuntimeDialog::SnapshotActions | RuntimeDialog::PoolActions
            | RuntimeDialog::ComposeActions => (
                self.runtime.resource_task.action().0,
                self.runtime.resource_task.description(),
                self.resource_task_card(&theme),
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
            .items_start()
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
                    if kind == RuntimeDialog::ImageActions { self.runtime.image_task.icon() }
                    else if matches!(kind, RuntimeDialog::NetworkActions | RuntimeDialog::VolumeActions | RuntimeDialog::SnapshotActions | RuntimeDialog::PoolActions | RuntimeDialog::ComposeActions) { self.runtime.resource_task.icon() }
                    else if kind == RuntimeDialog::Confirm { Self::command_icon(self.runtime.pending.as_deref().unwrap_or_default()) }
                    else { dialog_icon(kind) },
                )
                .child(super::dialogs::close_slot(
                    super::dialogs::close_button("runtime-modal-close")
                        .on_click(cx.listener(|this, _, window, cx| this.close_runtime_dialog(window, cx)))
                        .into_any_element(),
                ))
                .child(
                    div()
                        .id("runtime-modal-scroll")
                        .flex()
                        .flex_col()
                        .min_h(px(0.))
                        .max_h(px((modal_max_height - 180.).max(80.)))
                        .overflow_y_scroll()
                        .track_scroll(&self.runtime.modal_scroll)
                        .child(div().flex_none().w_full().child(body)),
                );
                // Only action dialogs keep a footer; all others close from
                // the top-right icon instead of a bottom button.
                let footer: Vec<AnyElement> = if kind == RuntimeDialog::Run {
                    vec![super::dialogs::footer(vec![
                        Button::new("runtime-modal-cancel", "取消")
                            .icon("x")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, window, cx| this.close_runtime_dialog(window, cx)))
                            .into_any_element(),
                        Button::new("runtime-modal-run", "运行")
                            .icon("play")
                            .style(ButtonStyle::Primary)
                            .disabled(self.runtime.busy)
                            .tooltip(if self.runtime.busy { "另一个运行时任务正在执行" } else { "提交此操作" })
                            .on_click(cx.listener(|this, _, window, cx| this.submit_runtime_dialog(window, cx)))
                            .into_any_element(),
                    ])
                    .into_any_element()]
                } else if kind == RuntimeDialog::ImageActions {
                    let (label, id, _, _) = self.runtime.image_task.action();
                    vec![super::dialogs::footer(vec![
                        Button::new("runtime-modal-cancel", "取消")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, window, cx| this.close_runtime_dialog(window, cx)))
                            .into_any_element(),
                        Button::new(id, if self.runtime.image_task == ImageTask::Login { "复制登录命令" } else { label })
                            .icon(self.runtime.image_task.icon())
                            .style(ButtonStyle::Primary)
                            .disabled(self.runtime.busy)
                            .tooltip(if self.runtime.busy { "另一个运行时任务正在执行" } else { "提交此操作" })
                            .on_click(cx.listener(|this, _, window, cx| {
                                this.submit_runtime_dialog(window, cx);
                            }))
                            .into_any_element(),
                    ]).into_any_element()]
                } else if matches!(kind, RuntimeDialog::NetworkActions | RuntimeDialog::VolumeActions | RuntimeDialog::SnapshotActions | RuntimeDialog::PoolActions | RuntimeDialog::ComposeActions) {
                    let task = self.runtime.resource_task;
                    let (label, id, _, danger) = task.action();
                    vec![super::dialogs::footer(vec![
                        Button::new("runtime-modal-cancel", "取消")
                            .icon("x").style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, window, cx| this.close_runtime_dialog(window, cx))).into_any_element(),
                        Button::new(id, label).icon(task.icon())
                            .style(if danger { ButtonStyle::Danger } else { ButtonStyle::Primary })
                            .disabled(self.runtime.busy)
                            .tooltip(if self.runtime.busy { "另一个运行时任务正在执行" } else { "提交此操作" })
                            .on_click(cx.listener(|this, _, window, cx| { this.submit_runtime_dialog(window, cx); }))
                            .into_any_element(),
                    ]).into_any_element()]
                } else if kind == RuntimeDialog::Confirm {
                    vec![super::dialogs::footer(vec![
                        Button::new("runtime-modal-cancel", "取消")
                            .icon("x")
                            .style(ButtonStyle::Ghost)
                            .on_click(cx.listener(|this, _, window, cx| this.close_runtime_dialog(window, cx)))
                            .into_any_element(),
                        Button::new("runtime-modal-confirm", confirm_label.clone())
                            .icon(Self::command_icon(self.runtime.pending.as_deref().unwrap_or_default()))
                            .style(ButtonStyle::Danger)
                            .disabled(self.runtime.busy || self.runtime.pending.as_ref().is_some_and(|argv| self.runtime.action_reason(argv).is_some()))
                            .tooltip(self.runtime.pending.as_ref().and_then(|argv| self.runtime.action_reason(argv)).unwrap_or_else(|| if self.runtime.busy { "另一个运行时任务正在执行".into() } else { "提交此操作".into() }))
                            .on_click(cx.listener(|this, _, window, cx| {
                                this.submit_runtime_dialog(window, cx)
                            }))
                            .into_any_element(),
                    ])
                    .into_any_element()]
                } else {
                    Vec::new()
                };
                content
                    .id("runtime-modal")
                    .track_focus(&self.runtime_modal_focus)
                    .max_h(px(modal_max_height))
                    .children(footer)
            })
            .into_any_element()
    }

    fn runtime_confirm_body(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let argv = self.runtime.pending.clone().unwrap_or_default();
        let reason = self.runtime.action_reason(&argv);
        div().flex().flex_col().gap(px(10.))
            .child(self.runtime_confirm_card(theme, &argv, cx))
            .children(reason.map(|reason| text(reason).text_color(theme.error))).into_any_element()
    }

    /// A concrete verb for the confirm button, instead of a generic "确认".
    /// Route a kbox argv to the shared action contract, with the concrete
    /// target the confirmation must name. The ids below are the production
    /// wiring; `gen-actions.py` marks them as wired from these literals.
    fn runtime_action_id(argv: &[String]) -> Option<(&'static str, String)> {
        let head = argv.first()?.as_str();
        let sub = kbox::subcommand(argv);
        let target = Self::confirm_targets(argv).join("、");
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

    fn command_icon(argv: &[String]) -> &'static str {
        match (argv.first().map(String::as_str).unwrap_or_default(), kbox::subcommand(argv)) {
            ("pull", _) => ImageTask::Pull.icon(), ("push", _) => ImageTask::Push.icon(),
            ("build", _) => ImageTask::Build.icon(), ("tag", _) => ImageTask::Tag.icon(),
            ("prune", _) => ImageTask::PruneContainers.icon(), ("system-prune", _) => ImageTask::SystemPrune.icon(),
            ("image-prune", _) => if argv.iter().any(|a| a == "--all") { ImageTask::PruneAll.icon() } else { ImageTask::Prune.icon() },
            ("snapshot", "restore") => ResourceTask::SnapshotRestore.icon(), ("snapshot", "prune") => ResourceTask::SnapshotPrune.icon(),
            ("network", "disconnect") => ResourceTask::NetworkDisconnect.icon(),
            ("pool", "stop") | ("compose", "stop") | ("stop", _) => "square",
            ("compose", "down" | "rm") | ("network" | "volume" | "snapshot", "rm") | ("rm" | "rmi", _) => "trash-2",
            ("kill", _) | ("compose", "kill") => "circle-stop",
            _ => "terminal",
        }
    }

    fn confirm_verb(argv: &[String]) -> &'static str {
        match argv.first().map(String::as_str) {
            Some("rm" | "rmi") => "删除",
            Some("kill") => "强制停止",
            Some("prune" | "system-prune" | "image-prune") => "清理",
            Some("network" | "volume" | "snapshot" | "compose" | "pool") => match kbox::subcommand(argv) {
                "restore" => "恢复", "prune" => "清理", "disconnect" => "断开",
                "down" => "移除", "stop" => "停止", "kill" => "强制停止", _ => "删除",
            },
            _ => "执行",
        }
    }

    fn confirm_targets(argv: &[String]) -> Vec<String> {
        let head = argv.first().map(String::as_str).unwrap_or_default();
        if head == "network" && kbox::subcommand(argv) == "disconnect" {
            if let Some((network, container)) = argv.get(2).zip(argv.get(3)) {
                return vec![format!("容器 {container} 与网络 {network} 的连接")];
            }
        }
        if head == "compose" {
            return argv.windows(2).find(|pair| matches!(pair[0].as_str(), "-p" | "--project-name"))
                .map(|pair| vec![pair[1].clone()]).unwrap_or_else(|| {
                    argv.windows(2).find(|pair| matches!(pair[0].as_str(), "-f" | "--file"))
                        .and_then(|pair| std::path::Path::new(&pair[1]).parent()?.file_name())
                        .map(|name| vec![name.to_string_lossy().into_owned()]).unwrap_or_default()
                });
        }
        let start = if matches!(head, "network" | "volume" | "snapshot" | "pool") { 2 } else { 1 };
        let mut skip = false;
        let mut targets = Vec::new();
        for token in argv.iter().skip(start) {
            if skip { skip = false; continue; }
            if token.starts_with('-') {
                skip = matches!(token.as_str(), "--name" | "--keep" | "--max-bytes" | "--signal" | "-s" | "--timeout" | "-t" | "--image" | "--size" | "--max" | "--ttl");
                continue;
            }
            targets.push(token.clone());
        }
        targets
    }

    fn image_actions_card(&mut self, theme: &Theme, _cx: &mut Context<Self>) -> AnyElement {
        let fields = self.runtime.image_task.fields();
        div()
            .flex()
            .flex_col()
            .gap(px(14.))
            .children(fields.iter().map(|(key, label)| self.form_field(theme, key, label)))
            .into_any_element()
    }

    fn submit_image_task(&mut self, cx: &mut Context<Self>) {
        let task = self.runtime.image_task;
        self.runtime.form_errors.clear();
        for (key, label) in task.fields() {
            if self.form_value(key).trim().is_empty() {
                self.runtime.form_errors.insert(key, format!("请填写{label}"));
            }
        }
        if !self.runtime.form_errors.is_empty() {
            cx.notify();
            return;
        }
        let (_, _, parts, _) = task.action();
        let argv = match Self::expand_action_argv(parts, &self.runtime.form, None, &kbox::settings().registry) {
            Ok(argv) => argv,
            Err(_) => return,
        };
        if let Err(error) = kbox::validate_action_argv(&argv) {
            self.set_notice(NoticeLevel::Error, error, cx);
            return;
        }
        if task == ImageTask::Login {
            let command = format!(
                "{}{} login {} --username YOUR_USERNAME --password-stdin",
                if cfg!(windows) { "& " } else { "" },
                crate::ops::remote::sh_quote(&kbox::cli_path().to_string_lossy()),
                crate::ops::remote::sh_quote(&self.form_value("registry")),
            );
            cx.write_to_clipboard(gpui::ClipboardItem::new_string(command));
            self.runtime.dialog = RuntimeDialog::None;
            self.set_notice(NoticeLevel::Success, "已复制登录命令，请在终端输入凭据", cx);
        } else {
            self.runtime_start(argv, cx);
        }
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
            ).text_color(theme.text_muted));
            if searching {
                body = body.child(self.empty_cta(theme, "清除搜索", "image_cta_clear", cx));
            } else {
                body = body.child(self.empty_cta(theme, "拉取镜像", "image_cta_pull", cx));
            }
            return body.into_any_element();
        }
        // Pin digest / size / pulled so the header row labels those columns;
        // empty values use "—" like other inventory tables.
        let cell = |s: &str| if s.is_empty() { "—".into() } else { s.to_string() };
        table_card_widths(
            theme,
            "镜像",
            &["镜像", "摘要", "大小", "拉取时间"],
            images,
            "暂无镜像",
            move |r| {
                vec![
                    r.reference(),
                    cell(&r.digest),
                    cell(&r.size),
                    cell(&r.pulled),
                ]
            },
            Some(|r: &kbox::ImageRecord| RuntimeDetail::Image(r.reference())),
            self.runtime.table_sort.get("镜像").copied(),
            self.runtime.table_show_all.contains("镜像"),
            selected.as_deref(),
            &[None, Some(120.), Some(72.), Some(110.)],
            0,
            None,
            cx,
        )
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
        self.runtime.image_detail_error = None;
        self.runtime.detail_generation = self.runtime.detail_generation.wrapping_add(1);
        let generation = self.runtime.detail_generation;
        let task = cx.spawn(async move |this, cx| {
            let history_args = ["history", name.as_str()];
            let inspect_args = ["image-inspect", name.as_str()];
            let (history, inspect) = tokio::join!(kbox::query(&history_args), kbox::query(&inspect_args));
            let error = history.as_ref().err().or_else(|| inspect.as_ref().err()).cloned();
            let _ = this.update(cx, |this: &mut Root, cx| {
                if this.runtime.detail_generation != generation { return; }
                if this.runtime.selected_image.as_deref() != Some(&name) || this.runtime.probe_frozen { return; }
                if let Ok(history) = history { this.runtime.image_layers = kbox::parse_image_history(&history); }
                if let Ok(inspect) = inspect { this.runtime.image_inspect = kbox::parse_image_inspect(&inspect); }
                this.runtime.image_detail_error = error;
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
            .flex_none()
            .flex_wrap()
            .items_center()
            .gap(px(8.))
            .child(
                div()
                    .flex_1()
                    .flex_basis(px(240.))
                    .min_w(px(0.))
                    .child(code_line(theme, &name, CodeKind::Plain)),
            )
            .child(div().flex().flex_none().items_center().gap(px(8.)).children(chips))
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
            .child(div().flex().flex_none().flex_wrap().gap(px(4.)).children(tab_buttons))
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

    fn resource_empty_card(&mut self, theme: &Theme, title: &'static str, label: &'static str, action: &'static str, cx: &mut Context<Self>) -> AnyElement {
        let searching = !self.runtime.query.trim().is_empty();
        card(theme).p(px(14.)).gap(px(8.))
            .child(section_title_with_icon(theme, title, Some(0), super::table::table_icon(title)))
            .child(kit::empty_state(theme, if searching { "search" } else { super::table::table_icon(title) },
                &if searching { format!("没有匹配的{title}") } else { format!("暂无{title}") }).text_color(theme.text_muted))
            .child(if searching { self.empty_cta(theme, "清除筛选", "box_cta_clear", cx) } else { self.empty_cta(theme, label, action, cx) })
            .into_any_element()
    }

    fn empty_cta(
        &mut self,
        theme: &Theme,
        label: &'static str,
        action: &'static str,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let kind = action;
        let task = ResourceTask::from_empty_action(kind);
        let reason = task.and_then(|task| self.resource_task_reason(task, None));
        div()
            .flex()
            .flex_col().items_center().gap(px(8.))
            .pt(px(8.))
            .children(reason.map(|reason| text(reason).text_size(px(arc::TEXT_XS)).text_color(theme.text_muted)))
            .child(
                Button::new(SharedString::from(format!("cta-{kind}")), label)
                    .icon(task.map(ResourceTask::icon).unwrap_or_else(|| match kind {
                        "image_cta_clear" | "box_cta_clear" => "x",
                        "pool_cta_refresh" => "refresh-cw",
                        "image_cta_pull" => ImageTask::Pull.icon(),
                        "build_cta_go" => "arrow-right",
                        _ => action_icon(label).unwrap_or("plus"),
                    }))
                    .style(ButtonStyle::Primary)
                    .disabled(reason.is_some()).tooltip(reason.unwrap_or(label))
                    .on_click(cx.listener(move |this, _, window, cx| {
                        if let Some(task) = task {
                            this.open_resource_task(task, None, cx);
                            return;
                        }
                        match kind {
                            "image_cta_pull" => this.open_image_task(ImageTask::Pull, None, cx),
                            "box_cta_run" => this.open_runtime_dialog(RuntimeDialog::Run, cx),
                            "pool_cta_refresh" => this.runtime_refresh(cx),
                            // A filtered empty state needs an escape hatch,
                            // not just "no matching rows" text.
                            "image_cta_clear" | "box_cta_clear" => {
                                if matches!(this.route, Route::Runtime(RuntimePage::Boxes)) {
                                    this.runtime.box_filter = BoxFilter::All;
                                    this.save_runtime_preferences(cx);
                                }
                                if matches!(this.route, Route::Runtime(RuntimePage::Events)) { this.runtime.event_kind = None; }
                                this.runtime.query.clear();
                                this.runtime_filter
                                    .update(cx, |f, cx| f.set_text("", cx));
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
        title: &'static str,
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
            let reason = if parts.first() == Some(&"port-forward") {
                Some("当前 kbox MicroVM 不支持动态端口转发；请在创建容器时设置端口映射")
            } else {
                box_action_reason(self.runtime.data.boxes.iter().find(|b| Some(b.label()) == self.runtime.selected_box.as_deref()), "update", self.runtime.busy)
            };
            let is_danger = *danger;
            let mut button = Button::new(*id, *label).disabled(reason.is_some()).tooltip(reason.unwrap_or("更新当前容器配置")).style(if is_danger {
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
            .child(section_title_with_icon(theme, title, None, "cpu"))
            .child(text("CPU 和内存配置需要先停止容器。").text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
            .children(field_rows)
            .child(row)
            .into_any_element()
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
            .child(text("支持单/双引号和反斜线；不展开变量，不执行管道。")
                .text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
            .child(
                div()
                    .flex()
                    .gap(px(8.))
                    .child(div().flex_1())
                    .child(
                        Button::new("exec-run", "执行")
                            .disabled(box_action_reason(self.runtime.data.boxes.iter().find(|b| Some(b.label()) == self.runtime.selected_box.as_deref()), "exec", self.runtime.busy).is_some())
                            .tooltip(box_action_reason(self.runtime.data.boxes.iter().find(|b| Some(b.label()) == self.runtime.selected_box.as_deref()), "exec", self.runtime.busy).unwrap_or("在当前容器执行命令"))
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
            "资源配置",
            &[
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
            .child(kit::empty_state(theme, "hammer", "找不到这条构建记录").text_color(theme.text_muted))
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
                    text("从本地 Dockerfile 构建镜像")
                        .text_size(px(arc::TEXT_XS))
                        .text_color(theme.text_muted),
                );
                // This card is built from `&self`, so it cannot call the
                // `&mut self` empty_cta helper; a plain Button is enough.
                body = body.child(
                    div()
                        .flex()
                        .justify_center()
                        .pt(px(8.))
                        .child(
                            Button::new("cta-build_cta_go", "构建镜像")
                                .icon(ImageTask::Build.icon())
                                .style(ButtonStyle::Ghost)
                                .on_click(cx.listener(|this, _, _, cx| {
                                    this.open_image_task(ImageTask::Build, None, cx)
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
    /// selected build's steps beside it, stacking when the content area narrows.
    /// kbox has no build-history query, so the list is exactly the builds
    /// started from this app and persisted by `BuildHistory`.
    fn builds_page(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let builds = self.visible_builds();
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
        let selected = self.runtime.selected_build_from(&visible).map(|build| build.id.clone());

        let header = div()
            .flex()
            .items_center()
            .gap(px(8.))
            .child(section_title_with_icon(theme, "构建历史", Some(visible.len()), "hammer").flex_1());

        let list = card(theme)
            .flex_1().flex_basis(px(300.)).min_w(px(0.))
            .max_h(px(540.))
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
                ).text_color(theme.text_muted));
            if builds.is_empty() {
                body = body
                    .child(
                        text("点击上方「构建镜像」开始，或在终端运行：")
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_muted),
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
                .iter().copied()
                .map(|(index, build)| {
                    let is_selected = selected.as_deref() == Some(build.id.as_str());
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

        let detail = match self.runtime.selected_build_from(&visible) {
            Some(build) => self.build_detail_pane(theme, build, cx),
            None => card(theme)
                .flex_1().flex_basis(px(420.)).min_w(px(0.))
                .min_h(px(200.))
                .p(px(16.))
                .flex()
                .items_center()
                .justify_center()
                .child(kit::empty_state(
                    theme,
                    "hammer",
                    // no-cta: a prompt to pick a row, not a dead end.
                    if needle.is_empty() { "选择一条构建查看详情" } else { "没有匹配的构建" },
                ).text_color(theme.text_muted))
                .when(!needle.is_empty(), |d| d.flex_col().gap(px(8.)).child(
                    Button::new("build-clear-search", "清除搜索").icon("x").style(ButtonStyle::Ghost)
                        .on_click(cx.listener(|this, _, _, cx| {
                            this.runtime.query.clear();
                            this.runtime_filter.update(cx, |f, cx| f.set_text("", cx));
                            cx.notify();
                        }))))
                .into_any_element(),
        };

        div()
            .flex()
            .flex_wrap()
            .gap(px(12.))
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
                    .text_color(theme.text_muted),
            );
        }
        meta = meta.child(refs);

        let internal_steps = build.steps.iter().filter(|s| s.internal).count();
        let mut tabs = div().flex().flex_wrap().items_center().gap(px(6.));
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
                        ).text_color(theme.text_muted))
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
                                            .text_color(theme.text_muted),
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
                                            .text_color(theme.text_muted),
                                    )
                                })
                                .child(
                                    div().flex_none().w(px(52.)).flex().justify_end().child(
                                        text(SharedString::from(duration))
                                            .text_size(px(arc::TEXT_XS))
                                            .text_color(theme.text_muted),
                                    ),
                                );
                            line.into_any_element()
                        })
                        .collect();
                    div().flex().flex_col().children(rows).into_any_element()
                }
            }
        };

        card(theme)
            .flex_1().flex_basis(px(420.))
            .h(px(540.))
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
                                    .text_color(theme.text_muted),
                            ),
                    )
                    .child(kit::pill(
                        if ok { "已完成" } else { "失败" },
                        if ok { theme.success } else { theme.error },
                    ))
                    .when(!matches!(self.route, Route::RuntimeDetail(RuntimeDetail::Build(_))), |d| d.child(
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
                    )),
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
        let stats = kbox::parse_stats(&self.runtime.data.stats);
        let has_current_sample = !stats.is_empty();
        let rows: Vec<_> = stats.into_iter()
            .filter(|r| matches_query(&query, &[&r.name, &r.cpu, &r.memory]))
            .collect();
        let latest = self.runtime.samples.back().copied().unwrap_or_default();
        let metrics = div()
            .flex()
            .flex_wrap()
            .gap(px(12.))
            .child(metric(&theme, "CPU", if !has_current_sample { "—".into() } else { format!("{:.1} %", latest.cpu) }, "100% 表示占用一个 CPU 核心"))
            .child(metric(&theme, "内存", if !has_current_sample { "—".into() } else { format!("{:.0} MiB", latest.memory) }, "常驻"))
            .child(metric(&theme, "网络", if !has_current_sample { "—".into() } else { format!("{:.1} MiB", latest.network) }, "累计接收与发送"))
            .child(metric(&theme, "磁盘", if !has_current_sample { "—".into() } else { format!("{:.1} MiB", latest.disk) }, "累计读取与写入"));
        let mut table = card(theme)
            .p(px(14.))
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(section_title_with_icon(theme, "容器用量", Some(rows.len()), "box"));
        if rows.is_empty() {
            table = table
                .child(kit::empty_state(theme, "box", if query.trim().is_empty() { "当前没有容器用量采样" } else { "没有匹配的容器用量" }).text_color(theme.text_muted))
                .child(if query.trim().is_empty() { self.empty_cta(theme, "运行容器", "box_cta_run", cx) } else { self.empty_cta(theme, "清除搜索", "box_cta_clear", cx) });
        } else {
            table = div().child(table_card(theme, "容器用量", &["容器", "CPU %", "内存", "累计网络", "累计磁盘"], &rows, "暂无活动容器",
                |r| vec![r.name.clone(), r.cpu.clone(), r.memory.clone(), format!("{:.1} MiB", r.network), format!("{:.1} MiB", r.disk)],
                Some(|r: &kbox::StatRow| RuntimeDetail::Box(r.name.clone())),
                self.runtime.table_sort.get("容器用量").copied(), self.runtime.table_show_all.contains("容器用量"),
                self.runtime.selected_box.as_deref(), cx));
        }
        let history: Vec<kbox::ResourceSample> = self.runtime.samples.iter().copied().collect();
        let series: [(&'static str, String, Hsla, Vec<f32>); 4] = [
            (
                "CPU",
                if self.runtime.samples.is_empty() { "—".into() } else { format!("{:.1} %", latest.cpu) },
                theme.error,
                history.iter().map(|v| v.cpu).collect(),
            ),
            (
                "内存",
                if self.runtime.samples.is_empty() { "—".into() } else { format!("{:.0} MiB", latest.memory) },
                theme.accent,
                history.iter().map(|v| v.memory).collect(),
            ),
            (
                "网络",
                if self.runtime.samples.is_empty() { "—".into() } else { format!("{:.1} MiB", latest.network) },
                theme.success,
                history.iter().map(|v| v.network).collect(),
            ),
            (
                "磁盘",
                if self.runtime.samples.is_empty() { "—".into() } else { format!("{:.1} MiB", latest.disk) },
                theme.warning,
                history.iter().map(|v| v.disk).collect(),
            ),
        ];
        let charts: Vec<AnyElement> = series
            .iter()
            .map(|(label, value, color, points)| {
                div()
                    .w(px(150.)).flex_none()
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
                            .flex_wrap()
                            .gap(px(16.))
                            .justify_between()
                            .children(charts),
                    )
                    .child(
                        text(format!("{}\n网络与磁盘为采样时活动容器的累计 I/O，非速率{}", self.runtime.sample_caption(),
                            if !has_current_sample && !history.is_empty() { "；当前无采样，图表保留历史" } else { "" }))
                            .text_size(px(arc::TEXT_XS))
                            .text_color(theme.text_placeholder),
                    ),
            )
            .into_any_element()
    }

    fn record_build(&mut self, argv: &[String], ok: bool, duration_ms: u64, output: &str) -> Result<(), String> {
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
            id: format!("build-{}", now.timestamp_nanos_opt().unwrap_or(now.timestamp_micros() * 1000)),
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
        let saved = self.runtime.build_history.append(record).map_err(|e| format!("构建历史写入失败：{e:#}"));
        self.runtime.replace_build_records(self.runtime.build_history.records().to_vec());
        saved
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
                            this.runtime_set_events(!this.runtime.events_enabled, cx);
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
                                if let Err(error) = kbox::reset_settings() {
                                    this.set_notice(NoticeLevel::Error, error, cx);
                                    return;
                                }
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
                                this.runtime_reconnect_events(cx);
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
        if let Err(error) = kbox::save_settings(kbox::RuntimeSettings {
            cli_path,
            core_secs,
            full_secs,
            events_enabled: self.runtime.events_enabled,
            registry,
        }) {
            self.set_notice(NoticeLevel::Error, error, cx);
            return;
        }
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
        if argv.first().is_some_and(|a| a == "snapshot") && kbox::subcommand(argv) == "restore" {
            if let Some(pair) = argv.windows(2).find(|pair| pair[0] == "--name") {
                body = body.child(row(theme, "新容器".into(), pair[1].clone()));
            }
        }
        if targets.is_empty() {
            let scope = match (argv.first().map(String::as_str).unwrap_or_default(), kbox::subcommand(argv)) {
                ("pool", "stop") => "将排空并停止本机预热池，所有预热镜像都会受影响。".to_string(),
                ("snapshot", "prune") => format!("保留最新 {} 份快照，清理更旧且未被引用的快照；当前筛选不限制范围。", argv.windows(2).find(|p| p[0] == "--keep").map(|p| p[1].as_str()).unwrap_or("0")),
                ("image-prune", _) => if argv.iter().any(|a| a == "--all") { "将清理本机全部未使用镜像；当前筛选不限制范围。".into() } else { "将清理本机无标签且未使用的镜像；当前筛选不限制范围。".into() },
                ("prune", _) => "将删除本机全部已停止容器；当前筛选不限制范围。".into(),
                ("system-prune", _) => "将按上方命令清理本机运行时资源；当前筛选不限制范围。".into(),
                _ => format!("将{verb}上方命令指定的资源。"),
            };
            body = body.child(
                text(scope)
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
        let deletes = matches!(argv.first().map(String::as_str), Some("rm" | "rmi" | "prune" | "image-prune" | "system-prune"))
            || matches!(kbox::subcommand(argv), "rm" | "down" | "prune");
        body = body.when(dangerous && deletes, |d| {
            d.child(
                text("此操作不可撤销")
                    .text_size(px(arc::TEXT_XS))
                    .text_color(theme.error),
            )
        });
        body.into_any_element()
    }

    fn runtime_ops_card(&mut self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let Some(latest) = self.runtime.operations.last().cloned() else { return div().into_any_element(); };
        let selected = self.runtime.selected_operation.and_then(|id| self.runtime.operations.iter().find(|op| op.id == id)).cloned().unwrap_or_else(|| latest.clone());
        let expanded = self.runtime.operations_expanded;
        let elapsed = latest.duration_ms.unwrap_or_else(|| latest.started.elapsed().as_millis() as u64);
        let (label, icon, color) = match latest.ok {
            None => ("执行中", "loader-circle", theme.accent),
            Some(true) => ("成功", "circle-check", theme.success),
            Some(false) => ("失败", "circle-x", theme.error),
        };
        let mut body = card(theme).p(px(12.)).gap(px(8.))
            .child(div().flex().items_center().gap(px(8.))
                .child(if latest.ok.is_none() { kit::spinner("runtime-task-running", 14., color).into_any_element() } else { kit::icon(icon, 14., color).into_any_element() })
                .child(text(format!("{label} · {}", kbox::format_duration(elapsed))).text_size(px(arc::TEXT_XS)).text_color(color))
                .child(div().flex_1().min_w(px(0.)).truncate().child(code_line(theme, &latest.command, CodeKind::Command)))
                .child(Button::new("runtime-task-history", if expanded { "收起任务" } else { "任务与结果" })
                    .icon("book-open").style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|this, _, _, cx| { this.runtime.operations_expanded = !this.runtime.operations_expanded; cx.notify(); }))));
        if latest.ok == Some(false) && !expanded {
            body = body.child(text(latest.detail.lines().next().unwrap_or("命令失败").to_string()).text_size(px(arc::TEXT_XS)).text_color(theme.error));
        }
        if expanded {
            let rows = self.runtime.operations.iter().rev().map(|op| {
                let id = op.id;
                let state = match op.ok { None => "执行中", Some(true) => "成功", Some(false) => "失败" };
                div().id(SharedString::from(format!("runtime-op-{id}"))).flex().gap(px(8.)).py(px(4.))
                    .cursor_pointer().when(selected.id == id, |d| d.bg(theme.element_selected))
                    .child(text(format!("{} · {state}", op.at)).text_size(px(arc::TEXT_XS)).text_color(theme.text_muted))
                    .child(div().flex_1().min_w(px(0.)).truncate().child(code_line(theme, &op.command, CodeKind::Command)))
                    .on_click(cx.listener(move |this, _, _, cx| { this.runtime.selected_operation = Some(id); cx.notify(); }))
                    .into_any_element()
            }).collect::<Vec<_>>();
            body = body.child(div().id("runtime-op-list").max_h(px(120.)).overflow_y_scroll().children(rows));
            if selected.ok.is_some() {
                body = body.child(text(format!("结果 · {}", selected.command)).text_size(px(arc::TEXT_XS)).text_color(theme.text_muted));
                body = body.child(div().id("runtime-op-result").max_h(px(180.)).overflow_y_scroll()
                    .child(log_block(theme, &selected.detail, "无输出", CodeKind::Log)));
                let output = selected.detail.clone();
                let mut actions = div().flex().items_center().gap(px(8.))
                    .child(Button::new("runtime-task-copy-result", "复制结果").icon("copy").style(ButtonStyle::Ghost)
                        .on_click(cx.listener(move |this, _, _, cx| {
                            cx.write_to_clipboard(gpui::ClipboardItem::new_string(output.clone()));
                            this.set_notice(NoticeLevel::Success, "已复制任务结果", cx);
                        })));
                if selected.ok == Some(false) && kbox::retry_safe(&selected.argv) {
                    let argv = selected.argv;
                    actions = actions.child(Button::new("runtime-task-retry", "重试任务").icon("refresh-cw")
                        .disabled(self.runtime.busy).tooltip(if self.runtime.busy { "另一个运行时任务正在执行" } else { "使用原参数重试" })
                        .on_click(cx.listener(move |this, _, _, cx| this.runtime_start(argv.clone(), cx))));
                } else if selected.ok == Some(false) {
                    actions = actions.child(text("请先刷新资源状态，检查是否部分完成后再重新发起。").text_size(px(arc::TEXT_XS)).text_color(theme.text_muted));
                }
                body = body.child(actions);
            }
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
        let argv = Root::compose_run_argv(&f, &flags, "g", "").unwrap();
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
    fn feature_run_form_preserves_quoted_command() {
        let f = form(&[("image", "alpine"), ("command", "printf '%s|%s' 'hello world' ''")]);
        let argv = Root::compose_run_argv(&f, &HashSet::new(), "g", "").unwrap();
        assert_eq!(argv, ["run", "alpine", "--", "printf", "%s|%s", "hello world", ""]);
        let invalid = form(&[("command", "printf 'unfinished")]);
        assert!(Root::compose_run_argv(&invalid, &HashSet::new(), "g", "").is_err());
    }

    #[test]
    fn feature_run_form_flags_units_and_exclusions() {
        let f = form(&[("image", "alpine"), ("memory", "256"), ("restart", "always")]);
        let rm: HashSet<&'static str> = ["--rm"].iter().copied().collect();
        let argv = Root::compose_run_argv(&f, &rm, "m", "").unwrap();
        assert!(argv.contains(&"--rm".to_string()));
        assert!(argv.contains(&"256m".to_string()));
        assert!(!argv.contains(&"--restart".to_string()), "--rm excludes --restart");
        let no_rm: HashSet<&'static str> = HashSet::new();
        let argv = Root::compose_run_argv(&f, &no_rm, "g", "").unwrap();
        assert!(argv.contains(&"always".to_string()));
        assert!(argv.contains(&"256g".to_string()));
    }

    #[test]
    fn feature_run_form_default_image_and_registry() {
        let empty: HashMap<&'static str, String> = HashMap::new();
        let flags: HashSet<&'static str> = HashSet::new();
        let argv = Root::compose_run_argv(&empty, &flags, "g", "mirror.example/").unwrap();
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
    fn detail_divider_uses_its_content_origin_and_clamps_the_release() {
        assert_eq!(detail_width_at(740., 312.), 416.);
        assert_eq!(detail_width_at(368., 56.), 300.);
        assert_eq!(detail_width_at(100., 312.), 220.);
        assert_eq!(detail_width_at(1200., 312.), 560.);
    }
    use gpui::AssetSource;

    #[test]
    fn default_run_has_no_invisible_command_override_and_dismiss_keeps_drafts() {
        let mut ui = RuntimeUi::default();
        let argv = Root::compose_run_argv(&ui.form, &ui.run_flags, ui.memory_unit, "").unwrap();
        assert_eq!(argv.last().map(String::as_str), Some(DEFAULT_RUN_IMAGE));
        assert!(!argv.iter().any(|arg| arg == "--"));
        ui.form.insert("command", "printf '%s' 'hello world'".into());
        ui.dialog = RuntimeDialog::Confirm;
        ui.pending = Some(vec!["rm".into(), "web".into()]);
        ui.busy = true;
        ui.dismiss_dialog();
        assert_eq!(ui.dialog, RuntimeDialog::None);
        assert!(ui.pending.is_none());
        assert_eq!(ui.form["command"], "printf '%s' 'hello world'");
        assert!(ui.busy, "dismissing a dialog never cancels a task");
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn quitting_takes_and_stops_both_read_only_streams_once() {
        let mut ui = RuntimeUi::default();
        for slot in [&mut ui.events_child, &mut ui.logs_child] {
            let child = tokio::process::Command::new("/bin/sleep").arg("30")
                .kill_on_drop(true).spawn().unwrap();
            *slot = Some(Arc::new(Mutex::new(Some(child))));
        }
        let children = ui.stop_streams();
        assert_eq!(children.len(), 2);
        assert!(ui.stop_streams().is_empty());
        for mut child in children {
            let status = tokio::time::timeout(Duration::from_secs(2), child.wait()).await.unwrap().unwrap();
            assert!(!status.success());
        }
    }

    #[test]
    fn image_operations_have_distinct_bundled_icons() {
        use gpui::AssetSource;
        let tasks = [ImageTask::Pull, ImageTask::Build, ImageTask::Push, ImageTask::Tag,
            ImageTask::Login, ImageTask::Logout, ImageTask::Prune, ImageTask::PruneAll,
            ImageTask::PruneContainers, ImageTask::SystemPrune];
        let mut icons = HashSet::new();
        for task in tasks {
            assert!(icons.insert(task.icon()), "duplicate icon for {task:?}");
            let path = format!("icons/{}.svg", task.icon());
            assert!(super::super::assets::Assets.load(&path).unwrap().is_some(), "missing {path}");
        }
    }

    #[test]
    fn resource_tasks_only_show_fields_used_by_their_command() {
        use ResourceTask::*;
        for task in [NetworkCreate, NetworkRemove, NetworkConnect, NetworkDisconnect, VolumeCreate, VolumeRemove,
            SnapshotCreate, SnapshotRestore, SnapshotRemove, SnapshotPrune, PoolStart, PoolStop,
            ComposeUp, ComposeConfig, ComposeStop, ComposeDown, ComposeRestart, ComposeLogs] {
            let (_, _, parts, dangerous) = task.action();
            let fields = task.fields();
            for part in parts {
                if let Some(key) = part.strip_prefix('@') {
                    assert!(fields.iter().any(|(k, _)| *k == key), "{task:?}: missing {key}");
                }
            }
            for (key, _) in fields {
                assert!(*key == "compose_project" || parts.iter().any(|p| *p == format!("@{key}")), "{task:?}: unrelated {key}");
            }
            let form = fields.iter().map(|(key, _)| (*key, "sample".to_string())).collect();
            let argv = task.argv(&form).unwrap();
            assert!(kbox::validate_action_argv(&argv).is_ok());
            if dangerous { assert!(kbox::needs_confirm(&argv), "{task:?} must confirm"); }
            assert!(super::super::assets::Assets.load(&format!("icons/{}.svg", task.icon())).unwrap().is_some(), "missing {}", task.icon());
        }
        assert_eq!(SnapshotRemove.fields(), &[("snap_name", "快照")]);
        assert!(!SnapshotRestore.fields().iter().any(|(key, _)| *key == "snap_box"));
        assert!(PoolStop.fields().is_empty());
    }

    #[test]
    fn resource_actions_follow_the_observed_state() {
        let running = kbox::BoxRecord { status: "running".into(), ..Default::default() };
        let stopped = kbox::BoxRecord { status: "exited".into(), ..Default::default() };
        let paused = kbox::BoxRecord { status: "paused".into(), ..Default::default() };
        assert_eq!(box_primary(&running).0, "stop");
        assert_eq!(box_primary(&stopped).0, "start");
        assert_eq!(box_primary(&paused).0, "unpause");
        for (record, blocked, allowed) in [(&running, "start", "stop"), (&stopped, "stop", "snapshot"), (&paused, "snapshot", "unpause")] {
            assert!(box_action_reason(Some(record), blocked, false).is_some());
            assert!(box_action_reason(Some(record), allowed, false).is_none());
            assert!(box_action_reason(Some(record), allowed, true).is_some());
        }
        let mut ui = RuntimeUi::default();
        ui.data.installed = true;
        assert!(ui.task_reason(ResourceTask::SnapshotCreate, None).is_some());
        ui.data.boxes.push(stopped);
        assert!(ui.task_reason(ResourceTask::SnapshotCreate, None).is_none());
        assert!(ui.task_reason(ResourceTask::PoolStop, None).is_some());
        ui.data.pool.push(kbox::PoolRecord::default());
        assert!(ui.task_reason(ResourceTask::PoolStart, None).is_some());
        assert_eq!(ui.task_reason(ResourceTask::PoolStop, None).is_none(), !cfg!(windows));
        assert!(ui.task_reason(ResourceTask::NetworkRemove, Some("bridge")).is_some());
        ui.data.volumes.push(kbox::VolumeRecord { name: "data".into(), in_use_by: "web".into(), ..Default::default() });
        assert!(ui.task_reason(ResourceTask::VolumeRemove, Some("data")).is_some());
        ui.busy = true;
        assert!(ui.task_reason(ResourceTask::VolumeCreate, None).is_some());
    }

    #[test]
    fn empty_resource_actions_keep_the_same_state_rules() {
        let mut ui = RuntimeUi::default();
        ui.data.installed = true;
        let task = ResourceTask::from_empty_action("snapshot_cta").unwrap();
        assert!(ui.task_reason(task, None).is_some());
        ui.data.boxes.push(kbox::BoxRecord { status: "stopped".into(), ..Default::default() });
        assert!(ui.task_reason(task, None).is_none());
        ui.busy = true;
        for action in ["snapshot_cta", "network_cta", "volume_cta", "pool_cta", "compose_cta"] {
            assert!(ui.task_reason(ResourceTask::from_empty_action(action).unwrap(), None).is_some());
        }
        assert!(ResourceTask::from_empty_action("box_cta_clear").is_none());
    }

    #[test]
    fn each_operation_in_a_resource_menu_has_a_distinct_bundled_glyph() {
        use ResourceTask::*;
        for group in [vec![NetworkCreate, NetworkRemove, NetworkConnect, NetworkDisconnect],
            vec![VolumeCreate, VolumeRemove], vec![SnapshotCreate, SnapshotRestore, SnapshotRemove, SnapshotPrune],
            vec![PoolStart, PoolStop], vec![ComposeUp, ComposeConfig, ComposeStop, ComposeDown, ComposeRestart, ComposeLogs]] {
            let mut names = HashSet::new();
            let mut drawings = HashSet::new();
            for task in group {
                assert!(names.insert(task.icon()), "reused action icon: {task:?}");
                let data = super::super::assets::Assets.load(&format!("icons/{}.svg", task.icon())).unwrap().unwrap();
                assert!(drawings.insert(data.into_owned()), "duplicate SVG drawing: {task:?}");
            }
        }
    }

    #[test]
    fn running_a_selected_local_image_keeps_its_reference_until_the_user_changes_it() {
        let mut ui = RuntimeUi::default();
        let image = "docker.io/library/alpine:latest";
        ui.form.insert("image", image.into());
        assert_eq!(ui.run_registry("mirror.local"), "mirror.local");
        ui.run_source_image = Some(image.into());
        assert_eq!(ui.run_registry("mirror.local"), "");
        ui.form.insert("image", "node:latest".into());
        assert_eq!(ui.run_registry("mirror.local"), "mirror.local");
    }

    #[test]
    fn returning_to_a_list_restores_its_query_and_keeps_selection_and_paging() {
        let mut ui = RuntimeUi::default();
        ui.query = "data".into();
        ui.search_expanded = true;
        ui.table_page.insert("卷", 1);
        ui.table_selected.insert("卷", "data-28".into());
        ui.checked.insert("web".into());
        let scroll = ScrollHandle::new();
        scroll.set_offset(gpui::point(px(0.), px(-240.)));
        ui.remember_list(RuntimePage::Volume, scroll);
        ui.restore_list(RuntimePage::Images);
        assert!(ui.query.is_empty());
        assert!(!ui.search_expanded);
        ui.query = "alpine".into();
        ui.remember_list(RuntimePage::Images, ScrollHandle::new());
        let restored = ui.restore_list(RuntimePage::Volume);
        assert_eq!(restored.offset(), gpui::point(px(0.), px(-240.)));
        assert_eq!(ui.query, "data");
        assert!(ui.search_expanded);
        assert_eq!(ui.table_page["卷"], 1);
        assert_eq!(ui.table_selected["卷"], "data-28");
        assert!(ui.checked.contains("web"));
        let images = ui.restore_list(RuntimePage::Images);
        assert_eq!(images.offset(), gpui::point(px(0.), px(0.)));
        assert_eq!(ui.query, "alpine");
    }

    #[test]
    fn task_completion_preserves_new_dialog_and_drafts_and_rejects_stale_results() {
        let mut ui = RuntimeUi::default();
        ui.dialog = RuntimeDialog::ImageActions;
        assert!(ui.begin_operation(1, vec!["pull".into(), "alpine".into()]));
        assert_eq!(ui.dialog, RuntimeDialog::None);
        assert!(ui.busy);
        assert!(!ui.begin_operation(2, vec!["build".into()]));
        ui.dialog = RuntimeDialog::VolumeActions;
        ui.form.insert("vol_name", "draft".into());
        assert!(!ui.finish_operation(99, &Ok("stale".into())));
        assert!(ui.busy);
        assert!(ui.finish_operation(1, &Err("network unavailable".into())));
        assert_eq!(ui.dialog, RuntimeDialog::VolumeActions);
        assert_eq!(ui.form["vol_name"], "draft");
        assert_eq!(ui.operations[0].ok, Some(false));
        assert_eq!(ui.operations[0].detail, "network unavailable");
        assert!(ui.operations[0].duration_ms.is_some());
        assert!(!ui.busy);
        assert!(ui.begin_operation(2, vec!["pull".into(), "alpine".into()]));
        assert!(!ui.finish_operation(1, &Ok("late".into())));
        assert!(ui.busy);
        assert!(ui.finish_operation(2, &Ok("digest: sha256:123".into())));
        assert_eq!(ui.operations.len(), 2);
        assert_eq!(ui.operations[1].ok, Some(true));
    }

    #[test]
    fn header_and_menu_sort_start_ascending_and_reset_only_their_table_page() {
        let mut ui = RuntimeUi::default();
        ui.table_page.insert("卷", 3);
        ui.table_page.insert("网络", 2);
        ui.sort_table("卷", 1);
        assert_eq!(ui.table_sort["卷"], (1, false));
        assert!(!ui.table_page.contains_key("卷"));
        assert_eq!(ui.table_page["网络"], 2);
        ui.sort_table("卷", 1);
        assert_eq!(ui.table_sort["卷"], (1, true));
        ui.sort_table("卷", 0);
        assert_eq!(ui.table_sort["卷"], (0, false));
        let values = vec![vec!["10".into()], vec!["2".into()], vec!["1".into()]];
        assert_eq!(table_order(&values, Some((0, false))), [2, 1, 0]);
        assert_eq!(table_order(&values, Some((0, true))), [0, 1, 2]);
    }

    #[test]
    fn failed_refresh_keeps_last_good_data_timestamp_and_samples() {
        let mut ui = RuntimeUi::default();
        ui.checked.insert("web".into());
        ui.query = "filtered-out".into();
        ui.apply(RuntimePatch::Core { boxes: vec![kbox::BoxRecord { name: "web".into(), ..Default::default() }], pool: vec![], pool_running: Some(false), stats: r#"[{"name":"web","cpu_percent":1.25,"memory_bytes":1048576}]"#.into(), at: "10:00:00".into(), errors: vec![] });
        assert!(ui.checked.contains("web"), "filtering keeps selection");
        assert_eq!(ui.stamp("boxes"), "10:00:00");
        assert_eq!(ui.samples.len(), 1);
        ui.apply(RuntimePatch::Core { boxes: vec![], pool: vec![], pool_running: Some(false), stats: String::new(), at: "10:00:03".into(), errors: vec![("boxes".into(), "unreachable".into()), ("stats".into(), "timeout".into())] });
        assert_eq!(ui.data.boxes[0].name, "web");
        assert!(ui.checked.contains("web"), "a failed refresh keeps selection");
        assert_eq!(ui.stamp("boxes"), "10:00:00");
        assert_eq!(ui.stamp("pool"), "10:00:03");
        assert_eq!(ui.samples.len(), 1);
        assert_eq!(ui.page_errors(RuntimePage::Boxes).len(), 1);
        assert_eq!(ui.page_errors(RuntimePage::Activity).len(), 1);
        assert!(ui.page_errors(RuntimePage::Commands).is_empty());
        assert!(!ui.page_loading(RuntimePage::Boxes));
        ui.apply(RuntimePatch::Core { boxes: vec![], pool: vec![], pool_running: Some(false), stats: "[]".into(), at: "10:00:06".into(), errors: vec![] });
        assert!(ui.data.boxes.is_empty());
        assert!(ui.checked.is_empty(), "a removed resource leaves the selection");
        assert!(ui.page_errors(RuntimePage::Boxes).is_empty());
        assert_eq!(ui.samples.len(), 1, "an empty result is not a zero-valued container sample");
        assert!(ui.sample_caption().contains("最新 10:00:00"));
        assert_eq!(ui.stamp("stats"), "10:00:06", "the empty inventory was successfully refreshed");
    }

    #[test]
    fn sample_history_tracks_the_retained_range_and_caps_samples_with_times() {
        let mut ui = RuntimeUi::default();
        assert_eq!(ui.sample_caption(), "尚无容器用量采样");
        for _ in 0..65 {
            ui.apply(RuntimePatch::Core { boxes: vec![], pool: vec![], pool_running: Some(false),
                stats: r#"[{"name":"web","cpu_percent":0,"memory_bytes":0}]"#.into(),
                at: "10:01:00".into(), errors: vec![] });
        }
        assert_eq!((ui.samples.len(), ui.sample_times.len()), (64, 64));
        assert_eq!(ui.samples.back().unwrap().cpu, 0., "a real zero-valued row remains a valid sample");
        let now = Instant::now();
        ui.sample_times.front_mut().unwrap().0 = now - Duration::from_secs(250);
        ui.sample_times.back_mut().unwrap().0 = now;
        assert!(ui.sample_caption().starts_with("最近 64 次容器用量采样 · 覆盖 250 s · 最新 10:01:00（"));
    }

    #[test]
    fn build_detail_selection_stays_inside_the_visible_results() {
        let mut ui = RuntimeUi::default();
        let old = kbox::BuildRecord { id: "old".into(), ..Default::default() };
        let new = kbox::BuildRecord { id: "new".into(), ..Default::default() };
        let all = [(1, &new), (0, &old)];
        assert_eq!(ui.selected_build_from(&all).unwrap().id, "new");
        ui.selected_build = Some(0);
        assert_eq!(ui.selected_build_from(&all).unwrap().id, "old");
        assert_eq!(ui.selected_build_from(&all[..1]).unwrap().id, "new");
        assert!(ui.selected_build_from(&[]).is_none());
        assert_eq!(ui.selected_build, Some(0), "filtering does not erase the original selection");
        assert_eq!(ui.selected_build_from(&all).unwrap().id, "old");
    }

    #[test]
    fn copied_command_placeholders_keep_container_and_guest_command_boundaries() {
        for (verb, expected) in [
            ("logs", vec!["kbox", "logs", "-f", "--tail", "50", "fixture box"]),
            ("exec", vec!["kbox", "exec", "fixture box", "--", "sh", "-c", "uname -a"]),
        ] {
            let command = Root::runtime_command_groups().into_iter().flat_map(|(_, commands)| commands)
                .find(|(command, _)| command.starts_with(&format!("kbox {verb} "))).unwrap().0;
            assert_eq!(kbox::parse_command(&command.replace("<box>", "fixture box")).unwrap(), expected);
        }
    }

    #[test]
    fn events_keep_history_when_paused_and_record_actual_receipt_time() {
        let mut ui = RuntimeUi::default();
        ui.events_enabled = true;
        ui.receive_event(ui.events_generation, kbox::RuntimeEvent::default());
        assert!(!ui.events_received_at.is_empty());
        ui.events_enabled = false;
        ui.receive_event(ui.events_generation, kbox::RuntimeEvent::default());
        assert_eq!(ui.events.len(), 1);
        ui.events_enabled = true;
        for _ in 0..super::super::limits::MAX_LOG_ENTRIES { ui.receive_event(ui.events_generation, kbox::RuntimeEvent::default()); }
        assert_eq!(ui.events.len(), super::super::limits::MAX_LOG_ENTRIES);
        assert!(ui.page_errors(RuntimePage::Events).is_empty());
    }

    #[test]
    fn compose_tasks_always_use_an_explicit_file_and_optional_project() {
        let mut values = HashMap::from([("compose_file", "/tmp/shop/compose.yaml".to_string())]);
        assert_eq!(ResourceTask::ComposeUp.argv(&values).unwrap(), ["compose", "-f", "/tmp/shop/compose.yaml", "up", "-d"]);
        values.insert("compose_project", "shop".into());
        assert_eq!(ResourceTask::ComposeStop.argv(&values).unwrap(), ["compose", "-p", "shop", "-f", "/tmp/shop/compose.yaml", "stop"]);
        assert!(ResourceTask::ComposeUp.argv(&HashMap::new()).is_err());
        assert!(valid_subnet("10.89.0.0/24"));
        assert!(!valid_subnet("10.89.0.0/33"));
        assert!(!valid_subnet("foo/24"));
    }

    #[test]
    fn image_tasks_show_only_the_fields_their_command_needs() {
        assert_eq!(ImageTask::Pull.fields(), &[("pull_image", "镜像地址")]);
        assert_eq!(ImageTask::Build.fields().len(), 2);
        for task in [ImageTask::Pull, ImageTask::Build, ImageTask::Push, ImageTask::Tag, ImageTask::Login, ImageTask::Logout] {
            let (_, _, command, _) = task.action();
            let required: HashSet<_> = command.iter().filter_map(|part| part.strip_prefix('@')).collect();
            let visible: HashSet<_> = task.fields().iter().map(|(key, _)| *key).collect();
            assert_eq!(visible, required, "{task:?} must expose exactly its own inputs");
        }
    }

    #[test]
    fn image_cleanup_cannot_remove_containers_and_always_asks_first() {
        for task in [ImageTask::Prune, ImageTask::PruneAll] {
            let (_, _, command, dangerous) = task.action();
            assert_eq!(command[0], "image-prune");
            assert!(command.contains(&"--force"));
            assert!(dangerous);
            let argv = command.iter().map(|part| (*part).to_string()).collect::<Vec<_>>();
            assert!(kbox::needs_confirm(&argv));
            let asks_first = Root::runtime_action_id(&argv)
                .map(|(id, _)| crate::ops::action_contract::needs_confirm(id))
                .unwrap_or_else(|| kbox::needs_confirm(&argv));
            assert!(asks_first, "the production confirmation path must protect {task:?}");
        }
        assert!(ImageTask::PruneAll.action().2.contains(&"--all"));
        assert_eq!(ImageTask::PruneContainers.action().2[0], "prune");
    }

    #[test]
    fn registry_mirror_only_changes_new_pulls_not_the_selected_source_image() {
        let form = HashMap::from([
            ("pull_image", "docker.io/library/alpine:latest".to_string()),
            ("image_tag", "ghcr.io/example/alpine:dev".to_string()),
        ]);
        let mirror = "mirror.example.com";
        let pull = Root::expand_action_argv(ImageTask::Pull.action().2, &form, None, mirror).unwrap();
        assert_eq!(pull[1], "mirror.example.com/alpine:latest");
        for task in [ImageTask::Push, ImageTask::Tag] {
            let argv = Root::expand_action_argv(task.action().2, &form, None, mirror).unwrap();
            assert_eq!(argv[1], "docker.io/library/alpine:latest");
        }
    }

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

    #[test]
    fn confirmations_use_resource_names_and_keep_the_operation_icon() {
        let snapshot = vec!["snapshot".into(), "restore".into(), "--name".into(), "new-box".into(), "backup".into()];
        assert_eq!(Root::runtime_action_id(&snapshot).unwrap(), ("snapshot.restore", "backup".into()));
        assert_eq!(Root::command_icon(&snapshot), ResourceTask::SnapshotRestore.icon());
        let compose = vec!["compose".into(), "-p".into(), "shop".into(), "-f".into(), "/tmp/config/compose.yaml".into(), "down".into()];
        assert_eq!(Root::confirm_targets(&compose), ["shop"]);
        assert_eq!(Root::confirm_verb(&compose), "移除");
        assert_eq!(Root::command_icon(&compose), ResourceTask::ComposeDown.icon());
        assert_eq!(Root::confirm_targets(&["rm".into(), "--force".into(), "stop".into()]), ["stop"]);
        let disconnect = ["network", "disconnect", "dev", "web"].map(String::from);
        assert_eq!(Root::confirm_targets(&disconnect), ["容器 web 与网络 dev 的连接"]);
        assert_eq!(Root::command_icon(&disconnect), ResourceTask::NetworkDisconnect.icon());
    }
}
