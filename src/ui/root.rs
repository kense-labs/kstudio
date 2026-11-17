//! The root view: a full-height sidebar of machines, a page area with its own
//! toolbar and history, and an activity drawer that slides over from the right.

use std::collections::{HashMap, HashSet, VecDeque};
use std::sync::Arc;
use std::time::{Duration, Instant};

use gpui::{
    AnyElement, App, ClickEvent, Context, DragMoveEvent, Entity, FocusHandle, Focusable,
    FontWeight, KeyBinding, Menu, MenuItem, MouseButton, ScrollHandle, SharedString, Subscription,
    SystemMenuType, Task, Window, actions, div, prelude::*, px,
};

use super::activity::{ActivityFilter, ActivityItem};
use super::dialogs::{
    AddDisplayDialog, AddMachineDialog, ConfirmDialog, DialogEvent, InstallDialog,
    MonitorPasswordDialog, NewSessionDialog, NewWorkspaceDialog, PowerDialog, RenameDialog,
    RenameTarget,
};
use super::format;
use super::input::{InputEvent, TextInput};
use super::kit::{self, Button, ButtonStyle, icon, spinner};
use super::runtime::{RailContainer, RuntimeDetail, RuntimePage, RuntimeUi};
use super::settings::SettingsPage;
use super::terminal::TerminalView;
use super::theme::{ActiveTheme, Theme, mono_font, ui_font};
use super::workspaces::WorkspaceUi;
use crate::fleet::Engine;
use crate::fleet::model::{Action, Machine, Runner, Snapshot};
use crate::fleet::sessions::StartSession;
use crate::fleet::workspaces::{CreateWorkspace, WorkspaceIsolation};
use crate::ops::RunnerAction;

actions!(
    kstudio,
    [
        CheckNow,
        SyncGitHub,
        ShowOverview,
        ShowJobs,
        ShowWorkspaces,
        ShowBoxes,
        ShowGithub,
        ShowUsage,
        ShowRun,
        ShowRuntime,
        ShowBrowser,
        ShowSchedules,
        FocusRuntimeSearch,
        RuntimeNextPage,
        RuntimePrevPage,
        RuntimeNextFocus,
        RuntimePrevFocus,
        GoToMachine1,
        GoToMachine2,
        GoToMachine3,
        GoToMachine4,
        GoToMachine5,
        GoToMachine6,
        GoToMachine7,
        GoToMachine8,
        GoToMachine9,
        OpenSettings,
        OpenLicenses,
        FocusFilter,
        GoBack,
        GoForward,
        ToggleActivity,
        ToggleSidebar,
        AddMachine,
        NewSession,
        SplitRight,
        SplitDown,
        NextPane,
        PreviousPane,
        QuickOpen,
        CommandPalette,
        ShowAbout,
        SignInGitHub,
        GrantGitHubAccess,
        Dismiss,
        Quit,
        CheckForUpdates,
        ShowMainWindow,
        HideApp,
        HideOthers,
        ShowAll,
        Minimize,
        Zoom,
        OpenDocs,
        ShowShortcuts,
        ShowReleaseNotes,
        ReportProblem,
        AskQuestion,
        OpenGitHub
    ]
);

const WORKSPACE: &str = "Root";
pub(super) const SIDEBAR_DEFAULT: f32 = 256.;
const SIDEBAR_MIN: f32 = 220.;
const SIDEBAR_MAX: f32 = 420.;
fn sidebar_width_at(x: f32) -> f32 {
    (x - super::activity_bar::WIDTH).round().clamp(SIDEBAR_MIN, SIDEBAR_MAX)
}
/// Utilization samples kept for the overview's pulse chart.
const PULSE_SAMPLES: usize = 64;
const PULSE_EVERY: Duration = Duration::from_secs(5);

/// The app's shortcuts, as the user has them (see shortcuts.rs), and the
/// few that don't change.
pub fn bind_keys(cx: &mut App) {
    let custom = super::shortcuts::bindings(cx);
    cx.bind_keys(custom);
    super::palette::bind_keys(cx);
    // The Mac's own: hide and minimize (macOS adds Enter Full Screen itself).
    if cfg!(target_os = "macos") {
        cx.bind_keys([
            KeyBinding::new("cmd-h", HideApp, None),
            KeyBinding::new("alt-cmd-h", HideOthers, None),
            KeyBinding::new("cmd-m", Minimize, None),
        ]);
    }
    cx.bind_keys([
        KeyBinding::new("secondary-q", Quit, None),
        KeyBinding::new("escape", Dismiss, Some(WORKSPACE)),
        // Not while typing in a text field (see input.rs), where "/" is a slash.
        KeyBinding::new("/", FocusFilter, Some("Root && !TextInput")),
        // GPUI 0.2.2 has no accessibility tree, so the runtime container also
        // needs first-class keyboard navigation.
        KeyBinding::new("secondary-shift-f", FocusRuntimeSearch, Some(WORKSPACE)),
        KeyBinding::new("alt-down", RuntimeNextPage, Some(WORKSPACE)),
        KeyBinding::new("alt-up", RuntimePrevPage, Some(WORKSPACE)),
        KeyBinding::new("tab", RuntimeNextFocus, Some(WORKSPACE)),
        KeyBinding::new("shift-tab", RuntimePrevFocus, Some(WORKSPACE)),
    ]);
}

pub fn menus() -> Vec<Menu> {
    use super::input;
    let mut window_items = vec![
        MenuItem::action("最小化", Minimize),
        MenuItem::action("缩放", Zoom),
    ];
    // A closed window comes back from the Dock, but not while an app's window
    // of ours still shows: the Dock has nothing to do then.
    if cfg!(target_os = "macos") {
        window_items.extend([
            MenuItem::separator(),
            MenuItem::action("显示 KStudio", ShowMainWindow),
        ]);
    }
    vec![
        Menu {
            name: "KStudio".into(),
            items: vec![
                MenuItem::action("关于 KStudio", ShowAbout),
                MenuItem::action("检查更新…", CheckForUpdates),
                MenuItem::separator(),
                MenuItem::action("设置…", OpenSettings),
                MenuItem::separator(),
                MenuItem::os_submenu("服务", SystemMenuType::Services),
                MenuItem::separator(),
                MenuItem::action("隐藏 KStudio", HideApp),
                MenuItem::action("隐藏其他", HideOthers),
                MenuItem::action("全部显示", ShowAll),
                MenuItem::separator(),
                MenuItem::action("退出 KStudio", Quit),
            ],
        },
        // Text fields' editing; a terminal copies and pastes by itself.
        Menu {
            name: "编辑".into(),
            items: vec![
                MenuItem::action("剪切", input::Cut),
                MenuItem::action("拷贝", input::Copy),
                MenuItem::action("粘贴", input::Paste),
                MenuItem::separator(),
                MenuItem::action("全选", input::SelectAll),
            ],
        },
        Menu {
            name: "机器".into(),
            items: vec![
                MenuItem::action("检查机器", CheckNow),
                MenuItem::action("同步 GitHub", SyncGitHub),
                MenuItem::separator(),
                MenuItem::action("添加机器…", AddMachine),
                MenuItem::action("新建会话…", NewSession),
            ],
        },
        Menu {
            name: "视图".into(),
            items: vec![
                MenuItem::action("前往…", QuickOpen),
                MenuItem::action("命令面板…", CommandPalette),
                MenuItem::separator(),
                MenuItem::action(labels::OVERVIEW, ShowOverview),
                MenuItem::action(labels::JOBS, ShowJobs),
                MenuItem::action(labels::BOXES, ShowBoxes),
                MenuItem::action(labels::WORKSPACES, ShowWorkspaces),
                MenuItem::action(labels::GITHUB, ShowGithub),
                MenuItem::action(labels::USAGE, ShowUsage),
                MenuItem::action(labels::RUN, ShowRun),
                MenuItem::action(labels::SCHEDULES, ShowSchedules),
                MenuItem::action(labels::RUNTIME, ShowRuntime),
                MenuItem::action(labels::BROWSER, ShowBrowser),
                MenuItem::action(labels::ACTIVITY, ToggleActivity),
                MenuItem::separator(),
                MenuItem::action("后退", GoBack),
                MenuItem::action("前进", GoForward),
                MenuItem::separator(),
                MenuItem::action("显示或隐藏侧边栏", ToggleSidebar),
            ],
        },
        Menu {
            name: "窗口".into(),
            items: window_items,
        },
        Menu {
            name: "帮助".into(),
            items: vec![
                MenuItem::action("KStudio 文档", OpenDocs),
                MenuItem::action("键盘快捷键", ShowShortcuts),
                MenuItem::separator(),
                MenuItem::action("更新内容", ShowReleaseNotes),
                MenuItem::action("报告问题…", ReportProblem),
                MenuItem::action("提问…", AskQuestion),
                MenuItem::separator(),
                MenuItem::action("GitHub 上的 KStudio", OpenGitHub),
            ],
        },
    ]
}

/// The menu's app-wide actions: they work in any of KStudio's windows.
pub fn bind_app_actions(cx: &mut App) {
    cx.on_action(|_: &HideApp, cx| cx.hide());
    cx.on_action(|_: &HideOthers, cx| cx.hide_other_apps());
    cx.on_action(|_: &ShowAll, cx| cx.unhide_other_apps());
    cx.on_action(|_: &ShowMainWindow, cx| super::show_main_window(cx));
    fn on_window(cx: &mut App, f: impl FnOnce(&mut Window)) {
        if let Some(handle) = cx.active_window() {
            let _ = handle.update(cx, |_, window, _| f(window));
        }
    }
    cx.on_action(|_: &Minimize, cx| on_window(cx, |w| w.minimize_window()));
    cx.on_action(|_: &Zoom, cx| on_window(cx, |w| w.zoom_window()));
    const REPO: &str = "https://github.com/kense-labs/kstudio";
    cx.on_action(|_: &OpenDocs, _cx| {
        crate::ops::browser::open_prefer_companion("https://kstudio.dev/docs")
    });
    cx.on_action(|_: &ShowReleaseNotes, _cx| {
        crate::ops::browser::open_prefer_companion(&format!("{REPO}/releases"))
    });
    cx.on_action(|_: &ReportProblem, _cx| {
        crate::ops::browser::open_prefer_companion(&format!("{REPO}/issues/new/choose"))
    });
    cx.on_action(|_: &AskQuestion, _cx| {
        crate::ops::browser::open_prefer_companion(&format!("{REPO}/discussions"))
    });
    cx.on_action(|_: &OpenGitHub, _cx| crate::ops::browser::open_prefer_companion(REPO));
}

/// What a window that really closed (on Linux, see `ui::run`) comes back to.
/// Its terminals reattach, and splits come back on their own.
pub(super) struct Left {
    route: Route,
    back: Vec<Route>,
    forward: Vec<Route>,
    collapsed: HashSet<String>,
    pub(super) bounds: Option<gpui::WindowBounds>,
}

impl Left {
    /// For a new process (see `ui::start_afresh`): the page, if it's one that
    /// can be named, and the window's size.
    #[cfg_attr(not(target_os = "linux"), allow(dead_code))]
    pub(super) fn as_view(&self) -> Vec<String> {
        let page = match &self.route {
            Route::Session(id) => format!("session:{id}"),
            Route::Machine(id) => format!("machine:{id}"),
            _ => String::new(),
        };
        let size = self.bounds.map(|b| b.get_bounds().size).map(|s| {
            format!(
                "size:{}x{}",
                f32::from(s.width) as u32,
                f32::from(s.height) as u32
            )
        });
        std::iter::once(page).chain(size).collect()
    }
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub enum Route {
    Overview,
    Jobs,
    Workspaces,
    Workspace(String),
    /// Tasks agents work on in containers of their own.
    Boxes,
    /// What needs you on GitHub.
    Github,
    GithubRepo(String),
    GithubItem(String, u64),
    /// What the agents used, and what it'd cost.
    Usage,
    /// One command on several machines.
    Run,
    /// Commands and agent sessions that run on machines at set times.
    Schedules,
    Activity,
    Machine(String),
    Runner(String),
    /// An agent session: "<machine-id>/<name>".
    Session(String),
    /// A machine's desktop, live.
    Desktop(String),
    /// A machine's logs, live.
    Logs(String),
    /// A machine's services and containers.
    Services(String),
    /// The kbox runtime container and which of its pages is showing.
    Runtime(RuntimePage),
    /// A full-window detail sub-page reached from a runtime table row.
    RuntimeDetail(RuntimeDetail),
    Workflows,
    /// Companion Electrobun general-purpose browser launcher page.
    Browser,
    Settings,
    About,
}

impl Route {
    fn can_go_back(&self, history: &[Route]) -> bool {
        matches!(self, Self::RuntimeDetail(_)) || !history.is_empty()
    }
}

#[cfg(test)]
mod navigation_tests {
    use super::*;
    #[test]
    fn divider_release_uses_window_coordinates_and_respects_supported_widths() {
        let rail = super::super::activity_bar::WIDTH;
        assert_eq!(sidebar_width_at(rail + 256.), 256.);
        assert_eq!(sidebar_width_at(rail + 219.), 220.);
        assert_eq!(sidebar_width_at(rail + 421.), 420.);
        assert_eq!(sidebar_width_at(rail + 301.6), 302.);
    }

    #[test]
    fn runtime_details_have_a_parent_return_even_without_history() {
        for detail in [RuntimeDetail::Box("web".into()), RuntimeDetail::Image("alpine:latest".into()),
            RuntimeDetail::Compose("app".into()), RuntimeDetail::Network("test".into()),
            RuntimeDetail::Volume("data".into()), RuntimeDetail::Build("build-1".into())] {
            assert!(Route::RuntimeDetail(detail).can_go_back(&[]));
        }
        assert!(!Route::Overview.can_go_back(&[]));
        assert!(!Route::Runtime(RuntimePage::Images).can_go_back(&[]));
        assert!(Route::Runtime(RuntimePage::Images).can_go_back(&[Route::Overview]));
    }
}

/// User-facing page names. The sidebar, the macOS 视图 menu, the toolbar
/// title and the keyboard-shortcut panel all read from here, so a rename is
/// one change instead of four that can drift apart. Entity names such as
/// "任务箱" (a box, not a page) deliberately stay out of this table.
pub(super) mod labels {
    pub const OVERVIEW: &str = "概览";
    pub const JOBS: &str = "Runner 任务";
    pub const BOXES: &str = "智能体任务";
    pub const WORKSPACES: &str = "智能体工作区";
    pub const GITHUB: &str = "GitHub";
    pub const USAGE: &str = "AI 用量";
    pub const RUN: &str = "批量执行";
    pub const SCHEDULES: &str = "定时任务";
    pub const RUNTIME: &str = "运行时";
    pub const WORKFLOW: &str = "工作流";
    pub const BROWSER: &str = "浏览器";
    pub const ACTIVITY: &str = "操作记录";
    pub const SETTINGS: &str = "设置";
}

/// The 开发 container's sidebar pages, in display order. Grouped the same way
/// as the runtime container's menu: read-only state, work already in flight,
/// and the ways to start something. Machine, session and detail pages live in
/// the tree below the search box, not in this list.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum MainNav {
    Overview,
    Usage,
    Activity,
    Jobs,
    Boxes,
    Github,
    Run,
    Schedules,
}

impl MainNav {
    /// One source of truth for both the nav's order and its section headings.
    /// Adding a page here is all that's needed to give it a group.
    const ALL: &'static [MainNav] = &[
        MainNav::Overview,
        MainNav::Usage,
        MainNav::Activity,
        MainNav::Jobs,
        MainNav::Boxes,
        MainNav::Github,
        MainNav::Run,
        MainNav::Schedules,
    ];

    fn group(self) -> &'static str {
        match self {
            // Where things stand, what they cost, and what just happened.
            MainNav::Overview | MainNav::Usage | MainNav::Activity => "总览",
            // Work in flight: runner queues, agent tasks, and GitHub's inbox.
            MainNav::Jobs | MainNav::Boxes | MainNav::Github => "工作负载",
            // Ways to start work, once now or on a schedule.
            MainNav::Run | MainNav::Schedules => "执行",
        }
    }

    /// The label shown in the sidebar; menus and titles share it.
    fn label(self) -> &'static str {
        match self {
            MainNav::Overview => labels::OVERVIEW,
            MainNav::Usage => labels::USAGE,
            MainNav::Activity => labels::ACTIVITY,
            MainNav::Jobs => labels::JOBS,
            MainNav::Boxes => labels::BOXES,
            MainNav::Github => labels::GITHUB,
            MainNav::Run => labels::RUN,
            MainNav::Schedules => labels::SCHEDULES,
        }
    }
}

/// Space between the sidebar header and the first group heading. Both the
/// 开发 and 运行时 nav lists use it, so switching containers never shifts the
/// first row. Kept small: the header already owns a 44px title band.
pub(super) const NAV_LIST_TOP_PAD: f32 = 4.;
/// Gap above every *subsequent* group heading. The first heading must not add
/// this, otherwise the list starts with a double gap under the title band.
pub(super) const NAV_GROUP_GAP: f32 = 8.;
/// Height of a group heading row; its text is vertically centred inside.
pub(super) const NAV_GROUP_HEIGHT: f32 = 28.;

/// A section heading in a container's nav list. Both containers share it, so
/// 开发 and 运行时 group their pages with exactly the same look. `first` marks
/// the heading directly under the sidebar header, which gets no top margin.
pub(super) fn nav_group_label(
    theme: &Theme,
    title: &'static str,
    first: bool,
) -> impl IntoElement {
    div()
        .flex()
        .items_center()
        .gap(px(6.))
        .h(px(NAV_GROUP_HEIGHT))
        .when(!first, |d| d.mt(px(NAV_GROUP_GAP)))
        .pl(px(10.))
        .pr(px(2.))
        .text_size(px(11.5))
        .font_weight(FontWeight::MEDIUM)
        .text_color(theme.text_placeholder)
        .child(title)
}

/// Drag payload for the sidebar's resize handle; renders nothing.
struct DraggedSidebar;

/// Drag payload for the divider between a terminal and a desktop.
pub(super) struct DraggedSplit;

/// Drag payload for the runtime detail dock's resource-list divider.
pub(super) struct DraggedDetailPane;

impl Render for DraggedDetailPane {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        gpui::Empty
    }
}

impl Render for DraggedSplit {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        gpui::Empty
    }
}

impl Render for DraggedSidebar {
    fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        gpui::Empty
    }
}

pub enum Modal {
    AddMachine(Entity<AddMachineDialog>),
    Install(Entity<InstallDialog>),
    Confirm(Entity<ConfirmDialog>),
    NewWorkspace(Entity<NewWorkspaceDialog>),
    NewSession(Entity<NewSessionDialog>),
    Licenses(Entity<super::about::LicensesDialog>),
    Copy(Entity<super::files::CopyDialog>),
    Cloud(Entity<super::cloud_dialog::CloudDialog>),
    Vm(Entity<super::vm_dialog::VmDialog>),
    Schedule(Entity<super::schedule_dialog::ScheduleDialog>),
    NewBox(Entity<super::box_dialog::BoxDialog>),
    Move(Entity<super::move_dialog::MoveDialog>),
    Rename(Entity<RenameDialog>),
    AddDisplay(Entity<AddDisplayDialog>),
    MonitorPassword(Entity<MonitorPasswordDialog>),
    Power(Entity<PowerDialog>),
}

#[derive(Clone)]
pub struct Notice {
    pub text: SharedString,
    pub error: bool,
    /// Errors stay on screen until dismissed; a failed command's stderr must
    /// not vanish after six seconds (see ops::action_contract::NoticeSpec).
    pub sticky: bool,
    pub at: Instant,
}

/// One point on the pulse chart.
#[derive(Clone, Copy)]
pub struct PulseSample {
    pub working: usize,
    pub online: usize,
}

/// This computer's clipboard as the shared clipboard last saw it.
#[derive(Default)]
struct ClipboardSeen {
    /// Its change number (see pasteboard_state; 0 on Linux).
    count: i64,
    /// Its text.
    text: String,
    /// Text from the machines written there last, until a copy made here
    /// goes out. Wayland takes it a moment later, which isn't a new copy.
    written: Option<String>,
}

pub struct Root {
    pub(super) workflow: Entity<super::workflow::WorkflowPage>,
    pub(super) browser_ui: super::browser::BrowserUi,
    pub(super) browser_url: Entity<TextInput>,
    pub(super) engine: Arc<Engine>,
    pub(super) snapshot: Arc<Snapshot>,
    pub(super) focus: FocusHandle,
    pub(super) route: Route,
    back: Vec<Route>,
    forward: Vec<Route>,
    pub(super) filter: Entity<TextInput>,
    pub(super) collapsed: HashSet<String>,
    /// Machines whose runners the sidebar lists one by one (their line clicked).
    pub(super) runners_open: HashSet<String>,
    /// The Schedules page: every machine's schedules, the one open, and its runs.
    pub(super) schedules: super::github::Load<Vec<crate::fleet::schedules::MachineSchedules>>,
    pub(super) schedules_loading: bool,
    pub(super) schedule_open: Option<(String, String)>,
    /// A pending destructive schedule action: the first click only arms it.
    pub(super) schedule_confirm: Option<(String, String)>,
    pub(super) schedule_logs:
        HashMap<(String, String), super::github::Load<crate::fleet::schedules::ScheduleLog>>,
    pub(super) activity_filter: ActivityFilter,
    pub(super) activity_selected: Option<ActivityItem>,
    pub(super) activity_scroll: ScrollHandle,
    pub(super) activity_seen_len: usize,
    pub(super) modal: Option<Modal>,
    pub(super) settings: Option<Entity<SettingsPage>>,
    /// Up to three stacked toasts; errors are sticky, info/success expire.
    pub(super) notices: Vec<Notice>,
    pub(super) page_scroll: ScrollHandle,
    pub(super) pulse: VecDeque<PulseSample>,
    /// The overview lists every notice, not just the first few.
    pub(super) heads_up_open: bool,
    last_pulse: Option<Instant>,
    /// Width of the page area, for layouts that change with the window size.
    pub(super) content_width: f32,
    pub(super) sidebar_width: f32,
    /// How far the sidebar row being built is indented (a machine that runs
    /// on another sits under it), so its text fits.
    pub(super) sidebar_indent: std::cell::Cell<f32>,
    sidebar_resizing: bool,
    /// The sidebar is tucked away (the toolbar's button, ⌘B).
    pub(super) sidebar_hidden: bool,
    /// The Aster-style floating Settings dialog (gear, ⌘,, palette, links).
    /// The page behind it stays put; settings are no longer a route.
    pub(super) settings_popup_open: bool,
    /// ⌘ is held down: shortcuts show next to what they do. `keys_soon` shows
    /// them after a moment, so a quick ⌘C doesn't flash them.
    pub(super) show_keys: bool,
    keys_soon: Option<Task<()>>,
    /// Terminals attached to agent sessions, kept while the app runs so
    /// switching pages doesn't drop them.
    pub(super) terminals: HashMap<String, Entity<TerminalView>>,
    /// Terminals whose connection dropped, being re-attached: tries so far,
    /// and whether one is on its way.
    pub(super) resuming: HashMap<String, (u32, bool)>,
    /// Machines whose sessions a page asked for before discovery finished.
    pub(super) sessions_requested: HashSet<String>,
    /// The GitHub page's data and selection.
    pub(super) gh: super::github::GithubUi,
    /// Open desktop views by machine id: the Desktop page's, or the one next to
    /// a session's terminal. Only what's on screen streams.
    desktops: std::collections::HashMap<String, Entity<super::desktop::DesktopView>>,
    /// Sessions showing their machine's desktop beside the terminal.
    pub(super) split: HashSet<String>,
    /// Log viewers open, by machine (each an item in the sidebar while open).
    pub(super) logs: HashMap<String, Entity<super::logs::LogsView>>,
    /// Services pages open, by machine (each an item in the sidebar while open).
    pub(super) service_pages: HashMap<String, Entity<super::services::ServicesView>>,
    /// Terminals split into panes (see panes.rs); a session page shows the layout it's in.
    pub(super) panes: Vec<super::panes::Panes>,
    /// The terminal's share of a split page, and whether its divider is being dragged.
    pub(super) split_ratio: f32,
    pub(super) split_resizing: bool,
    /// How git is set up on each machine (the machine page's Git card), and fixes in flight.
    pub(super) machine_git:
        std::collections::HashMap<String, super::github::Load<crate::api::GitSetupOut>>,
    pub(super) git_fixing: std::collections::HashSet<String>,
    /// How each machine is reached (the machine page's Connection card), and changes in flight.
    pub(super) machine_conn: std::collections::HashMap<
        String,
        super::github::Load<crate::fleet::connection::Connection>,
    >,
    pub(super) conn_changing: std::collections::HashSet<String>,
    /// What's listening on each machine (the machine page's Servers), the
    /// machines whose other ports are shown, and the field to open one by number.
    pub(super) machine_ports: std::collections::HashMap<
        String,
        super::github::Load<Vec<crate::fleet::ports::ListeningPort>>,
    >,
    /// The Usage page: its period (days) and each machine's use, as last read.
    pub(super) usage_days: u32,
    pub(super) usage_data: Option<super::github::Load<super::usage::UsageData>>,
    pub(super) usage_at: Option<Instant>,
    /// Screenshot-only (`--view usage:loading`): keep the loading/skeleton
    /// branch and ignore late usage polls. Inert outside e2e/`--view`.
    pub(super) usage_probe_frozen: bool,
    /// The Run page: the command field, the machines picked (None: all
    /// online), the last command run and the ones before it.
    pub(super) run_input: Entity<TextInput>,
    pub(super) run_picked: Option<std::collections::HashSet<String>>,
    pub(super) run_last: Option<super::run::RunBatch>,
    pub(super) run_history: Vec<String>,
    /// The machine whose output is shown bigger.
    pub(super) run_expanded: Option<String>,
    pub(super) ports_more: std::collections::HashSet<String>,
    /// Each machine's GPUs (its page's GPU card), as last read.
    pub(super) machine_gpus: std::collections::HashMap<String, Vec<crate::fleet::procs::Gpu>>,
    /// Forwarded ports seen listening there (so one that stops can be closed here).
    pub(super) forward_seen: std::collections::HashSet<(String, u16)>,
    pub(super) port_input: Entity<TextInput>,
    /// Machines whose "无法连接" card shows what ssh said.
    pub(super) offline_details: std::collections::HashSet<String>,
    /// The open right-click menu.
    pub(super) context_menu: Option<super::menu::ContextMenu>,
    /// Apps' windows on machines, for the Apps menu: None while they're being
    /// looked up, else the list or why there isn't one.
    pub(super) app_windows: std::collections::HashMap<
        String,
        Option<Result<Vec<crate::fleet::desktop::AppWindowInfo>, String>>,
    >,
    /// ⌘P / ⇧⌘P, while it's open.
    pub(super) palette: Option<super::palette::Palette>,
    /// Focus the root on the next render (the focused terminal went away).
    pub(super) refocus: bool,
    /// The newest session notice already announced (None until the first snapshot).
    last_notice: Option<u64>,
    window_active: bool,
    pub(super) ws_ui: WorkspaceUi,
    pub(super) box_ui: super::boxes::BoxUi,
    /// Which ActivityBar container is active, plus the runtime page's state.
    pub(super) active_container: RailContainer,
    pub(super) runtime: RuntimeUi,
    pub(super) runtime_modal_focus: FocusHandle,
    pub(super) runtime_dialog_seen: super::runtime::RuntimeDialog,
    pub(super) runtime_field_anchors: HashMap<&'static str, gpui::ScrollAnchor>,
    /// Shared search field for the runtime pages' tables.
    pub(super) runtime_filter: Entity<TextInput>,
    /// Runtime settings form fields.
    pub(super) runtime_cli_input: Entity<TextInput>,
    pub(super) runtime_core_input: Entity<TextInput>,
    pub(super) runtime_full_input: Entity<TextInput>,
    pub(super) runtime_registry_input: Entity<TextInput>,
    /// Reusable form fields for runtime actions, keyed by field name.
    pub(super) runtime_inputs: HashMap<&'static str, Entity<TextInput>>,
    /// Sessions being handed to another agent.
    pub(super) handing_off: std::collections::HashSet<String>,
    /// This computer's clipboard as last seen (see watch_clipboard).
    clipboard_seen: ClipboardSeen,
    /// The window's place and size, as last moved (see `Left`).
    bounds: Option<gpui::WindowBounds>,
    _tasks: Vec<Task<()>>,
    pub(super) _subscriptions: Vec<Subscription>,
}

impl Root {
    pub fn new(engine: Arc<Engine>, window: &mut Window, cx: &mut Context<Self>) -> Self {
        // Copy / reset buttons in plain component functions only have an App
        // handle; this gives them a way to report what they did.
        super::toast::install(cx);
        let filter = cx.new(|cx| TextInput::new(cx, "搜索"));
        let runtime_filter = cx.new(|cx| TextInput::new(cx, "搜索资源"));
        let runtime_config = crate::ops::kbox::settings();
        let runtime_cli_input = cx.new(|cx| TextInput::new(cx, "留空使用默认路径"));
        runtime_cli_input.update(cx, |field, cx| {
            field.set_text(runtime_config.cli_path.clone(), cx)
        });
        let runtime_core_input = cx.new(|cx| TextInput::new(cx, "秒"));
        runtime_core_input.update(cx, |field, cx| {
            field.set_text(runtime_config.core_secs.to_string(), cx)
        });
        let runtime_full_input = cx.new(|cx| TextInput::new(cx, "秒"));
        runtime_full_input.update(cx, |field, cx| {
            field.set_text(runtime_config.full_secs.to_string(), cx)
        });
        let runtime_registry_input = cx.new(|cx| TextInput::new(cx, "留空使用默认镜像源"));
        runtime_registry_input.update(cx, |field, cx| {
            field.set_text(runtime_config.registry.clone(), cx)
        });
        let mut subscriptions = vec![cx.subscribe_in(
            &filter,
            window,
            |this, _, event: &InputEvent, window, cx| match event {
                InputEvent::Changed => cx.notify(),
                InputEvent::Cancel => {
                    this.filter.update(cx, |f, cx| f.set_text("", cx));
                    window.focus(&this.focus);
                }
                InputEvent::Submit => {
                    // Enter opens the first match.
                    if let Some(target) = this.first_filter_match(cx) {
                        this.navigate(target, window, cx);
                    }
                }
            },
        )];
        subscriptions.push(cx.observe_window_appearance(window, |_, window, cx| {
            super::theme::apply(window, cx);
            cx.notify();
        }));

        subscriptions.push(cx.subscribe_in(
            &runtime_filter,
            window,
            |this, _, event: &InputEvent, window, cx| {
                match event {
                    InputEvent::Changed => {
                        let query = this.runtime_filter.read(cx).text().to_string();
                        if this.runtime.query != query && matches!(this.route, Route::Runtime(RuntimePage::Volume)) {
                            this.runtime.table_page.remove("卷");
                        }
                        this.runtime.query = query;
                        cx.notify();
                    }
                    InputEvent::Cancel => {
                        if this.context_menu.is_some() || this.palette.is_some() || this.modal.is_some()
                            || this.settings_popup_open || this.runtime.dialog != super::runtime::RuntimeDialog::None {
                            this.dismiss(&Dismiss, window, cx);
                            return;
                        }
                        // Escape in the search field clears and collapses it.
                        this.runtime.query.clear();
                        this.runtime.search_expanded = false;
                        this.runtime_filter.update(cx, |f, cx| f.set_text("", cx));
                        window.focus(&this.focus);
                        cx.notify();
                    }
                    _ => {}
                }
            },
        ));
        let runtime_modal_scroll = ScrollHandle::new();
        let mut runtime_field_anchors = HashMap::new();
        let mut runtime_inputs: HashMap<&'static str, Entity<TextInput>> = HashMap::new();
        for (key, placeholder) in super::runtime::FORM_FIELDS {
            let input = cx.new(|cx| TextInput::new(cx, *placeholder));
            let anchor = gpui::ScrollAnchor::for_handle(runtime_modal_scroll.clone());
            input.update(cx, |field, _| field.set_scroll_anchor(anchor.clone()));
            runtime_field_anchors.insert(*key, anchor);
            if *key == "registry" {
                let configured = runtime_config.registry.clone();
                input.update(cx, |field, cx| field.set_text(configured, cx));
            } else if *key == "image" {
                // Keep the visible TextInput in sync with RuntimeUi::default().
                input.update(cx, |field, cx| {
                    field.set_text(super::runtime::DEFAULT_RUN_IMAGE.to_string(), cx)
                });
            }
            subscriptions.push(cx.subscribe_in(
                &input,
                window,
                move |this, _, event: &InputEvent, window, cx| {
                    if matches!(event, InputEvent::Cancel) {
                        this.dismiss(&Dismiss, window, cx);
                        return;
                    }
                    if super::runtime::is_tag_field(key) {
                        // Multi-value fields keep committed values in `form`;
                        // the TextInput is only a draft. Enter commits it.
                        if matches!(event, InputEvent::Submit) {
                            this.commit_tag_draft(key, cx);
                        }
                        return;
                    }
                    if matches!(event, InputEvent::Submit) {
                        this.submit_runtime_dialog(window, cx);
                        return;
                    }
                    if matches!(event, InputEvent::Changed) {
                        if let Some(field) = this.runtime_inputs.get(key) {
                            let value = field.read(cx).text().to_string();
                            this.runtime.form.insert(key, value);
                            this.runtime.form_errors.remove(key);
                        }
                        cx.notify();
                    }
                },
            ));
            runtime_inputs.insert(key, input);
        }
        for input in [&runtime_cli_input, &runtime_core_input, &runtime_full_input, &runtime_registry_input] {
            subscriptions.push(cx.subscribe_in(input, window, |this, _, event: &InputEvent, window, cx| {
                if matches!(event, InputEvent::Cancel) { this.dismiss(&Dismiss, window, cx); }
            }));
        }
        // The runtime container polls the local kbox CLI and subscribes to events.
        let runtime_poll = super::runtime::spawn_polling(cx);
        let runtime_events = super::runtime::spawn_events(cx);
        let runtime_logs = super::runtime::spawn_log_follow(cx);

        // Snapshots arrive from the engine's tokio runtime over a watch channel.
        let mut rx = engine.subscribe();
        let snapshot = rx.borrow_and_update().clone();
        let updates = cx.spawn(async move |this, cx| {
            while rx.changed().await.is_ok() {
                let next = rx.borrow_and_update().clone();
                if this
                    .update(cx, |this, cx| this.apply_snapshot(next, cx))
                    .is_err()
                {
                    break;
                }
            }
        });
        // Relative times ("2m ago", running job timers) tick once a second.
        // The shared clipboard: what's copied here goes to the machines, what's
        // copied there lands here (see fleet::clipboard).
        let clipboard_out = cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor()
                    .timer(Duration::from_millis(400))
                    .await;
                if this
                    .update(cx, |this, cx| this.watch_clipboard(cx))
                    .is_err()
                {
                    break;
                }
            }
        });
        let mut copied_there = crate::fleet::clipboard::subscribe();
        let clipboard_in = cx.spawn(async move |this, cx| {
            loop {
                match copied_there.recv().await {
                    Ok(text) => {
                        if this
                            .update(cx, |this, cx| this.paste_copied_there(text, cx))
                            .is_err()
                        {
                            break;
                        }
                    }
                    Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => {}
                    Err(_) => break,
                }
            }
        });
        let ticker = cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(Duration::from_secs(1)).await;
                let alive = this.update(cx, |this, cx| {
                    this.notices.retain(|n| {
                        n.sticky || n.at.elapsed() <= super::limits::NOTICE_TTL
                    });
                    this.record_pulse();
                    cx.notify()
                });
                if alive.is_err() {
                    break;
                }
            }
        });
        // The window really closing, on Linux: what it comes back to.
        subscriptions.push(cx.observe_window_bounds(window, |this, window, _| {
            this.bounds = Some(window.window_bounds())
        }));
        subscriptions.push(cx.on_release(|this: &mut Root, _| {
            let left = Left {
                route: this.route.clone(),
                back: std::mem::take(&mut this.back),
                forward: std::mem::take(&mut this.forward),
                collapsed: std::mem::take(&mut this.collapsed),
                bounds: this.bounds,
            };
            *super::left_as_it_was().lock().unwrap() = Some(left);
        }));

        // The machine page's "打开端口": a number, then Return.
        let port_input = cx.new(|cx| TextInput::new(cx, "端口，例如 3000"));
        subscriptions.push(cx.subscribe_in(
            &port_input,
            window,
            |this, input, e: &InputEvent, _, cx| {
                if *e != InputEvent::Submit {
                    return;
                }
                let text = input
                    .read(cx)
                    .text()
                    .trim()
                    .trim_start_matches(':')
                    .to_string();
                let Route::Machine(machine) = this.route.clone() else {
                    return;
                };
                match text.parse::<u16>() {
                    Ok(port) if port > 0 => {
                        input.update(cx, |i, cx| i.set_text("", cx));
                        this.open_port(&machine, port, None, true, cx);
                    }
                    _ => this.notify_hint(format!("“{text}”不是有效的端口号。"), cx),
                }
            },
        ));
        // The editors' own icons, for the menu of editors (made once, off the main thread).
        std::thread::spawn(crate::fleet::editor::warm_icons);
        // The Run page's command: Return runs it.
        let run_input = cx.new(|cx| TextInput::new(cx, "命令，例如 df -h /").mono());
        subscriptions.push(cx.observe_global::<super::updates::Updates>(|_,cx|cx.notify()));
        subscriptions.push(cx.subscribe_in(
            &run_input,
            window,
            |this, _, e: &InputEvent, _, cx| {
                if *e == InputEvent::Submit {
                    this.start_run(cx);
                }
            },
        ));
        let mut runtime = RuntimeUi::load_preferences(engine.paths().dir.join(crate::runtime::preferences::FILE_NAME));
        runtime.streams_suspended=super::updates::blocking(cx).is_some();
        runtime.modal_scroll = runtime_modal_scroll;
        let mut ws = Root {
            workflow: cx.new(|cx| super::workflow::WorkflowPage::new(engine.clone(), cx)),
            browser_ui: super::browser::BrowserUi::default(),
            browser_url: {
                let input = cx.new(|cx| TextInput::new(cx, "https://example.com"));
                input.update(cx, |field, cx| field.set_text("https://example.com", cx));
                super::browser::wire_browser_url_input(&input, window, cx);
                input
            },
            engine,
            snapshot,
            focus: cx.focus_handle(),
            route: Route::Overview,
            back: Vec::new(),
            forward: Vec::new(),
            filter,
            collapsed: HashSet::new(),
            runners_open: HashSet::new(),
            schedules: super::github::Load::Loading,
            schedules_loading: false,
            schedule_open: None,
            schedule_confirm: None,
            schedule_logs: HashMap::new(),
            activity_filter: ActivityFilter::default(),
            activity_selected: None,
            activity_scroll: ScrollHandle::new(),
            activity_seen_len: 0,
            modal: None,
            settings: None,
            notices: Vec::new(),
            page_scroll: ScrollHandle::new(),
            pulse: VecDeque::with_capacity(PULSE_SAMPLES),
            heads_up_open: false,
            last_pulse: None,
            content_width: 1000.,
            sidebar_width: cx
                .global::<super::theme::Appearance>()
                .sidebar_width
                .clamp(SIDEBAR_MIN, SIDEBAR_MAX),
            sidebar_indent: std::cell::Cell::new(0.),
            sidebar_resizing: false,
            sidebar_hidden: cx.global::<super::theme::Appearance>().sidebar_hidden,
            settings_popup_open: false,
            show_keys: false,
            keys_soon: None,
            terminals: HashMap::new(),
            resuming: HashMap::new(),
            sessions_requested: HashSet::new(),
            gh: Default::default(),
            desktops: Default::default(),
            split: Default::default(),
            logs: HashMap::new(),
            service_pages: HashMap::new(),
            panes: cx
                .global::<super::theme::Appearance>()
                .panes
                .iter()
                .filter_map(|t| super::panes::Panes::decode(t))
                .filter(|p| p.ids().len() > 1)
                .collect(),
            split_ratio: cx
                .global::<super::theme::Appearance>()
                .split_ratio
                .clamp(0.2, 0.8),
            split_resizing: false,
            machine_git: Default::default(),
            git_fixing: Default::default(),
            machine_conn: Default::default(),
            conn_changing: Default::default(),
            machine_ports: Default::default(),
            usage_days: 7,
            usage_data: None,
            usage_at: None,
            usage_probe_frozen: false,
            ports_more: Default::default(),
            machine_gpus: Default::default(),
            forward_seen: Default::default(),
            port_input,
            run_input,
            run_picked: None,
            run_last: None,
            run_history: Vec::new(),
            run_expanded: None,
            offline_details: Default::default(),
            last_notice: None,
            refocus: false,
            context_menu: None,
            app_windows: Default::default(),
            palette: None,
            window_active: false,
            ws_ui: WorkspaceUi::default(),
            box_ui: super::boxes::BoxUi::default(),
            active_container: RailContainer::default(),
            runtime,
            runtime_modal_focus: cx.focus_handle(),
            runtime_dialog_seen: super::runtime::RuntimeDialog::None,
            runtime_field_anchors,
            runtime_filter,
            runtime_cli_input,
            runtime_core_input,
            runtime_full_input,
            runtime_registry_input,
            runtime_inputs,
            handing_off: Default::default(),
            clipboard_seen: ClipboardSeen {
                count: super::pasteboard_state().map(|s| s.0).unwrap_or(0),
                ..Default::default()
            },
            bounds: None,
            _tasks: vec![updates, ticker, clipboard_out, clipboard_in, runtime_poll, runtime_events, runtime_logs],
            _subscriptions: subscriptions,
        };
        ws.record_pulse();
        ws.restore_forwards(cx);
        // Servers starting and stopping: forwards whose server stopped close,
        // and the machine page shown keeps its Servers current.
        let watch = cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor().timer(Duration::from_secs(8)).await;
                if this.update(cx, |this, cx| this.watch_servers(cx)).is_err() {
                    break;
                }
            }
        });
        ws._tasks.push(watch);
        cx.on_app_quit(|this, _| {
            // Quit may not poll cancelled foreground futures before exiting.
            let children = this.runtime.stop_streams();
            this._tasks.clear();
            async move {
                for mut child in children { let _ = child.wait().await; }
            }
        }).detach();
        ws
    }

    /// The window comes back after really closing (see `ui::run`).
    pub(super) fn go_back_to(&mut self, left: Left, window: &mut Window, cx: &mut Context<Self>) {
        self.navigate(left.route, window, cx);
        (self.back, self.forward, self.collapsed) = (left.back, left.forward, left.collapsed);
    }

    /// The window closed but stays alive (on a Mac, or on Windows with the tray;
    /// see `ui::hide_main_window`). Machine checks, links and forwards go on, and
    /// sessions stay attached.
    pub(super) fn window_hidden(&mut self, cx: &mut Context<Self>) {
        // Rendering has stopped, so this wouldn't be noticed: notices for the
        // session that was showing stay unread now.
        self.window_active = false;
        self.runtime.streams_suspended = true;
        self.runtime.events_generation = self.runtime.events_generation.wrapping_add(1);
        self.runtime.log_generation = self.runtime.log_generation.wrapping_add(1);
        self.runtime.events_connected = false;
        let children = self.runtime.stop_streams();
        cx.spawn(async move |_, _| { for mut child in children { let _ = child.wait().await; } }).detach();
        (self.show_keys, self.keys_soon) = (false, None);
        // Nobody can see these, and a machine would go on capturing its screen.
        for view in self.all_desktops() {
            view.update(cx, |view, _| view.pause());
        }
    }

    /// The window is back (see `ui::show_main_window`).
    pub(super) fn window_shown(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.runtime.streams_suspended = false;
        for view in self.all_desktops() {
            view.update(cx, |view, cx| view.resume(window, cx));
        }
        cx.notify();
    }

    /// The machine desktops open in this window.
    fn all_desktops(&self) -> Vec<Entity<super::desktop::DesktopView>> {
        self.desktops.values().cloned().collect()
    }

    fn apply_snapshot(&mut self, snapshot: Arc<Snapshot>, cx: &mut Context<Self>) {
        // Keep the activity log pinned to the bottom while output streams in.
        let selected = self.selected_operation_id_in(&snapshot);
        let len = selected
            .and_then(|id| snapshot.operations.iter().find(|o| o.id == id))
            .map(|o| o.log.len())
            .unwrap_or(0);
        if len != self.activity_seen_len {
            self.activity_seen_len = len;
            self.activity_scroll.scroll_to_bottom();
        }
        self.announce_notices(&snapshot);
        // Terminals of sessions that ended go away (one without the agent stops with its terminal).
        self.terminals
            .retain(|id, _| snapshot.sessions.iter().any(|s| &s.id == id));
        // A session that ended may have changed git or the GitHub CLI there (the
        // sign-in terminal does): the machine's Git card looks again when shown.
        for s in self
            .snapshot
            .sessions
            .iter()
            .filter(|s| !snapshot.sessions.iter().any(|n| n.id == s.id))
        {
            self.machine_git.remove(&s.machine_id);
        }
        // Looking at a session that just closed: back to its machine (a box's: the boxes).
        if let Route::Session(id) = self.route.clone() {
            let gone = !snapshot.sessions.iter().any(|s| s.id == id)
                && self.snapshot.sessions.iter().any(|s| s.id == id);
            if gone {
                // In a split: the pane next to it.
                let next = self.panes.iter().find(|p| p.contains(&id)).and_then(|p| {
                    p.ids()
                        .into_iter()
                        .find(|x| *x != id && snapshot.sessions.iter().any(|s| s.id == *x))
                        .map(str::to_string)
                });
                let of_box = self
                    .snapshot
                    .sessions
                    .iter()
                    .find(|s| s.id == id)
                    .and_then(|s| s.box_id.clone());
                match (next, of_box) {
                    (Some(next), _) => self.route = Route::Session(next),
                    (None, Some(b)) => match snapshot.boxes.iter().find(|x| x.id == b) {
                        // A shell in a box that's still running: back to its agent.
                        Some(b)
                            if b.state != "paused"
                                && b.session_id.as_ref().is_some_and(|s| *s != id) =>
                        {
                            self.route = Route::Session(b.session_id.clone().unwrap_or_default())
                        }
                        // It paused (quiet, or its agent quit).
                        Some(b) if b.state == "paused" => {
                            let name = b.name.clone();
                            self.show(Route::Boxes, cx);
                            self.notify_user(
                                format!("{name} 已暂停。恢复后可从上次位置继续。"),
                                false,
                                cx,
                            );
                        }
                        _ => self.show(Route::Boxes, cx),
                    },
                    (None, None) => self.show(
                        Route::Machine(id.split('/').next().unwrap_or_default().to_string()),
                        cx,
                    ),
                }
                self.refocus = true;
            }
        }
        self.prune_panes(&snapshot, cx);
        // Favorites of machines that are gone (removed, destroyed) go too. Not
        // while the list is empty: that's before config.toml has been read.
        let favorites = &cx.global::<super::theme::Appearance>().favorite_machines;
        if !snapshot.machines.is_empty()
            && favorites
                .iter()
                .any(|f| !snapshot.machines.iter().any(|m| &m.id == f))
        {
            let ids: Vec<String> = snapshot.machines.iter().map(|m| m.id.clone()).collect();
            super::theme::remember(cx, |a| a.favorite_machines.retain(|f| ids.contains(f)));
        }
        self.snapshot = snapshot;
        cx.notify();
    }

    /// Session notices show as colored dots in the sidebar until the session is
    /// opened; one for the session you're looking at counts as read right away.
    fn announce_notices(&mut self, snapshot: &Snapshot) {
        let newest = snapshot.notifications.first().map(|n| n.id).unwrap_or(0);
        let seen = self.last_notice.unwrap_or(newest);
        for n in snapshot.notifications.iter().filter(|n| n.id > seen) {
            if self.window_active && self.route == Route::Session(n.session_id.clone()) {
                self.engine.ack_session(&n.session_id);
            }
        }
        self.last_notice = Some(newest.max(seen));
    }

    fn record_pulse(&mut self) {
        if self.last_pulse.is_some_and(|t| t.elapsed() < PULSE_EVERY) {
            return;
        }
        self.last_pulse = Some(Instant::now());
        let c = &self.snapshot.counts;
        if self.pulse.len() == PULSE_SAMPLES {
            self.pulse.pop_front();
        }
        self.pulse.push_back(PulseSample {
            working: c.working,
            online: c.working + c.idle,
        });
    }

    // -----------------------------------------------------------------------
    // Navigation

    pub(super) fn navigate(&mut self, route: Route, window: &mut Window, cx: &mut Context<Self>) {
        // Leaving the schedules page must disarm a pending delete, otherwise
        // the armed row would still delete on a single click when we return.
        self.schedule_confirm = None;
        // Settings and About are a floating dialog now, not pages. Keep the
        // old Route values as aliases so every entry point (⌘,, the gear, the
        // palette, links, the menu bar) opens the same popup.
        match route {
            Route::Settings => {
                self.open_settings_tab(super::settings::SettingsTab::General, window, cx);
                return;
            }
            Route::About => {
                self.open_settings_tab(super::settings::SettingsTab::About, window, cx);
                return;
            }
            _ => {}
        }
        self.active_container = if route == Route::Workflows {
            RailContainer::Workflow
        } else if route == Route::Browser {
            RailContainer::Browser
        } else if matches!(route, Route::Runtime(_) | Route::RuntimeDetail(_)) {
            RailContainer::Runtime
        } else {
            RailContainer::Main
        };
        self.show(route, cx);
        self.on_route_changed(window, cx);
    }

    /// Navigation that doesn't need the window (the settings page is created on first render).
    pub(super) fn show(&mut self, route: Route, cx: &mut Context<Self>) {
        if route == self.route {
            return;
        }
        self.settings_popup_open = false;
        self.prepare_runtime_navigation(&route, cx);
        let previous = std::mem::replace(&mut self.route, route);
        self.back.push(previous);
        self.forward.clear();
        cx.notify();
    }

    /// Shows an operation's live output on the Activity page.
    pub(super) fn show_operation(&mut self, op: u64, cx: &mut Context<Self>) {
        self.activity_filter = ActivityFilter::All;
        self.activity_selected = Some(ActivityItem::Op(op));
        self.activity_seen_len = usize::MAX;
        self.show(Route::Activity, cx);
    }

    pub(super) fn on_route_changed(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.active_container = match &self.route {
            Route::Workflows => RailContainer::Workflow,
            Route::Browser => RailContainer::Browser,
            Route::Runtime(_) | Route::RuntimeDetail(_) => RailContainer::Runtime,
            _ => RailContainer::Main,
        };
        if self.route == Route::Workflows {
            window.focus(&self.workflow.focus_handle(cx));
        }
        if self.route == Route::Browser {
            window.focus(&self.browser_url.focus_handle(cx));
        }
        // The Settings page lives in the floating dialog; it's created when the
        // dialog opens and stops recording shortcuts when it closes.
        // A machine's page: what's listening there, fresh (keeping what was shown meanwhile).
        if let Route::Machine(id) = self.route.clone()
            && self.machine_ports.contains_key(&id)
        {
            self.load_machine_ports(&id, cx);
        }
        // And its GPUs, each visit.
        if let Route::Machine(id) = self.route.clone() {
            self.load_machine_gpus(&id, cx);
        }
        // A desktop streams only while it's shown: its page, or beside a session.
        let showing = match &self.route {
            Route::Desktop(id) => Some(id.clone()),
            Route::Session(sid) if self.page_split(sid).is_some() => {
                sid.split('/').next().map(str::to_string)
            }
            _ => None,
        };
        // Desktops in the sidebar keep streaming, so going back is instant.
        if let Route::Desktop(id) = self.route.clone() {
            self.pin_desktop(&id, cx);
        }
        let pinned = cx.global::<super::theme::Appearance>().desktops.clone();
        self.desktops
            .retain(|id, _| Some(id) == showing.as_ref() || pinned.contains(id));
        if let (Some(id), Route::Session(_)) = (&showing, &self.route) {
            if !self.desktops.contains_key(id) {
                let (engine, mid) = (self.engine.clone(), id.clone());
                let view = cx.new(|cx| super::desktop::DesktopView::new(engine, mid, window, cx));
                self.desktops.insert(id.clone(), view);
            }
        }
        // A session page types into its terminal, a desktop into the machine;
        // other pages take keys at the root.
        match self.route.clone() {
            Route::Session(id) => self.open_terminal(&id, window, cx),
            Route::Desktop(id) => {
                let engine = self.engine.clone();
                let view = self
                    .desktops
                    .entry(id.clone())
                    .or_insert_with(|| {
                        cx.new(|cx| super::desktop::DesktopView::new(engine, id, window, cx))
                    })
                    .clone();
                window.focus(&view.focus_handle(cx));
            }
            Route::Logs(id) => {
                let view = self.logs_view(&id, window, cx);
                window.focus(&view.focus_handle(cx));
            }
            Route::Services(id) => {
                if !self.service_pages.contains_key(&id) {
                    let engine = self.engine.clone();
                    let view = cx.new(|cx| {
                        super::services::ServicesView::new(engine, id.clone(), window, cx)
                    });
                    // Its Logs buttons: that log in the machine's log viewer.
                    let machine = id.clone();
                    let sub = cx.subscribe_in(
                        &view,
                        window,
                        move |this, _, e: &super::services::ServicesEvent, window, cx| match e {
                            super::services::ServicesEvent::Editor(path, at) => {
                                this.pick_editor(&machine, path, *at, cx)
                            }
                            // A Compose service's port: open here, in the browser.
                            super::services::ServicesEvent::Port(port) => {
                                this.open_port(&machine, *port, None, true, cx)
                            }
                            super::services::ServicesEvent::Logs(source) => {
                                let logs = this.logs_view(&machine, window, cx);
                                logs.update(cx, |v, cx| v.show_source(source.clone(), window, cx));
                                this.navigate(Route::Logs(machine.clone()), window, cx);
                            }
                            // A container's shell, an editor on a compose file: a terminal session.
                            super::services::ServicesEvent::Terminal {
                                cwd,
                                command,
                                title,
                            } => {
                                let req = crate::fleet::sessions::StartSession {
                                    machine_id: machine.clone(),
                                    agent: "shell".into(),
                                    cwd: cwd.clone(),
                                    title: Some(title.clone()),
                                    command: Some(command.clone()),
                                    ..Default::default()
                                };
                                this.start_session(req, window, cx);
                            }
                        },
                    );
                    self._subscriptions.push(sub);
                    self.service_pages.insert(id.clone(), view);
                }
                window.focus(&self.service_pages[&id].focus_handle(cx));
            }
            Route::Run => window.focus(&self.run_input.read(cx).focus_handle(cx)),
            // Fresh each time it's opened.
            Route::Schedules => {
                self.load_schedules(cx);
                window.focus(&self.focus)
            }
            _ => window.focus(&self.focus),
        }
        if !matches!(self.route, Route::Runtime(_) | Route::RuntimeDetail(_)) {
            self.page_scroll = ScrollHandle::new();
        }
        self.reload_runtime_detail(cx);
        cx.notify();
    }

    /// Set a runtime form value and its TextInput together.
    pub(super) fn set_run_form_field(
        &mut self,
        key: &'static str,
        value: &str,
        cx: &mut Context<Self>,
    ) {
        self.runtime.form.insert(key, value.to_string());
        if let Some(field) = self.runtime_inputs.get(key) {
            field.update(cx, |f, cx| f.set_text(value.to_string(), cx));
        }
    }

    /// Opens a view by name; see `--view` in main.rs.
    pub fn open_view(&mut self, view: &str, window: &mut Window, cx: &mut Context<Self>) {
        let (kind, arg) = view.split_once(':').unwrap_or((view, ""));
        match kind {
            // Explicit deep links for the default page and the three visual
            // states. Like the runtime form presets, these are screenshot-only
            // and inert outside `--view`.
            "overview" => self.navigate(Route::Overview, window, cx),
            "state" => {
                let (text, error) = match arg {
                    "error" => ("端到端：模拟错误态（常驻，可关闭）", true),
                    "loading" => ("端到端：正在读取运行时…", false),
                    _ => ("端到端：暂无数据，请先添加机器", false),
                };
                self.notify_user(text, error, cx);
            }
            // Dialogs and detail routes that previously had no direct deep link.
            // Screenshot-only entries; they never execute the destructive action.
            "power" | "monitor-password" => {
                // Screenshot-only dialogs. Use a machine that actually exists
                // in this inventory instead of assuming the demo's "forge".
                let machine = if arg.is_empty() {
                    self.snapshot.machines.first().map(|m| m.id.clone())
                } else {
                    Some(arg.to_string())
                };
                let Some(machine) = machine else {
                    self.notify_hint("没有可用机器，无法预览该对话框", cx);
                    return;
                };
                if kind == "power" {
                    self.show_os_power(machine, crate::ops::OsPower::Shutdown, window, cx);
                } else {
                    let engine = self.engine.clone();
                    let dialog = cx.new(|cx| {
                        MonitorPasswordDialog::new(
                            engine,
                            machine,
                            "builtin".into(),
                            Some("端到端：模拟 sudo 密码请求".into()),
                            window,
                            cx,
                        )
                    });
                    self.show_modal(Modal::MonitorPassword(dialog.clone()), window, cx);
                    self._subscriptions
                        .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
                }
            }
            "runtime-image-detail" => {
                let name = if arg.is_empty() {
                    self.runtime
                        .data
                        .images
                        .first()
                        .map(|i| format!("{}:{}", i.repository, i.tag))
                        .unwrap_or_else(|| "alpine:latest".into())
                } else {
                    arg.to_string()
                };
                self.navigate(Route::RuntimeDetail(RuntimeDetail::Image(name)), window, cx);
            }
            "runtime-build-detail" => {
                let id = if arg.is_empty() {
                    self.runtime.build_history.records().first().map(|b| b.id.clone()).unwrap_or_default()
                } else {
                    arg.to_string()
                };
                self.navigate(Route::RuntimeDetail(RuntimeDetail::Build(id)), window, cx);
            }
            "jobs" => self.navigate(Route::Jobs, window, cx),
            "workflows" | "workflow" => self.navigate(Route::Workflows, window, cx),
            "browser" => self.navigate(Route::Browser, window, cx),
            // "usage" or screenshot-only "usage:loading" (skeleton freeze).
            // The loading preset is inert outside e2e/`--view`.
            "usage" => {
                if arg == "loading" {
                    self.usage_probe_frozen = true;
                    self.usage_data =
                        Some(super::github::Load::Loading);
                    self.usage_at = Some(Instant::now());
                }
                self.navigate(Route::Usage, window, cx);
            }
            // "schedules", or "schedules:<machine>/<id>" with that one's runs open.
            "schedules" => {
                self.navigate(Route::Schedules, window, cx);
                if let Some((m, id)) = arg.split_once('/') {
                    self.schedule_open = Some((m.to_string(), id.to_string()));
                    self.open_schedule_log(m, id, cx);
                }
            }
            // "schedule" or "schedule:<machine>": the New schedule dialog.
            "schedule" => {
                self.show_schedule_dialog((!arg.is_empty()).then(|| arg.to_string()), window, cx)
            }
            "run-big" => self.run_expanded = Some(arg.to_string()),
            // The menu of editors, for "<machine>@<folder>".
            "editors" => {
                let (machine, path) = arg.split_once('@').unwrap_or((arg, "~"));
                self.open_menu(
                    super::menu::MenuTarget::Editors {
                        machine: machine.into(),
                        path: path.into(),
                    },
                    gpui::point(px(700.), px(150.)),
                    cx,
                );
            }
            "run" => {
                self.navigate(Route::Run, window, cx);
                if !arg.is_empty() {
                    let text = arg.to_string();
                    self.run_input.update(cx, |i, cx| i.set_text(text, cx));
                    // The demo runs it too (made-up output), once its machines are checked.
                    if self.engine.demo_world().is_some() {
                        let task = cx.spawn(async move |this, cx| {
                            for _ in 0..100 {
                                cx.background_executor()
                                    .timer(std::time::Duration::from_millis(100))
                                    .await;
                                let ready = this
                                    .update(cx, |this, _| {
                                        this.snapshot
                                            .machines
                                            .iter()
                                            .all(|m| m.is_down() || m.probe.is_some())
                                    })
                                    .unwrap_or(true);
                                if ready {
                                    break;
                                }
                            }
                            let _ = this.update(cx, |this, cx| this.start_run(cx));
                        });
                        self.track(task);
                    }
                }
            }
            "workspaces" => self.navigate(Route::Workspaces, window, cx),
            "boxes" => self.navigate(Route::Boxes, window, cx),
            // Screenshot-only runtime state presets. Every mechanism is a pure
            // in-memory field assignment; no kbox query, action or child
            // process is started here (see ui/runtime_probe.rs).
            "runtime-state" => {
                let mut parts = arg.split(':');
                let page_name = parts.next().unwrap_or("");
                let mechanism = parts.next().unwrap_or("");
                let value = parts.next().unwrap_or("");
                let page = match page_name {
                    "boxes" => RuntimePage::Boxes,
                    "compose" => RuntimePage::Compose,
                    "pool" => RuntimePage::Pool,
                    "images" => RuntimePage::Images,
                    "snapshots" => RuntimePage::Snapshots,
                    "network" | "networkvol" => RuntimePage::Network,
                    "volume" => RuntimePage::Volume,
                    "builds" => RuntimePage::Builds,
                    "activity" => RuntimePage::Activity,
                    "events" => RuntimePage::Events,
                    "system" => RuntimePage::System,
                    "commands" => RuntimePage::Commands,
                    _ => RuntimePage::Overview,
                };
                self.runtime.probe_frozen = true;
                self.navigate(Route::Runtime(page), window, cx);
                // Preset first: build-detail routes need the injected record
                // before they resolve the record id.
                super::runtime_probe::apply(self, mechanism, value, cx);
                match mechanism {
                    "detail-logs" | "detail-stats" | "log-follow" | "exec-output"
                    | "detail-loading" => self.show(
                        Route::RuntimeDetail(RuntimeDetail::Box("probe-box-0".into())),
                        cx,
                    ),
                    "image-layers" | "image-config" | "image-raw"
                    | "image-detail-loading" => self.show(
                        Route::RuntimeDetail(RuntimeDetail::Image("probe/image-0:latest".into())),
                        cx,
                    ),
                    "build-internal" | "build-raw" | "build-expanded" => {
                        // Use a record that actually exists in the loaded
                        // build history; a made-up id renders a "not found"
                        // empty state and hides the tab mechanisms.
                        let id = self
                            .runtime
                            .build_history
                            .records()
                            .first()
                            .map(|b| b.id.clone())
                            .unwrap_or_else(|| "probe-build".into());
                        self.show(Route::RuntimeDetail(RuntimeDetail::Build(id)), cx)
                    }
                    "resource-detail-loading" | "resource-detail" => self.show(
                        Route::RuntimeDetail(RuntimeDetail::Network("probe-net-0".into())),
                        cx,
                    ),
                    _ => {}
                }
            }
            // "runtime", "runtime:<page>" or "runtime:<page>:<box>" (screenshot tests).
            "runtime" => {
                let mut parts = arg.split(':');
                let page_name = parts.next().unwrap_or("");
                let selected = parts.next().unwrap_or("");
                let tab = parts.next().unwrap_or("");
                let extra = parts.next().unwrap_or("");
                let follow = extra == "follow";
                let page = match page_name {
                    "" => self.runtime.last_page,
                    "boxes" => RuntimePage::Boxes,
                    "compose" => RuntimePage::Compose,
                    "pool" => RuntimePage::Pool,
                    "images" => RuntimePage::Images,
                    "snapshots" => RuntimePage::Snapshots,
                    "network" => RuntimePage::Network,
                    "volume" => RuntimePage::Volume,
                    // Old deep links still land on the network page.
                    "networkvol" => RuntimePage::Network,
                    "builds" => RuntimePage::Builds,
                    "activity" => RuntimePage::Activity,
                    "events" => RuntimePage::Events,
                    "system" => RuntimePage::System,
                    "commands" => RuntimePage::Commands,
                    _ => RuntimePage::Overview,
                };
                self.navigate(Route::Runtime(page), window, cx);
                // Screenshot deep link: runtime:commands:search:<keyword>
                // pre-fills the cross-resource search so command filtering is visible.
                if page == RuntimePage::Commands && selected == "search" && !tab.is_empty() {
                    self.runtime.query = tab.to_string();
                    self.runtime_filter
                        .update(cx, |field, cx| field.set_text(tab.to_string(), cx));
                }
                // The "search" token only pre-fills the command-page query;
                // it is not a resource name, so it must not fall through to
                // the generic detail route below.
                if !selected.is_empty()
                    && !(page == RuntimePage::Commands && selected == "search")
                {
                    if selected == "run" {
                        self.runtime.dialog = super::runtime::RuntimeDialog::Run;
                        // Screenshot deep links, inert outside --view:
                        // run:advanced, run:presets[:network|restart|platform],
                        // run:conflict and run:filled pre-set form values.
                        if matches!(tab, "advanced" | "presets" | "conflict" | "filled") {
                            self.runtime.run_advanced_open = true;
                        }
                        self.runtime.select_open = if tab == "presets" {
                            Some(match extra {
                                "restart" => "restart",
                                "platform" => "platform",
                                _ => "network",
                            })
                        } else {
                            None
                        };
                        if tab == "presets" {
                            self.runtime.modal_scroll.scroll_to_bottom();
                        }
                        if tab == "conflict" {
                            self.set_run_form_field("restart", "always", cx);
                        } else if tab == "filled" {
                            self.set_run_form_field("memory", "512", cx);
                            self.set_run_form_field("cpus", "1.5", cx);
                            self.set_run_form_field("network", "bridge", cx);
                        }
                    } else if selected == "dialog" {
                        if page == RuntimePage::Images {
                            self.runtime.image_task = match tab {
                                "build" => super::runtime::ImageTask::Build,
                                "push" => super::runtime::ImageTask::Push,
                                "tag" => super::runtime::ImageTask::Tag,
                                "login" => super::runtime::ImageTask::Login,
                                "logout" => super::runtime::ImageTask::Logout,
                                _ => super::runtime::ImageTask::Pull,
                            };
                        }
                        let dialog = match page {
                            RuntimePage::Images => super::runtime::RuntimeDialog::ImageActions,
                            RuntimePage::Network => super::runtime::RuntimeDialog::NetworkActions,
                            RuntimePage::Volume => super::runtime::RuntimeDialog::VolumeActions,
                            RuntimePage::Snapshots => super::runtime::RuntimeDialog::SnapshotActions,
                            RuntimePage::Pool => super::runtime::RuntimeDialog::PoolActions,
                            RuntimePage::Compose => super::runtime::RuntimeDialog::ComposeActions,
                            RuntimePage::System => super::runtime::RuntimeDialog::Settings,
                            _ => super::runtime::RuntimeDialog::Run,
                        };
                        self.open_runtime_dialog(dialog, cx);
                    } else if page == RuntimePage::Compose {
                        self.runtime.selected_compose = Some(selected.to_string());
                        self.load_compose_services(cx);
                        self.show(
                            Route::RuntimeDetail(RuntimeDetail::Compose(selected.to_string())),
                            cx,
                        );
                    } else if selected == "detail" && page == RuntimePage::Images {
                        // Screenshot deep link: open the first image's detail
                        // dialog, whose long history / JSON used to overflow.
                        let name = self
                            .runtime
                            .data
                            .images
                            .first()
                            .map(|i| format!("{}:{}", i.repository, i.tag))
                            .unwrap_or_else(|| "alpine:latest".into());
                        self.select_image(name, cx);
                        // `runtime:images:detail:<tab>` picks the initial
                        // section so every tab has screenshot coverage.
                        self.runtime.image_detail_tab = match tab {
                            "layers" => super::runtime::ImageDetailTab::Layers,
                            "config" => super::runtime::ImageDetailTab::Config,
                            "raw" => super::runtime::ImageDetailTab::Raw,
                            _ => super::runtime::ImageDetailTab::Overview,
                        };
                    } else if page == RuntimePage::Network {
                        self.open_detail_route(
                            super::runtime::RuntimeDetail::Network(selected.to_string()),
                            cx,
                        );
                    } else if page == RuntimePage::Volume {
                        self.open_detail_route(
                            super::runtime::RuntimeDetail::Volume(selected.to_string()),
                            cx,
                        );
                    } else {
                        self.runtime.selected_box = Some(selected.to_string());
                        if tab == "logs" {
                            self.runtime.detail_tab = super::runtime::DetailTab::Logs;
                        } else if tab == "stats" {
                            self.runtime.detail_tab = super::runtime::DetailTab::Stats;
                        }
                        if follow {
                            self.runtime.log_follow = true;
                            self.runtime.log_generation = self.runtime.log_generation.wrapping_add(1);
                        }
                        self.load_detail(cx);
                        self.show(
                            Route::RuntimeDetail(RuntimeDetail::Box(selected.to_string())),
                            cx,
                        );
                    }
                }
            }
            "new-box" => self.show_box_dialog(Default::default(), window, cx),
            "workspace" => self.navigate(Route::Workspace(arg.into()), window, cx),
            "new-workspace" => {
                self.show_new_workspace(None, window, cx);
                if arg == "docker" {
                    if let Some(Modal::NewWorkspace(d)) = &self.modal {
                        d.update(cx, |d, cx| d.set_docker(true, cx));
                    }
                }
            }
            "confirm-remove" => {
                if let Some(r) = self.snapshot.runners.iter().find(|r| r.id == arg).cloned() {
                    self.confirm_remove_runner(&r, window, cx);
                }
            }
            "size" | "display" | "tray" => {}
            "session" => self.navigate(Route::Session(arg.into()), window, cx),
            // "new-session:<machine>", or "new-session:<machine>@<folder>".
            "new-session" => match arg.split_once('@') {
                Some((m, folder)) => self.show_new_session_prefilled(
                    Some(m.to_string()),
                    Some(folder.to_string()),
                    Default::default(),
                    window,
                    cx,
                ),
                None => self.show_new_session(
                    Some(arg.to_string()).filter(|a| !a.is_empty()),
                    window,
                    cx,
                ),
            },
            // An issue or pull request handed to an agent: "fix:owner/name#12", in a new
            // workspace "fix-ws:...", or an issue in a box "fix-box:...".
            "fix" | "fix-ws" | "fix-box" => {
                if let Some((repo, n)) = arg.split_once('#') {
                    let how = match kind {
                        "fix-ws" => super::github::Handoff::Workspace,
                        "fix-box" => super::github::Handoff::Box,
                        _ => super::github::Handoff::Session,
                    };
                    self.gh_item_to_agent(
                        repo.to_string(),
                        n.parse().unwrap_or(0),
                        how,
                        window,
                        cx,
                    );
                }
            }
            // Screenshot-only: the ten MenuTarget variants that had no deep
            // link of their own. Like the other e2e entries, this is inert
            // outside `--view` and never performs an action.
            "e2e-menu" => {
                use super::menu::MenuTarget;
                let target = match arg {
                    "machine-more" => MenuTarget::MachineMore("forge".into()),
                    "session" => MenuTarget::Session("forge/claude-7f3a".into()),
                    "repo" => MenuTarget::Repo("acme/api".into()),
                    "item" => MenuTarget::Item {
                        repo: "acme/api".into(),
                        number: 418,
                        pull: false,
                        url: "https://github.com/acme/api/issues/418".into(),
                    },
                    "github-accounts" => MenuTarget::GithubAccounts,
                    "workspace" => MenuTarget::Workspace("ws-9c4e71".into()),
                    "display" => MenuTarget::Display {
                        machine: "forge".into(),
                        display: "builtin".into(),
                    },
                    "apps" => MenuTarget::Apps("forge".into()),
                    "runtime-resource" => MenuTarget::RuntimeResource {
                        kind: "box".into(),
                        name: "probe-box-0".into(),
                    },
                    "runtime-images" => MenuTarget::RuntimeImageActions,
                    "runtime-sort" => MenuTarget::RuntimeSort {
                        title: "容器",
                        columns: &["名称", "镜像", "状态"],
                        show_stopped: Some(true),
                    },
                    _ => return,
                };
                self.open_menu(target, gpui::point(px(700.), px(180.)), cx);
            }
            "sidebar" if arg == "hidden" => {
                self.sidebar_hidden = true;
                cx.notify();
            }
            "sidebar" => {
                if let Ok(w) = arg.parse::<f32>() {
                    self.sidebar_width = w.clamp(SIDEBAR_MIN, SIDEBAR_MAX);
                    cx.notify();
                }
            }
            "activity-filter" => {
                self.activity_filter = match arg {
                    "failed" => ActivityFilter::Failed,
                    "operations" => ActivityFilter::Operations,
                    "agents" => ActivityFilter::Agents,
                    _ => ActivityFilter::All,
                };
                self.show(Route::Activity, cx);
            }
            // "settings:<tab>", and "settings:icons" (Appearance, scrolled to the icon styles).
            // A session action's prompt being changed: "edit-prompt:review" (for screenshots).
            "edit-prompt" => {
                self.open_settings_tab(super::settings::SettingsTab::Prompts, window, cx);
                if let Some(p) = self.settings.clone() {
                    p.update(cx, |p, cx| p.edit_prompt_id(arg, window, cx));
                }
            }
            "settings" => {
                use super::settings::SettingsTab;
                let tab = match arg {
                    "appearance" | "icons" => SettingsTab::Appearance,
                    "terminal" => SettingsTab::Terminal,
                    "github" => SettingsTab::GitHub,
                    "cloud" => SettingsTab::Cloud,
                    "prompts" => SettingsTab::Prompts,
                    "keyboard" => SettingsTab::Keyboard,
                    "ipads" => SettingsTab::Ipads,
                    "about" => SettingsTab::About,
                    _ => SettingsTab::General,
                };
                self.open_settings_tab(tab, window, cx);
                if arg == "icons" {
                    cx.spawn(async move |this, cx| {
                        cx.background_executor()
                            .timer(Duration::from_millis(400))
                            .await;
                        let _ = this.update(cx, |this, cx| {
                            if let Some(p) = &this.settings {
                                p.read(cx).scroll.scroll_to_bottom();
                            }
                            cx.notify();
                        });
                    })
                    .detach();
                }
            }
            // Shortcuts shown, as while ⌘ is held (for screenshots).
            "keys" => {
                self.show_keys = true;
                cx.notify();
            }
            "machine" => self.navigate(Route::Machine(arg.into()), window, cx),
            "runner" => self.navigate(Route::Runner(arg.into()), window, cx),
            "install" => {
                self.navigate(Route::Machine(arg.into()), window, cx);
                self.show_install_dialog(arg, window, cx);
            }
            "add-machine" => self.show_add_machine(window, cx),
            "add-display" => self.show_add_display(arg.into(), window, cx),
            // "rename:<machine-id>", and "rename-session:<session-id>" (the first session without one).
            "rename" => self.show_rename(RenameTarget::Machine(arg.into()), window, cx),
            "rename-session" => {
                let id = if arg.is_empty() {
                    self.snapshot.sessions.first().map(|x| x.id.clone())
                } else {
                    Some(arg.to_string())
                };
                if let Some(id) = id {
                    self.show_rename(RenameTarget::Session(id), window, cx)
                }
            }
            "menu" => self.open_menu(
                super::menu::MenuTarget::Machine(arg.into()),
                gpui::point(px(260.), px(160.)),
                cx,
            ),
            // A session's Actions menu, under its header's button (for screenshots).
            "session-actions" => self.open_menu(
                super::menu::MenuTarget::SessionActions(arg.into()),
                gpui::point(px(1080.), px(120.)),
                cx,
            ),
            // The demo badge lived in the sidebar footer, which is gone.
            "badge" if arg == "off" => {}
            // A session's Hand off menu, under its button; "move:<session>@<machine>" the Move dialog (for screenshots).
            "handoff" => self.open_menu(
                super::menu::MenuTarget::Handoff(arg.into()),
                gpui::point(px(1190.), px(120.)),
                cx,
            ),
            "move" => {
                if let Some((session, machine)) = arg.split_once('@') {
                    self.show_move_dialog(session, machine.to_string(), window, cx);
                }
            }
            "runner-menu" => self.open_menu(
                super::menu::MenuTarget::Runner(arg.into()),
                gpui::point(px(200.), px(560.)),
                cx,
            ),
            "favorite" => self.set_favorite_machine(arg, true, cx),
            // The palette with this text typed: "palette:" (places), "palette:>set" (commands).
            "palette" => self.open_palette_with(arg, window, cx),
            "themes" => {
                self.open_palette(true, window, cx);
                self.choose_theme(cx);
            }
            "cloud" => self.show_cloud_dialog(window, cx),
            // "vm" or "vm:<host>": the New VM dialog.
            "vm" => self.show_vm_dialog((!arg.is_empty()).then(|| arg.to_string()), window, cx),
            // An icon style ("icons:tiles"), for screenshots.
            "icons" => {
                super::theme::update_appearance(window, cx, |a, _| a.icon_style = arg.into())
            }
            // The first queued job's menu.
            "job-menu" => {
                if let Some(id) = self.snapshot.jobs.queued.first().map(|j| j.id) {
                    self.open_menu(
                        super::menu::MenuTarget::Job(id),
                        gpui::point(px(900.), px(150.)),
                        cx,
                    )
                }
            }
            // "copy:<from>", or "copy:<from>[@<folder>]><to>:<file>+<file>" with files picked (for screenshots).
            "copy" => match arg.split_once('>') {
                Some((from, rest)) => {
                    let (from, from_dir) = from.split_once('@').unwrap_or((from, "~"));
                    let (to, files) = rest.split_once(':').unwrap_or((rest, ""));
                    let selected = files
                        .split('+')
                        .filter(|f| !f.is_empty())
                        .map(String::from)
                        .collect();
                    let start = super::files::CopyStart {
                        from: from.into(),
                        from_dir: from_dir.into(),
                        selected,
                        to: to.into(),
                        to_dir: "~".into(),
                    };
                    self.show_copy_files(None, Some(start), window, cx)
                }
                None => self.show_copy_files(
                    Some(arg.to_string()).filter(|a| !a.is_empty()),
                    None,
                    window,
                    cx,
                ),
            },
            "logs" => {
                self.navigate(Route::Runner(arg.into()), window, cx);
                // Give the first machine check a moment, so the runner's folder is known.
                let runner = arg.to_string();
                let task = cx.spawn(async move |this, cx| {
                    cx.background_executor().timer(Duration::from_secs(3)).await;
                    let _ = this.update(cx, |this, cx| {
                        this.runner_action(&runner, RunnerAction::Logs, cx)
                    });
                });
                self._tasks.push(task);
            }
            "activity" => self.show(Route::Activity, cx),
            "about" => self.navigate(Route::About, window, cx),
            // The Licenses dialog, for the app-wide dialog-shell screenshot.
            "licenses" => {
                self.navigate(Route::About, window, cx);
                self.show_licenses_dialog(window, cx);
            }
            // "desktop:<machine>", or "desktop:<machine>@<display>" for one of its displays.
            "desktop" => match arg.split_once('@') {
                Some((machine, display)) => {
                    self.show_display(machine.into(), Some(display.into()), window, cx)
                }
                None => self.navigate(Route::Desktop(arg.into()), window, cx),
            },
            "desktop-window" => {
                let name = self
                    .snapshot
                    .machines
                    .iter()
                    .find(|m| m.id == arg)
                    .map(|m| m.name.clone())
                    .unwrap_or_else(|| arg.to_string());
                super::desktop::open_window(self.engine.clone(), arg.to_string(), None, name, cx);
            }
            // Sessions split into panes: "panes:r(<id>+d(<id>+<id>))" (`+` for
            // the layout's commas, which separate views).
            "panes" => {
                if let Some(layout) = super::panes::Panes::decode(&arg.replace('+', ","))
                    .filter(|p| p.ids().len() > 1)
                {
                    let first = layout.ids()[0].to_string();
                    self.panes
                        .retain(|p| !layout.ids().iter().any(|id| p.contains(id)));
                    self.panes.push(layout);
                    let saved: Vec<String> =
                        self.panes.iter().map(super::panes::Panes::encode).collect();
                    super::theme::remember(cx, |a| a.panes = saved);
                    self.navigate(Route::Session(first), window, cx);
                }
            }
            // "machine-logs:<machine>", or "machine-logs:<machine>@compose/<project>" for that log.
            "machine-logs" => {
                let (machine, what) = arg.split_once('@').unwrap_or((arg, ""));
                self.navigate(Route::Logs(machine.into()), window, cx);
                if let Some(project) = what.strip_prefix("compose/") {
                    let source = crate::fleet::logs::LogSource {
                        kind: "compose".into(),
                        target: project.into(),
                        name: project.into(),
                        project: Some(project.into()),
                        ..Default::default()
                    };
                    let view = self.logs_view(machine, window, cx);
                    view.update(cx, |v, cx| v.show_source(source, window, cx));
                }
            }
            // "machine-services:<machine>" or "machine-services:<machine>@<tab>".
            "machine-services" => {
                let (machine, tab) = arg.split_once('@').unwrap_or((arg, ""));
                self.navigate(Route::Services(machine.into()), window, cx);
                if let Some(view) = self.service_pages.get(machine).cloned() {
                    view.update(cx, |v, cx| v.show_tab(tab, window, cx));
                }
            }
            // The session shown, split: a new shell beside it or below it.
            // (once the session is known: sessions are found over the network).
            "split-right" | "split-down" => {
                let down = kind == "split-down";
                let task = cx.spawn_in(window, async move |this, cx| {
                    for _ in 0..100 {
                        let known = this
                            .update(cx, |this, _| matches!(&this.route, Route::Session(id) if this.snapshot.sessions.iter().any(|s| &s.id == id)))
                            .unwrap_or(false);
                        if known {
                            let _ = this.update_in(cx, |this, window, cx| this.split_session(down, window, cx));
                            return;
                        }
                        cx.background_executor().timer(std::time::Duration::from_millis(200)).await;
                    }
                });
                self.track(task);
            }
            // A session with its machine's desktop beside the terminal.
            "split" => {
                self.split.insert(arg.to_string());
                self.navigate(Route::Session(arg.into()), window, cx);
            }
            "github" => match arg.split_once('#') {
                Some((repo, n)) => self.navigate(
                    Route::GithubItem(repo.into(), n.parse().unwrap_or(0)),
                    window,
                    cx,
                ),
                None if !arg.is_empty() => self.navigate(Route::GithubRepo(arg.into()), window, cx),
                None => self.navigate(Route::Github, window, cx),
            },
            "bottom" => {
                self.page_scroll.scroll_to_bottom();
                if let (Route::Settings, Some(page)) = (&self.route, &self.settings) {
                    page.read(cx).scroll.scroll_to_bottom();
                }
            }
            // "forward:<machine>:<port>": that port of the machine open here (no browser).
            "forward" => {
                if let Some((machine, port)) = arg.rsplit_once(':')
                    && let Ok(port) = port.parse::<u16>()
                {
                    self.open_port(machine, port, None, false, cx);
                }
            }
            "theme" => {
                let id = arg.to_string();
                if let Some(p) = super::themes::find(&id) {
                    let dark = p.dark;
                    super::theme::update_appearance(window, cx, |a, _| {
                        if dark {
                            a.dark = id.clone()
                        } else {
                            a.light = id.clone()
                        }
                        a.mode = if dark {
                            super::theme::Mode::Dark
                        } else {
                            super::theme::Mode::Light
                        };
                    });
                }
            }
            _ => tracing::warn!("未知视图 {view:?}"),
        }
    }

    /// Lets a background UI task finish on its own. They only hold a weak handle
    /// to this view, so a closed window just makes them no-ops.
    pub(super) fn track(&mut self, task: Task<()>) {
        task.detach();
    }

    /// Compatibility entry point for the ~69 existing callers. It delegates
    /// to the single spec-based path, so even old call sites get the right
    /// semantics: an error is sticky and dismissible, never a 6s toast.
    pub(super) fn notify_user(
        &mut self,
        text: impl Into<SharedString>,
        error: bool,
        cx: &mut Context<Self>,
    ) {
        use crate::ops::action_contract::{NoticeLevel, NoticeSpec};
        self.notify_spec(
            NoticeSpec {
                level: if error {
                    NoticeLevel::Error
                } else {
                    NoticeLevel::Info
                },
                text: text.into().to_string(),
                sticky: error,
            },
            cx,
        );
    }

    /// The single entry point for action results. `NoticeSpec` decides the
    /// level, text and whether the notice is sticky, so no page can silently
    /// turn an error into a six-second toast.
    pub(super) fn notify_spec(
        &mut self,
        spec: crate::ops::action_contract::NoticeSpec,
        cx: &mut Context<Self>,
    ) {
        use crate::ops::action_contract::NoticeLevel;
        let error = spec.level == NoticeLevel::Error;
        self.notices.retain(|n| n.text.as_str() != spec.text.as_str() || n.error != error);
        self.notices.push(Notice {
            text: spec.text.into(),
            error,
            sticky: spec.sticky,
            at: Instant::now(),
        });
        while self.notices.len() > 3 {
            self.notices.remove(0);
        }
        cx.notify();
    }

    /// A one-off validation hint. It keeps the error colour, but unlike a
    /// failed command's stderr it must not sit on screen until dismissed.
    /// Action failures keep using `notify_user(..., true, ...)` and stay sticky.
    pub(super) fn notify_hint(
        &mut self,
        text: impl Into<SharedString>,
        cx: &mut Context<Self>,
    ) {
        use crate::ops::action_contract::{NoticeLevel, NoticeSpec};
        self.notify_spec(
            NoticeSpec {
                level: NoticeLevel::Error,
                text: text.into().to_string(),
                sticky: false,
            },
            cx,
        );
    }

    /// Runs a `gh auth ...` fix (from a hint) where the login in use lives.
    fn run_gh_fix(&mut self, args: &str, window: &mut Window, cx: &mut Context<Self>) {
        if !args.starts_with("auth ") || args.chars().any(|c| ";&|`$<>\n'\"\\".contains(c)) {
            return;
        }
        match self.gh_login_machine() {
            Some(id) => self.gh_cli_run(&id, args, "GitHub 访问权限", window, cx),
            None => self.notify_hint(format!("请在终端中运行 `gh {args}`。"), cx),
        }
    }

    /// Settings, with the field to watch an organization ready to type in.
    fn open_github_settings(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        self.open_settings_tab(super::settings::SettingsTab::GitHub, window, cx);
        if let Some(s) = &self.settings {
            s.read(cx).focus_add(window, cx);
        }
    }

    /// Settings, on one of its tabs, as a floating dialog over the current page.
    pub(super) fn open_settings_tab(
        &mut self,
        tab: super::settings::SettingsTab,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.ensure_settings_page(window, cx);
        if let Some(s) = &self.settings {
            s.update(cx, |s, cx| s.show_tab(tab, cx));
        }
        self.settings_popup_open = true;
        window.focus(&self.focus);
        cx.notify();
    }

    /// The Settings dialog keeps one page alive, so its tab and scroll survive
    /// closing and reopening (Aster: settings is a panel, not a fresh page).
    fn ensure_settings_page(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.settings.is_none() {
            let engine = self.engine.clone();
            self.settings = Some(cx.new(|cx| SettingsPage::new(engine, window, cx)));
        }
    }

    /// Close the Settings dialog: Escape, the header's × or the gear.
    pub(super) fn close_settings(&mut self, cx: &mut Context<Self>) {
        if !self.settings_popup_open {
            return;
        }
        self.settings_popup_open = false;
        self.refocus = true;
        if let Some(page) = &self.settings {
            page.update(cx, |p, cx| p.stop_recording(cx));
        }
        cx.notify();
    }

    /// The Aster-style Settings popup: a centered card over a scrim, with the
    /// SettingsPage (tabs included) inside. Modals like 开源许可 stack above it.
    fn render_settings_popup(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        let theme = cx.theme();
        let viewport = window.viewport_size();
        // The rail stays visible and clickable (the gear closes the dialog).
        let layer_w = f32::from(viewport.width) - super::activity_bar::WIDTH;
        let w = (layer_w - 64.).min(1000.).max(320.);
        let h = (f32::from(viewport.height) - 96.).min(700.).max(200.);
        let page = self.settings.clone();
        let header = div()
            .id("settings-dialog-header")
            .flex_none()
            .flex()
            .items_center()
            .h(px(52.))
            .px(px(20.))
            .border_b_1()
            .border_color(theme.border_variant)
            .child(
                div()
                    .text_size(px(15.))
                    .font_weight(FontWeight::SEMIBOLD)
                    .text_color(theme.text)
                    .child(labels::SETTINGS),
            )
            .child(div().flex_1())
            .child(
                Button::icon_only("settings-dialog-close", "x")
                    .tooltip(tip("关闭设置", ""))
                    .on_click(cx.listener(|this, _, _, cx| this.close_settings(cx))),
            );
        div()
            .id("settings-layer")
            .absolute()
            .top_0()
            .right_0()
            .bottom_0()
            .left(px(super::activity_bar::WIDTH))
            .bg(theme.scrim)
            .flex()
            .items_center()
            .justify_center()
            .occlude()
            .on_mouse_down(MouseButton::Left, super::frame::scrim_title_bar_drag)
            .child(
                div()
                    .id("settings-dialog")
                    .w(px(w))
                    .h(px(h))
                    .flex()
                    .flex_col()
                    .overflow_hidden()
                    .rounded(kit::corner(12.))
                    .bg(theme.elevated)
                    .border_1()
                    .border_color(theme.border)
                    .when(!kit::square(), |d| d.shadow_lg())
                    .child(header)
                    .child(
                        div()
                            .id("settings-dialog-body")
                            .flex_1()
                            .min_h(px(0.))
                            .children(page),
                    ),
            )
            .into_any_element()
    }

    pub(super) fn run_attention_action(
        &mut self,
        action: &Action,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        match action.kind.as_str() {
            "settings" if action.target.as_deref() == Some("github") => {
                self.open_github_settings(window, cx)
            }
            "settings" => self.navigate(Route::Settings, window, cx),
            "gh-sign-in" => window.dispatch_action(Box::new(SignInGitHub), cx),
            "gh-command" => {
                if let Some(args) = action.target.clone() {
                    self.run_gh_fix(&args, window, cx)
                }
            }
            "check" => self.engine.trigger_check(action.target.clone()),
            "machine" => {
                if let Some(t) = &action.target {
                    self.navigate(Route::Machine(t.clone()), window, cx)
                }
            }
            "runner" => {
                if let Some(t) = &action.target {
                    self.navigate(Route::Runner(t.clone()), window, cx)
                }
            }
            "queue" => self.navigate(Route::Jobs, window, cx),
            "link" => {
                if let Some(t) = &action.target {
                    cx.open_url(t)
                }
            }
            _ => {}
        }
    }

    // -----------------------------------------------------------------------
    // Commands shared by pages

    pub(super) fn show_install_dialog(
        &mut self,
        machine_id: &str,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.show_install_dialog_with(machine_id, &[], window, cx);
    }

    /// The Install dialog with extra labels filled in (for a job that needs them).
    pub(super) fn show_install_dialog_with(
        &mut self,
        machine_id: &str,
        labels: &[String],
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let engine = self.engine.clone();
        let snapshot = self.snapshot.clone();
        let machine_id = machine_id.to_string();
        let labels = labels.join(", ");
        let dialog = cx.new(|cx| {
            let d = InstallDialog::new(engine, snapshot, machine_id, window, cx);
            if !labels.is_empty() {
                d.set_labels(labels, cx);
            }
            d
        });
        self.show_modal(Modal::Install(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    /// The Copy files dialog. Without a start: from this computer to `machine`
    /// (or the other way round when `machine` is this computer).
    pub(super) fn show_copy_files(
        &mut self,
        machine: Option<String>,
        start: Option<super::files::CopyStart>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let s = &self.snapshot;
        let local = s.machines.iter().find(|m| m.local).map(|m| m.id.clone());
        let start = start.or_else(|| {
            let target = machine.clone().or_else(|| {
                s.machines
                    .iter()
                    .find(|m| !m.local && !m.host.is_empty())
                    .map(|m| m.id.clone())
            })?;
            let (from, to) = match &local {
                Some(l) if *l == target => (
                    l.clone(),
                    s.machines
                        .iter()
                        .find(|m| !m.local && !m.host.is_empty())
                        .map(|m| m.id.clone())
                        .unwrap_or_else(|| l.clone()),
                ),
                Some(l) => (l.clone(), target),
                None => (target.clone(), target),
            };
            Some(super::files::CopyStart {
                from,
                from_dir: "~".into(),
                selected: Vec::new(),
                to,
                to_dir: "~".into(),
            })
        });
        let Some(start) = start else {
            self.notify_hint("请先添加机器。", cx);
            return;
        };
        let engine = self.engine.clone();
        let dialog = cx.new(|cx| super::files::CopyDialog::new(engine, start, window, cx));
        self.show_modal(Modal::Copy(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    /// Files dropped from the Finder on a machine: copy them there.
    pub(super) fn copy_dropped(
        &mut self,
        machine_id: &str,
        paths: &[std::path::PathBuf],
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let Some(local) = self
            .snapshot
            .machines
            .iter()
            .find(|m| m.local)
            .map(|m| m.id.clone())
        else {
            self.notify_user(
                "请先将此电脑添加为 KStudio 机器（主机为 `local`），才能从中复制文件。",
                true,
                cx,
            );
            return;
        };
        let Some(dir) = paths
            .first()
            .and_then(|p| p.parent())
            .map(|p| p.display().to_string())
        else {
            return;
        };
        // Things from one folder at a time (the Finder drops them that way).
        let selected: Vec<String> = paths
            .iter()
            .filter(|p| p.parent().map(|d| d.display().to_string()) == Some(dir.clone()))
            .filter_map(|p| p.file_name().map(|n| n.to_string_lossy().to_string()))
            .collect();
        let start = super::files::CopyStart {
            from: local,
            from_dir: dir,
            selected,
            to: machine_id.to_string(),
            to_dir: "~".into(),
        };
        self.show_copy_files(None, Some(start), window, cx);
    }

    /// Offers what was just copied on this computer to the machines sharing
    /// the clipboard (not a password manager's copies). Whether something
    /// new was copied here since the last look, text or not.
    fn watch_clipboard(&mut self, cx: &mut Context<Self>) -> bool {
        if self.engine.is_demo() || !self.engine.settings().share_clipboard {
            return false;
        }
        // Wayland says what's on the clipboard only to the program with the
        // keyboard: with no KStudio window focused, GPUI reads an old copy.
        if cx.compositor_name() == "Wayland" && cx.active_window().is_none() {
            return false;
        }
        // Without a change counter (Linux), the text is compared; a password
        // manager's copies can't be told apart there (see pasteboard_state).
        let state = super::pasteboard_state();
        if let Some((count, private)) = state {
            if count == self.clipboard_seen.count {
                return false;
            }
            // A copy made here: a write from the machines is counted as soon
            // as it's made (see paste_copied_there).
            self.clipboard_seen.count = count;
            self.clipboard_seen.written = None;
            if private {
                return true;
            }
        }
        let Some(text) = cx.read_from_clipboard().and_then(|item| item.text()) else {
            return state.is_some();
        };
        // Copied again while reading: that copy is looked at next time.
        if let Some((count, _)) = state
            && super::pasteboard_state().map(|s| s.0) != Some(count)
        {
            return true;
        }
        let seen = &mut self.clipboard_seen;
        if text == seen.text {
            return false;
        }
        // What was written from the machines, set a moment later (Wayland).
        if seen.written.as_ref() == Some(&text) {
            seen.text = text;
            seen.written = None;
            return false;
        }
        crate::fleet::clipboard::local_changed(&text);
        seen.text = text;
        seen.written = None;
        true
    }

    /// Puts text copied on a machine on this computer's clipboard: not when
    /// a newer copy was made here (that one goes to the machines instead),
    /// nor when it's there already. Then notes what the clipboard really
    /// holds, which isn't always the text: Wayland ignores the write while no
    /// KStudio window has focus, and the old text still there isn't a new copy
    /// to offer the machines (#20).
    fn paste_copied_there(&mut self, text: String, cx: &mut Context<Self>) {
        if !self.engine.settings().share_clipboard || self.watch_clipboard(cx) {
            return;
        }
        let holds = |cx: &Context<Self>| cx.read_from_clipboard().and_then(|item| item.text());
        if holds(cx).as_ref() != Some(&text) {
            cx.write_to_clipboard(gpui::ClipboardItem::new_string(text.clone()));
        }
        self.clipboard_seen = ClipboardSeen {
            count: super::pasteboard_state().map(|s| s.0).unwrap_or(0),
            text: holds(cx).unwrap_or_default(),
            written: Some(text),
        };
    }

    /// Powers a cloud machine on or off.
    /// Sends a machine the Wake on LAN signal (from here and its network's machines).
    pub(super) fn wake_machine(&mut self, machine_id: &str, cx: &mut Context<Self>) {
        let (engine, id) = (self.engine.clone(), machine_id.to_string());
        let name = self
            .snapshot
            .machines
            .iter()
            .find(|m| m.id == machine_id)
            .map(|m| m.name.clone())
            .unwrap_or_else(|| id.clone());
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.wake(&id).await }
        });
        let task = cx.spawn(async move |this, cx| {
            let result = job.await.unwrap_or_else(|e| Err(e.to_string()));
            let _ = this.update(cx, |this, cx| match result {
                Ok(from) => this.notify_user(
                    format!("已从 {from} 唤醒 {name}，KStudio 稍后会重新检查。"),
                    false,
                    cx,
                ),
                Err(e) => this.notify_user(e, true, cx),
            });
        });
        self.track(task);
    }

    /// A machine's GPUs, for its page (none: no GPU card).
    pub(super) fn load_machine_gpus(&mut self, machine_id: &str, cx: &mut Context<Self>) {
        let Some(m) = self.snapshot.machines.iter().find(|m| m.id == machine_id) else {
            return;
        };
        if m.is_down() || m.host.is_empty() {
            return;
        }
        let (engine, id) = (self.engine.clone(), machine_id.to_string());
        let job = engine.runtime().spawn({
            let (engine, id) = (engine.clone(), id.clone());
            async move { engine.gpus(&id).await }
        });
        let task = cx.spawn(async move |this, cx| {
            if let Ok(Ok(gpus)) = job.await {
                let _ = this.update(cx, |this, cx| {
                    this.machine_gpus.insert(id, gpus);
                    cx.notify();
                });
            }
        });
        self.track(task);
    }

    /// Opens a machine's folder in the editor chosen in Settings (over ssh).
    /// Opens a machine's folder in an editor here (by id; "" for the one chosen in Settings).
    pub(super) fn open_in_editor(
        &mut self,
        machine_id: &str,
        path: &str,
        editor: &str,
        cx: &mut Context<Self>,
    ) {
        let (engine, machine, path, editor) = (
            self.engine.clone(),
            machine_id.to_string(),
            path.to_string(),
            editor.to_string(),
        );
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.open_in_editor(&machine, &path, &editor).await }
        });
        let task = cx.spawn(async move |this, cx| {
            let result = job.await.unwrap_or_else(|e| Err(e.to_string()));
            let _ = this.update(cx, |this, cx| match result {
                Ok(name) => this.notify_user(format!("正在使用 {name} 打开…"), false, cx),
                Err(e) => this.notify_user(e, true, cx),
            });
        });
        self.track(task);
    }

    /// Opens a machine's own remote desktop (RDP, VNC) in this computer's app for it.
    pub(super) fn open_remote_desktop(&mut self, machine_id: &str, cx: &mut Context<Self>) {
        let (engine, machine) = (self.engine.clone(), machine_id.to_string());
        let name = self
            .snapshot
            .machines
            .iter()
            .find(|m| m.id == machine)
            .map(|m| m.name.clone())
            .unwrap_or_else(|| machine.clone());
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.open_remote_desktop(&machine, None).await }
        });
        let task = cx.spawn(async move |this, cx| {
            let result = job.await.unwrap_or_else(|e| Err(e.to_string()));
            let _ = this.update(cx, |this, cx| match result {
                Ok(r) => this.notify_user(r.summary(&name), false, cx),
                Err(e) => this.notify_user(e, true, cx),
            });
        });
        self.track(task);
    }

    /// Connects to a machine again, or disconnects from it (its sessions go on there).
    pub(super) fn set_machine_connected(
        &mut self,
        machine_id: &str,
        connected: bool,
        cx: &mut Context<Self>,
    ) {
        if let Err(e) = self.engine.set_connected(machine_id, connected) {
            self.notify_user(e, true, cx);
        }
    }

    pub(super) fn cloud_power(&mut self, machine_id: &str, on: bool, cx: &mut Context<Self>) {
        match self.engine.cloud_power(machine_id, on) {
            Ok(op) => self.show_operation(op, cx),
            Err(e) => self.notify_user(e, true, cx),
        }
    }

    /// New schedule, on `machine` when given.
    pub(super) fn show_schedule_dialog(
        &mut self,
        machine: Option<String>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let engine = self.engine.clone();
        let dialog =
            cx.new(|cx| super::schedule_dialog::ScheduleDialog::new(engine, machine, window, cx));
        self.show_modal(Modal::Schedule(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    /// New VM, on `host` when given (else the best machine for it).
    pub(super) fn show_vm_dialog(
        &mut self,
        host: Option<String>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let engine = self.engine.clone();
        let dialog = cx.new(|cx| super::vm_dialog::VmDialog::new(engine, host, window, cx));
        self.show_modal(Modal::Vm(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    /// New cloud machine (a DigitalOcean droplet or Alibaba Cloud ECS instance).
    pub(super) fn show_cloud_dialog(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let engine = self.engine.clone();
        let dialog = cx.new(|cx| super::cloud_dialog::CloudDialog::new(engine, window, cx));
        self.show_modal(Modal::Cloud(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    /// Asks for a new virtual monitor's name and size.
    pub(super) fn show_add_display(
        &mut self,
        machine: String,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let engine = self.engine.clone();
        let dialog = cx.new(|cx| AddDisplayDialog::new(engine, machine, window, cx));
        self.show_modal(Modal::AddDisplay(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    /// Shows one of a machine's displays (None: its default one) on the desktop page.
    pub(super) fn show_display(
        &mut self,
        machine: String,
        display: Option<String>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.pin_desktop(&machine, cx);
        // Not open yet: open on that display from the start.
        if !self.desktops.contains_key(&machine) {
            let (engine, id, shown) = (self.engine.clone(), machine.clone(), display.clone());
            let view =
                cx.new(|cx| super::desktop::DesktopView::showing(engine, id, shown, window, cx));
            self.desktops.insert(machine.clone(), view);
        }
        self.navigate(Route::Desktop(machine.clone()), window, cx);
        if let Some(view) = self.desktops.get(&machine).cloned() {
            view.update(cx, |v, cx| v.set_display(display, window, cx));
        }
        cx.notify();
    }

    /// Sets a monitor's size or scale, through its desktop view when one is
    /// open (it follows the new size).
    pub(super) fn set_display(
        &mut self,
        machine: String,
        display: String,
        size: Option<(u32, u32)>,
        scale: Option<f64>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if let Some(view) = self.desktops.get(&machine).cloned() {
            view.update(cx, |v, cx| {
                v.change_display(display, size, scale, window, cx)
            });
            return;
        }
        let engine = self.engine.clone();
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.set_display(&machine, &display, size, scale).await }
        });
        let task = cx.spawn_in(window, async move |this, cx| {
            if let Ok(Err(e)) = job.await {
                let _ = this.update(cx, |this, cx| this.notify_user(e, true, cx));
            }
        });
        self.track(task);
    }

    /// Removes a virtual monitor; the desktop goes back to the default display.
    pub(super) fn remove_display(
        &mut self,
        machine: String,
        display: String,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let (machine_for_dialog, display_for_dialog) = (machine.clone(), display.clone());
        if let Some(view) = self.desktops.get(&machine).cloned() {
            view.update(cx, |v, cx| v.set_display(None, window, cx));
        }
        let engine = self.engine.clone();
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.remove_display(&machine, &display).await }
        });
        let task = cx.spawn_in(window, async move |this, cx| match job.await {
            // The machine asks for the password (sudo, on Linux).
            Ok(Err(crate::fleet::desktop::AddDisplayError::NeedsPassword(why))) => {
                let _ = this.update_in(cx, |this, window, cx| {
                    let engine = this.engine.clone();
                    let dialog = cx.new(|cx| {
                        MonitorPasswordDialog::new(
                            engine,
                            machine_for_dialog,
                            display_for_dialog,
                            Some(why),
                            window,
                            cx,
                        )
                    });
                    this.show_modal(Modal::MonitorPassword(dialog.clone()), window, cx);
                    this._subscriptions.push(cx.subscribe_in(
                        &dialog,
                        window,
                        Self::on_dialog_event,
                    ));
                });
            }
            Ok(Err(e)) => {
                let _ = this.update(cx, |this, cx| this.notify_user(e.to_string(), true, cx));
            }
            _ => {}
        });
        self.track(task);
    }

    /// A diagnostic's button (`DiagnosticAction::kind`).
    pub(super) fn run_diagnostic_action(
        &mut self,
        kind: &str,
        machine: &str,
        runner: Option<&str>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        match (kind, runner) {
            ("runner_update", Some(r)) => self.runner_action(r, RunnerAction::Update, cx),
            ("runner_start", Some(r)) => self.runner_action(r, RunnerAction::Start, cx),
            ("runner_restart", Some(r)) => self.runner_action(r, RunnerAction::Restart, cx),
            ("runner_logs", Some(r)) => self.runner_action(r, RunnerAction::Logs, cx),
            ("runner_install", _) => self.show_install_dialog(machine, window, cx),
            ("machine_restart", _) => self.show_os_power(
                machine.to_string(),
                crate::ops::OsPower::Restart,
                window,
                cx,
            ),
            ("open_services", _) => self.navigate(Route::Services(machine.to_string()), window, cx),
            ("open_processes", _) => {
                self.navigate(Route::Services(machine.to_string()), window, cx);
                if let Some(view) = self.service_pages.get(machine).cloned() {
                    view.update(cx, |v, cx| v.show_tab("processes", window, cx));
                }
            }
            ("open_files", _) => self.show_copy_files(Some(machine.to_string()), None, window, cx),
            ("open_settings", _) => {
                self.open_settings_tab(super::settings::SettingsTab::GitHub, window, cx)
            }
            _ => {}
        }
    }

    /// Asks before a machine shuts down or restarts.
    pub(super) fn show_os_power(
        &mut self,
        machine: String,
        action: crate::ops::OsPower,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let engine = self.engine.clone();
        let dialog = cx.new(|cx| PowerDialog::new(engine, machine, action, window, cx));
        self.show_modal(Modal::Power(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    /// Asks for a machine's or a session's new name.
    pub(super) fn show_rename(
        &mut self,
        target: RenameTarget,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let s = &self.snapshot;
        let machine_name = |id: &str| {
            s.machines
                .iter()
                .find(|m| m.id == id)
                .map(|m| m.name.clone())
                .unwrap_or_else(|| id.to_string())
        };
        let (current, machine) = match &target {
            RenameTarget::Machine(id) => (machine_name(id), machine_name(id)),
            RenameTarget::Session(id) => match s.sessions.iter().find(|x| &x.id == id) {
                Some(x) => (x.title.clone(), machine_name(&x.machine_id)),
                None => return,
            },
            RenameTarget::Display(machine, display) => {
                let name = s
                    .machines
                    .iter()
                    .find(|m| &m.id == machine)
                    .and_then(|m| m.displays.iter().find(|d| &d.id == display))
                    .map(|d| d.name.clone());
                match name {
                    Some(n) => (n, machine_name(machine)),
                    None => return,
                }
            }
        };
        let engine = self.engine.clone();
        let dialog = cx.new(|cx| RenameDialog::new(engine, target, current, machine, window, cx));
        self.show_modal(Modal::Rename(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    pub(super) fn show_add_machine(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        let engine = self.engine.clone();
        let dialog = cx.new(|cx| AddMachineDialog::new(engine, window, cx));
        self.show_modal(Modal::AddMachine(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    pub(super) fn confirm_remove_runner(
        &mut self,
        runner: &Runner,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let on_machine = runner.local.is_some();
        let detail = match (&runner.machine_id, on_machine) {
            (Some(_), true) => format!(
                "{} 将被停止，其服务会被卸载，并从 GitHub 注销及从 config.toml 移除。",
                runner.name
            ),
            _ => format!("{} 将从 GitHub 注销。", runner.name),
        };
        let runner_id = runner.id.clone();
        let dialog = cx.new(|cx| {
            ConfirmDialog::new(
                format!("移除 {}？", runner.name),
                detail,
                "移除 Runner",
                on_machine.then_some("同时删除 Runner 文件夹"),
                move |delete_files, engine| {
                    engine
                        .runner_action(&runner_id, RunnerAction::Remove { delete_files })
                        .map(Some)
                },
                self.engine.clone(),
                window,
                cx,
            )
        });
        self.show_modal(Modal::Confirm(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    pub(super) fn confirm_remove_machine(
        &mut self,
        machine: &Machine,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let machine_id = machine.id.clone();
        // A VM KStudio made goes with its container and disk.
        if let Some(vm) = &machine.vm {
            let host = machine
                .parent
                .as_ref()
                .map(|p| p.name.clone())
                .unwrap_or_else(|| vm.host.clone());
            let detail = format!(
                "其容器 {} 和 {host} 上的磁盘将被删除，并从 KStudio 移除。请先复制需要保留的内容。",
                vm.container
            );
            let dialog = cx.new(|cx| {
                ConfirmDialog::new(
                    format!("销毁 {}？", machine.name),
                    detail,
                    "销毁",
                    None,
                    move |_, engine| engine.vm_destroy(&machine_id).map(Some),
                    self.engine.clone(),
                    window,
                    cx,
                )
            });
            self.show_modal(Modal::Confirm(dialog.clone()), window, cx);
            self._subscriptions
                .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
            return;
        }
        // A cloud machine goes with its droplet.
        if let Some(c) = &machine.cloud {
            let detail = format!(
                "其 Droplet 及其中所有内容将被删除，并从 KStudio 移除。请先推送工作成果。目前费用约为 ${:.2}。",
                c.cost_so_far
            );
            let dialog = cx.new(|cx| {
                ConfirmDialog::new(
                    format!("销毁 {}？", machine.name),
                    detail,
                    "销毁",
                    None,
                    move |_, engine| engine.cloud_destroy(&machine_id).map(Some),
                    self.engine.clone(),
                    window,
                    cx,
                )
            });
            self.show_modal(Modal::Confirm(dialog.clone()), window, cx);
            self._subscriptions
                .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
            return;
        }
        // A paired machine's agent forgets this app (see Engine::remove_machine).
        let detail = if crate::fleet::direct::paired(&machine.id).is_some() {
            "将从 config.toml 移除，并停止接受此应用的直接连接。其 Runner 仍保持注册。"
        } else {
            "将从 config.toml 移除，不会更改机器本身，其 Runner 仍保持注册。"
        };
        let dialog = cx.new(|cx| {
            ConfirmDialog::new(
                format!("从 KStudio 移除 {}？", machine.name),
                detail.into(),
                "移除机器",
                None,
                move |_, engine| engine.remove_machine(&machine_id).map(|_| None),
                self.engine.clone(),
                window,
                cx,
            )
        });
        self.show_modal(Modal::Confirm(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    pub(super) fn show_new_workspace(
        &mut self,
        machine: Option<String>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let engine = self.engine.clone();
        let dialog = cx.new(|cx| NewWorkspaceDialog::new(engine, machine, window, cx));
        self.show_modal(Modal::NewWorkspace(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    /// Creates a workspace in the background; opens it when ready.
    fn create_workspace(
        &mut self,
        req: CreateWorkspace,
        iso: WorkspaceIsolation,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        // Its setup shows up on the Activity page as the newest operation.
        self.activity_filter = ActivityFilter::All;
        self.activity_selected = None;
        self.show(Route::Activity, cx);
        let engine = self.engine.clone();
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.create_workspace_with(req, iso).await }
        });
        let task = cx.spawn_in(window, async move |this, cx| {
            let result = job.await.unwrap_or_else(|e| Err(e.to_string()));
            let _ = this.update_in(cx, |this, window, cx| match result {
                Ok(ws) => this.navigate(Route::Workspace(ws.id), window, cx),
                Err(e) => this.notify_user(e, true, cx),
            });
        });
        self.track(task);
    }

    /// Sets up a workspace (its clone shows on the Activity page), then starts
    /// the session in its folder and opens it.
    fn start_in_workspace(
        &mut self,
        req: CreateWorkspace,
        session: StartSession,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.activity_filter = ActivityFilter::All;
        self.activity_selected = None;
        self.show(Route::Activity, cx);
        let machine = self
            .snapshot
            .machines
            .iter()
            .find(|m| m.id == session.machine_id)
            .map(|m| m.name.clone())
            .unwrap_or_default();
        self.notify_user(
            format!("正在 {machine} 上设置工作区，就绪后会启动会话。"),
            false,
            cx,
        );
        let engine = self.engine.clone();
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move {
                engine
                    .create_workspace_with(req, WorkspaceIsolation::default())
                    .await
            }
        });
        let task = cx.spawn_in(window, async move |this, cx| {
            let result = job.await.unwrap_or_else(|e| Err(e.to_string()));
            let _ = this.update_in(cx, |this, window, cx| match result {
                Ok(ws) => this.start_session(
                    StartSession {
                        cwd: ws.path,
                        ..session
                    },
                    window,
                    cx,
                ),
                Err(e) => this.notify_user(format!("无法设置工作区：{e}"), true, cx),
            });
        });
        self.track(task);
    }

    /// Makes a VM, then (a workspace in it and) the session there, once it's ready.
    fn start_in_new_vm(
        &mut self,
        vm: crate::ops::vm::VmCreate,
        workspace: Option<CreateWorkspace>,
        session: StartSession,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let (name, host) = (vm.name.clone(), vm.host.clone().unwrap_or_default());
        let op = match self.engine.vm_create(vm) {
            Ok(op) => op,
            Err(e) => return self.notify_user(e, true, cx),
        };
        self.show_operation(op, cx);
        let host = self
            .snapshot
            .machines
            .iter()
            .find(|m| m.id == host)
            .map(|m| m.name.clone())
            .unwrap_or(host);
        self.notify_user(
            format!("正在 {host} 上创建 {name}，就绪后会启动会话。"),
            false,
            cx,
        );
        let task = cx.spawn_in(window, async move |this, cx| {
            // Until the operation is done, one way or the other.
            let status = loop {
                cx.background_executor().timer(Duration::from_secs(2)).await;
                let Ok(s) = this.update(cx, |this, _| {
                    this.engine
                        .current()
                        .operations
                        .iter()
                        .find(|o| o.id == op)
                        .map(|o| (o.status.clone(), o.error.clone()))
                }) else {
                    return;
                };
                match s {
                    Some((st, _)) if st == "running" => continue,
                    Some((st, e)) => break (st, e),
                    None => break ("failed".to_string(), Some("找不到该操作。".into())),
                }
            };
            let _ = this.update_in(cx, |this, window, cx| match status {
                (st, _) if st == "succeeded" => match workspace {
                    Some(ws) => this.start_in_workspace(ws, session, window, cx),
                    None => this.start_session(session, window, cx),
                },
                (_, e) => this.notify_user(
                    format!("无法创建 {name}：{}", e.unwrap_or_default()),
                    true,
                    cx,
                ),
            });
        });
        self.track(task);
    }

    pub(super) fn confirm_destroy_workspace(
        &mut self,
        id: &str,
        name: &str,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let wid = id.to_string();
        // Sessions working in its folder end with it.
        let sessions: Vec<String> = match self.snapshot.workspaces.iter().find(|w| w.id == id) {
            Some(w) => self
                .snapshot
                .sessions
                .iter()
                .filter(|s| {
                    s.machine_id == w.machine_id
                        && (s.cwd == w.path || s.cwd.starts_with(&format!("{}/", w.path)))
                })
                .map(|s| s.id.clone())
                .collect(),
            None => Vec::new(),
        };
        let mut text = match sessions.len() {
            0 => "它启动的后台命令会停止，其文件夹会从机器上删除。".to_string(),
            1 => "其中运行的会话会结束，后台命令会停止，其文件夹会从机器上删除。".to_string(),
            n => format!("其中运行的 {n} 个会话会结束，后台命令会停止，其文件夹会从机器上删除。"),
        };
        // A worktree: its branch, and the commits on it, stay in the checkout.
        if let Some(w) = self
            .snapshot
            .workspaces
            .iter()
            .find(|w| w.id == id && w.worktree_of.is_some())
        {
            let branch = w
                .branch
                .clone()
                .or_else(|| w.git.as_ref().map(|g| g.branch.clone()))
                .unwrap_or_else(|| "其分支".into());
            text.push_str(&format!(
                "这是一个工作树：其分支（{branch}）及提交保留在 {} 中。",
                w.worktree_of.clone().unwrap_or_default()
            ));
        }
        let dialog = cx.new(|cx| {
            ConfirmDialog::new(
                format!("删除 {name}？"),
                text,
                "删除工作区",
                Some("保留机器上的文件"),
                move |keep_files, engine| {
                    let engine = engine.clone();
                    let (wid, sessions) = (wid.clone(), sessions.clone());
                    // Runs as an operation; progress and errors show in Activity.
                    engine.runtime().clone().spawn(async move {
                        for s in &sessions {
                            let _ = engine
                                .control_session(s, crate::fleet::sessions::Control::Stop)
                                .await;
                        }
                        if let Err(e) = engine.destroy_workspace(&wid, keep_files).await {
                            tracing::warn!("删除 {wid}：{e}");
                        }
                    });
                    Ok(None)
                },
                self.engine.clone(),
                window,
                cx,
            )
        });
        self.show_modal(Modal::Confirm(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    /// Asks before cancelling a job's workflow run (GitHub cancels whole runs).
    pub(super) fn confirm_cancel_run(
        &mut self,
        job_id: u64,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let s = &self.snapshot;
        let Some(job) = s
            .jobs
            .queued
            .iter()
            .chain(s.jobs.running.iter())
            .find(|j| j.id == job_id)
            .cloned()
        else {
            return;
        };
        let dialog = cx.new(|cx| {
            ConfirmDialog::new(
                format!("取消此次 {} 运行？", job.workflow),
                format!(
                    "其中所有未完成的任务都会停止，不只是“{}”。你可以在 GitHub 上重新运行。",
                    job.name
                ),
                "取消运行",
                None,
                move |_, engine| engine.cancel_run(job_id).map(Some),
                self.engine.clone(),
                window,
                cx,
            )
        });
        self.show_modal(Modal::Confirm(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    pub(super) fn runner_action(
        &mut self,
        runner_id: &str,
        action: RunnerAction,
        cx: &mut Context<Self>,
    ) {
        match self.engine.runner_action(runner_id, action) {
            Ok(op) => self.show_operation(op, cx),
            Err(e) => self.notify_user(e, true, cx),
        }
    }

    pub(super) fn show_modal(&mut self, modal: Modal, window: &mut Window, cx: &mut Context<Self>) {
        let focus = match &modal {
            Modal::AddMachine(d) => d.read(cx).first_focus(cx),
            Modal::Install(d) => d.read(cx).first_focus(cx),
            Modal::Confirm(d) => d.focus_handle(cx),
            Modal::NewWorkspace(d) => d.read(cx).first_focus(cx),
            Modal::NewSession(d) => d.read(cx).first_focus(cx),
            Modal::Copy(d) => d.read(cx).first_focus(cx),
            Modal::Cloud(d) => d.read(cx).first_focus(cx),
            Modal::Vm(d) => d.read(cx).first_focus(cx),
            Modal::Schedule(d) => d.read(cx).first_focus(cx),
            Modal::NewBox(d) => d.read(cx).first_focus(cx),
            Modal::Move(d) => d.read(cx).first_focus(cx),
            Modal::Rename(d) => d.read(cx).first_focus(cx),
            Modal::AddDisplay(d) => d.read(cx).first_focus(cx),
            Modal::MonitorPassword(d) => d.read(cx).first_focus(cx),
            Modal::Power(d) => d.read(cx).first_focus(cx),
            Modal::Licenses(d) => d.focus_handle(cx),
        };
        window.focus(&focus);
        self.modal = Some(modal);
        cx.notify();
    }

    /// One entry point for the Licenses dialog, used by the About action and by
    /// the `licenses` screenshot deep link so both stack the same modal.
    pub(super) fn show_licenses_dialog(
        &mut self,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let dialog = cx.new(|cx| super::about::LicensesDialog::new(cx));
        self.show_modal(Modal::Licenses(dialog.clone()), window, cx);
        self._subscriptions
            .push(cx.subscribe_in(&dialog, window, Self::on_dialog_event));
    }

    pub(super) fn on_dialog_event<D>(
        &mut self,
        _: &Entity<D>,
        event: &DialogEvent,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.modal = None;
        match event {
            DialogEvent::Dismissed => {}
            DialogEvent::OperationStarted(op) => self.show_operation(*op, cx),
            DialogEvent::MachineAdded(id) => self.navigate(Route::Machine(id.clone()), window, cx),
            DialogEvent::OpenSettings => {
                self.open_settings_tab(super::settings::SettingsTab::GitHub, window, cx)
            }
            DialogEvent::OpenCloudSettings => {
                self.open_settings_tab(super::settings::SettingsTab::Cloud, window, cx)
            }
            DialogEvent::NewCloudMachine => self.show_cloud_dialog(window, cx),
            DialogEvent::NewVm => self.show_vm_dialog(None, window, cx),
            DialogEvent::ScheduleSaved => {
                self.notify_user("已加入定时任务".to_string(), false, cx);
                self.navigate(Route::Schedules, window, cx);
            }
            DialogEvent::BoxStarted(op) => {
                self.show_operation(*op, cx);
                self.navigate(Route::Boxes, window, cx);
            }
            DialogEvent::Handoff {
                session,
                agent,
                machine,
                keep,
            } => {
                if let Some(a) = crate::fleet::sessions::agent(agent) {
                    self.handoff_session(session, a.id, machine.clone(), *keep, window, cx);
                }
            }
            DialogEvent::CreateWorkspace(req, iso) => {
                self.create_workspace(req.clone(), iso.clone(), window, cx)
            }
            DialogEvent::StartInWorkspace(req, session) => {
                self.start_in_workspace(req.clone(), session.clone(), window, cx)
            }
            DialogEvent::StartInNewVm(vm, workspace, session) => {
                self.start_in_new_vm(vm.clone(), workspace.clone(), session.clone(), window, cx)
            }
            DialogEvent::DisplayAdded(machine, display) => {
                self.show_display(machine.clone(), Some(display.clone()), window, cx)
            }
            DialogEvent::StartSession(req) => {
                self.start_session(req.clone(), window, cx);
                cx.notify();
                return;
            }
        }
        window.focus(&self.focus);
        cx.notify();
    }

    pub(super) fn filter_query(&self, cx: &App) -> String {
        self.filter.read(cx).text().trim().to_lowercase()
    }

    fn first_filter_match(&self, cx: &App) -> Option<Route> {
        let q = self.filter_query(cx);
        if q.is_empty() {
            return None;
        }
        let s = &self.snapshot;
        s.machines
            .iter()
            .find(|m| m.name.to_lowercase().contains(&q))
            .map(|m| Route::Machine(m.id.clone()))
            .or_else(|| {
                s.runners
                    .iter()
                    .find(|r| r.name.to_lowercase().contains(&q))
                    .map(|r| Route::Runner(r.id.clone()))
            })
    }

    pub(super) fn selected_operation_id_in(&self, s: &Snapshot) -> Option<u64> {
        match self.selected_activity(s) {
            Some(ActivityItem::Op(id)) => Some(id),
            _ => None,
        }
    }

    // -----------------------------------------------------------------------
    // Action handlers

    fn check_now(&mut self, _: &CheckNow, _: &mut Window, _: &mut Context<Self>) {
        self.engine.trigger_check(None);
    }

    fn sync_github(&mut self, _: &SyncGitHub, _: &mut Window, _: &mut Context<Self>) {
        self.engine.trigger_sync();
    }

    fn show_overview(&mut self, _: &ShowOverview, window: &mut Window, cx: &mut Context<Self>) {
        self.navigate(Route::Overview, window, cx);
    }

    fn show_jobs(&mut self, _: &ShowJobs, window: &mut Window, cx: &mut Context<Self>) {
        self.navigate(Route::Jobs, window, cx);
    }

    /// The machines in the sidebar's order (⌘1 is the first).
    /// Favorites first, then machines with runners, then the rest; a machine
    /// that runs on another one comes right after it.
    pub(super) fn machine_order<'a>(s: &'a Snapshot, favorites: &[String]) -> Vec<&'a Machine> {
        let mut sorted: Vec<&Machine> = s.machines.iter().collect();
        sorted.sort_by_key(|m| (!favorites.contains(&m.id), m.kind != "runner"));
        let host = |m: &Machine| Self::host_in_sidebar(s, m);
        let mut out: Vec<&Machine> = Vec::new();
        fn place<'a>(
            m: &'a Machine,
            sorted: &[&'a Machine],
            host: &dyn Fn(&Machine) -> Option<String>,
            out: &mut Vec<&'a Machine>,
        ) {
            if out.iter().any(|x| x.id == m.id) {
                return;
            }
            out.push(m);
            for c in sorted
                .iter()
                .filter(|c| host(c).as_deref() == Some(m.id.as_str()))
            {
                place(c, sorted, host, out);
            }
        }
        for m in sorted.iter().filter(|m| host(m).is_none()) {
            place(m, &sorted, &host, &mut out);
        }
        // Anything left (machines on each other, which can't be): at the end.
        for m in &sorted {
            if !out.iter().any(|x| x.id == m.id) {
                out.push(m);
            }
        }
        out
    }

    /// The machine it sits under in the sidebar: the one it runs on, when that's in KStudio.
    pub(super) fn host_in_sidebar(s: &Snapshot, m: &Machine) -> Option<String> {
        m.parent
            .as_ref()
            .filter(|p| {
                p.inside()
                    && p.machine_id != m.id
                    && s.machines.iter().any(|x| x.id == p.machine_id)
            })
            .map(|p| p.machine_id.clone())
    }

    /// The sidebar width a row's text can use, less its indent.
    pub(super) fn row_width(&self) -> f32 {
        self.sidebar_width - self.sidebar_indent.get()
    }

    pub(super) fn is_favorite(cx: &App, machine_id: &str) -> bool {
        cx.global::<super::theme::Appearance>()
            .favorite_machines
            .iter()
            .any(|f| f == machine_id)
    }

    /// Stars or unstars a machine.
    pub(super) fn set_favorite_machine(
        &mut self,
        machine_id: &str,
        favorite: bool,
        cx: &mut Context<Self>,
    ) {
        super::theme::remember(cx, |a| {
            a.favorite_machines.retain(|f| f != machine_id);
            if favorite {
                a.favorite_machines.push(machine_id.to_string());
            }
        });
        cx.notify();
    }

    /// ⌘1…⌘9: the n-th machine in the sidebar (1-based).
    fn go_to_machine(&mut self, n: usize, window: &mut Window, cx: &mut Context<Self>) {
        let favorites = cx
            .global::<super::theme::Appearance>()
            .favorite_machines
            .clone();
        if let Some(id) = Self::machine_order(&self.snapshot, &favorites)
            .get(n - 1)
            .map(|m| m.id.clone())
        {
            self.navigate(Route::Machine(id), window, cx);
        }
    }

    /// ⌘ or ⌃ went down or up: shortcuts show while one is held.
    fn modifiers_changed(
        &mut self,
        e: &gpui::ModifiersChangedEvent,
        _: &mut Window,
        cx: &mut Context<Self>,
    ) {
        // ⌘ (the machines and most shortcuts) or ⌃ (the pages).
        let held = e.modifiers.platform || e.modifiers.control;
        if !held {
            self.keys_soon = None;
            if self.show_keys {
                self.show_keys = false;
                cx.notify();
            }
        } else if !self.show_keys && self.keys_soon.is_none() {
            self.keys_soon = Some(cx.spawn(async move |this, cx| {
                cx.background_executor()
                    .timer(Duration::from_millis(350))
                    .await;
                let _ = this.update(cx, |this, cx| {
                    this.keys_soon = None;
                    this.show_keys = true;
                    cx.notify();
                });
            }));
        }
    }

    fn open_settings(&mut self, _: &OpenSettings, window: &mut Window, cx: &mut Context<Self>) {
        self.navigate(Route::Settings, window, cx);
    }

    /// About, where the answer shows, and a look at GitHub now.
    fn check_for_updates(
        &mut self,
        _: &CheckForUpdates,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        self.navigate(Route::About, window, cx);
        super::updates::check_now(self.engine.clone(), cx);
    }

    fn show_shortcuts(&mut self, _: &ShowShortcuts, window: &mut Window, cx: &mut Context<Self>) {
        self.open_settings_tab(super::settings::SettingsTab::Keyboard, window, cx);
    }

    fn focus_filter(&mut self, _: &FocusFilter, window: &mut Window, cx: &mut Context<Self>) {
        if self.active_container == RailContainer::Runtime {
            self.focus_runtime_search(window, cx);
            return;
        }
        // Not from under an open dialog.
        if self.modal.is_none() {
            window.focus(&self.filter.focus_handle(cx));
        }
    }

    pub(super) fn go_back(&mut self, _: &GoBack, window: &mut Window, cx: &mut Context<Self>) {
        let previous = if let Route::RuntimeDetail(detail) = &self.route {
            let parent = self.runtime.detail_origin.unwrap_or_else(|| detail.parent());
            if let Some(index) = self.back.iter().rposition(|r| *r == Route::Runtime(parent)) {
                self.back.truncate(index);
            }
            Some(Route::Runtime(parent))
        } else { self.back.pop() };
        if let Some(prev) = previous {
            self.prepare_runtime_navigation(&prev, cx);
            let current = std::mem::replace(&mut self.route, prev);
            self.forward.push(current);
            self.on_route_changed(window, cx);
        }
    }

    fn go_forward(&mut self, _: &GoForward, window: &mut Window, cx: &mut Context<Self>) {
        if let Some(next) = self.forward.pop() {
            self.prepare_runtime_navigation(&next, cx);
            let current = std::mem::replace(&mut self.route, next);
            self.back.push(current);
            self.on_route_changed(window, cx);
        }
    }

    fn toggle_activity(&mut self, _: &ToggleActivity, window: &mut Window, cx: &mut Context<Self>) {
        if self.route == Route::Activity {
            self.go_back(&GoBack, window, cx);
        } else {
            self.show(Route::Activity, cx);
        }
    }

    fn add_machine(&mut self, _: &AddMachine, window: &mut Window, cx: &mut Context<Self>) {
        self.show_add_machine(window, cx);
    }

    /// ⌘T: a new session on the machine being looked at, if any.
    fn new_session(&mut self, _: &NewSession, window: &mut Window, cx: &mut Context<Self>) {
        let machine = match &self.route {
            Route::Machine(id) => Some(id.clone()),
            Route::Session(id) => id.split('/').next().map(str::to_string),
            _ => None,
        };
        self.show_new_session(machine, window, cx);
    }

    fn dismiss(&mut self, _: &Dismiss, window: &mut Window, cx: &mut Context<Self>) {
        if self.context_menu.take().is_some() { window.focus(&self.focus); cx.notify(); return; }
        if self.palette.is_some() { self.close_palette(window, cx); return; }
        if self.modal.take().is_some() { window.focus(&self.focus); cx.notify(); return; }
        if self.runtime.dialog != super::runtime::RuntimeDialog::None {
            self.close_runtime_dialog(window, cx);
            return;
        }
        if self.settings_popup_open { self.close_settings(cx); return; }
        if !self.notices.is_empty() { self.notices.remove(0); cx.notify(); return; }
        if self.runtime.search_expanded && self.active_container == RailContainer::Runtime {
            self.runtime.search_expanded = false;
            self.runtime.query.clear();
            self.runtime_filter.update(cx, |f, cx| f.set_text("", cx));
            cx.notify();
            return;
        }
        if matches!(self.route, Route::RuntimeDetail(_)) {
            self.go_back(&GoBack, window, cx);
            return;
        }
        cx.notify();
    }

    // -----------------------------------------------------------------------
    // Sidebar

    fn render_sidebar(&mut self, _window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        if self.active_container == RailContainer::Workflow {
            return self.render_workflow_sidebar(cx);
        }
        if self.active_container == RailContainer::Browser {
            return self.render_browser_sidebar(cx);
        }
        if self.active_container == RailContainer::Runtime {
            return self.render_runtime_sidebar(cx);
        }
        let theme = cx.theme();
        let s = self.snapshot.clone();
        let q = self.filter_query(cx);
        let matches_runner = |r: &Runner| q.is_empty() || r.name.to_lowercase().contains(&q);
        let selected_machine = match &self.route {
            Route::Machine(id) => Some(id.clone()),
            _ => None,
        };
        let selected_runner = match &self.route {
            Route::Runner(id) => Some(id.clone()),
            _ => None,
        };
        let selected_session = match &self.route {
            Route::Session(id) => Some(id.clone()),
            _ => None,
        };
        let running_ops = s
            .operations
            .iter()
            .filter(|o| o.status == "running")
            .count();

        let mut rows: Vec<AnyElement> = Vec::new();
        // Machines with runners first, then the rest; all under one heading.
        let favorites = cx
            .global::<super::theme::Appearance>()
            .favorite_machines
            .clone();
        let runner_machines: Vec<&Machine> = Self::machine_order(&s, &favorites);
        let unassigned: Vec<&Runner> = s
            .runners
            .iter()
            .filter(|r| r.machine_id.is_none() && matches_runner(r))
            .collect();

        rows.push(
            self.section_header(
                "机器",
                Some(runner_machines.len()),
                Some(SectionAdd::Machine),
                cx,
            )
            .into_any_element(),
        );
        let pinned_desktops = cx.global::<super::theme::Appearance>().desktops.clone();
        let forwards = self.engine.forwards();
        // The tree: where each machine sits (not while searching, which lists them flat).
        let tree = if q.is_empty() {
            sidebar_tree(&s, &runner_machines)
        } else {
            HashMap::new()
        };
        for (n, m) in runner_machines.iter().enumerate() {
            let pos = tree.get(&m.id).cloned().unwrap_or_default();
            // Under a machine that's closed: hidden with the rest of its rows.
            if pos.ancestors.iter().any(|a| self.collapsed.contains(a)) {
                continue;
            }
            // While ⌘ is held: the shortcut that goes to it.
            let hint = if self.show_keys {
                super::shortcuts::machine_keys(cx, n + 1).map(|k| super::shortcuts::label(&k))
            } else {
                None
            };
            let runners: Vec<&Runner> = m
                .runner_ids
                .iter()
                .filter_map(|id| s.runners.iter().find(|r| &r.id == id))
                .collect();
            let machine_match = q.is_empty() || m.name.to_lowercase().contains(&q);
            let visible: Vec<&Runner> = runners
                .iter()
                .copied()
                .filter(|r| machine_match || matches_runner(r))
                .collect();
            let sessions: Vec<&crate::fleet::sessions::SessionInfo> = s
                .sessions
                .iter()
                // A box's agent shows under Boxes.
                .filter(|x| {
                    x.machine_id == m.id
                        && x.box_id.is_none()
                        && (machine_match
                            || x.title.to_lowercase().contains(&q)
                            || x.agent_name.to_lowercase().contains(&q))
                })
                .collect();
            if !machine_match && visible.is_empty() && sessions.is_empty() {
                continue;
            }
            let open = !self.collapsed.contains(&m.id) || !q.is_empty();
            // Collapsed: the machine carries its sessions' unread dot.
            let alert = (!open)
                .then(|| {
                    sessions
                        .iter()
                        .find_map(|x| x.attention.clone().map(|k| (k, x.exit_code)))
                })
                .flatten();
            let has_desktop = pinned_desktops.contains(&m.id);
            let has_forwards = forwards.iter().any(|f| f.machine_id == m.id);
            // A machine on another one is a row like the rest under it; its line starts under its icon.
            let indent = if pos.depth > 0 {
                child_indent(pos.depth - 1)
            } else {
                0.
            };
            self.sidebar_indent.set(indent);
            let has_rows = pos.has_kids
                || !sessions.is_empty()
                || has_desktop
                || has_forwards
                || self.logs.contains_key(&m.id)
                || self.service_pages.contains_key(&m.id);
            let machine_row = if pos.depth > 0 {
                self.nested_machine_row(
                    &theme,
                    m,
                    open,
                    has_rows || !runners.is_empty(),
                    alert,
                    selected_machine.as_deref() == Some(&m.id),
                    hint,
                    cx,
                )
                .into_any_element()
            } else {
                self.machine_row(
                    &theme,
                    m,
                    open,
                    has_rows,
                    alert,
                    selected_machine.as_deref() == Some(&m.id),
                    hint,
                    cx,
                )
                .into_any_element()
            };
            let machine_row = tree_row(
                &theme,
                machine_row,
                indent,
                &pos.rails,
                (pos.depth > 0).then(|| (pos.depth - 1, pos.last)),
                CHILD_H,
            );
            let at = rows.len();
            rows.push(machine_row);
            // Its own rows: the lines of what's above go on past them.
            let first_child_row = rows.len();
            self.sidebar_indent.set(child_indent(pos.depth));
            if open {
                // Agent sessions first: they're what you come back to.
                for x in sessions {
                    rows.push(
                        self.session_row(&theme, x, selected_session.as_deref() == Some(&x.id), cx)
                            .into_any_element(),
                    );
                }
                // Which of its displays the desktop page shows, when it's on screen.
                let showing = (self.route == Route::Desktop(m.id.clone()))
                    .then(|| {
                        self.desktops
                            .get(&m.id)
                            .map(|v| v.read(cx).display().map(str::to_string))
                    })
                    .flatten();
                let on_virtual = showing.as_ref().is_some_and(|d| {
                    d.as_ref()
                        .is_some_and(|d| m.displays.iter().any(|x| &x.id == d && x.is_virtual))
                });
                // The open desktop: its main screen, then the virtual monitors
                // (closed together).
                if has_desktop {
                    rows.push(
                        self.desktop_row(&theme, m, showing.is_some() && !on_virtual, cx)
                            .into_any_element(),
                    );
                    for d in m.displays.iter().filter(|d| d.is_virtual) {
                        let selected = showing
                            .as_ref()
                            .is_some_and(|s| s.as_deref() == Some(d.id.as_str()));
                        rows.push(
                            self.monitor_row(&theme, m, d, selected, cx)
                                .into_any_element(),
                        );
                    }
                }
                if self.logs.contains_key(&m.id) {
                    let shown = self
                        .logs
                        .get(&m.id)
                        .and_then(|v| v.read(cx).source_name().map(str::to_string));
                    rows.push(
                        self.tool_row(
                            &theme,
                            m,
                            Route::Logs(m.id.clone()),
                            "scroll-text",
                            "日志",
                            shown,
                            cx,
                        )
                        .into_any_element(),
                    );
                }
                if self.service_pages.contains_key(&m.id) {
                    rows.push(
                        self.tool_row(
                            &theme,
                            m,
                            Route::Services(m.id.clone()),
                            "layers",
                            "服务",
                            None,
                            cx,
                        )
                        .into_any_element(),
                    );
                }
                // Its ports open on this computer.
                for f in forwards.iter().filter(|f| f.machine_id == m.id) {
                    rows.push(self.forward_row(&theme, m, f, cx));
                }
                // Runners as one line; a search shows the ones it found.
                if !machine_match {
                    for r in visible {
                        rows.push(
                            self.runner_row(
                                &theme,
                                &s,
                                r,
                                selected_runner.as_deref() == Some(&r.id),
                                cx,
                            )
                            .into_any_element(),
                        );
                    }
                } else if !runners.is_empty() {
                    let listed = self.runners_open.contains(&m.id) && runners.len() > 1;
                    let here = !listed
                        && selected_runner
                            .as_deref()
                            .is_some_and(|r| r.starts_with(&format!("{}/", m.id)));
                    rows.push(
                        self.runners_row(&theme, m, &runners, here, cx)
                            .into_any_element(),
                    );
                    if listed {
                        for r in &runners {
                            rows.push(
                                self.runner_row(
                                    &theme,
                                    &s,
                                    r,
                                    selected_runner.as_deref() == Some(&r.id),
                                    cx,
                                )
                                .into_any_element(),
                            );
                        }
                    }
                }
            }
            // Each of its rows branches off its line, which goes on to the machines on it.
            let own: Vec<AnyElement> = rows.drain(first_child_row..).collect();
            let kids_below = pos.has_kids && open && q.is_empty();
            let mut rails = pos.rails.clone();
            if pos.depth > 0 && !pos.last {
                rails.push(pos.depth - 1);
            }
            let n_own = own.len();
            rows.extend(own.into_iter().enumerate().map(|(i, r)| {
                tree_row(
                    &theme,
                    r,
                    child_indent(pos.depth),
                    &rails,
                    Some((pos.depth, i + 1 == n_own && !kids_below)),
                    CHILD_H,
                )
            }));
            // The machine's line, from under its icon, when something hangs off it.
            if n_own > 0 || kids_below {
                let (h, icon) = if pos.depth > 0 {
                    (CHILD_H, 16.)
                } else {
                    (44., 30.)
                };
                let from = (h + icon) / 2. + 2.;
                let row = std::mem::replace(&mut rows[at], div().into_any_element());
                rows[at] = div()
                    .relative()
                    .child(row)
                    .child(
                        div()
                            .absolute()
                            .left(px(tree_x(pos.depth)))
                            .top(px(from))
                            .bottom_0()
                            .w(px(1.))
                            .bg(tree_color(&theme)),
                    )
                    .into_any_element();
            }
            self.sidebar_indent.set(0.);
        }
        if !unassigned.is_empty() {
            rows.push(
                self.section_header("仅 GitHub", Some(unassigned.len()), None, cx)
                    .into_any_element(),
            );
            for r in unassigned {
                let row = self
                    .runner_row(&theme, &s, r, selected_runner.as_deref() == Some(&r.id), cx)
                    .into_any_element();
                rows.push(div().pl(px(22. - CHILD_PAD)).child(row).into_any_element());
            }
        }
        if s.machines.is_empty() {
            rows.push(
                div()
                    .mx(px(18.))
                    .my(px(8.))
                    .text_size(px(12.5))
                    .text_color(theme.text_placeholder)
                    .child("尚未添加机器。添加后即可查看其 Runner。")
                    .into_any_element(),
            );
        }

        div()
            .flex()
            .flex_col()
            .flex_none()
            .w(px(self.sidebar_width))
            .h_full()
            .bg(theme.sidebar)
            .border_r_1()
            .border_color(theme.border_variant)
            // A title band above the navigation, level with the ActivityBar's
            // traffic lights (Aster). Dragging it moves the window like the rail.
            // It names the *container* selected in the ActivityBar (开发), not the
            // current page: page titles live in the toolbar and the nav list.
            .child(
                div()
                    .id("sidebar-header")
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
                            .child(self.active_container.label()),
                    ),
            )
            // Brand and settings live on the ActivityBar; this panel is navigation only.
            .child({
                let mut items: Vec<AnyElement> = Vec::new();
                let mut last_group = "";
                for item in MainNav::ALL {
                    if item.group() != last_group {
                        let first = items.is_empty();
                        items.push(nav_group_label(&theme, item.group(), first).into_any_element());
                        last_group = item.group();
                    }
                    let label = item.label();
                    items.push(match *item {
                        MainNav::Overview => self
                            .nav_item(
                                "nav-overview",
                                "gauge",
                                kit::tiles::OVERVIEW,
                                label,
                                None,
                                Route::Overview,
                                "overview",
                                cx,
                            )
                            .into_any_element(),
                        MainNav::Usage => self
                            .nav_item(
                                "nav-usage",
                                "gauge",
                                kit::tiles::USAGE,
                                label,
                                None,
                                Route::Usage,
                                "usage",
                                cx,
                            )
                            .into_any_element(),
                        // A live spinner while operations run, so it isn't a nav_item.
                        MainNav::Activity => self
                            .activity_nav(&theme, running_ops, cx)
                            .into_any_element(),
                        MainNav::Jobs => self
                            .nav_item(
                                "nav-jobs",
                                "workflow",
                                kit::tiles::JOBS,
                                label,
                                Some(s.counts.queued + s.counts.running),
                                Route::Jobs,
                                "jobs",
                                cx,
                            )
                            .into_any_element(),
                        MainNav::Boxes => self
                            .nav_item(
                                "nav-boxes",
                                "box",
                                super::boxes::TILE,
                                label,
                                Some(s.boxes.iter().filter(|b| b.state != "paused").count()),
                                Route::Boxes,
                                "boxes",
                                cx,
                            )
                            .into_any_element(),
                        MainNav::Github => self
                            .nav_item(
                                "nav-github",
                                "agent-github",
                                super::github::TILE,
                                label,
                                self.gh.waiting(),
                                Route::Github,
                                "github",
                                cx,
                            )
                            .into_any_element(),
                        MainNav::Run => self
                            .nav_item(
                                "nav-run",
                                "zap",
                                kit::tiles::RUN,
                                label,
                                None,
                                Route::Run,
                                "run",
                                cx,
                            )
                            .into_any_element(),
                        MainNav::Schedules => self
                            .nav_item(
                                "nav-schedules",
                                "clock",
                                super::schedules::TILE,
                                label,
                                None,
                                Route::Schedules,
                                "schedules",
                                cx,
                            )
                            .into_any_element(),
                    });
                }
                div()
                    .flex()
                    .flex_col()
                    .gap(px(2.))
                    .px(px(10.))
                    .pt(px(NAV_LIST_TOP_PAD))
                    .children(items)
            })
            .child(
                div().px(px(12.)).pt(px(12.)).pb(px(4.)).child(
                    div().relative().child(self.filter.clone()).child(
                        div()
                            .absolute()
                            .right(px(7.))
                            .top(px(6.))
                            .child(kit::kbd(&theme, "/")),
                    ),
                ),
            )
            .child(
                div()
                    .id("machine-list")
                    .flex_1()
                    .min_h(px(0.))
                    .overflow_y_scroll()
                    .pb(px(12.))
                    .children(rows),
            )
            .into_any_element()
    }

    #[allow(clippy::too_many_arguments)]
    #[allow(clippy::too_many_arguments)]
    fn nav_item(
        &self,
        id: &'static str,
        icon_name: &'static str,
        colors: (u32, u32),
        text: &'static str,
        count: Option<usize>,
        route: Route,
        shortcut: &'static str,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let theme = cx.theme();
        // While ⌘ is held the count gives way to the shortcut.
        let keys = self
            .show_keys
            .then(|| super::shortcuts::label_for(cx, shortcut))
            .filter(|k| !k.is_empty());
        let count = count.filter(|_| keys.is_none());
        // Agents' workspaces are listed on the Boxes page, so their pages keep "智能体任务" highlighted.
        let active = self.route == route
            || (route == Route::Boxes
                && matches!(self.route, Route::Workspaces | Route::Workspace(_)))
            || (route == Route::Github
                && matches!(self.route, Route::GithubRepo(_) | Route::GithubItem(..)));
        div()
            .id(id)
            .flex()
            .items_center()
            .gap(px(10.))
            .h(px(30.))
            .px(px(10.))
            .rounded(crate::ui::kit::corner(8.))
            .cursor_pointer()
            .text_size(px(13.))
            .text_color(if active { theme.text } else { theme.text_muted })
            .when(active, |d| d.bg(theme.element_selected))
            .when(!active, |d| d.hover(|st| st.bg(theme.ghost_hover)))
            .child(kit::tile(icon_name, colors.0, colors.1, 22.))
            .child(text)
            .child(div().flex_1())
            .children(count.filter(|n| *n > 0).map(|n| {
                div()
                    .px(px(6.))
                    .h(px(18.))
                    .flex()
                    .items_center()
                    .rounded_full()
                    .bg(theme.element_hover)
                    .font_family(mono_font())
                    .text_size(px(11.))
                    .text_color(theme.text_muted)
                    .child(n.to_string())
            }))
            .children(keys.map(|k| kit::kbd(&theme, k)))
            .on_click(
                cx.listener(move |this, _, window, cx| this.navigate(route.clone(), window, cx)),
            )
    }

    fn activity_nav(
        &self,
        theme: &Theme,
        running: usize,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let open = self.route == Route::Activity;
        div()
            .id("nav-activity")
            .flex()
            .items_center()
            .gap(px(10.))
            .h(px(30.))
            .px(px(10.))
            .rounded(crate::ui::kit::corner(8.))
            .cursor_pointer()
            .text_size(px(13.))
            .text_color(if open { theme.text } else { theme.text_muted })
            .when(open, |d| d.bg(theme.element_selected))
            .when(!open, |d| d.hover(|st| st.bg(theme.ghost_hover)))
            .child(kit::tile(
                "activity",
                kit::tiles::ACTIVITY.0,
                kit::tiles::ACTIVITY.1,
                22.,
            ))
            .child(labels::ACTIVITY)
            .child(div().flex_1())
            .when(running > 0, |d| {
                d.child(spinner("nav-activity-spin", 13., theme.accent))
            })
            .when(running == 0 && self.show_keys, |d| {
                let keys = super::shortcuts::label_for(cx, "activity");
                d.when(!keys.is_empty(), |d| d.child(kit::kbd(theme, keys)))
            })
            .on_click(cx.listener(|this, _, _, cx| this.show(Route::Activity, cx)))
    }

    fn section_header(
        &self,
        title: &'static str,
        count: Option<usize>,
        add: Option<SectionAdd>,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let theme = cx.theme();
        div()
            .flex()
            .items_center()
            .gap(px(6.))
            .h(px(28.))
            .mt(px(10.))
            .pl(px(20.))
            .pr(px(12.))
            .text_size(px(11.5))
            .font_weight(FontWeight::MEDIUM)
            .text_color(theme.text_placeholder)
            // A TUI look: "── Machines 4 ─────── +".
            .when(kit::square(), |d| d.child("──"))
            .child(title)
            .children(count.map(|n| div().font_family(mono_font()).child(n.to_string())))
            .child(
                div()
                    .flex_1()
                    .when(kit::square(), |d| d.h(px(1.)).mx(px(4.)).bg(theme.border)),
            )
            .children(add.map(|add| {
                match add {
                    SectionAdd::Machine => Button::icon_only("sidebar-add-machine", "plus")
                        .tooltip(tip(
                            "添加机器",
                            &super::shortcuts::label_for(cx, "add-machine"),
                        ))
                        .on_click(
                            cx.listener(|this, _, window, cx| this.show_add_machine(window, cx)),
                        ),
                }
            }))
    }

    #[allow(clippy::too_many_arguments)]
    fn machine_row(
        &self,
        theme: &Theme,
        m: &Machine,
        open: bool,
        has_sessions: bool,
        alert: Option<(String, Option<i32>)>,
        selected: bool,
        hint: Option<String>,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let id = m.id.clone();
        let toggle_id = m.id.clone();
        // The shortcut takes the place of the toggle.
        let has_children = hint.is_none() && (has_sessions || !m.runner_ids.is_empty());
        let (tile_from, tile_to) = format::machine_tile(m);
        let (subtitle, tone) = format::machine_subtitle_in(m, false);
        let tile = 30.;
        // The text column gets an explicit width: GPUI 0.2 only ellipsizes text
        // whose width is known before layout. Row chrome: margins, padding, tile, gaps.
        let favorite = Self::is_favorite(cx, &m.id);
        let trailing = if hint.is_some() {
            40.
        } else if has_children {
            32.
        } else {
            0.
        } + if alert.is_some() { 18. } else { 0. }
            + if favorite { 22. } else { 0. };
        let text_w = (self.row_width() - 20. - 16. - tile - 10. - trailing).max(40.);
        div()
            .id(SharedString::from(format!("side-m-{}", m.id)))
            .group("machine-row")
            // Files from the Finder dropped here are copied to the machine.
            .when(!m.host.is_empty(), |d| {
                let (mid, accent) = (m.id.clone(), theme.accent);
                d.drag_over::<gpui::ExternalPaths>(move |st, _, _, _| st.bg(accent.opacity(0.18)))
                    .on_drop(
                        cx.listener(move |this, paths: &gpui::ExternalPaths, window, cx| {
                            this.copy_dropped(&mid, paths.paths(), window, cx)
                        }),
                    )
            })
            .flex()
            .items_center()
            .gap(px(10.))
            .h(px(44.))
            .mx(px(10.))
            .px(px(8.))
            .rounded(crate::ui::kit::corner(9.))
            .cursor_pointer()
            .when(selected, |d| d.bg(theme.element_selected))
            .when(!selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
            // OS tile with a status badge in the corner.
            .child(
                div()
                    .relative()
                    .flex_none()
                    .child(kit::tile(format::machine_icon(m), tile_from, tile_to, tile))
                    .child(
                        div()
                            .absolute()
                            .right(px(-4.))
                            .bottom(px(-4.))
                            .size(px(13.))
                            .rounded_full()
                            .bg(theme.sidebar)
                            .flex()
                            .items_center()
                            .justify_center()
                            .child(if m.checking {
                                spinner(
                                    SharedString::from(format!("side-spin-{}", m.id)),
                                    10.,
                                    theme.text_muted,
                                )
                                .into_any_element()
                            } else {
                                kit::dot(theme.machine_status(m), 8.).into_any_element()
                            }),
                    ),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .flex_1()
                    .min_w(px(0.))
                    .overflow_hidden()
                    .gap(px(1.))
                    .child(
                        div()
                            .w(px(text_w))
                            .truncate()
                            .text_size(px(13.))
                            .font_weight(FontWeight::MEDIUM)
                            .text_color(theme.text)
                            .child(m.name.clone()),
                    )
                    .child(
                        div()
                            .w(px(text_w))
                            .truncate()
                            .text_size(px(11.5))
                            .text_color(if tone == "error" {
                                theme.error
                            } else {
                                theme.text_placeholder
                            })
                            .child(subtitle),
                    ),
            )
            .children(alert.map(|(kind, code)| super::sessions::attention_dot(theme, &kind, code)))
            .when(favorite, |d| {
                d.child(icon("star-filled", 12., theme.warning))
            })
            .children(hint.map(|k| kit::kbd(theme, k)))
            .when(has_children, |d| {
                d.child(
                    div()
                        .relative()
                        .flex_none()
                        .min_w(px(22.))
                        .h(px(18.))
                        .flex()
                        .justify_end()
                        // The expand/collapse toggle, on hover.
                        .child(
                            div()
                                .id(SharedString::from(format!("side-t-{}", m.id)))
                                .absolute()
                                .inset_0()
                                .flex()
                                .items_center()
                                .justify_end()
                                .pr(px(4.))
                                .invisible()
                                .group_hover("machine-row", |st| st.visible())
                                .child(icon(
                                    if open {
                                        "chevron-down"
                                    } else {
                                        "chevron-right"
                                    },
                                    12.,
                                    theme.text_muted,
                                ))
                                .on_click(cx.listener(move |this, _, _, cx| {
                                    cx.stop_propagation();
                                    if !this.collapsed.remove(&toggle_id) {
                                        this.collapsed.insert(toggle_id.clone());
                                    }
                                    cx.notify()
                                })),
                        ),
                )
            })
            .on_mouse_down(MouseButton::Right, {
                let mid = m.id.clone();
                super::menu::on_right_click(
                    move || super::menu::MenuTarget::Machine(mid.clone()),
                    cx,
                )
            })
            .on_click(cx.listener(move |this, _, window, cx| {
                this.navigate(Route::Machine(id.clone()), window, cx)
            }))
    }

    /// A machine that runs on another one (a VM, a container), under it: a row
    /// like the others there, with its status on its icon and what it is (or
    /// why it's down) on the right. Its own rows hang off it like any machine's.
    #[allow(clippy::too_many_arguments)]
    fn nested_machine_row(
        &self,
        theme: &Theme,
        m: &Machine,
        open: bool,
        has_children: bool,
        alert: Option<(String, Option<i32>)>,
        selected: bool,
        hint: Option<String>,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let (id, toggle_id) = (m.id.clone(), m.id.clone());
        let (from, to) = format::machine_tile(m);
        let down = m.status != "online";
        let meta = if down {
            format::machine_subtitle_in(m, true).0
        } else {
            match m.parent.as_ref().map(|p| p.relation.as_str()) {
                Some("vm") => "VM".to_string(),
                Some("container") => "容器".to_string(),
                _ => String::new(),
            }
        };
        let favorite = Self::is_favorite(cx, &m.id);
        div()
            .id(SharedString::from(format!("side-m-{}", m.id)))
            .group("nested-row")
            .when(!m.host.is_empty(), |d| {
                let (mid, accent) = (m.id.clone(), theme.accent);
                d.drag_over::<gpui::ExternalPaths>(move |st, _, _, _| st.bg(accent.opacity(0.18)))
                    .on_drop(
                        cx.listener(move |this, paths: &gpui::ExternalPaths, window, cx| {
                            this.copy_dropped(&mid, paths.paths(), window, cx)
                        }),
                    )
            })
            .relative()
            .flex()
            .items_center()
            .gap(px(8.))
            .h(px(CHILD_H))
            .mx(px(10.))
            .pl(px(CHILD_PAD))
            .pr(px(8.))
            .rounded(crate::ui::kit::corner(7.))
            .cursor_pointer()
            .when(selected, |d| d.bg(theme.element_selected))
            .when(!selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
            .child(
                div()
                    .relative()
                    .flex_none()
                    .child(kit::tile(format::machine_icon(m), from, to, 16.))
                    .child(
                        div()
                            .absolute()
                            .right(px(-3.))
                            .bottom(px(-3.))
                            .size(px(9.))
                            .rounded_full()
                            .bg(theme.sidebar)
                            .flex()
                            .items_center()
                            .justify_center()
                            .child(if m.checking {
                                spinner(
                                    SharedString::from(format!("side-spin-{}", m.id)),
                                    8.,
                                    theme.text_muted,
                                )
                                .into_any_element()
                            } else {
                                kit::dot(theme.machine_status(m), 6.).into_any_element()
                            }),
                    ),
            )
            .child(
                div()
                    .flex_1()
                    .min_w(px(0.))
                    .overflow_hidden()
                    .whitespace_nowrap()
                    .text_size(px(12.5))
                    .text_color(theme.text)
                    .child(m.name.clone()),
            )
            .children(alert.map(|(kind, code)| super::sessions::attention_dot(theme, &kind, code)))
            .when(favorite, |d| {
                d.child(icon("star-filled", 11., theme.warning))
            })
            .children(hint.clone().map(|k| kit::kbd(theme, k)))
            .when(hint.is_none() && !meta.is_empty(), |d| {
                d.child(
                    div()
                        .flex_none()
                        .text_size(px(11.))
                        .text_color(theme.text_placeholder)
                        .when(has_children, |d| {
                            d.group_hover("nested-row", |st| st.invisible())
                        })
                        .child(meta),
                )
            })
            // The expand/collapse toggle, on hover (in the status's place).
            .when(has_children && hint.is_none(), |d| {
                d.child(
                    div()
                        .id(SharedString::from(format!("side-t-{}", m.id)))
                        .absolute()
                        .right(px(8.))
                        .invisible()
                        .group_hover("nested-row", |st| st.visible())
                        .child(icon(
                            if open {
                                "chevron-down"
                            } else {
                                "chevron-right"
                            },
                            12.,
                            theme.text_muted,
                        ))
                        .on_click(cx.listener(move |this, _, _, cx| {
                            cx.stop_propagation();
                            if !this.collapsed.remove(&toggle_id) {
                                this.collapsed.insert(toggle_id.clone());
                            }
                            cx.notify()
                        })),
                )
            })
            .on_mouse_down(MouseButton::Right, {
                let mid = m.id.clone();
                super::menu::on_right_click(
                    move || super::menu::MenuTarget::Machine(mid.clone()),
                    cx,
                )
            })
            .on_click(cx.listener(move |this, _, window, cx| {
                this.navigate(Route::Machine(id.clone()), window, cx)
            }))
    }

    /// A machine's runners as one line ("3 个 Runner · 2 个忙碌"). A click opens
    /// the runner when there's one, else lists them below it (or folds them).
    fn runners_row(
        &self,
        theme: &Theme,
        m: &Machine,
        runners: &[&Runner],
        selected: bool,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let id = m.id.clone();
        let only = (runners.len() == 1).then(|| runners[0].id.clone());
        let open = runners.len() > 1 && self.runners_open.contains(&m.id);
        let sum = &m.summary;
        let label = format!("{} 个 Runner", sum.total);
        let (state, color) = if sum.working > 0 {
            (format!("{} 个忙碌", sum.working), theme.text_accent)
        } else if sum.offline > 0 {
            (format!("{} 个已停止", sum.offline), theme.text_placeholder)
        } else {
            ("空闲".to_string(), theme.text_placeholder)
        };
        let (from, to) = kit::tiles::JOBS;
        div()
            .id(SharedString::from(format!("side-rs-{}", m.id)))
            .flex()
            .items_center()
            .gap(px(8.))
            .h(px(26.))
            .mx(px(10.))
            .pl(px(CHILD_PAD))
            .pr(px(8.))
            .rounded(crate::ui::kit::corner(7.))
            .cursor_pointer()
            .when(selected, |d| d.bg(theme.element_selected))
            .when(!selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
            .child(kit::tile("workflow", from, to, 16.))
            .child(
                div()
                    .flex_1()
                    .text_size(px(12.5))
                    .text_color(if selected {
                        theme.text
                    } else {
                        theme.text_muted
                    })
                    .child(label),
            )
            .child(
                div()
                    .flex_none()
                    .text_size(px(11.))
                    .text_color(color)
                    .child(state),
            )
            .when(only.is_none(), |d| {
                d.child(icon(
                    if open {
                        "chevron-down"
                    } else {
                        "chevron-right"
                    },
                    12.,
                    theme.text_placeholder,
                ))
            })
            .on_click(cx.listener(move |this, _, window, cx| match &only {
                Some(r) => this.navigate(Route::Runner(r.clone()), window, cx),
                None => {
                    if !this.runners_open.remove(&id) {
                        this.runners_open.insert(id.clone());
                    }
                    cx.notify()
                }
            }))
    }

    fn runner_row(
        &self,
        theme: &Theme,
        s: &Snapshot,
        r: &Runner,
        selected: bool,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let id = r.id.clone();
        let job = r
            .job_id
            .and_then(|j| s.jobs.running.iter().find(|x| x.id == j));
        let right = match (r.state.as_str(), job) {
            ("working", Some(j)) => ellipsize(
                &j.name,
                (14. + (self.row_width() - SIDEBAR_DEFAULT) / 7.).max(6.) as usize,
            ),
            ("working", None) => "工作中".into(),
            ("offline", _) => "离线".into(),
            ("unknown", _) => "状态未知".into(),
            _ => String::new(),
        };
        let dim = matches!(r.state.as_str(), "offline" | "unknown");
        div()
            .id(SharedString::from(format!("side-r-{}", r.id)))
            .flex()
            .items_center()
            .gap(px(8.))
            .h(px(26.))
            .mx(px(10.))
            .pl(px(CHILD_PAD))
            .pr(px(8.))
            .rounded(crate::ui::kit::corner(7.))
            .cursor_pointer()
            .when(selected, |d| d.bg(theme.element_selected))
            .when(!selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
            .child(
                div()
                    .flex_none()
                    .w(px(3.))
                    .h(px(12.))
                    .rounded_full()
                    .bg(if dim {
                        theme.track
                    } else {
                        theme.state(&r.state)
                    }),
            )
            // The runner name wins; the job name takes whatever room is left.
            .child(
                div()
                    .flex_none()
                    .font_family(mono_font())
                    .text_size(px(12.))
                    .text_color(if dim {
                        theme.text_placeholder
                    } else {
                        theme.text_muted
                    })
                    .child(r.name.clone()),
            )
            .child(
                div()
                    .flex_1()
                    .min_w(px(0.))
                    .flex()
                    .justify_end()
                    .overflow_hidden()
                    .whitespace_nowrap()
                    .text_size(px(11.))
                    .text_color(if r.state == "working" {
                        theme.text_accent
                    } else {
                        theme.text_placeholder
                    })
                    .child(right),
            )
            .on_mouse_down(MouseButton::Right, {
                let rid = r.id.clone();
                super::menu::on_right_click(
                    move || super::menu::MenuTarget::Runner(rid.clone()),
                    cx,
                )
            })
            .on_click(cx.listener(move |this, _, window, cx| {
                this.navigate(Route::Runner(id.clone()), window, cx)
            }))
    }

    /// A thin grip on the sidebar's edge: drag to resize, double-click to reset.
    fn sidebar_handle(&self, theme: &Theme, cx: &mut Context<Self>) -> impl IntoElement {
        let resizing = self.sidebar_resizing;
        let hover = theme.accent.opacity(0.5);
        div()
            .id("sidebar-resize")
            .group("sidebar-resize")
            .absolute()
            // A press in the title bar moves the window; the sash starts below
            // it, as in VS Code. Without this the two gestures overlapped and
            // dragging the divider also tore the window away.
            .top(px(super::activity_bar::TITLEBAR_HEIGHT))
            .bottom_0()
            .left(px(super::activity_bar::WIDTH + self.sidebar_width - 4.))
            .w(px(6.))
            .flex()
            .justify_center()
            .cursor_col_resize()
            .child(
                div()
                    .w(px(2.))
                    .h_full()
                    .when(resizing, |d| d.bg(theme.accent))
                    .when(!resizing, |d| {
                        d.group_hover("sidebar-resize", |st| st.bg(hover))
                    }),
            )
            .on_drag(DraggedSidebar, |_, _, _, cx| cx.new(|_| DraggedSidebar))
            .on_click(cx.listener(|this, e: &ClickEvent, _, cx| {
                if e.click_count() == 2 {
                    this.sidebar_width = SIDEBAR_DEFAULT;
                    this.finish_sidebar_resize(cx);
                    cx.notify();
                }
            }))
    }

    fn resize_sidebar(
        &mut self,
        e: &DragMoveEvent<DraggedSidebar>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        // A release GPUI never saw (e.g. outside the window) must not leave the
        // sidebar following a bare mouse.
        if e.event.pressed_button != Some(gpui::MouseButton::Left) {
            cx.stop_active_drag(window);
            self.finish_sidebar_resize(cx);
            cx.notify();
            return;
        }
        let width = sidebar_width_at(f32::from(e.event.position.x));
        self.sidebar_resizing = true;
        if width != self.sidebar_width {
            self.sidebar_width = width;
            cx.notify();
        }
    }

    /// Follows the divider between a terminal and a desktop.
    pub(super) fn resize_split(
        &mut self,
        e: &DragMoveEvent<DraggedSplit>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if e.event.pressed_button != Some(gpui::MouseButton::Left) {
            cx.stop_active_drag(window);
            self.finish_split_resize(cx);
            return;
        }
        let (x, left, width) = (
            f32::from(e.event.position.x),
            f32::from(e.bounds.origin.x),
            f32::from(e.bounds.size.width),
        );
        if width > 0. {
            self.split_ratio = ((x - left) / width).clamp(0.2, 0.8);
            self.split_resizing = true;
            cx.notify();
        }
    }

    /// Ends a divider drag and remembers where it was left.
    pub(super) fn finish_split_resize(&mut self, cx: &mut Context<Self>) {
        self.split_resizing = false;
        let ratio = self.split_ratio;
        super::theme::remember(cx, |a| a.split_ratio = ratio);
        cx.notify();
    }

    /// Ends a resize and remembers the width for next launch.
    fn finish_sidebar_resize(&mut self, cx: &mut Context<Self>) {
        self.sidebar_resizing = false;
        super::theme::save_sidebar_width(cx, self.sidebar_width);
    }

    /// What's happening now, in a line: a copy or install under way, else an
    /// agent that needs you or is working, else a GitHub problem, else the
    /// machines. Clicking opens it (or checks the machines). Hidden for now.
    #[allow(dead_code)]
    fn connection_card(
        &self,
        theme: &Theme,
        s: &Snapshot,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        enum Click {
            Op(u64),
            Session(String),
            Settings,
            Check,
        }
        let machine_name = |id: &str| {
            s.machines
                .iter()
                .find(|m| m.id == id)
                .map(|m| m.name.clone())
                .unwrap_or_else(|| id.to_string())
        };
        let who = |x: &crate::fleet::sessions::SessionInfo| {
            if x.agent_name.is_empty() {
                "会话".to_string()
            } else {
                x.agent_name.clone()
            }
        };
        let running: Vec<&crate::fleet::model::Operation> = s
            .operations
            .iter()
            .filter(|o| o.status == "running" && o.kind != "logs")
            .collect();
        let needs_you = s
            .sessions
            .iter()
            .find(|x| matches!(x.attention.as_deref(), Some("bell" | "waiting")));
        let working: Vec<&crate::fleet::sessions::SessionInfo> = s
            .sessions
            .iter()
            .filter(|x| x.busy && x.status == "running")
            .collect();
        let github_trouble = s.github.configured
            && (!s.github.live || s.github.scopes.iter().any(|sc| sc.error.is_some()));
        let mut progress = None;
        let (color, title, detail, click) = if let Some(op) = running.first() {
            progress = op.progress.clone();
            let detail = match (&op.progress, running.len()) {
                (Some(p), 1) => super::activity::progress_text(p),
                (Some(p), n) => {
                    format!("{} · 另有 {} 项", super::activity::progress_text(p), n - 1)
                }
                (None, 1) => "正在运行…".to_string(),
                (None, n) => format!("另有 {} 项正在运行", n - 1),
            };
            (theme.accent, op.title.clone(), detail, Click::Op(op.id))
        } else if let Some(x) = needs_you {
            (
                theme.warning,
                format!("{}（{}）等待你处理", who(x), machine_name(&x.machine_id)),
                x.title.clone(),
                Click::Session(x.id.clone()),
            )
        } else if let Some(x) = working.first() {
            let title = match working.len() {
                1 => format!("{} 正在 {} 上工作", who(x), machine_name(&x.machine_id)),
                n => format!("{n} 个智能体正在工作"),
            };
            (
                theme.accent,
                title,
                x.title.clone(),
                Click::Session(x.id.clone()),
            )
        } else if github_trouble {
            let (color, title) = github_status(theme, s);
            (
                color,
                title,
                "来自 GitHub 的 Runner 状态".to_string(),
                Click::Settings,
            )
        } else {
            let total = s.machines.iter().filter(|m| !m.host.is_empty()).count();
            let offline = s.machines.iter().filter(|m| m.status == "offline").count();
            // Off or asleep, versus on but needing something (a key, Remote Login, ...).
            let off = s
                .machines
                .iter()
                .filter(|m| format::is_just_offline(m))
                .count();
            let stuck = offline - off;
            let title = match (total, offline) {
                (0, _) => "尚未添加机器".to_string(),
                (1, 0) => "你的机器在线".to_string(),
                (n, 0) => format!("全部 {n} 台机器在线"),
                (n, _) => {
                    let mut parts = vec![format!("{} 台在线", n - offline)];
                    if off > 0 {
                        parts.push(format!("{off} 台离线"));
                    }
                    if stuck > 0 {
                        parts.push(format!("{stuck} 台无法连接"));
                    }
                    parts.join(" · ")
                }
            };
            let detail = if s.check.running {
                "正在刷新…".to_string()
            } else {
                match s.check.finished_at {
                    Some(t) => format!("更新于 {}", format::ago(Some(t))),
                    None => "尚未更新".to_string(),
                }
            };
            let color = if offline > 0 {
                theme.warning
            } else if total > 0 {
                theme.success
            } else {
                theme.text_placeholder
            };
            (color, title, detail, Click::Check)
        };
        // Outer and inner padding, border, dot and gap.
        let text_w = self.sidebar_width - 60.;
        div()
            .flex_none()
            .p(px(10.))
            .border_t_1()
            .border_color(theme.border_variant)
            .child(
                div()
                    .id("connection")
                    .flex()
                    .items_start()
                    .gap(px(10.))
                    .px(px(10.))
                    .py(px(9.))
                    .rounded(crate::ui::kit::corner(10.))
                    .border_1()
                    .border_color(theme.border_variant)
                    .bg(theme.surface)
                    .cursor_pointer()
                    .hover(|st| st.border_color(theme.border))
                    .child(div().pt(px(4.)).child(kit::dot(color, 8.)))
                    .child(
                        div()
                            .flex()
                            .flex_col()
                            .flex_1()
                            .min_w(px(0.))
                            .gap(px(2.))
                            .child(
                                div()
                                    .w(px(text_w))
                                    .truncate()
                                    .text_size(px(12.5))
                                    .text_color(theme.text)
                                    .child(title),
                            )
                            .child(
                                div()
                                    .w(px(text_w))
                                    .truncate()
                                    .text_size(px(11.))
                                    .text_color(theme.text_placeholder)
                                    .child(detail),
                            )
                            .children(progress.map(|p| {
                                div()
                                    .w(px(text_w))
                                    .pt(px(3.))
                                    .child(super::activity::progress_bar(theme, &p))
                            })),
                    )
                    .on_click(cx.listener(move |this, _, window, cx| match &click {
                        Click::Op(id) => this.show_operation(*id, cx),
                        Click::Session(id) => this.navigate(Route::Session(id.clone()), window, cx),
                        Click::Settings => this.navigate(Route::Settings, window, cx),
                        Click::Check => this.engine.trigger_check(None),
                    })),
            )
    }

    // -----------------------------------------------------------------------
    // Toolbar and overlays

    /// Hides or shows the secondary (page) sidebar. ActivityBar always stays
    /// (Aster: collapse is page sidebar only).
    pub(super) fn toggle_sidebar(&mut self, cx: &mut Context<Self>) {
        self.sidebar_hidden = !self.sidebar_hidden;
        let hidden = self.sidebar_hidden;
        super::theme::remember(cx, |a| a.sidebar_hidden = hidden);
        cx.notify();
    }

    fn render_toolbar(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let s = self.snapshot.clone();
        let (section, title) = route_title(&s, &self.route);
        let full_title = SharedString::from(match &section {
            Some(section) => format!("{section} › {title}"),
            None => title.clone(),
        });
        let back_label = match &self.route {
            Route::RuntimeDetail(detail) => format!("返回{}", self.runtime.detail_origin.unwrap_or_else(|| detail.parent()).title()),
            _ => "后退".into(),
        };
        let add_machine = (self.active_container == RailContainer::Main).then(|| {
            Button::icon_only("toolbar-add-machine", "monitor-plus")
                .hover_bg(theme.element_selected)
                .hover_ink(theme.text)
                .tooltip(tip(
                    "添加机器",
                    &super::shortcuts::label_for(cx, "add-machine"),
                ))
                .on_click(cx.listener(|this, _, window, cx| this.show_add_machine(window, cx)))
                .into_any_element()
        });
        // Traffic lights stay in the ActivityBar (Aster); toolbar never pads for them.
        div()
            .id("toolbar")
            .flex()
            .flex_none()
            .items_center()
            .gap(px(10.))
            .h(px(super::activity_bar::TITLEBAR_HEIGHT))
            .pl(px(16.))
            .pr(px(16.))
            .border_b_1()
            .border_color(theme.border_variant)
            // The whole bar moves the window (except its buttons), like a title bar.
            .on_mouse_down(
                gpui::MouseButton::Left,
                |e: &gpui::MouseDownEvent, window, cx| super::title_bar_press(e, window, cx),
            )
            .on_mouse_down(
                gpui::MouseButton::Right,
                |e: &gpui::MouseDownEvent, window, _| super::frame::title_bar_menu(e, window),
            )
            .child(
                Button::icon_only("toggle-sidebar", "panel-left")
                    .tooltip(tip(
                        if self.sidebar_hidden {
                            "显示侧边栏"
                        } else {
                            "隐藏侧边栏"
                        },
                        &super::shortcuts::label_for(cx, "sidebar"),
                    ))
                    .on_click(cx.listener(|this, _, _, cx| this.toggle_sidebar(cx))),
            )
            .child(
                div()
                    .flex()
                    .gap(px(2.))
                    .child(
                        Button::icon_only("back", "arrow-left")
                            .tooltip(tip(
                                &back_label,
                                &super::shortcuts::label_for(cx, "back"),
                            ))
                            .disabled(!self.route.can_go_back(&self.back))
                            .on_click(
                                cx.listener(|this, _, window, cx| {
                                    this.go_back(&GoBack, window, cx)
                                }),
                            ),
                    )
                    .child(
                        Button::icon_only("forward", "arrow-right")
                            .tooltip(tip("前进", &super::shortcuts::label_for(cx, "forward")))
                            .disabled(self.forward.is_empty())
                            .on_click(cx.listener(|this, _, window, cx| {
                                this.go_forward(&GoForward, window, cx)
                            })),
                    ),
            )
            .child(
                div()
                    .id("toolbar-location")
                    .tooltip(move |window, cx| super::kit::Tooltip::view(full_title.clone(), window, cx))
                    .flex()
                    .flex_1()
                    .items_center()
                    .gap(px(6.))
                    .min_w(px(0.))
                    .overflow_hidden()
                    .text_size(px(13.5))
                    .when_some(section, |d, sec| {
                        d.child(div().flex_none().text_color(theme.text_placeholder).child(sec))
                            .child(div().flex_none().text_color(theme.text_placeholder).child("›"))
                    })
                    .child(
                        div()
                            .flex_1().min_w(px(0.))
                            .truncate()
                            .font_weight(FontWeight::SEMIBOLD)
                            .text_color(theme.text)
                            .child(title),
                    ),
            )
            .children(add_machine)
            // One fixed home for the Kbox version/status: the right of the
            // window title bar, shared by every runtime page.
            .children(
                (self.active_container == RailContainer::Runtime)
                    .then(|| self.kbox_status(&theme)),
            )
            // Settings sits to the RIGHT of the version badge: icon-only with
            // a tooltip, so the page header keeps its width for page actions.
            .children(
                (self.active_container == RailContainer::Runtime).then(|| {
                    Button::icon_only("runtime-settings-titlebar", "settings")
                        .hover_bg(theme.element_selected)
                        .hover_ink(theme.text)
                        .tooltip(labels::SETTINGS)
                        .on_click(cx.listener(|this, _, _, cx| {
                            this.runtime.dialog = super::runtime::RuntimeDialog::Settings;
                            cx.notify();
                        }))
                        .into_any_element()
                }),
            )
            .children(super::frame::window_buttons(window, cx))
    }

    /// True when the floating bulk-action bar occupies the bottom edge.
    fn batch_bar_visible(&self) -> bool {
        !self.runtime.checked.is_empty()
            && matches!(self.route, Route::Runtime(super::runtime::RuntimePage::Boxes))
    }

    fn render_notice(
        &mut self,
        theme: &Theme,
        cx: &mut Context<Self>,
    ) -> Option<AnyElement> {
        if self.notices.is_empty() {
            return None;
        }
        let notices = self.notices.clone();
        let cards: Vec<AnyElement> = notices
            .iter()
            .enumerate()
            .map(|(index, n)| {
                let color = if n.error { theme.error } else { theme.success };
                let id = SharedString::from(format!("notice-dismiss-{index}"));
                div()
                    .w(px(400.))
                    .flex()
                    .items_start()
                    .gap(px(10.))
                    .px(px(14.))
                    .py(px(11.))
                    .rounded(crate::ui::kit::corner(10.))
                    .bg(theme.elevated)
                    .border_1()
                    .border_color(theme.border)
                    .when(!crate::ui::kit::square(), |d| d.shadow_lg())
                    .text_size(px(12.5))
                    .text_color(theme.text)
                    .child(
                        div()
                            .flex_none()
                            .w(px(3.))
                            .h(px(16.))
                            .rounded_full()
                            .bg(color),
                    )
                    .child(
                        div()
                            .flex_1()
                            .min_w(px(0.))
                            .whitespace_normal()
                            .child(n.text.clone()),
                    )
                    .child(
                        Button::icon_only(id, "x")
                            .style(ButtonStyle::Ghost)
                            .tooltip("关闭")
                            .on_click(cx.listener(move |this, _, _, cx| {
                                if index < this.notices.len() {
                                    this.notices.remove(index);
                                }
                                cx.notify();
                            })),
                    )
                    .into_any_element()
            })
            .collect();
        Some(
            div()
                .absolute()
                .bottom(if self.batch_bar_visible() {
                    px(88.)
                } else {
                    px(18.)
                })
                .right(px(18.))
                .flex()
                .flex_col()
                .gap(px(8.))
                .children(cards)
                .into_any_element(),
        )
    }

    fn render_desktop(
        &mut self,
        id: &str,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        if !self.desktops.contains_key(id) {
            self.on_route_changed(window, cx);
        }
        let Some(view) = self.desktops.get(id).cloned() else {
            return div().into_any_element();
        };
        let (pop, close) = (id.to_string(), id.to_string());
        let machine = self.snapshot.machines.iter().find(|m| m.id == id);
        let shown = view.read(cx).display().map(str::to_string);
        let virtual_shown = shown.clone().filter(|d| {
            machine.is_some_and(|m| m.displays.iter().any(|x| &x.id == d && x.is_virtual))
        });
        let can_add = machine.is_some() && !self.snapshot.demo;
        let mut extra = Vec::new();
        if let Some(display) = virtual_shown {
            let mid = id.to_string();
            extra.push(
                Button::new("desktop-remove-monitor", "移除显示器")
                    .style(ButtonStyle::Ghost)
                    .icon("trash-2")
                    .on_click(cx.listener(move |this, _, window, cx| {
                        this.remove_display(mid.clone(), display.clone(), window, cx)
                    }))
                    .into_any_element(),
            );
        } else if can_add {
            let mid = id.to_string();
            extra.push(
                Button::new("desktop-add-monitor", "添加显示器")
                    .style(ButtonStyle::Ghost)
                    .icon("plus")
                    .on_click(cx.listener(move |this, _, window, cx| {
                        this.show_add_display(mid.clone(), window, cx)
                    }))
                    .into_any_element(),
            );
        }
        // Its apps, each as a window of its own here.
        if machine.is_some() && !self.snapshot.demo {
            let mid = id.to_string();
            extra.push(
                Button::new("desktop-apps", "应用")
                    .style(ButtonStyle::Ghost)
                    .icon("layout-grid")
                    .tooltip("在独立窗口中打开其中一个应用")
                    .on_click(cx.listener(move |this, e: &gpui::ClickEvent, _, cx| {
                        this.show_apps(&mid, e.position(), cx)
                    }))
                    .into_any_element(),
            );
        }
        extra.extend(vec![
            Button::new("desktop-window", "在窗口中打开")
                .style(ButtonStyle::Ghost)
                .icon("external-link")
                .on_click(
                    cx.listener(move |this, _, window, cx| this.pop_out_desktop(&pop, window, cx)),
                )
                .into_any_element(),
            Button::new("desktop-close", "关闭")
                .style(ButtonStyle::Ghost)
                .icon("x")
                .on_click(
                    cx.listener(move |this, _, window, cx| this.close_desktop(&close, window, cx)),
                )
                .into_any_element(),
        ]);
        let root = cx.entity().downgrade();
        let menu: super::desktop::DisplayMenu =
            std::rc::Rc::new(move |machine: &str, display: &str, at, _window, cx| {
                let target = super::menu::MenuTarget::Display {
                    machine: machine.to_string(),
                    display: display.to_string(),
                };
                let _ = root.update(cx, |this, cx| this.open_menu(target, at, cx));
            });
        div()
            .size_full()
            .flex()
            .flex_col()
            .child(super::desktop::toolbar_with_menu(
                &view,
                extra,
                Some(menu),
                cx,
            ))
            .child(div().flex_1().min_h(px(0.)).child(view))
            .into_any_element()
    }

    /// Lists a machine's desktop in the sidebar, under the machine.
    fn pin_desktop(&mut self, machine_id: &str, cx: &mut Context<Self>) {
        if !cx
            .global::<super::theme::Appearance>()
            .desktops
            .iter()
            .any(|d| d == machine_id)
        {
            let id = machine_id.to_string();
            super::theme::remember(cx, |a| a.desktops.push(id));
        }
    }

    /// Closes a desktop: out of the sidebar, its stream stopped.
    pub(super) fn close_desktop(
        &mut self,
        machine_id: &str,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let id = machine_id.to_string();
        super::theme::remember(cx, |a| a.desktops.retain(|d| *d != id));
        self.desktops.remove(machine_id);
        if self.route == Route::Desktop(machine_id.to_string()) {
            self.navigate(Route::Machine(machine_id.to_string()), window, cx);
        } else {
            cx.notify();
        }
    }

    /// The desktop beside a session's terminal becomes its own item in the
    /// sidebar (the same stream: nothing reconnects).
    pub(super) fn desktop_to_sidebar(
        &mut self,
        session_id: &str,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let machine = session_id.split('/').next().unwrap_or_default().to_string();
        self.pin_desktop(&machine, cx);
        if let Some(key) = self.page_split(session_id) {
            self.split.remove(&key);
        }
        self.navigate(Route::Desktop(machine), window, cx);
    }

    /// A desktop's item in the sidebar, under its machine.
    fn desktop_row(
        &self,
        theme: &Theme,
        m: &Machine,
        selected: bool,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let (open, close) = (m.id.clone(), m.id.clone());
        let (from, to) = format::machine_tile(m);
        // Its main monitor: the size, and its menu on right-click (no Remove: it's real).
        let main = m.displays.iter().find(|d| d.main && d.id != "all").cloned();
        let size = main
            .as_ref()
            .map(|d| format!("{}×{}", d.width as u32, d.height as u32));
        let right_click = main.map(|d| {
            let (machine, display) = (m.id.clone(), d.id);
            super::menu::on_right_click(
                move || super::menu::MenuTarget::Display {
                    machine: machine.clone(),
                    display: display.clone(),
                },
                cx,
            )
        });
        div()
            .id(SharedString::from(format!("side-d-{}", m.id)))
            .group("desktop-row")
            .relative()
            .flex()
            .items_center()
            .gap(px(8.))
            .h(px(26.))
            .mx(px(10.))
            .pl(px(CHILD_PAD))
            .pr(px(8.))
            .rounded(crate::ui::kit::corner(7.))
            .cursor_pointer()
            .when(selected, |d| d.bg(theme.element_selected))
            .when(!selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
            .child(kit::tile("monitor", from, to, 16.))
            .child(
                div()
                    .flex_1()
                    .text_size(px(12.5))
                    .text_color(if selected {
                        theme.text
                    } else {
                        theme.text_muted
                    })
                    .child("桌面"),
            )
            // The size lines up with the monitors' below; the close button
            // takes its place on hover.
            .children(size.map(|s| {
                div()
                    .flex_none()
                    .font_family(mono_font())
                    .text_size(px(10.5))
                    .text_color(theme.text_placeholder)
                    .group_hover("desktop-row", |st| st.invisible())
                    .child(s)
            }))
            .child(
                div()
                    .id(SharedString::from(format!("side-d-x-{}", m.id)))
                    .absolute()
                    .right(px(8.))
                    .invisible()
                    .group_hover("desktop-row", |st| st.visible())
                    .tooltip(|window, cx| kit::Tooltip::view("关闭桌面".into(), window, cx))
                    .child(icon("x", 12., theme.text_placeholder))
                    .on_click(cx.listener(move |this, _, window, cx| {
                        cx.stop_propagation();
                        this.close_desktop(&close, window, cx)
                    })),
            )
            .when_some(right_click, |el, f| el.on_mouse_down(MouseButton::Right, f))
            // Its main monitor (the virtual ones are listed below it).
            .on_click(cx.listener(move |this, _, window, cx| {
                this.show_display(open.clone(), None, window, cx)
            }))
    }

    /// A machine's open Logs or Services page in the sidebar (with what it
    /// shows, when there's something to say); × closes it.
    #[allow(clippy::too_many_arguments)]
    fn tool_row(
        &self,
        theme: &Theme,
        m: &Machine,
        route: Route,
        icon_name: &'static str,
        label: &'static str,
        shown: Option<String>,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let selected = self.route == route;
        let (open, close) = (route.clone(), route);
        let (from, to) = format::machine_tile(m);
        let group = SharedString::from(format!("tool-row-{label}"));
        let hover = group.clone();
        div()
            .id(SharedString::from(format!("side-{label}-{}", m.id)))
            .group(group.clone())
            .relative()
            .flex()
            .items_center()
            .gap(px(8.))
            .h(px(26.))
            .mx(px(10.))
            .pl(px(CHILD_PAD))
            .pr(px(8.))
            .rounded(crate::ui::kit::corner(7.))
            .cursor_pointer()
            .when(selected, |d| d.bg(theme.element_selected))
            .when(!selected, |d| d.hover(|st| st.bg(theme.ghost_hover)))
            .child(kit::tile(icon_name, from, to, 16.))
            .child(
                div()
                    .flex_none()
                    .text_size(px(12.5))
                    .text_color(if selected {
                        theme.text
                    } else {
                        theme.text_muted
                    })
                    .child(label),
            )
            .child(div().flex_1())
            .children(shown.map(|s| {
                let w = (self.row_width() - 20. - 30. - 16. - 16. - 60. - 16.).max(30.);
                let hover = hover.clone();
                div()
                    .w(px(w))
                    .flex()
                    .justify_end()
                    .group_hover(hover, |st| st.invisible())
                    .child(
                        div()
                            .max_w(px(w))
                            .truncate()
                            .text_size(px(11.))
                            .text_color(theme.text_placeholder)
                            .child(s),
                    )
            }))
            .child(
                div()
                    .id(SharedString::from(format!("side-{label}-x-{}", m.id)))
                    .absolute()
                    .right(px(8.))
                    .invisible()
                    .group_hover(group, |st| st.visible())
                    .tooltip(move |window, cx| {
                        kit::Tooltip::view(
                            format!("关闭{}", label.to_lowercase()).into(),
                            window,
                            cx,
                        )
                    })
                    .child(icon("x", 12., theme.text_placeholder))
                    .on_click(cx.listener(move |this, _, window, cx| {
                        cx.stop_propagation();
                        this.close_tool(&close, window, cx)
                    })),
            )
            .on_click(
                cx.listener(move |this, _, window, cx| this.navigate(open.clone(), window, cx)),
            )
    }

    /// Closes a machine's Logs or Services page (logs stop following).
    pub(super) fn close_tool(
        &mut self,
        route: &Route,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let machine = match route {
            Route::Logs(id) => {
                self.logs.remove(id);
                id.clone()
            }
            Route::Services(id) => {
                self.service_pages.remove(id);
                id.clone()
            }
            _ => return,
        };
        if &self.route == route {
            self.navigate(Route::Machine(machine), window, cx);
        }
        cx.notify();
    }

    /// The machine's log viewer, opened if it isn't.
    pub(super) fn logs_view(
        &mut self,
        machine: &str,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Entity<super::logs::LogsView> {
        let engine = self.engine.clone();
        self.logs
            .entry(machine.to_string())
            .or_insert_with(|| {
                cx.new(|cx| super::logs::LogsView::new(engine, machine.to_string(), window, cx))
            })
            .clone()
    }

    /// A virtual monitor's item in the sidebar, under its machine: opens the
    /// desktop page on it.
    fn monitor_row(
        &self,
        theme: &Theme,
        m: &Machine,
        d: &crate::fleet::model::DisplayInfo,
        selected: bool,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let (machine, display) = (m.id.clone(), d.id.clone());
        let remove = (m.id.clone(), d.id.clone());
        let (from, to) = format::machine_tile(m);
        div()
            .id(SharedString::from(format!("side-v-{}-{}", m.id, d.id)))
            .group("monitor-row")
            .relative()
            .flex()
            .items_center()
            .gap(px(8.))
            .h(px(26.))
            .mx(px(10.))
            .pl(px(CHILD_PAD))
            .pr(px(8.))
            .rounded(crate::ui::kit::corner(7.))
            .cursor_pointer()
            .when(selected, |el| el.bg(theme.element_selected))
            .when(!selected, |el| el.hover(|st| st.bg(theme.ghost_hover)))
            .child(kit::tile("monitor", from, to, 16.))
            // An explicit width: GPUI 0.2 only ellipsizes text whose width it knows.
            .child(
                div()
                    .w(px(
                        (self.row_width() - 20. - 30. - 16. - 16. - 74. - 52.).max(40.)
                    ))
                    .truncate()
                    .text_size(px(12.5))
                    .text_color(if selected {
                        theme.text
                    } else {
                        theme.text_muted
                    })
                    .child(d.name.clone()),
            )
            .child(div().flex_1())
            // Which ones KStudio added (and the × takes away).
            .child(kit::pill("虚拟", theme.accent))
            .child(
                div()
                    .flex_none()
                    .font_family(mono_font())
                    .text_size(px(10.5))
                    .text_color(theme.text_placeholder)
                    .group_hover("monitor-row", |st| st.invisible())
                    .child(format!("{}×{}", d.width as u32, d.height as u32)),
            )
            // On hover, in place of the size: unplug it.
            .child(
                div()
                    .id(SharedString::from(format!("side-v-x-{}-{}", m.id, d.id)))
                    .absolute()
                    .right(px(8.))
                    .invisible()
                    .group_hover("monitor-row", |st| st.visible())
                    .tooltip(|window, cx| kit::Tooltip::view("移除此虚拟显示器".into(), window, cx))
                    .child(icon("x", 12., theme.text_placeholder))
                    .on_click(cx.listener(move |this, _, window, cx| {
                        cx.stop_propagation();
                        this.remove_display(remove.0.clone(), remove.1.clone(), window, cx)
                    })),
            )
            .on_mouse_down(MouseButton::Right, {
                let (machine, display) = (m.id.clone(), d.id.clone());
                super::menu::on_right_click(
                    move || super::menu::MenuTarget::Display {
                        machine: machine.clone(),
                        display: display.clone(),
                    },
                    cx,
                )
            })
            .on_click(cx.listener(move |this, _, window, cx| {
                this.show_display(machine.clone(), Some(display.clone()), window, cx)
            }))
    }

    /// The Apps menu for a machine: its apps' windows, looked up as it opens.
    pub(super) fn show_apps(
        &mut self,
        machine_id: &str,
        position: gpui::Point<gpui::Pixels>,
        cx: &mut Context<Self>,
    ) {
        self.app_windows.insert(machine_id.to_string(), None);
        self.open_menu(
            super::menu::MenuTarget::Apps(machine_id.to_string()),
            position,
            cx,
        );
        let (engine, id) = (self.engine.clone(), machine_id.to_string());
        let job = engine.runtime().spawn({
            let (engine, id) = (engine.clone(), id.clone());
            async move { engine.app_windows(&id).await }
        });
        cx.spawn(async move |this, cx| {
            let found = job.await.unwrap_or_else(|e| Err(e.to_string()));
            let _ = this.update(cx, |this, cx| {
                this.app_windows.insert(id, Some(found));
                cx.notify();
            });
        })
        .detach();
    }

    /// Opens one of a machine's apps' windows as a window of its own here.
    pub(super) fn open_app_window(
        &mut self,
        machine_id: String,
        app: crate::fleet::desktop::AppWindowInfo,
        cx: &mut Context<Self>,
    ) {
        let name = self
            .snapshot
            .machines
            .iter()
            .find(|m| m.id == machine_id)
            .map(|m| m.name.clone())
            .unwrap_or_else(|| machine_id.clone());
        super::desktop::open_app_window(self.engine.clone(), machine_id, app, name, cx);
    }

    /// Moves a machine's desktop into a window of its own (and out of this one).
    pub(super) fn pop_out_desktop(
        &mut self,
        machine_id: &str,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let display = self
            .desktops
            .get(machine_id)
            .and_then(|v| v.read(cx).display().map(str::to_string));
        let id = machine_id.to_string();
        super::theme::remember(cx, |a| a.desktops.retain(|d| *d != id));
        self.desktops.remove(machine_id);
        let name = self
            .snapshot
            .machines
            .iter()
            .find(|m| m.id == machine_id)
            .map(|m| m.name.clone())
            .unwrap_or_else(|| machine_id.to_string());
        super::desktop::open_window(
            self.engine.clone(),
            machine_id.to_string(),
            display,
            name,
            cx,
        );
        match self.route.clone() {
            Route::Desktop(_) => self.navigate(Route::Machine(machine_id.to_string()), window, cx),
            Route::Session(sid) => {
                if let Some(key) = self.page_split(&sid) {
                    self.split.remove(&key);
                }
                self.on_route_changed(window, cx);
            }
            _ => {}
        }
    }

    /// Shows or hides a machine's desktop next to a session's terminal.
    pub(super) fn toggle_split(
        &mut self,
        session_id: &str,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        match self.page_split(session_id) {
            Some(key) => {
                self.split.remove(&key);
            }
            None => {
                self.split.insert(session_id.to_string());
            }
        }
        self.on_route_changed(window, cx);
    }

    /// The desktop shown next to a session's terminal, if it's split.
    pub(super) fn split_desktop(
        &self,
        session_id: &str,
    ) -> Option<Entity<super::desktop::DesktopView>> {
        self.page_split(session_id)?;
        self.desktops
            .get(session_id.split('/').next().unwrap_or_default())
            .cloned()
    }

    fn render_page(&mut self, window: &mut Window, cx: &mut Context<Self>) -> AnyElement {
        // Settings is a dialog on top of whatever page is here, so the route
        // below is never Settings/About.
        match self.route.clone() {
            Route::Overview => self.render_overview(window, cx).into_any_element(),
            Route::Workflows => self.workflow.clone().into_any_element(),
            Route::Browser => self.render_browser_page(window, cx),
            Route::Jobs => self.render_jobs(cx).into_any_element(),
            Route::Workspaces => self.render_workspaces(cx).into_any_element(),
            Route::Boxes => self.render_boxes(cx).into_any_element(),
            Route::Runtime(page) => self.render_runtime_page(page, cx),
            Route::RuntimeDetail(detail) => self.render_runtime_detail_page(&detail, cx),
            Route::Workspace(id) => self.render_workspace(&id, cx),
            Route::Activity => self.render_activity(cx).into_any_element(),
            Route::Usage => self.render_usage(cx),
            Route::Run => self.render_run(window, cx),
            Route::Schedules => self.render_schedules(window, cx),
            Route::Machine(id) => self.render_machine(&id, cx),
            Route::Runner(id) => self.render_runner(&id, cx),
            Route::Session(id) => self.render_session(&id, window, cx),
            Route::Desktop(id) => self.render_desktop(&id, window, cx),
            Route::Logs(id) => match self.logs.get(&id).cloned() {
                Some(view) => view.into_any_element(),
                None => {
                    self.on_route_changed(window, cx);
                    div().into_any_element()
                }
            },
            Route::Services(id) => match self.service_pages.get(&id).cloned() {
                Some(view) => view.into_any_element(),
                None => {
                    self.on_route_changed(window, cx);
                    div().into_any_element()
                }
            },
            Route::About => self.render_about(cx),
            Route::Github | Route::GithubRepo(_) | Route::GithubItem(..) => {
                self.render_github(window, cx)
            }
            Route::Settings => match &self.settings {
                Some(page) => page.clone().into_any_element(),
                None => {
                    self.on_route_changed(window, cx);
                    div().into_any_element()
                }
            },
        }
    }
}

impl Render for Root {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        super::updates::rendered(self.engine.clone(),self.runtime.preferences_loaded() && self.snapshot.inventory.error.is_none() && self.snapshot.inventory.loaded_at.is_some(),window,cx);
        let update_blocking=super::updates::blocking(cx);
        if update_blocking.is_some(){window.focus(&self.focus);}
        if self.runtime.dialog == super::runtime::RuntimeDialog::None { self.runtime_dialog_seen = super::runtime::RuntimeDialog::None; }
        // A drag released outside the window never reaches `on_drop`.
        if self.sidebar_resizing && !cx.has_active_drag() {
            self.finish_sidebar_resize(cx);
        }
        if self.split_resizing && !cx.has_active_drag() {
            self.finish_split_resize(cx);
        }
        // Settings is a floating dialog now: the page and sidebar underneath
        // stay as they were, dimmed by the dialog's scrim.
        let show_sidebar = !self.sidebar_hidden;
        self.content_width = f32::from(window.viewport_size().width)
            - super::activity_bar::WIDTH
            - if show_sidebar { self.sidebar_width } else { 0. }
            - 56.;
        // Switching away with ⌘ held (⌘Tab): its release never arrives here.
        let was_active = std::mem::replace(&mut self.window_active, window.is_window_active());
        if was_active && !self.window_active {
            self.show_keys = false;
            self.keys_soon = None;
        }
        if std::mem::take(&mut self.refocus) {
            // Moved to another pane of a split: its terminal; else the page.
            match &self.route {
                Route::Session(id) if self.terminals.contains_key(id) => {
                    window.focus(&self.terminals[id].focus_handle(cx))
                }
                _ => window.focus(&self.focus),
            }
        }
        let window_height = f32::from(window.viewport_size().height);
        // Dialogs sit lower on tall windows and scroll when they don't fit.
        let modal_top = if window_height > 800. { 96. } else { 40. };
        let modal_max_height = (window_height - modal_top - 24.).max(200.);
        let page = self.render_page(window, cx);
        let modal = self.modal.as_ref().map(|m| match m {
            Modal::AddMachine(d) => d.clone().into_any_element(),
            Modal::Install(d) => d.clone().into_any_element(),
            Modal::Confirm(d) => d.clone().into_any_element(),
            Modal::NewWorkspace(d) => d.clone().into_any_element(),
            Modal::NewSession(d) => d.clone().into_any_element(),
            Modal::Copy(d) => d.clone().into_any_element(),
            Modal::Cloud(d) => d.clone().into_any_element(),
            Modal::Vm(d) => d.clone().into_any_element(),
            Modal::Schedule(d) => d.clone().into_any_element(),
            Modal::NewBox(d) => d.clone().into_any_element(),
            Modal::Move(d) => d.clone().into_any_element(),
            Modal::Rename(d) => d.clone().into_any_element(),
            Modal::AddDisplay(d) => d.clone().into_any_element(),
            Modal::MonitorPassword(d) => d.clone().into_any_element(),
            Modal::Power(d) => d.clone().into_any_element(),
            Modal::Licenses(d) => d.clone().into_any_element(),
        });
        let notice = self.render_notice(&theme, cx);
        let batch_bar = self.box_batch_bar(&theme, cx);
        let menu = self.render_menu(&theme, window, cx);
        let palette = self.render_palette(&theme, cx);

        div()
            .id("workspace")
            .key_context(WORKSPACE)
            .track_focus(&self.focus)
            .when(update_blocking.is_none(),|d|d
            .on_action(cx.listener(Self::check_now))
            .on_action(cx.listener(Self::sync_github))
            .on_action(cx.listener(Self::show_overview))
            .on_action(cx.listener(Self::show_jobs))
            .on_action(cx.listener(|this, _: &ShowWorkspaces, window, cx| {
                this.navigate(Route::Workspaces, window, cx)
            }))
            .on_action(cx.listener(|this, _: &ShowBoxes, window, cx| {
                this.navigate(Route::Boxes, window, cx)
            }))
            .on_action(cx.listener(|this, _: &ShowGithub, window, cx| {
                this.navigate(Route::Github, window, cx)
            }))
            .on_action(cx.listener(|this, _: &ShowUsage, window, cx| {
                this.navigate(Route::Usage, window, cx)
            }))
            .on_action(
                cx.listener(|this, _: &ShowRun, window, cx| this.navigate(Route::Run, window, cx)),
            )
            .on_action(cx.listener(|this, _: &ShowSchedules, window, cx| {
                this.navigate(Route::Schedules, window, cx)
            }))
            .on_action(cx.listener(|this, _: &ShowRuntime, window, cx| {
                this.navigate(Route::Runtime(this.runtime.last_page), window, cx)
            }))
            .on_action(cx.listener(|this, _: &ShowBrowser, window, cx| {
                this.navigate(Route::Browser, window, cx)
            }))
            .on_action(cx.listener(|this, _: &RuntimeNextFocus, window, cx| this.step_runtime_focus(false, window, cx)))
            .on_action(cx.listener(|this, _: &RuntimePrevFocus, window, cx| this.step_runtime_focus(true, window, cx)))
            .on_action(cx.listener(|this, _: &FocusRuntimeSearch, window, cx| {
                this.focus_runtime_search(window, cx);
            }))
            .on_action(cx.listener(|this, _: &RuntimeNextPage, window, cx| {
                this.runtime_step_page(1, window, cx)
            }))
            .on_action(cx.listener(|this, _: &RuntimePrevPage, window, cx| {
                this.runtime_step_page(-1, window, cx)
            }))
            .on_action(
                cx.listener(|this, _: &GoToMachine1, window, cx| this.go_to_machine(1, window, cx)),
            )
            .on_action(
                cx.listener(|this, _: &GoToMachine2, window, cx| this.go_to_machine(2, window, cx)),
            )
            .on_action(
                cx.listener(|this, _: &GoToMachine3, window, cx| this.go_to_machine(3, window, cx)),
            )
            .on_action(
                cx.listener(|this, _: &GoToMachine4, window, cx| this.go_to_machine(4, window, cx)),
            )
            .on_action(
                cx.listener(|this, _: &GoToMachine5, window, cx| this.go_to_machine(5, window, cx)),
            )
            .on_action(
                cx.listener(|this, _: &GoToMachine6, window, cx| this.go_to_machine(6, window, cx)),
            )
            .on_action(
                cx.listener(|this, _: &GoToMachine7, window, cx| this.go_to_machine(7, window, cx)),
            )
            .on_action(
                cx.listener(|this, _: &GoToMachine8, window, cx| this.go_to_machine(8, window, cx)),
            )
            .on_action(
                cx.listener(|this, _: &GoToMachine9, window, cx| this.go_to_machine(9, window, cx)),
            )
            .on_modifiers_changed(cx.listener(Self::modifiers_changed))
            .on_action(cx.listener(Self::open_settings))
            .on_action(cx.listener(Self::check_for_updates))
            .on_action(cx.listener(Self::show_shortcuts))
            .on_action(cx.listener(Self::focus_filter))
            .on_action(cx.listener(Self::go_back))
            .on_action(cx.listener(Self::go_forward))
            .on_action(cx.listener(Self::toggle_activity))
            .on_action(cx.listener(Self::add_machine))
            .on_action(cx.listener(Self::new_session))
            .on_action(
                cx.listener(|this, _: &SplitRight, window, cx| {
                    this.split_session(false, window, cx)
                }),
            )
            .on_action(
                cx.listener(|this, _: &SplitDown, window, cx| this.split_session(true, window, cx)),
            )
            .on_action(cx.listener(|this, _: &NextPane, window, cx| this.step_pane(1, window, cx)))
            .on_action(
                cx.listener(|this, _: &PreviousPane, window, cx| this.step_pane(-1, window, cx)),
            )
            .on_action(
                cx.listener(|this, _: &QuickOpen, window, cx| this.open_palette(false, window, cx)),
            )
            .on_action(cx.listener(|this, _: &CommandPalette, window, cx| {
                this.open_palette(true, window, cx)
            }))
            .on_action(cx.listener(|this, _: &ShowAbout, window, cx| {
                this.navigate(Route::About, window, cx)
            }))
            .on_action(cx.listener(|this, _: &SignInGitHub, window, cx| {
                // GitHub CLI's browser sign-in, in a terminal on this computer.
                match this
                    .snapshot
                    .machines
                    .iter()
                    .find(|m| m.host == "local")
                    .map(|m| m.id.clone())
                {
                    Some(id) => this.gh_cli_sign_in(&id, window, cx),
                    None => this.notify_user(
                        "请先将此电脑添加为机器（主机为 `local`），或在终端运行 `gh auth login`。",
                        true,
                        cx,
                    ),
                }
            }))
            .on_action(cx.listener(|this, _: &GrantGitHubAccess, window, cx| {
                this.run_gh_fix("auth refresh -h github.com -s admin:org", window, cx)
            }))
            .on_action(cx.listener(|this, _: &OpenLicenses, window, cx| {
                // The About tab lives inside Settings but its licenses are a
                // dialog of their own, stacked above the Settings popup.
                this.show_licenses_dialog(window, cx);
            }))
            .on_action(cx.listener(Self::dismiss))
            .on_drag_move(cx.listener(Self::resize_sidebar))
            .on_drop(cx.listener(|this, _: &DraggedSidebar, window, cx| {
                // Drag initiation consumes the first move; a quick drop may be the only update.
                this.sidebar_width = sidebar_width_at(f32::from(window.mouse_position().x));
                this.finish_sidebar_resize(cx);
                cx.notify();
            }))
            )
            .when(update_blocking.is_some(),|d|d
                .capture_key_down(|_,_,cx|cx.stop_propagation())
                .capture_key_up(|_,_,cx|cx.stop_propagation()))
            .relative()
            .flex()
            .size_full()
            .bg(theme.canvas)
            .when(super::frame::bordered(window), |d| {
                d.border_1().border_color(theme.border)
            })
            .text_color(theme.text)
            .font_family(ui_font())
            .text_size(px(13.))
            .child(self.render_activity_bar(window, cx))
            .when(show_sidebar, |d| d.child(self.render_sidebar(window, cx)))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .flex_1()
                    .min_w(px(0.))
                    .child(self.render_toolbar(window, cx))
                    .child(div().relative().flex_1().min_h(px(0.)).child(page).child(batch_bar)),
            )
            .when(show_sidebar, |d| d.child(self.sidebar_handle(&theme, cx)))
            .on_action(cx.listener(|this, _: &ToggleSidebar, _, cx| this.toggle_sidebar(cx)))
            .when(self.settings_popup_open, |d| {
                d.child(self.render_settings_popup(window, cx))
            })
            .children(notice)
            .children(menu)
            .children(palette)
            .when_some(modal, |d, modal| {
                d.child(
                    div()
                        .id("modal-layer")
                        .absolute()
                        .inset_0()
                        .bg(theme.scrim)
                        .flex()
                        .justify_center()
                        .pt(px(modal_top))
                        // Blocks the page; a click beside the dialog doesn't close it
                        // (and lose what was typed): Cancel, Escape or finishing it do.
                        .occlude()
                        .on_mouse_down(MouseButton::Left, super::frame::scrim_title_bar_drag)
                        .child(
                            div()
                                .id("modal")
                                .max_h(px(modal_max_height))
                                .overflow_y_scroll()
                                .rounded(crate::ui::kit::corner(10.))
                                .child(modal),
                        ),
                )
            })
            .when(
                self.active_container == RailContainer::Runtime
                    && self.runtime.dialog != super::runtime::RuntimeDialog::None,
                |d| d.child(self.render_runtime_modal(window, cx, modal_top, modal_max_height)),
            )
            .when_some(update_blocking,|d,message|d.child(
                div().id("update-restart-pending").absolute().inset_0().occlude().bg(theme.scrim)
                    .flex().items_center().justify_center()
                    .child(div().flex().flex_col().gap(px(16.)).max_w(px(540.)).p(px(24.)).bg(theme.canvas)
                        .rounded(kit::corner(12.)).text_color(theme.text)
                        .child(spinner("update-restart-spinner",24.,theme.text_muted)).child(message)
                        .child("正在确认应用与原有界面偏好，请稍候；尚未清理旧版。"))))
            // Over everything, dialogs too: the edges to resize the window from.
            .children(super::frame::resize_edges(window))
            .into_any_element()
    }
}

impl Focusable for Root {
    fn focus_handle(&self, _: &App) -> FocusHandle {
        self.focus.clone()
    }
}

/// What a sidebar section's + adds.
#[derive(Clone, Copy)]
enum SectionAdd {
    Machine,
}

pub(super) fn github_status(theme: &Theme, s: &Snapshot) -> (gpui::Hsla, String) {
    let g = &s.github;
    if g.token_source.is_empty() && !s.demo {
        (theme.warning, "GitHub 未连接".into())
    } else if !g.configured {
        (
            theme.warning,
            "未设置 GitHub 组织 · 使用上次检查结果".into(),
        )
    } else if g.scopes.iter().all(|sc| sc.error.is_some()) && !g.scopes.is_empty() {
        (
            theme.error,
            g.error.clone().unwrap_or_else(|| "GitHub 错误".into()),
        )
    } else if g.live {
        (
            theme.success,
            format!("实时 · 同步于 {}", format::ago(g.last_sync_at)),
        )
    } else {
        (theme.text_placeholder, "正在连接 GitHub…".into())
    }
}

/// (section, title) for the toolbar.
fn route_title(s: &Snapshot, route: &Route) -> (Option<&'static str>, String) {
    match route {
        Route::Overview => (None, labels::OVERVIEW.into()),
        Route::Jobs => (None, labels::JOBS.into()),
        Route::Workspaces => (Some(labels::BOXES), labels::WORKSPACES.into()),
        Route::Workflows => (None, labels::WORKFLOW.into()),
        Route::Browser => (None, labels::BROWSER.into()),
        Route::Boxes => (None, labels::BOXES.into()),
        Route::Activity => (None, labels::ACTIVITY.into()),
        Route::Usage => (None, labels::USAGE.into()),
        Route::Run => (None, labels::RUN.into()),
        Route::Schedules => (None, labels::SCHEDULES.into()),
        Route::Runtime(page) => (Some(labels::RUNTIME), page.title().into()),
        Route::RuntimeDetail(detail) => (
            Some(labels::RUNTIME),
            format!("{} / {}", detail.parent().title(), detail.key()),
        ),
        Route::Workspace(id) => (
            Some(labels::WORKSPACES),
            s.workspaces
                .iter()
                .find(|w| &w.id == id)
                .map(|w| w.name.clone())
                .unwrap_or_else(|| id.clone()),
        ),
        Route::Settings => (None, labels::SETTINGS.into()),
        Route::About => (None, "关于".into()),
        Route::Github => (None, labels::GITHUB.into()),
        Route::GithubRepo(name) => (Some(labels::GITHUB), name.clone()),
        Route::GithubItem(repo, n) => (Some(labels::GITHUB), format!("{repo} #{n}")),
        Route::Machine(id) => (
            Some("机器"),
            s.machines
                .iter()
                .find(|m| &m.id == id)
                .map(|m| m.name.clone())
                .unwrap_or_else(|| id.clone()),
        ),
        Route::Session(id) => {
            let x = s.sessions.iter().find(|x| &x.id == id);
            let section = if x.is_some_and(|x| x.box_id.is_some()) {
                labels::BOXES
            } else {
                "会话"
            };
            (
                Some(section),
                x.map(|x| x.title.clone()).unwrap_or_else(|| id.clone()),
            )
        }
        Route::Desktop(id) => (
            Some("桌面"),
            s.machines
                .iter()
                .find(|m| &m.id == id)
                .map(|m| m.name.clone())
                .unwrap_or_else(|| id.clone()),
        ),
        Route::Logs(id) => (
            Some("日志"),
            s.machines
                .iter()
                .find(|m| &m.id == id)
                .map(|m| m.name.clone())
                .unwrap_or_else(|| id.clone()),
        ),
        Route::Services(id) => (
            Some("服务"),
            s.machines
                .iter()
                .find(|m| &m.id == id)
                .map(|m| m.name.clone())
                .unwrap_or_else(|| id.clone()),
        ),
        Route::Runner(id) => {
            let r = s.runners.iter().find(|r| &r.id == id);
            let machine = r
                .and_then(|r| r.machine_id.as_deref())
                .and_then(|mid| s.machines.iter().find(|m| m.id == mid));
            (
                Some(if machine.is_some() {
                    "Runner"
                } else {
                    labels::GITHUB
                }),
                r.map(|r| r.name.clone()).unwrap_or_else(|| id.clone()),
            )
        }
    }
}

/// "build (macos-arm64)" -> "build (macos-arm6…" when longer than `max` characters.
fn ellipsize(s: &str, max: usize) -> String {
    if s.chars().count() <= max {
        s.to_string()
    } else {
        format!("{}…", s.chars().take(max - 1).collect::<String>())
    }
}

/// A tooltip with its shortcut, when it has one: "返回  ⌘[".
fn tip(text: &str, keys: &str) -> String {
    if keys.is_empty() {
        text.to_string()
    } else {
        format!("{text}  {keys}")
    }
}

/// The sidebar's tree: each machine's line runs down from the middle of its
/// icon, and every row under it (its sessions, desktop, runners, the machines
/// on it) branches off that line. A top-level machine's icon is centred at
/// `RAIL_0` (margin 10 + padding 8 + half its 30px tile); the rows under it
/// start `BRANCH` past its line, so their icons (16px, after `CHILD_PAD`)
/// centre one `LEVEL` further right, where their own lines run.
const RAIL_0: f32 = 33.;
const LEVEL: f32 = 26.;
const BRANCH: f32 = 12.;
/// The left padding of a row under a machine, and its height.
pub(super) const CHILD_PAD: f32 = 6.;
const CHILD_H: f32 = 26.;

/// The tree's lines: quieter than text, plainer than a border.
fn tree_color(theme: &Theme) -> gpui::Hsla {
    theme.text_placeholder.opacity(0.45)
}

/// Where the line of a machine at `level` runs: down the middle of its icon.
fn tree_x(level: usize) -> f32 {
    RAIL_0 + LEVEL * level as f32
}

/// How far the rows under a machine at `level` are moved right (their own
/// margin is 10), so they start just past its line's branches.
fn child_indent(level: usize) -> f32 {
    tree_x(level) + BRANCH - 10.
}

/// Where a machine sits in the sidebar's tree.
#[derive(Clone, Default)]
struct TreePos {
    /// 0: a machine of its own; 1: on one of those; ...
    depth: usize,
    /// The last machine under its host (its line ends here).
    last: bool,
    /// Machines run on it (a line goes down past its own rows to them).
    has_kids: bool,
    /// Levels whose line passes by its rows (an ancestor has more below).
    rails: Vec<usize>,
    /// The machines it's under, nearest first.
    ancestors: Vec<String>,
}

/// Each machine's place in the tree, for the sidebar's order (`machine_order`).
fn sidebar_tree(s: &Snapshot, order: &[&Machine]) -> HashMap<String, TreePos> {
    let host = |m: &Machine| Root::host_in_sidebar(s, m);
    let mut out: HashMap<String, TreePos> = HashMap::new();
    for m in order {
        let mut pos = TreePos {
            has_kids: order
                .iter()
                .any(|c| host(c).as_deref() == Some(m.id.as_str())),
            ..Default::default()
        };
        if let Some(h) = host(m)
            && let Some(hp) = out.get(&h).cloned()
        {
            let siblings: Vec<&&Machine> = order
                .iter()
                .filter(|c| host(c).as_deref() == Some(h.as_str()))
                .collect();
            pos.depth = hp.depth + 1;
            pos.last = siblings.last().is_some_and(|c| c.id == m.id);
            pos.rails = hp.rails.clone();
            if hp.depth > 0 && !hp.last {
                pos.rails.push(hp.depth - 1);
            }
            pos.ancestors = std::iter::once(h.clone())
                .chain(hp.ancestors.iter().cloned())
                .collect();
        }
        out.insert(m.id.clone(), pos);
    }
    out
}

/// A sidebar row in the tree: indented, with the lines of the machines
/// above passing by on its left, and the branch from its machine's line
/// into it (`elbow`: that line's level, and whether it's the last row there).
fn tree_row(
    theme: &Theme,
    row: AnyElement,
    indent: f32,
    rails: &[usize],
    elbow: Option<(usize, bool)>,
    height: f32,
) -> AnyElement {
    if indent == 0. && rails.is_empty() && elbow.is_none() {
        return row;
    }
    let x = tree_x;
    let color = tree_color(theme);
    let line = |left: f32| {
        div()
            .absolute()
            .left(px(left))
            .top_0()
            .bottom_0()
            .w(px(1.))
            .bg(color)
    };
    div()
        .relative()
        .pl(px(indent))
        .overflow_hidden()
        .child(row)
        .children(rails.iter().map(|l| line(x(*l)).into_any_element()))
        .children(elbow.map(|(level, last)| {
            let mid = height / 2.;
            div()
                .absolute()
                .top_0()
                .left(px(x(level)))
                .w(px(BRANCH - 2.))
                .h(px(mid))
                .border_l_1()
                .border_b_1()
                .rounded_bl(crate::ui::kit::corner(5.))
                .border_color(color)
                // Not the last: the line goes on down past it.
                .when(!last, |d| {
                    d.child(
                        div()
                            .absolute()
                            .left(px(-1.))
                            .top(px(mid))
                            .w(px(1.))
                            .h(px(height - mid))
                            .bg(color),
                    )
                })
                .into_any_element()
        }))
        .into_any_element()
}
