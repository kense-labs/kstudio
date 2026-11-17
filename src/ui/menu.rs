//! Right-click menus for machines, runners, sessions and repositories.

use gpui::{
    AnyElement, ClipboardItem, Context, FontWeight, MouseButton, Pixels, Point, Window, anchored,
    deferred, div, prelude::*, px,
};

use super::kit::{self, icon};
use super::root::{Root, Route};
use super::theme::Theme;
use crate::fleet::sessions::{AGENTS, StartSession};
use crate::ops::RunnerAction;

pub enum MenuTarget {
    Machine(String),
    /// A machine page's ··· menu: what isn't on the page (install a runner, remove it).
    MachineMore(String),
    /// A runner, by id ("beelink/beelink-01").
    Runner(String),
    /// A queued or running job, by GitHub id.
    Job(u64),
    Session(String),
    /// The things to ask a session's agent (commit, open a pull request, ...).
    SessionActions(String),
    /// The agents a session's work can be handed to.
    Handoff(String),
    /// A GitHub repository, "owner/name".
    Repo(String),
    /// An issue or pull request.
    Item {
        repo: String,
        number: u64,
        pull: bool,
        url: String,
    },
    /// The GitHub accounts to switch between.
    GithubAccounts,
    /// An agent workspace, by id.
    Workspace(String),
    /// One of a machine's monitors.
    Display {
        machine: String,
        display: String,
    },
    /// A machine's apps' windows, to open one here.
    Apps(String),
    /// The editors to open a machine's folder in.
    Editors {
        machine: String,
        path: String,
    },
    /// A runtime resource row (container, image, volume, network, build).
    RuntimeResource { kind: String, name: String },
    RuntimeImageActions,
    /// The toolbar's Sort & Filter menu for one runtime table.
    RuntimeSort {
        title: &'static str,
        columns: &'static [&'static str],
        show_stopped: Option<bool>,
    },
}

impl MenuTarget {
    fn uses_runtime_icons(&self) -> bool {
        matches!(self, Self::RuntimeResource { .. } | Self::RuntimeImageActions | Self::RuntimeSort { .. })
    }
}

pub struct ContextMenu {
    pub target: MenuTarget,
    pub focus: gpui::FocusHandle,
    focus_pending: bool,
    /// Where the click was, in window coordinates.
    pub position: Point<Pixels>,
}

#[derive(Clone)]
enum Action {
    NewTerminal(String),
    ShowDesktop(String),
    /// The machine's own remote desktop (RDP, VNC), in this computer's app for it.
    OpenRemoteDesktop(String),
    ShowLogs(String),
    ShowServices(String),
    CopyFiles(String),
    NewAgent(String, &'static str),
    Check(String),
    /// Connect to (true) or disconnect from (false) a machine.
    Connect(String, bool),
    /// A machine's folder, in an editor (by id).
    OpenInEditor(String, String, &'static str),
    /// Wake on LAN.
    Wake(String),
    /// The Run page, with just this machine picked.
    RunOn(String),
    InstallRunner(String),
    Remove(String),
    Runner(String, RunnerAction),
    RemoveRunner(String),
    FavoriteMachine(String, bool),
    CloudPower(String, bool),
    /// Start (true) or stop a VM or container that runs on another machine.
    MachinePower(String, bool),
    /// Asks first, then shuts a machine down or restarts it.
    OsPower(String, crate::ops::OsPower),
    /// The New VM dialog, for this machine.
    NewVm(String),
    /// The New schedule dialog, for this machine.
    NewSchedule(String),
    ShowRunner(String),
    /// Install a runner with these labels on this machine.
    InstallWith(String, Vec<String>),
    CancelRun(u64),
    CopyAttach(String),
    Restart(String),
    End(String),
    Favorite(String, bool),
    OpenUrl(String),
    CopyUrl(String),
    /// Sort a runtime resource table by a column (same toggle as a header click).
    RuntimeSort(&'static str, usize),
    /// Show or hide stopped containers.
    RuntimeShowStopped(bool),
    RuntimeImageTask(super::runtime::ImageTask, Option<String>),
    RuntimeRunImage(String),
    RuntimeRemoveImage(String),
    RuntimeTask(super::runtime::ResourceTask, Option<String>),
    RuntimeCommand(Vec<String>),
    ItemToAgent(String, u64, super::github::Handoff),
    UseAccount(String, Option<String>),
    WorkspaceSession(String),
    DeleteWorkspace(String),
    AddAccount,
    RenameMachine(String),
    RenameSession(String),
    /// One of the session actions (sessions::actions), for a session.
    SessionAction(String, &'static str),
    /// A session's work, to this agent.
    Handoff(String, &'static str),
    /// A session's work, to another machine (the Move dialog).
    MoveTo(String, String),
    /// Settings, where the actions' prompts are.
    EditPrompts,
    AddDisplay(String),
    ShowDisplay(String, String),
    /// One of a machine's apps' windows, as a window of its own here.
    OpenApp(String, crate::fleet::desktop::AppWindowInfo),
    RenameDisplay(String, String),
    RemoveDisplay(String, String),
    /// A monitor's size or scale.
    SetDisplay(String, String, Option<(u32, u32)>, Option<f64>),
}

enum Item {
    Action {
        label: String,
        glyph: Glyph,
        action: Action,
        danger: bool,
    },
    /// An action that can't be done right now: shown dimmed, not clickable.
    Off {
        label: String,
        glyph: Glyph,
    },
    /// Text that isn't clickable.
    Note(String),
    Separator,
}

enum Glyph {
    Icon(&'static str),
    Agent(&'static str),
    /// An app's own icon (a PNG file), else this glyph.
    App(Option<std::path::PathBuf>, &'static str),
    /// The one picked (a plain check).
    Selected,
    None,
}

fn runtime_query_command(kind: &str, name: &str, file: Option<&str>) -> Option<String> {
    let argv: Vec<&str> = match kind {
        "container" => vec!["inspect", name], "image" => vec!["image-inspect", name],
        "network" => vec!["network", "inspect", name], "volume" => vec!["volume", "inspect", name],
        "snapshot" => vec!["snapshot", "inspect", name], "pool" => vec!["pool", "status", "--json"],
        "compose" => vec!["compose", "-p", name, "-f", file?, "ps"],
        _ => return None,
    };
    Some(format!("kbox {}", argv.iter().map(|arg| crate::ops::remote::sh_quote(arg)).collect::<Vec<_>>().join(" ")))
}

/// The things to ask a session's agent: the ones that fit its branch, the
/// others dimmed, then where to change their prompts. Grouped with a short
/// context title so the popover reads as that session's actions.
fn session_actions(x: &crate::fleet::sessions::SessionInfo) -> Vec<Item> {
    use crate::fleet::sessions::actions::ACTIONS;

    let item_for = |a: &crate::fleet::sessions::actions::SessionAction| match a.fits(x.git.as_ref())
    {
        true => Item::Action {
            label: a.label_for(x.git.as_ref()),
            glyph: Glyph::Icon(a.icon),
            action: Action::SessionAction(x.id.clone(), a.id),
            danger: false,
        },
        false => Item::Off {
            label: a.label.to_string(),
            glyph: Glyph::Icon(a.icon),
        },
    };
    let push_group = |items: &mut Vec<Item>, ids: &[&str]| {
        for id in ids {
            if let Some(a) = ACTIONS.iter().find(|a| a.id == *id) {
                items.push(item_for(a));
            }
        }
    };

    let header = match x.title.trim() {
        "" => "会话操作".to_string(),
        t => t.to_string(),
    };
    let mut items = vec![Item::Note(header)];
    // Git → review → merge/wrap-up → settings.
    push_group(&mut items, &["commit", "commit_push", "pull_request"]);
    items.push(Item::Separator);
    push_group(&mut items, &["review", "fix_comments"]);
    items.push(Item::Separator);
    push_group(&mut items, &["conflicts", "recap"]);
    items.push(Item::Separator);
    items.push(Item::Action {
        label: "编辑提示词…".into(),
        glyph: Glyph::Icon("pencil"),
        action: Action::EditPrompts,
        danger: false,
    });
    items
}

/// One item per editor here ("Zed", or "Open in Zed" when `long`), each with its app's icon.
fn editor_items(chosen: &str, machine: &str, path: &str, long: bool) -> Vec<Item> {
    crate::fleet::editor::by_preference(chosen)
        .into_iter()
        .map(|e| Item::Action {
            label: if long {
                format!("在 {} 中打开", e.name)
            } else {
                e.name.to_string()
            },
            glyph: Glyph::App(crate::fleet::editor::icon(e.id), "code"),
            action: Action::OpenInEditor(machine.to_string(), path.to_string(), e.id),
            danger: false,
        })
        .collect()
}

/// Restart and Shut down, for a machine that's up (this computer has its own
/// menu for that). A cloud machine powers off, and a VM stops, through their own items.
fn os_power_items(m: &crate::fleet::model::Machine, busy: bool) -> Vec<Item> {
    if m.local || m.status != "online" {
        return Vec::new();
    }
    let item =
        |label: &str, icon: &'static str, action: crate::ops::OsPower, danger: bool| match busy {
            true => Item::Off {
                label: label.into(),
                glyph: Glyph::Icon(icon),
            },
            false => Item::Action {
                label: label.into(),
                glyph: Glyph::Icon(icon),
                action: Action::OsPower(m.id.clone(), action),
                danger,
            },
        };
    let mut items = vec![item(
        "重新启动…",
        "rotate-ccw",
        crate::ops::OsPower::Restart,
        false,
    )];
    if m.cloud.is_none() && !m.parent.as_ref().is_some_and(|p| p.container.is_some()) {
        items.push(item("关机…", "power", crate::ops::OsPower::Shutdown, true));
    }
    items
}

impl Root {
    /// The editors to open a machine's folder in, as a menu where the click was
    /// (or straight in the only one there is).
    pub(super) fn pick_editor(
        &mut self,
        machine: &str,
        path: &str,
        position: Point<Pixels>,
        cx: &mut Context<Self>,
    ) {
        let editors = crate::fleet::editor::installed();
        match editors.as_slice() {
            [only] => self.open_in_editor(machine, path, only.id, cx),
            _ => self.open_menu(
                MenuTarget::Editors {
                    machine: machine.to_string(),
                    path: path.to_string(),
                },
                position,
                cx,
            ),
        }
    }

    pub(super) fn open_menu(
        &mut self,
        target: MenuTarget,
        position: Point<Pixels>,
        cx: &mut Context<Self>,
    ) {
        self.context_menu = Some(ContextMenu { target, position, focus: cx.focus_handle(), focus_pending: true });
        cx.notify();
    }

    fn menu_items(&self, cx: &gpui::App) -> Vec<Item> {
        let Some(menu) = &self.context_menu else {
            return Vec::new();
        };
        let s = &self.snapshot;
        let act = |label: &str, icon_name: &'static str, action: Action| Item::Action {
            label: label.into(),
            glyph: Glyph::Icon(icon_name),
            action,
            danger: false,
        };
        match &menu.target {
            MenuTarget::RuntimeImageActions => {
                use super::runtime::ImageTask;
                let mut items = vec![
                    act("登录镜像仓库…", ImageTask::Login.icon(), Action::RuntimeImageTask(ImageTask::Login, None)),
                    act("登出镜像仓库…", ImageTask::Logout.icon(), Action::RuntimeImageTask(ImageTask::Logout, None)),
                    Item::Separator,
                ];
                for task in [ImageTask::Prune, ImageTask::PruneAll] {
                    items.push(Item::Action {
                        label: format!("{}…", task.action().0),
                        glyph: Glyph::Icon(task.icon()),
                        action: Action::RuntimeImageTask(task, None),
                        danger: true,
                    });
                }
                items
            }
            MenuTarget::RuntimeSort {
                title,
                columns,
                show_stopped,
            } => {
                let mut items: Vec<Item> = columns
                    .iter()
                    .enumerate()
                    .map(|(i, label)| {
                        act(
                            &format!("按 {label} 排序"),
                            "sliders-horizontal",
                            Action::RuntimeSort(*title, i),
                        )
                    })
                    .collect();
                if let Some(on) = show_stopped {
                    items.push(Item::Separator);
                    items.push(act(
                        if *on {
                            "隐藏已停止容器"
                        } else {
                            "显示已停止容器"
                        },
                        "box",
                        Action::RuntimeShowStopped(!*on),
                    ));
                }
                items
            }
            MenuTarget::RuntimeResource { kind, name } => {
                let engine = crate::runtime::BACKEND_LABEL;
                let mut items = Vec::new();
                if kind == "image" {
                    use super::runtime::ImageTask;
                    items.extend([
                        act("运行容器…", "play", Action::RuntimeRunImage(name.clone())),
                        act("推送镜像…", ImageTask::Push.icon(), Action::RuntimeImageTask(ImageTask::Push, Some(name.clone()))),
                        act("添加标签…", ImageTask::Tag.icon(), Action::RuntimeImageTask(ImageTask::Tag, Some(name.clone()))),
                        Item::Separator,
                        Item::Action {
                            label: "删除镜像…".into(),
                            glyph: Glyph::Icon("trash-2"),
                            action: Action::RuntimeRemoveImage(name.clone()),
                            danger: true,
                        },
                        Item::Separator,
                    ]);
                }
                use super::runtime::ResourceTask;
                let tasks: &[ResourceTask] = match kind.as_str() {
                    "network" => &[ResourceTask::NetworkConnect, ResourceTask::NetworkDisconnect, ResourceTask::NetworkRemove],
                    "volume" => &[ResourceTask::VolumeRemove],
                    "snapshot" => &[ResourceTask::SnapshotRestore, ResourceTask::SnapshotRemove],
                    "compose" => &[ResourceTask::ComposeUp, ResourceTask::ComposeConfig, ResourceTask::ComposeStop, ResourceTask::ComposeRestart, ResourceTask::ComposeLogs, ResourceTask::ComposeDown],
                    "pool" => &[ResourceTask::PoolStop],
                    _ => &[],
                };
                for task in tasks {
                    items.push(if let Some(reason) = self.resource_task_reason(*task, Some(name)) {
                        Item::Off { label: format!("{} · {reason}", task.action().0), glyph: Glyph::Icon(task.icon()) }
                    } else { Item::Action {
                        label: format!("{}…", task.action().0), glyph: Glyph::Icon(task.icon()),
                        action: Action::RuntimeTask(*task, Some(name.clone())), danger: task.action().3,
                    }});
                }
                if !tasks.is_empty() { items.push(Item::Separator); }
                if kind == "container" {
                    let record = self.runtime.data.boxes.iter().find(|b| b.label() == name);
                    for (label, verb) in [("启动", "start"), ("停止", "stop"), ("重启", "restart"), ("暂停", "pause"), ("继续运行", "unpause"), ("强制停止", "kill"), ("删除容器", "rm")] {
                        let glyph = Glyph::Icon(super::runtime::action_icon(label).unwrap_or("box"));
                        if let Some(reason) = super::runtime::box_action_reason(record, verb, self.runtime.busy) {
                            items.push(Item::Off { label: format!("{label} · {reason}"), glyph });
                        } else {
                            let argv = if verb == "rm" { vec!["rm".into(), "-f".into(), name.clone()] } else { vec![verb.into(), name.clone()] };
                            items.push(Item::Action { label: format!("{label}…"), glyph, action: Action::RuntimeCommand(argv), danger: matches!(verb, "kill" | "rm") });
                        }
                    }
                    if let Some(reason) = self.resource_task_reason(ResourceTask::SnapshotCreate, Some(name)) {
                        items.push(Item::Off { label: format!("创建快照 · {reason}"), glyph: Glyph::Icon(ResourceTask::SnapshotCreate.icon()) });
                    } else {
                        items.push(act("创建快照…", ResourceTask::SnapshotCreate.icon(), Action::RuntimeTask(ResourceTask::SnapshotCreate, Some(name.clone()))));
                    }
                    items.push(Item::Separator);
                }
                items.push(act("复制名称", "copy", Action::CopyUrl(name.clone())));
                let command = runtime_query_command(kind, name, self.runtime.compose_files.get(name).map(String::as_str));
                if let Some(command) = command {
                    items.push(act("复制查询命令", "terminal", Action::CopyUrl(command)));
                } else if kind == "compose" {
                    items.push(Item::Off { label: "查询命令 · 请先关联配置文件".into(), glyph: Glyph::Icon("terminal") });
                }
                let quoted = crate::ops::remote::sh_quote(name);
                if kind == "container" {
                    items.push(act("复制日志命令", "scroll-text", Action::CopyUrl(format!("{engine} logs -f --tail 100 {quoted}"))));
                } else if kind == "image" {
                    items.push(act("复制层历史命令", "layers", Action::CopyUrl(format!("{engine} history {quoted}"))));
                } else if kind == "build" {
                    if let Some(build) = self.runtime.build_history.records().iter().find(|b| b.id == *name) {
                        if !build.argv.is_empty() {
                            items.push(act("重新构建", super::runtime::ImageTask::Build.icon(), Action::RuntimeCommand(build.argv.clone())));
                        }
                    }
                }
                items
            }
            MenuTarget::Machine(id) => {
                let Some(m) = s.machines.iter().find(|m| &m.id == id) else {
                    return Vec::new();
                };
                let mut items = Vec::new();
                if !m.host.is_empty() {
                    // Asleep: wake it first.
                    if m.status == "offline"
                        && super::format::is_just_offline(m)
                        && self.engine.can_wake(&m.id)
                    {
                        items.push(act("唤醒", "power", Action::Wake(id.clone())));
                        items.push(Item::Separator);
                    }
                    // Disconnected on purpose: connecting comes first.
                    if m.is_disconnected() {
                        items.push(act("连接", "plug", Action::Connect(id.clone(), true)));
                        items.push(Item::Separator);
                    }
                    // These need the machine up: dimmed while it's off, unreachable or disconnected.
                    let up = !m.is_down();
                    let needs_up = |item: Item| match item {
                        Item::Action { label, glyph, .. } if !up => Item::Off { label, glyph },
                        other => other,
                    };
                    items.push(needs_up(act(
                        "新建终端",
                        "square-terminal",
                        Action::NewTerminal(id.clone()),
                    )));
                    for a in AGENTS
                        .iter()
                        .filter(|a| a.id != "shell" && m.agents.iter().any(|i| i == a.id))
                    {
                        items.push(needs_up(Item::Action {
                            label: format!("新建 {} 会话…", a.name),
                            glyph: Glyph::Agent(a.id),
                            action: Action::NewAgent(id.clone(), a.id),
                            danger: false,
                        }));
                    }
                    if super::format::has_desktop(m) && !m.local {
                        items.push(needs_up(act(
                            "显示桌面",
                            "monitor",
                            Action::ShowDesktop(id.clone()),
                        )));
                    }
                    if super::format::has_desktop(m) && !m.local && !s.demo {
                        items.push(needs_up(act(
                            crate::fleet::remote_desktop::open_label(&m.platform),
                            "external-link",
                            Action::OpenRemoteDesktop(id.clone()),
                        )));
                    }
                    if super::format::has_desktop(m)
                        && !s.demo
                        && !m.platform.starts_with("windows")
                    {
                        items.push(needs_up(act(
                            "添加虚拟显示器…",
                            "monitor",
                            Action::AddDisplay(id.clone()),
                        )));
                    }
                    items.push(needs_up(act(
                        "日志",
                        "scroll-text",
                        Action::ShowLogs(id.clone()),
                    )));
                    items.push(needs_up(act(
                        "服务",
                        "layers",
                        Action::ShowServices(id.clone()),
                    )));
                    items.push(needs_up(act(
                        "复制文件…",
                        "folder",
                        Action::CopyFiles(id.clone()),
                    )));
                    items.push(needs_up(act("运行命令…", "zap", Action::RunOn(id.clone()))));
                    items.push(Item::Separator);
                    if !m.is_disconnected() {
                        items.push(act("刷新", "refresh-cw", Action::Check(id.clone())));
                    }
                    items.push(needs_up(act(
                        "安装 Runner…",
                        "plus",
                        Action::InstallRunner(id.clone()),
                    )));
                    if !m.is_disconnected() && !m.local {
                        items.push(act(
                            "断开连接",
                            "unplug",
                            Action::Connect(id.clone(), false),
                        ));
                    }
                    items.push(Item::Separator);
                }
                items.push(act("重命名…", "pencil", Action::RenameMachine(id.clone())));
                if Root::is_favorite(cx, id) {
                    items.push(act(
                        "取消收藏",
                        "star",
                        Action::FavoriteMachine(id.clone(), false),
                    ));
                } else {
                    items.push(act(
                        "添加到收藏",
                        "star",
                        Action::FavoriteMachine(id.clone(), true),
                    ));
                }
                items.push(Item::Separator);
                // A cloud machine is powered and destroyed; removing it alone would leave it running (and billed).
                if m.cloud.is_some() {
                    let off = m.status == "offline";
                    let busy = s.operations.iter().any(|o| {
                        o.status == "running"
                            && o.machine_id.as_deref() == Some(id.as_str())
                            && o.kind != "logs"
                    });
                    let label = if off { "开机" } else { "关机" };
                    items.push(if busy {
                        Item::Off {
                            label: label.into(),
                            glyph: Glyph::Icon("power"),
                        }
                    } else {
                        act(label, "power", Action::CloudPower(id.clone(), off))
                    });
                    items.extend(os_power_items(m, busy));
                    items.push(Item::Action {
                        label: "销毁…".into(),
                        glyph: Glyph::Icon("trash-2"),
                        action: Action::Remove(id.clone()),
                        danger: true,
                    });
                } else {
                    // A VM or container on another machine: started and stopped there.
                    if let Some(p) = m.parent.as_ref().filter(|p| {
                        p.container.is_some()
                            && s.machines
                                .iter()
                                .any(|h| h.id == p.machine_id && !h.is_down())
                    }) {
                        let running = p.container_state.as_deref() == Some("running");
                        let busy = s.operations.iter().any(|o| {
                            o.status == "running"
                                && o.machine_id.as_deref() == Some(id.as_str())
                                && o.kind != "logs"
                        });
                        let label = if running { "停止" } else { "启动" };
                        items.push(if busy {
                            Item::Off {
                                label: label.into(),
                                glyph: Glyph::Icon("power"),
                            }
                        } else {
                            act(label, "power", Action::MachinePower(id.clone(), !running))
                        });
                    }
                    if m.status == "online" {
                        items.push(act(
                            "在此新建计划任务…",
                            "clock",
                            Action::NewSchedule(id.clone()),
                        ));
                    }
                    // A machine that can run VMs: make one here.
                    if self
                        .engine
                        .vm_options()
                        .hosts
                        .iter()
                        .any(|h| &h.machine_id == id && !h.systems.is_empty())
                    {
                        items.push(act("在此新建虚拟机…", "box", Action::NewVm(id.clone())));
                    }
                    let busy = s.operations.iter().any(|o| {
                        o.status == "running"
                            && o.machine_id.as_deref() == Some(id.as_str())
                            && o.kind != "logs"
                    });
                    items.extend(os_power_items(m, busy));
                    // A VM KStudio made goes with its container and disk.
                    let label = if m.vm.is_some() {
                        "销毁…"
                    } else {
                        "从 KStudio 中移除…"
                    };
                    items.push(Item::Action {
                        label: label.into(),
                        glyph: Glyph::Icon("trash-2"),
                        action: Action::Remove(id.clone()),
                        danger: true,
                    });
                }
                items
            }
            MenuTarget::MachineMore(id) => {
                let Some(m) = s.machines.iter().find(|m| &m.id == id) else {
                    return Vec::new();
                };
                let busy = s.operations.iter().any(|o| {
                    o.status == "running"
                        && o.machine_id.as_deref() == Some(id.as_str())
                        && o.kind != "logs"
                });
                let install = "安装 Runner…";
                let mut items = vec![match m.host.is_empty() || busy || m.is_down() {
                    true => Item::Off {
                        label: install.into(),
                        glyph: Glyph::Icon("plus"),
                    },
                    false => act(install, "plus", Action::InstallRunner(id.clone())),
                }];
                items.push(Item::Separator);
                let power = os_power_items(m, busy);
                if !power.is_empty() {
                    items.extend(power);
                    items.push(Item::Separator);
                }
                // A cloud machine or a VM KStudio made goes with its disk.
                let label = if m.cloud.is_some() || m.vm.is_some() {
                    "销毁…"
                } else {
                    "从 KStudio 中移除…"
                };
                items.push(Item::Action {
                    label: label.into(),
                    glyph: Glyph::Icon("trash-2"),
                    action: Action::Remove(id.clone()),
                    danger: true,
                });
                items
            }
            MenuTarget::Runner(id) => {
                let Some(r) = s.runners.iter().find(|r| &r.id == id) else {
                    return Vec::new();
                };
                let mut items = Vec::new();
                // Start, stop and the rest need its machine (GitHub-only runners can only be removed).
                if r.local.is_some() && r.machine_id.is_some() {
                    let running = r.local.as_ref().is_some_and(|l| l.listener);
                    if running {
                        items.push(act(
                            "停止",
                            "square",
                            Action::Runner(id.clone(), RunnerAction::Stop),
                        ));
                    } else {
                        items.push(act(
                            "启动",
                            "play",
                            Action::Runner(id.clone(), RunnerAction::Start),
                        ));
                    }
                    items.push(act(
                        "重新启动",
                        "rotate-ccw",
                        Action::Runner(id.clone(), RunnerAction::Restart),
                    ));
                    items.push(act(
                        "查看日志",
                        "scroll-text",
                        Action::Runner(id.clone(), RunnerAction::Logs),
                    ));
                    items.push(Item::Separator);
                }
                if let Some(job) = r
                    .job_id
                    .and_then(|j| s.jobs.running.iter().find(|x| x.id == j))
                {
                    items.push(act(
                        "在 GitHub 上打开其任务",
                        "external-link",
                        Action::OpenUrl(job.url.clone()),
                    ));
                }
                if let Some(url) = r.github.as_ref().and_then(runner_settings_url) {
                    items.push(act(
                        "在 GitHub 上打开",
                        "agent-github",
                        Action::OpenUrl(url),
                    ));
                }
                items.push(act("复制名称", "copy", Action::CopyUrl(r.name.clone())));
                items.push(Item::Separator);
                items.push(Item::Action {
                    label: "移除 Runner…".into(),
                    glyph: Glyph::Icon("trash-2"),
                    action: Action::RemoveRunner(id.clone()),
                    danger: true,
                });
                items
            }
            MenuTarget::Job(id) => {
                let Some(j) = s
                    .jobs
                    .queued
                    .iter()
                    .chain(s.jobs.running.iter())
                    .find(|j| j.id == *id)
                else {
                    return Vec::new();
                };
                let mut items = Vec::new();
                if let Some(rid) = &j.runner_id {
                    items.push(act(
                        "查看其 Runner",
                        "server",
                        Action::ShowRunner(rid.clone()),
                    ));
                }
                // Stuck: a runner with what it needs, on a machine of the right OS and CPU.
                if j.status != "in_progress" && j.matching_online == 0 {
                    let extra: Vec<String> = j
                        .labels
                        .iter()
                        .filter(|l| {
                            platform_label(l).is_none() && !l.eq_ignore_ascii_case("self-hosted")
                        })
                        .cloned()
                        .collect();
                    let fits: Vec<&crate::fleet::model::Machine> = s
                        .machines
                        .iter()
                        .filter(|m| {
                            !m.host.is_empty()
                                && m.status == "online"
                                && j.labels.iter().all(|l| {
                                    platform_label(l).is_none_or(|p| m.platform.contains(p))
                                })
                        })
                        .collect();
                    if !extra.is_empty() {
                        items.push(Item::Note(format!(
                            "需要带有 {} 标签的 Runner",
                            extra.join(", ")
                        )));
                    }
                    if fits.is_empty() {
                        items.push(Item::Note("没有符合要求的机器。".into()));
                    }
                    for m in fits {
                        items.push(Item::Action {
                            label: format!("在 {} 上添加 Runner", m.name),
                            glyph: Glyph::Icon("plus"),
                            action: Action::InstallWith(m.id.clone(), extra.clone()),
                            danger: false,
                        });
                    }
                }
                if !items.is_empty() {
                    items.push(Item::Separator);
                }
                items.push(act(
                    "在 GitHub 上打开",
                    "external-link",
                    Action::OpenUrl(j.url.clone()),
                ));
                items.push(act("复制链接", "copy", Action::CopyUrl(j.url.clone())));
                items.push(Item::Separator);
                items.push(Item::Action {
                    label: "取消运行…".into(),
                    glyph: Glyph::Icon("circle-x"),
                    action: Action::CancelRun(*id),
                    danger: true,
                });
                items
            }
            MenuTarget::SessionActions(id) => {
                let Some(x) = s.sessions.iter().find(|x| &x.id == id) else {
                    return Vec::new();
                };
                session_actions(x)
            }
            MenuTarget::Handoff(id) => {
                let Some(x) = s.sessions.iter().find(|x| &x.id == id) else {
                    return Vec::new();
                };
                // A box's image has every agent a box runs; a machine, the ones found on it.
                let in_box = x.box_id.as_deref() == Some(x.name.as_str());
                let installed = |a: &str| match in_box {
                    true => crate::fleet::boxes::BOX_AGENTS.contains(&a),
                    false => s
                        .machines
                        .iter()
                        .find(|m| m.id == x.machine_id)
                        .is_some_and(|m| m.agents.iter().any(|i| i == a)),
                };
                let mut items = vec![Item::Note(if in_box {
                    "另一个智能体将在任务箱中接手，并附上目前的工作记录".into()
                } else {
                    "另一个智能体将在此接手，并附上目前的工作记录。当前会话将结束".into()
                })];
                for a in AGENTS
                    .iter()
                    .filter(|a| !a.command.is_empty() && a.id != x.agent && installed(a.id))
                {
                    items.push(Item::Action {
                        label: format!("交接给 {}", a.name),
                        glyph: Glyph::Agent(a.id),
                        action: Action::Handoff(id.clone(), a.id),
                        danger: false,
                    });
                }
                // The same agent, fresh: for a conversation that's grown too long.
                if let Some(a) = AGENTS
                    .iter()
                    .find(|a| a.id == x.agent && !a.command.is_empty())
                {
                    items.push(Item::Separator);
                    items.push(Item::Action {
                        label: format!("开始全新的 {} 会话", a.name),
                        glyph: Glyph::Agent(a.id),
                        action: Action::Handoff(id.clone(), a.id),
                        danger: false,
                    });
                }
                // The work to another machine (not a box's: it stays in its box).
                let others: Vec<&crate::fleet::model::Machine> = s
                    .machines
                    .iter()
                    .filter(|m| {
                        m.id != x.machine_id
                            && !m.platform.starts_with("windows")
                            && !m.host.is_empty()
                    })
                    .collect();
                if !in_box && !others.is_empty() {
                    items.push(Item::Separator);
                    items.push(Item::Note("将工作转移到另一台机器".into()));
                    for m in others {
                        let label = format!("移动到 {}…", m.name);
                        items.push(match m.is_down() {
                            true => Item::Off {
                                label,
                                glyph: Glyph::Icon("server"),
                            },
                            false => Item::Action {
                                label,
                                glyph: Glyph::Icon(if m.local { "laptop" } else { "server" }),
                                action: Action::MoveTo(id.clone(), m.id.clone()),
                                danger: false,
                            },
                        });
                    }
                }
                items
            }
            MenuTarget::Session(id) => {
                let Some(x) = s.sessions.iter().find(|x| &x.id == id) else {
                    return Vec::new();
                };
                let mut items = Vec::new();
                if x.agent != "shell" && !x.agent.is_empty() && x.status == "running" {
                    // session_actions already leads with the session title.
                    items.extend(session_actions(x));
                    items.push(Item::Separator);
                }
                items.push(act("重命名…", "pencil", Action::RenameSession(id.clone())));
                if x.persistent {
                    items.push(act("复制接入命令", "copy", Action::CopyAttach(id.clone())));
                }
                if !x.cwd.is_empty() {
                    items.extend(editor_items(
                        &self.engine.settings().editor,
                        &x.machine_id,
                        &x.cwd,
                        true,
                    ));
                }
                if x.status == "exited" {
                    items.push(act("重新启动", "rotate-ccw", Action::Restart(id.clone())));
                }
                items.push(Item::Separator);
                // A box's agent: ending it pauses the box (see confirm_end_session).
                items.push(match &x.box_id {
                    Some(b) if *b == x.name => act("暂停任务箱", "pause", Action::End(id.clone())),
                    _ => Item::Action {
                        label: "结束会话…".into(),
                        glyph: Glyph::Icon("power"),
                        action: Action::End(id.clone()),
                        danger: true,
                    },
                });
                items
            }
            MenuTarget::Apps(machine) => {
                let mut items = vec![Item::Note("在独立窗口中打开".into())];
                match self.app_windows.get(machine) {
                    None | Some(None) => items.push(Item::Note("正在查找应用…".into())),
                    Some(Some(Err(e))) => items.push(Item::Note(e.clone())),
                    Some(Some(Ok(list))) if list.is_empty() => {
                        items.push(Item::Note("该机器上没有已打开的应用。".into()))
                    }
                    Some(Some(Ok(list))) => {
                        for w in list {
                            let label = match w.minimized {
                                true => format!("{}（已最小化）", w.title),
                                false => w.title.clone(),
                            };
                            items.push(Item::Action {
                                label,
                                glyph: Glyph::Icon("monitor"),
                                action: Action::OpenApp(machine.clone(), w.clone()),
                                danger: false,
                            });
                        }
                    }
                }
                items
            }
            MenuTarget::Editors { machine, path } => {
                let mut items = vec![Item::Note("选择打开方式".into())];
                items.extend(editor_items(
                    &self.engine.settings().editor,
                    machine,
                    path,
                    false,
                ));
                if items.len() == 1 {
                    items.push(Item::Note(
                        "未找到编辑器：KStudio 可使用 Zed、Cursor 或 VS Code 打开文件夹。".into(),
                    ));
                }
                items
            }
            MenuTarget::Display { machine, display } => {
                let Some(d) = s
                    .machines
                    .iter()
                    .find(|m| &m.id == machine)
                    .and_then(|m| m.displays.iter().find(|d| &d.id == display))
                else {
                    return Vec::new();
                };
                let mut items = vec![
                    act(
                        "显示",
                        "monitor",
                        Action::ShowDisplay(machine.clone(), display.clone()),
                    ),
                    act(
                        "重命名…",
                        "pencil",
                        Action::RenameDisplay(machine.clone(), display.clone()),
                    ),
                ];
                // Every size it offers (from 1024 wide), and its scale.
                let current = (d.width.round() as u32, d.height.round() as u32);
                let sizes: Vec<(u32, u32)> = d
                    .modes
                    .iter()
                    .copied()
                    .filter(|(w, _)| *w >= 1024)
                    .collect();
                if sizes.len() > 1 {
                    items.push(Item::Separator);
                    items.push(Item::Note("分辨率".into()));
                    for size in sizes {
                        let glyph = if size == current {
                            Glyph::Selected
                        } else {
                            Glyph::None
                        };
                        let action =
                            Action::SetDisplay(machine.clone(), display.clone(), Some(size), None);
                        items.push(Item::Action {
                            label: format!("{} × {}", size.0, size.1),
                            glyph,
                            action,
                            danger: false,
                        });
                    }
                }
                if [1., 2.]
                    .iter()
                    .all(|s| d.scales.iter().any(|x| (x - s).abs() < 0.01))
                {
                    items.push(Item::Separator);
                    items.push(Item::Note("缩放".into()));
                    for (scale, label) in [(1., "100%"), (2., "200%（尺寸翻倍，保持清晰）")]
                    {
                        let glyph = if (d.scale - scale).abs() < 0.01 {
                            Glyph::Selected
                        } else {
                            Glyph::None
                        };
                        let action =
                            Action::SetDisplay(machine.clone(), display.clone(), None, Some(scale));
                        items.push(Item::Action {
                            label: label.into(),
                            glyph,
                            action,
                            danger: false,
                        });
                    }
                }
                if d.is_virtual {
                    items.push(Item::Separator);
                    items.push(Item::Action {
                        label: "移除显示器".into(),
                        glyph: Glyph::Icon("trash-2"),
                        action: Action::RemoveDisplay(machine.clone(), display.clone()),
                        danger: true,
                    });
                }
                items
            }
            MenuTarget::Repo(name) => {
                let favorite = self.gh_is_favorite(name);
                vec![
                    if favorite {
                        act("取消收藏", "star", Action::Favorite(name.clone(), false))
                    } else {
                        act(
                            "添加到收藏",
                            "star-filled",
                            Action::Favorite(name.clone(), true),
                        )
                    },
                    Item::Separator,
                    act(
                        "在 GitHub 上打开",
                        "external-link",
                        Action::OpenUrl(format!("https://github.com/{name}")),
                    ),
                    act(
                        "复制链接",
                        "copy",
                        Action::CopyUrl(format!("https://github.com/{name}")),
                    ),
                ]
            }
            MenuTarget::Item {
                repo,
                number,
                pull,
                url,
            } => {
                use super::github::Handoff;
                let mut items = if *pull {
                    vec![
                        act(
                            "让智能体审查…",
                            "bot",
                            Action::ItemToAgent(repo.clone(), *number, Handoff::Session),
                        ),
                        act(
                            "在新工作区中审查…",
                            "layers",
                            Action::ItemToAgent(repo.clone(), *number, Handoff::Workspace),
                        ),
                    ]
                } else {
                    vec![
                        act(
                            "让智能体处理…",
                            "bot",
                            Action::ItemToAgent(repo.clone(), *number, Handoff::Session),
                        ),
                        act(
                            "交给任务箱处理…",
                            "box",
                            Action::ItemToAgent(repo.clone(), *number, Handoff::Box),
                        ),
                    ]
                };
                items.extend([
                    Item::Separator,
                    act(
                        "在 GitHub 上打开",
                        "external-link",
                        Action::OpenUrl(url.clone()),
                    ),
                    act("复制链接", "copy", Action::CopyUrl(url.clone())),
                ]);
                items
            }
            MenuTarget::Workspace(id) => {
                let Some(w) = s.workspaces.iter().find(|w| &w.id == id) else {
                    return Vec::new();
                };
                let mut items = Vec::new();
                if w.status == "ready" {
                    items.push(act(
                        "在此新建会话",
                        "square-terminal",
                        Action::WorkspaceSession(id.clone()),
                    ));
                }
                items.push(act(
                    "复制 Shell 命令",
                    "copy",
                    Action::CopyUrl(w.shell.clone()),
                ));
                items.push(Item::Separator);
                items.push(Item::Action {
                    label: "删除工作区…".into(),
                    glyph: Glyph::Icon("trash-2"),
                    action: Action::DeleteWorkspace(id.clone()),
                    danger: true,
                });
                items
            }
            MenuTarget::GithubAccounts => {
                use super::github::Load;
                let mut items = Vec::new();
                match &self.gh.accounts {
                    Some(Load::Ready(a))
                        if !a.token_source.is_empty() && a.token_source != "gh" =>
                    {
                        items.push(Item::Note(format!("正在使用 ${} 中的令牌", a.token_source)));
                        items.push(Item::Note("取消设置该变量后才能切换账户。".into()));
                        return items;
                    }
                    Some(Load::Ready(a)) => {
                        let using = |login: &str, machine: Option<&str>| {
                            a.machine_id.as_deref() == machine
                                && a.using
                                    .as_deref()
                                    .is_some_and(|u| u.eq_ignore_ascii_case(login))
                        };
                        if !a.machines.is_empty() && !a.accounts.is_empty() {
                            items.push(Item::Note("此电脑上的账户".into()));
                        }
                        for x in &a.accounts {
                            let label = if x.ok {
                                format!("@{}", x.login)
                            } else {
                                format!("@{}（需要重新登录）", x.login)
                            };
                            let glyph = if using(&x.login, None) {
                                Glyph::Selected
                            } else {
                                Glyph::None
                            };
                            items.push(Item::Action {
                                label,
                                glyph,
                                action: Action::UseAccount(x.login.clone(), None),
                                danger: false,
                            });
                        }
                        if !a.machines.is_empty() {
                            items.push(Item::Note("你的机器上已登录的账户".into()));
                        }
                        for m in &a.machines {
                            let glyph = if using(&m.login, Some(&m.machine_id)) {
                                Glyph::Selected
                            } else {
                                Glyph::None
                            };
                            let label = format!("@{} · {}", m.login, m.machine);
                            items.push(Item::Action {
                                label,
                                glyph,
                                action: Action::UseAccount(
                                    m.login.clone(),
                                    Some(m.machine_id.clone()),
                                ),
                                danger: false,
                            });
                        }
                    }
                    Some(Load::Failed(e)) => items.push(Item::Note(e.clone())),
                    _ => items.push(Item::Note("正在加载账户…".into())),
                }
                items.push(Item::Separator);
                items.push(act("添加其他账户…", "plus", Action::AddAccount));
                items
            }
        }
    }

    fn run_menu_action(&mut self, action: Action, window: &mut Window, cx: &mut Context<Self>) {
        self.context_menu = None;
        window.focus(&self.focus);
        match action {
            Action::RuntimeSort(title, column) => {
                self.runtime.sort_table(title, column);
                self.save_runtime_preferences(cx);
                cx.notify();
            }
            Action::RuntimeImageTask(task, image) => {
                self.open_image_task(task, image.as_deref(), cx);
            }
            Action::RuntimeTask(task, target) => self.open_resource_task(task, target.as_deref(), cx),
            Action::RuntimeCommand(argv) => self.runtime_start(argv, cx),
            Action::RuntimeRunImage(image) => {
                self.set_run_form_field("image", &image, cx);
                self.runtime.run_source_image = Some(image);
                self.runtime.dialog = super::runtime::RuntimeDialog::Run;
                cx.notify();
            }
            Action::RuntimeRemoveImage(image) => {
                self.runtime_start(vec!["rmi".into(), image], cx);
            }
            Action::RuntimeShowStopped(on) => {
                self.runtime.box_filter = if on {
                    super::runtime::BoxFilter::All
                } else {
                    super::runtime::BoxFilter::Running
                };
                self.save_runtime_preferences(cx);
                cx.notify();
            }
            Action::NewTerminal(machine) => {
                // A shell in the home folder, right away.
                let direct = self
                    .snapshot
                    .machines
                    .iter()
                    .find(|m| m.id == machine)
                    .is_some_and(super::sessions::runs_in_app);
                let req = StartSession {
                    machine_id: machine,
                    agent: "shell".into(),
                    cwd: "~".into(),
                    direct,
                    ..Default::default()
                };
                self.start_session(req, window, cx);
            }
            Action::NewAgent(machine, agent) => {
                self.show_new_session_with(Some(machine), Some(agent), window, cx)
            }
            Action::ShowDesktop(machine) => self.navigate(Route::Desktop(machine), window, cx),
            Action::OpenRemoteDesktop(machine) => self.open_remote_desktop(&machine, cx),
            Action::ShowLogs(machine) => self.navigate(Route::Logs(machine), window, cx),
            Action::ShowServices(machine) => self.navigate(Route::Services(machine), window, cx),
            Action::CopyFiles(machine) => self.show_copy_files(Some(machine), None, window, cx),
            Action::Check(machine) => self.engine.trigger_check(Some(machine)),
            Action::Connect(machine, on) => self.set_machine_connected(&machine, on, cx),
            Action::OpenInEditor(machine, path, editor) => {
                self.open_in_editor(&machine, &path, editor, cx)
            }
            Action::Wake(machine) => self.wake_machine(&machine, cx),
            Action::RunOn(machine) => {
                self.run_picked = Some([machine].into());
                self.navigate(Route::Run, window, cx);
            }
            Action::Runner(id, action) => self.runner_action(&id, action, cx),
            Action::FavoriteMachine(id, favorite) => self.set_favorite_machine(&id, favorite, cx),
            Action::AddDisplay(id) => self.show_add_display(id, window, cx),
            Action::ShowDisplay(machine, display) => {
                self.show_display(machine, Some(display), window, cx)
            }
            Action::OpenApp(machine, app) => self.open_app_window(machine, app, cx),
            Action::RenameDisplay(machine, display) => self.show_rename(
                super::dialogs::RenameTarget::Display(machine, display),
                window,
                cx,
            ),
            Action::RemoveDisplay(machine, display) => {
                self.remove_display(machine, display, window, cx)
            }
            Action::SetDisplay(machine, display, size, scale) => {
                self.set_display(machine, display, size, scale, window, cx)
            }
            Action::RenameMachine(id) => {
                self.show_rename(super::dialogs::RenameTarget::Machine(id), window, cx)
            }
            Action::RenameSession(id) => {
                self.show_rename(super::dialogs::RenameTarget::Session(id), window, cx)
            }
            Action::SessionAction(id, action) => self.run_session_action(&id, action, cx),
            Action::Handoff(id, agent) => self.handoff_session(&id, agent, None, false, window, cx),
            Action::MoveTo(id, machine) => self.show_move_dialog(&id, machine, window, cx),
            Action::EditPrompts => {
                self.open_settings_tab(super::settings::SettingsTab::Prompts, window, cx)
            }
            Action::CloudPower(id, on) => self.cloud_power(&id, on, cx),
            Action::MachinePower(id, on) => self.machine_power(&id, on, cx),
            Action::OsPower(id, action) => self.show_os_power(id, action, window, cx),
            Action::NewVm(id) => self.show_vm_dialog(Some(id), window, cx),
            Action::NewSchedule(id) => self.show_schedule_dialog(Some(id), window, cx),
            Action::ShowRunner(id) => self.navigate(Route::Runner(id), window, cx),
            Action::InstallWith(machine, labels) => {
                self.show_install_dialog_with(&machine, &labels, window, cx)
            }
            Action::CancelRun(job) => self.confirm_cancel_run(job, window, cx),
            Action::RemoveRunner(id) => {
                if let Some(r) = self.snapshot.runners.iter().find(|r| r.id == id).cloned() {
                    self.confirm_remove_runner(&r, window, cx);
                }
            }
            Action::InstallRunner(machine) => self.show_install_dialog(&machine, window, cx),
            Action::Remove(machine) => {
                if let Some(m) = self
                    .snapshot
                    .machines
                    .iter()
                    .find(|m| m.id == machine)
                    .cloned()
                {
                    self.confirm_remove_machine(&m, window, cx);
                }
            }
            Action::CopyAttach(id) => {
                if let Some(x) = self.snapshot.sessions.iter().find(|x| x.id == id) {
                    cx.write_to_clipboard(ClipboardItem::new_string(x.attach_command.clone()));
                    self.notify_user("已复制。粘贴到任意终端即可接入会话。", false, cx);
                }
            }
            Action::Restart(id) => {
                self.navigate(Route::Session(id.clone()), window, cx);
                self.restart_session(&id, window, cx);
            }
            Action::End(id) => {
                if let Some(x) = self.snapshot.sessions.iter().find(|x| x.id == id).cloned() {
                    self.confirm_end_session(&x, window, cx);
                }
            }
            Action::Favorite(name, favorite) => self.gh_set_favorite(&name, favorite, cx),
            Action::UseAccount(login, machine) => {
                let using = matches!(&self.gh.accounts, Some(super::github::Load::Ready(a))
                    if a.machine_id == machine && a.using.as_deref().is_some_and(|u| u.eq_ignore_ascii_case(&login)));
                if !using {
                    self.gh_use_account(login, machine, cx)
                }
            }
            Action::AddAccount => {
                // Signing in makes the new account the CLI's active one; stay on
                // this one until the user switches.
                if let Some(super::github::Load::Ready(a)) = &self.gh.accounts {
                    let mut settings = self.engine.settings();
                    if let (true, Some(using)) =
                        (settings.github.account.is_empty(), a.using.clone())
                    {
                        settings.github.account = using;
                        let _ = self.engine.update_settings(settings);
                    }
                }
                window.dispatch_action(Box::new(super::root::SignInGitHub), cx)
            }
            Action::ItemToAgent(repo, number, how) => {
                self.gh_item_to_agent(repo, number, how, window, cx)
            }
            Action::OpenUrl(url) => crate::ops::browser::open_prefer_companion(&url),
            Action::WorkspaceSession(id) => {
                if let Some(w) = self
                    .snapshot
                    .workspaces
                    .iter()
                    .find(|w| w.id == id)
                    .cloned()
                {
                    self.new_workspace_session(&w, window, cx)
                }
            }
            Action::DeleteWorkspace(id) => {
                if let Some(w) = self
                    .snapshot
                    .workspaces
                    .iter()
                    .find(|w| w.id == id)
                    .cloned()
                {
                    self.confirm_destroy_workspace(&w.id, &w.name, window, cx)
                }
            }
            Action::CopyUrl(url) => {
                cx.write_to_clipboard(ClipboardItem::new_string(url));
                self.notify_user("链接已复制。", false, cx);
            }
        }
        cx.notify();
    }

    /// The open menu, drawn above everything, with a backdrop that closes it.
    pub(super) fn render_menu(
        &mut self,
        theme: &Theme,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Option<AnyElement> {
        let menu = self.context_menu.as_mut()?;
        if menu.focus_pending { window.focus(&menu.focus); menu.focus_pending = false; }
        let focus = menu.focus.clone();
        let position = self.context_menu.as_ref()?.position;
        let runtime_icons = self.context_menu.as_ref()?.target.uses_runtime_icons();
        let items = self.menu_items(cx);
        if items.is_empty() {
            self.context_menu = None;
            return None;
        }
        // As wide as its longest line (about 7.4px a character at 13px, plus the
        // glyph and padding), within reason.
        let longest = items
            .iter()
            .map(|i| match i {
                Item::Action { label, .. } | Item::Off { label, .. } => {
                    label.chars().count() as f32 * 7.4 + 64.
                }
                Item::Note(text) => text.chars().count() as f32 * 6.8 + 32.,
                Item::Separator => 0.,
            })
            .fold(0., f32::max);
        let width = longest.clamp(200., 420.);
        let close =
            |this: &mut Root, _: &gpui::MouseDownEvent, window: &mut Window, cx: &mut Context<Root>| {
                this.context_menu = None;
                window.focus(&this.focus);
                cx.notify();
            };
        let rows: Vec<AnyElement> = items
            .into_iter()
            .enumerate()
            .map(|(i, item)| match item {
                Item::Separator => div()
                    .h(px(1.))
                    .my(px(4.))
                    .mx(px(8.))
                    .bg(theme.border_variant)
                    .into_any_element(),
                Item::Note(text) => div()
                    .px(px(12.))
                    .py(px(5.))
                    .text_size(px(12.))
                    .text_color(theme.text_placeholder)
                    .child(
                        div()
                            .w(px(width - 24.))
                            .whitespace_normal()
                            .overflow_hidden()
                            .child(text),
                    )
                    .into_any_element(),
                Item::Off { label, glyph } => div()
                    .flex()
                    .items_start()
                    .gap(px(9.))
                    .min_h(px(28.))
                    .py(px(6.))
                    .mx(px(4.))
                    .px(px(8.))
                    .opacity(0.65)
                    .text_size(px(13.))
                    .text_color(theme.text)
                    .child(
                        div()
                            .w(px(18.))
                            .flex()
                            .justify_center()
                            .child(menu_glyph(theme, glyph, runtime_icons)),
                    )
                    .child(div().w(px(width - 56.)).whitespace_normal().child(label))
                    .into_any_element(),
                Item::Action {
                    label,
                    glyph,
                    action,
                    danger,
                } => {
                    let color = if danger { theme.error } else { theme.text };
                    let glyph = menu_glyph(theme, glyph, runtime_icons);
                    div()
                        .id(("menu-item", i))
                        .focusable().tab_stop(true).focus(|s| s.bg(theme.element_selected))
                        .flex()
                        .items_center()
                        .gap(px(9.))
                        .h(px(28.))
                        .mx(px(4.))
                        .px(px(8.))
                        .rounded(crate::ui::kit::corner(6.))
                        .cursor_pointer()
                        .hover(|st| st.bg(theme.element_hover))
                        .text_size(px(13.))
                        .text_color(color)
                        .child(div().w(px(18.)).flex().justify_center().child(glyph))
                        // Margins, padding, glyph and gap; past the widest menu, "…".
                        .child(div().w(px(width - 56.)).truncate().child(label))
                        .on_click(cx.listener(move |this, _, window, cx| {
                            this.run_menu_action(action.clone(), window, cx)
                        }))
                        .into_any_element()
                }
            })
            .collect();
        let menu = div()
            .id("context-menu")
            .track_focus(&focus)
            .on_key_down(cx.listener(|this, event: &gpui::KeyDownEvent, window, cx| {
                if matches!(event.keystroke.key.as_str(), "up" | "down") {
                    this.step_runtime_focus(event.keystroke.key == "up", window, cx);
                    cx.stop_propagation();
                }
            }))
            .occlude()
            .w(px(width))
            .py(px(4.))
            .rounded(crate::ui::kit::corner(9.))
            .bg(theme.elevated)
            .border_1()
            .border_color(theme.border)
            .when(!crate::ui::kit::square(), |d| d.shadow_lg())
            .font_weight(FontWeight::NORMAL)
            .children(rows);
        Some(
            div()
                .absolute()
                .inset_0()
                .child(
                    div()
                        .id("menu-backdrop")
                        .absolute()
                        .inset_0()
                        .occlude()
                        .on_mouse_down(MouseButton::Left, super::frame::scrim_title_bar_drag)
                        .on_mouse_down(MouseButton::Left, cx.listener(close))
                        .on_mouse_down(MouseButton::Right, cx.listener(close)),
                )
                .child(
                    deferred(
                        anchored()
                            .position(position)
                            .snap_to_window_with_margin(px(8.))
                            .child(menu),
                    )
                    .with_priority(1),
                )
                .into_any_element(),
        )
    }
}

/// Makes a sidebar row open its menu on right-click.
pub(super) fn on_right_click(
    target: impl Fn() -> MenuTarget + 'static,
    cx: &mut Context<Root>,
) -> impl Fn(&gpui::MouseDownEvent, &mut Window, &mut gpui::App) + 'static {
    cx.listener(move |this, e: &gpui::MouseDownEvent, _, cx| {
        this.open_menu(target(), e.position, cx)
    })
}

/// The runner's page in its repository's or organization's settings on GitHub.
fn runner_settings_url(g: &crate::fleet::model::GitHubRunner) -> Option<String> {
    match g.scope.split_once(':')? {
        ("repo", repo) => Some(format!(
            "https://github.com/{repo}/settings/actions/runners/{}",
            g.id
        )),
        ("org", org) => Some(format!(
            "https://github.com/organizations/{org}/settings/actions/runners/{}",
            g.id
        )),
        _ => None,
    }
}

/// What a GitHub runner label says about the platform, as it appears in a
/// machine's "linux-x64": GitHub adds these itself, so they aren't extra labels.
fn platform_label(label: &str) -> Option<&'static str> {
    match label.to_ascii_lowercase().as_str() {
        "linux" => Some("linux"),
        "macos" => Some("darwin"),
        "windows" => Some("windows"),
        "x64" => Some("x64"),
        "arm64" => Some("arm64"),
        "arm" => Some("arm"),
        _ => None,
    }
}

fn menu_glyph(theme: &Theme, glyph: Glyph, runtime_icons: bool) -> AnyElement {
    match glyph {
        Glyph::Icon(name) if runtime_icons => kit::icon(name, 14., theme.text).into_any_element(),
        Glyph::Icon(name) => kit::color_tile(name, 18.).into_any_element(),
        Glyph::Agent(agent) => {
            let (name, (from, to)) = kit::agent_look(agent);
            kit::tile(name, from, to, 18.).into_any_element()
        }
        Glyph::App(Some(png), _) => gpui::img(png.clone())
            .size(px(18.))
            .flex_none()
            .into_any_element(),
        Glyph::App(None, name) => kit::color_tile(name, 18.).into_any_element(),
        Glyph::Selected => icon("check", 14., theme.accent).into_any_element(),
        Glyph::None => div().into_any_element(),
    }
}

#[cfg(test)]
mod runtime_menu_tests {
    use super::*;
    #[test]
    fn runtime_menus_use_the_same_icon_family_as_their_task_buttons() {
        for target in [MenuTarget::RuntimeResource { kind: "image".into(), name: "web".into() },
            MenuTarget::RuntimeImageActions, MenuTarget::RuntimeSort { title: "镜像", columns: &["名称"], show_stopped: None }] {
            assert!(target.uses_runtime_icons());
        }
        assert!(!MenuTarget::Machine("local".into()).uses_runtime_icons());
        assert!(!MenuTarget::Session("session".into()).uses_runtime_icons());
    }
    #[test]
    fn query_commands_use_the_right_resource_and_quote_file_paths() {
        assert_eq!(runtime_query_command("snapshot", "backup", None).unwrap(), "kbox 'snapshot' 'inspect' 'backup'");
        assert!(runtime_query_command("compose", "shop", None).is_none());
        assert_eq!(runtime_query_command("compose", "shop", Some("/tmp/my shop/compose.yaml")).unwrap(), "kbox 'compose' '-p' 'shop' '-f' '/tmp/my shop/compose.yaml' 'ps'");
        assert!(runtime_query_command("resource", "Images", None).is_none());
    }
}
