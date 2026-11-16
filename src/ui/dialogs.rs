//! Modal dialogs: add a machine, install runners on one, confirm a removal.

use std::sync::Arc;

use gpui::{
    AnyElement, App, Context, Entity, EventEmitter, FocusHandle, Focusable, FontWeight,
    IntoElement, SharedString, StatefulInteractiveElement, Subscription, Window, div, prelude::*,
    px,
};

use super::github::Load;
use super::input::{InputEvent, TextInput};
use super::kit::{self, Button, ButtonStyle, checkbox, icon, label};
use super::theme::{ActiveTheme, Theme, mono_font};
use crate::fleet::Engine;
use crate::fleet::files::Listing;
use crate::fleet::model::Snapshot;
use crate::fleet::sessions::{AGENTS, StartSession};
use crate::fleet::workspaces::{CreateWorkspace, DEFAULT_IMAGE, WorkspaceIsolation};
use crate::ops::{InstallRequest, NewMachine, OsPower, ssh_hosts};

pub enum DialogEvent {
    Dismissed,
    OperationStarted(u64),
    MachineAdded(String),
    OpenSettings,
    /// Open the New cloud machine dialog instead.
    NewCloudMachine,
    /// Open the New VM dialog instead.
    NewVm,
    /// A schedule was saved: show the schedules again.
    ScheduleSaved,
    /// A box is being made (its operation): show the boxes.
    BoxStarted(u64),
    OpenCloudSettings,
    /// The root view runs it, so it can open the workspace when it's ready.
    CreateWorkspace(CreateWorkspace, WorkspaceIsolation),
    /// The root view starts it, sized to the page, and opens its terminal.
    StartSession(StartSession),
    /// Set up the workspace first, then start the session in its folder.
    StartInWorkspace(CreateWorkspace, StartSession),
    /// Make a VM first, then (a workspace in it and) the session there.
    StartInNewVm(
        crate::ops::vm::VmCreate,
        Option<CreateWorkspace>,
        StartSession,
    ),
    /// A virtual monitor was added: (machine, display) to show.
    DisplayAdded(String, String),
    /// Hand a session's work to an agent, on another machine when `machine` says so.
    Handoff {
        session: String,
        agent: String,
        machine: Option<String>,
        keep: bool,
    },
}

pub(super) fn frame(
    theme: &Theme,
    title: impl Into<SharedString>,
    intro: Option<SharedString>,
) -> gpui::Div {
    frame_impl(theme, title, intro, 500., None)
}

/// Runtime dialogs lead their title with a semantic glyph. Every other
/// dialog keeps the plain title by going through `frame` / `frame_wide`.
pub(super) fn frame_with_icon(
    theme: &Theme,
    title: impl Into<SharedString>,
    intro: Option<SharedString>,
    icon_name: &'static str,
) -> gpui::Div {
    frame_impl(theme, title, intro, 500., Some(icon_name))
}

/// The same shell at a different width, for dialogs that need two panes
/// (e.g. Copy files). Keeping it here means every dialog still shares one
/// border/rounded/background/title/intro spec and one close affordance.
pub(super) fn frame_wide(
    theme: &Theme,
    title: impl Into<SharedString>,
    intro: Option<SharedString>,
    width: f32,
) -> gpui::Div {
    frame_impl(theme, title, intro, width, None)
}

fn frame_impl(
    theme: &Theme,
    title: impl Into<SharedString>,
    intro: Option<SharedString>,
    width: f32,
    icon_name: Option<&'static str>,
) -> gpui::Div {
    div()
        // The shell is the positioning context for the shared close button,
        // so every dialog anchors it identically without repeating insets.
        .relative()
        .max_w_full()
        .w(px(width))
        .flex()
        .flex_col()
        .gap(px(14.))
        .p(px(18.))
        .rounded(crate::ui::kit::corner(10.))
        .bg(theme.elevated)
        .border_1()
        .border_color(theme.border)
        .when(!crate::ui::kit::square(), |d| d.shadow_lg())
        .text_color(theme.text)
        .child(
            div()
                .min_w(px(0.))
                // Reserve the right gutter for the shared close icon.
                .pr(px(28.))
                .truncate()
                .flex()
                .items_center()
                .gap(px(8.))
                .text_size(px(16.))
                .font_weight(FontWeight::SEMIBOLD)
                .children(icon_name.map(|name| icon(name, 16., theme.text_muted)))
                .child(title.into()),
        )
        .children(intro.map(|t| {
            div()
                .w_full()
                .min_w(px(0.))
                .whitespace_normal()
                .text_size(px(12.5))
                .text_color(theme.text_muted)
                .child(t)
        }))
}

/// The one close affordance for non-action dialogs: an icon-only "x" with a
/// 关闭 tooltip. Callers attach their own dismiss handler via `.on_click(...)`;
/// entity dialogs emit `DialogEvent::Dismissed`, runtime dialogs clear state.
pub(super) fn close_button(id: &'static str) -> Button {
    Button::icon_only(id, "x").tooltip("关闭")
}

/// Pins `close_button` to the dialog's top-right corner. `frame()` owns the
/// `.relative()` context, so no dialog hard-codes its own positioning.
pub(super) fn close_slot(child: impl IntoElement) -> gpui::Div {
    div().absolute().top(px(14.)).right(px(14.)).child(child)
}

/// The standard close affordance for entity dialogs: the shared icon button,
/// wired to `DialogEvent::Dismissed` (the same path as their Cancel buttons).
/// `Root::on_dialog_event` closes the modal; nothing is duplicated per dialog.
pub(super) fn dismiss_close<T>(id: &'static str, cx: &mut Context<T>) -> AnyElement
where
    T: 'static + EventEmitter<DialogEvent>,
{
    close_slot(
        close_button(id)
            .on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed)))
            .into_any_element(),
    )
    .into_any_element()
}

pub(super) fn field(
    theme: &Theme,
    name: &'static str,
    input: impl IntoElement,
    help: Option<&'static str>,
) -> impl IntoElement {
    div()
        .flex()
        .flex_col()
        .min_w(px(0.))
        .gap(px(6.))
        .child(
            label(theme, name)
                .text_size(px(12.))
                .text_color(theme.text_muted),
        )
        .child(input)
        .children(help.map(|h| {
            div()
                .min_w(px(0.))
                .whitespace_normal()
                .text_size(px(11.5))
                .text_color(theme.text_placeholder)
                .child(h)
        }))
}

pub(super) fn error_line(theme: &Theme, error: &Option<String>) -> Option<impl IntoElement> {
    error.as_ref().map(|e| {
        div()
            .flex()
            .items_start()
            .gap(px(8.))
            .p(px(10.))
            .rounded(crate::ui::kit::corner(6.))
            .bg(theme.error.opacity(0.1))
            .text_size(px(12.5))
            .text_color(theme.text)
            .child(icon("circle-alert", 14., theme.error))
            .child(div().flex_1().min_w(px(0.)).child(e.clone()))
    })
}

pub(super) fn footer(children: Vec<AnyElement>) -> impl IntoElement {
    div()
        .flex()
        .min_w(px(0.))
        .flex_wrap()
        .justify_end()
        .gap(px(8.))
        .pt(px(4.))
        .children(children)
}

// ---------------------------------------------------------------------------

pub struct AddMachineDialog {
    engine: Arc<Engine>,
    name: Entity<TextInput>,
    host: Entity<TextInput>,
    hosts: Vec<String>,
    /// Computers on the user's tailnet that aren't in KStudio yet.
    tailnet: Vec<crate::api::TailnetHost>,
    /// Computers on this network that aren't in KStudio yet; still looking while None.
    network: Option<Vec<crate::fleet::discover::NetworkHost>>,
    /// What to do before a picked machine can be added (a Mac with Remote Login off).
    note: Option<String>,
    error: Option<String>,
    _subscriptions: Vec<Subscription>,
}

impl EventEmitter<DialogEvent> for AddMachineDialog {}

impl AddMachineDialog {
    pub fn new(engine: Arc<Engine>, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let name = cx.new(|cx| TextInput::new(cx, "Mac Studio"));
        let host = cx.new(|cx| {
            TextInput::new(cx, "ci@mac-studio.local、~/.ssh/config 别名，或 local").mono()
        });
        let on_input = |this: &mut Self,
                        _: &Entity<TextInput>,
                        e: &InputEvent,
                        _: &mut Window,
                        cx: &mut Context<Self>| match e {
            InputEvent::Submit => this.submit(cx),
            InputEvent::Cancel => cx.emit(DialogEvent::Dismissed),
            InputEvent::Changed => {
                this.error = None;
                cx.notify()
            }
        };
        let subs = vec![
            cx.subscribe_in(&name, window, on_input),
            cx.subscribe_in(&host, window, on_input),
        ];
        // The tailnet takes a moment (Tailscale, and where each alias goes).
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { crate::api::ssh_hosts(&engine).await }
        });
        cx.spawn(async move |this, cx| {
            if let Ok(found) = job.await {
                let _ = this.update(cx, |this, cx| {
                    // The demo's own aliases, not this computer's.
                    if this.engine.demo_world().is_some() {
                        this.hosts = found.hosts.clone();
                    }
                    this.tailnet = found
                        .tailnet
                        .into_iter()
                        .filter(|t| t.machine_id.is_none())
                        .collect();
                    this.network = Some(found.network);
                    cx.notify();
                });
            }
        })
        .detach();
        let hosts = if engine.demo_world().is_some() {
            Vec::new()
        } else {
            ssh_hosts()
        };
        AddMachineDialog {
            engine,
            name,
            host,
            hosts,
            tailnet: Vec::new(),
            network: None,
            note: None,
            error: None,
            _subscriptions: subs,
        }
    }

    pub fn first_focus(&self, cx: &App) -> FocusHandle {
        self.name.focus_handle(cx)
    }

    fn submit(&mut self, cx: &mut Context<Self>) {
        let machine = NewMachine {
            name: self.name.read(cx).text().to_string(),
            host: self.host.read(cx).text().to_string(),
            port: None,
        };
        match self.engine.add_machine(machine) {
            Ok(id) => cx.emit(DialogEvent::MachineAdded(id)),
            Err(e) => {
                self.error = Some(e);
                cx.notify();
            }
        }
    }

    fn pick(&mut self, host: String, name: String, cx: &mut Context<Self>) {
        self.note = None;
        self.host.update(cx, |h, cx| h.set_text(host, cx));
        if self.name.read(cx).text().trim().is_empty() {
            self.name.update(cx, |n, cx| n.set_text(name, cx));
        }
    }
}

impl Render for AddMachineDialog {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let mut suggestions: Vec<AnyElement> = vec![
            suggestion(&theme, "sugg-local", "此电脑", "laptop")
                .on_click(cx.listener(|this, _, _, cx| {
                    this.pick("local".into(), crate::config::local_hostname(), cx)
                }))
                .into_any_element(),
        ];
        // A tailnet computer shows once, below, under the user's alias for it.
        let on_tailnet: Vec<&str> = self.tailnet.iter().map(|t| t.host.as_str()).collect();
        for (i, h) in self
            .hosts
            .iter()
            .filter(|h| !on_tailnet.contains(&h.as_str()))
            .take(12)
            .enumerate()
        {
            let host = h.clone();
            suggestions.push(
                suggestion(
                    &theme,
                    SharedString::from(format!("sugg-{i}")),
                    h.clone(),
                    "terminal",
                )
                .on_click(
                    cx.listener(move |this, _, _, cx| this.pick(host.clone(), host.clone(), cx)),
                )
                .into_any_element(),
            );
        }
        frame(
            &theme,
            "添加机器",
            Some("KStudio 使用系统 SSH、密钥和 ~/.ssh/config 连接机器。检查均为只读，未经你同意不会安装任何内容。".into()),
        )
        .child(dismiss_close("am-close", cx))
        .child(field(&theme, "名称", self.name.clone(), None))
        .child(field(&theme, "SSH 主机", self.host.clone(), Some("必须能够通过密钥登录，且无需交互输入密码。")))
        .child(
            div()
                .flex()
                .flex_col()
                .gap(px(6.))
                .child(label(&theme, "建议"))
                .child(div().flex().flex_wrap().gap(px(6.)).children(suggestions)),
        )
        .when(!self.tailnet.is_empty(), |d| {
            let chips: Vec<AnyElement> = self
                .tailnet
                .iter()
                .take(16)
                .enumerate()
                .map(|(i, t)| {
                    let glyph = match t.os.to_ascii_lowercase().as_str() {
                        "macos" => "laptop",
                        "windows" => "monitor",
                        _ => "server",
                    };
                    let (host, name) = (t.host.clone(), t.name.clone());
                    suggestion(&theme, SharedString::from(format!("sugg-ts-{i}")), t.host.clone(), glyph)
                        .child(kit::dot(if t.online { theme.success } else { theme.text_placeholder }, 6.))
                        .on_click(cx.listener(move |this, _, _, cx| this.pick(host.clone(), name.clone(), cx)))
                        .into_any_element()
                })
                .collect();
            d.child(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(6.))
                    .child(label(&theme, "你的 tailnet 中的机器"))
                    .child(div().flex().flex_wrap().gap(px(6.)).children(chips)),
            )
        })
        .child({
            // What's on this network (Bonjour): ready to add, or a Mac that needs Remote Login.
            let chips: Vec<AnyElement> = self
                .network
                .iter()
                .flatten()
                .take(16)
                .enumerate()
                .map(|(i, n)| {
                    let (host, name, ssh) = (n.host.clone(), n.name.clone(), n.ssh);
                    let label = if ssh { n.host.clone() } else { format!("{} · 远程登录已关闭", n.name) };
                    suggestion(&theme, SharedString::from(format!("sugg-net-{i}")), label, if n.mac { "laptop" } else { "server" })
                        .when(!ssh, |d| d.text_color(theme.text_placeholder))
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.pick(host.clone(), name.clone(), cx);
                            if !ssh {
                                this.note = Some(format!("请在 {name} 上打开“系统设置 › 通用 › 共享”，启用“远程登录”。"));
                            }
                            cx.notify();
                        }))
                        .into_any_element()
                })
                .collect();
            let body = match &self.network {
                None => div().flex().items_center().gap(px(6.)).text_size(px(11.5)).text_color(theme.text_placeholder).child(kit::spinner("net-spin", 11., theme.text_placeholder)).child("正在搜索此网络…").into_any_element(),
                Some(n) if n.is_empty() => div().text_size(px(11.5)).text_color(theme.text_placeholder).child("未发现其他机器。Mac 启用远程登录后会显示在这里。").into_any_element(),
                Some(_) => div().flex().flex_wrap().gap(px(6.)).children(chips).into_any_element(),
            };
            div().flex().flex_col().gap(px(6.)).child(label(&theme, "此网络中的机器")).child(body)
        })
        .children(self.note.clone().map(|n| {
            div().flex().items_start().gap(px(8.)).text_size(px(12.)).text_color(theme.text_muted).child(icon("info", 13., theme.info)).child(div().flex_1().min_w(px(0.)).child(n))
        }))
        .children(error_line(&theme, &self.error))
        .child(footer(vec![
            Button::new("am-cloud", "新建云机器…").style(ButtonStyle::Ghost).icon("cloud").on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::NewCloudMachine))).into_any_element(),
            Button::new("am-vm", "新建虚拟机…").style(ButtonStyle::Ghost).icon("box").on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::NewVm))).into_any_element(),
            div().flex_1().into_any_element(),
            Button::new("am-cancel", "取消").style(ButtonStyle::Ghost).on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed))).into_any_element(),
            Button::new("am-add", "添加机器").style(ButtonStyle::Primary).key_hint("↵").on_click(cx.listener(|this, _, _, cx| this.submit(cx))).into_any_element(),
        ]))
    }
}

fn suggestion(
    theme: &Theme,
    id: impl Into<gpui::ElementId>,
    text: impl Into<SharedString>,
    icon_name: &'static str,
) -> gpui::Stateful<gpui::Div> {
    div()
        .id(id)
        .flex()
        .items_center()
        .gap(px(5.))
        .h(px(24.))
        .px(px(8.))
        .rounded(crate::ui::kit::corner(5.))
        .border_1()
        .border_color(theme.border_variant)
        .bg(theme.element)
        .cursor_pointer()
        .hover(|st| st.bg(theme.element_hover))
        .text_size(px(12.))
        .font_family(mono_font())
        .text_color(theme.text_muted)
        .child(kit::color_icon(
            theme,
            icon_name,
            12.,
            theme.text_placeholder,
        ))
        .child(text.into())
}

// ---------------------------------------------------------------------------

pub struct InstallDialog {
    engine: Arc<Engine>,
    machine_id: String,
    scopes: Vec<String>,
    scope: Option<String>,
    count: usize,
    names: Entity<TextInput>,
    labels: Entity<TextInput>,
    mode: ModeChoice,
    image: Entity<TextInput>,
    docker_socket: bool,
    error: Option<String>,
    _subscriptions: Vec<Subscription>,
}

impl EventEmitter<DialogEvent> for InstallDialog {}

/// How the runner process is kept alive on the machine.
#[derive(Clone, Copy, PartialEq, Eq)]
enum ModeChoice {
    Auto,
    Service,
    Docker,
    Background,
    Kbox,
}

impl InstallDialog {
    /// Fills in the extra labels ("gpu, cuda").
    pub fn set_labels(&self, labels: String, cx: &mut Context<Self>) {
        self.labels.update(cx, |i, cx| i.set_text(labels, cx));
    }

    pub fn new(
        engine: Arc<Engine>,
        snapshot: Arc<Snapshot>,
        machine_id: String,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Self {
        let settings = engine.settings();
        let mut scopes: Vec<String> = settings
            .github
            .orgs
            .iter()
            .chain(settings.github.repos.iter())
            .cloned()
            .collect();
        for d in &snapshot.github.detected {
            if !scopes.iter().any(|s| s.eq_ignore_ascii_case(d)) {
                scopes.push(d.clone());
            }
        }
        let suggested = engine.suggest_runner_names(&machine_id, 1).join(", ");
        let names = cx.new(|cx| {
            TextInput::new(cx, "runner-01, runner-02")
                .mono()
                .with_text(suggested)
        });
        let labels = cx.new(|cx| TextInput::new(cx, "gpu、xcode-16（可选）").mono());
        let image =
            cx.new(|cx| TextInput::new(cx, "ghcr.io/actions/actions-runner（最新版）").mono());
        let on_input = |this: &mut Self,
                        _: &Entity<TextInput>,
                        e: &InputEvent,
                        _: &mut Window,
                        cx: &mut Context<Self>| match e {
            InputEvent::Submit => this.submit(cx),
            InputEvent::Cancel => cx.emit(DialogEvent::Dismissed),
            InputEvent::Changed => {
                this.error = None;
                cx.notify()
            }
        };
        let subs = vec![
            cx.subscribe_in(&names, window, on_input),
            cx.subscribe_in(&labels, window, on_input),
        ];
        InstallDialog {
            engine,
            machine_id,
            scope: scopes.first().cloned(),
            scopes,
            count: 1,
            names,
            labels,
            mode: ModeChoice::Auto,
            image,
            docker_socket: false,
            error: None,
            _subscriptions: subs,
        }
    }

    pub fn first_focus(&self, cx: &App) -> FocusHandle {
        self.names.focus_handle(cx)
    }

    fn set_count(&mut self, count: usize, cx: &mut Context<Self>) {
        self.count = count.clamp(1, 16);
        let names = self
            .engine
            .suggest_runner_names(&self.machine_id, self.count)
            .join(", ");
        self.names.update(cx, |n, cx| n.set_text(names, cx));
    }

    fn submit(&mut self, cx: &mut Context<Self>) {
        let Some(scope) = self.scope.clone() else {
            self.error = Some("请选择 Runner 的注册位置。".into());
            cx.notify();
            return;
        };
        let split = |s: &str| -> Vec<String> {
            s.split([',', ' ', '\n'])
                .map(str::trim)
                .filter(|x| !x.is_empty())
                .map(str::to_string)
                .collect()
        };
        let req = InstallRequest {
            machine_id: self.machine_id.clone(),
            scope,
            names: split(self.names.read(cx).text()),
            labels: split(self.labels.read(cx).text()),
            group: None,
            as_service: self.mode != ModeChoice::Background,
            mode: match self.mode {
                ModeChoice::Auto => crate::ops::InstallMode::Auto,
                ModeChoice::Service => crate::ops::InstallMode::Service,
                ModeChoice::Background => crate::ops::InstallMode::Background,
                ModeChoice::Docker => crate::ops::InstallMode::Docker {
                    image: Some(self.image.read(cx).text().trim().to_string())
                        .filter(|i| !i.is_empty()),
                    docker_socket: self.docker_socket,
                },
                ModeChoice::Kbox => crate::ops::InstallMode::Kbox {
                    image: Some(self.image.read(cx).text().trim().to_string())
                        .filter(|i| !i.is_empty()),
                },
            },
        };
        match self.engine.install_runners(req) {
            Ok(op) => cx.emit(DialogEvent::OperationStarted(op)),
            Err(e) => {
                self.error = Some(e);
                cx.notify();
            }
        }
    }
}

impl Render for InstallDialog {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let snapshot = self.engine.current();
        let machine = snapshot.machines.iter().find(|m| m.id == self.machine_id);
        let machine_name = machine
            .map(|m| m.name.clone())
            .unwrap_or_else(|| self.machine_id.clone());
        let platform = machine
            .map(|m| m.platform.clone())
            .filter(|p| !p.is_empty());
        let linux = platform.as_deref().is_some_and(|p| p.starts_with("linux"));

        let scope_picker: AnyElement = if self.scopes.is_empty() {
            div()
                .flex()
                .items_center()
                .gap(px(10.))
                .p(px(10.))
                .rounded(crate::ui::kit::corner(6.))
                .bg(theme.warning.opacity(0.1))
                .text_size(px(12.5))
                .child(icon("triangle-alert", 14., theme.warning))
                .child(
                    div()
                        .flex_1()
                        .min_w(px(0.))
                        .child("Runner 需要注册到 GitHub 组织或仓库，请先在设置中添加。"),
                )
                .child(
                    Button::new("inst-settings", "设置")
                        .on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::OpenSettings))),
                )
                .into_any_element()
        } else {
            div()
                .flex()
                .flex_wrap()
                .gap(px(6.))
                .children(self.scopes.iter().enumerate().map(|(i, sc)| {
                    let selected = self.scope.as_deref() == Some(sc.as_str());
                    let value = sc.clone();
                    div()
                        .id(("inst-scope", i))
                        .flex()
                        .items_center()
                        .gap(px(6.))
                        .h(px(26.))
                        .px(px(10.))
                        .rounded(crate::ui::kit::corner(6.))
                        .border_1()
                        .cursor_pointer()
                        .border_color(if selected {
                            theme.accent
                        } else {
                            theme.border_variant
                        })
                        .bg(if selected {
                            theme.accent.opacity(0.12)
                        } else {
                            theme.element
                        })
                        .text_size(px(12.5))
                        .font_family(mono_font())
                        .child(kit::color_icon(
                            &theme,
                            if sc.contains('/') {
                                "git-branch"
                            } else {
                                "layers"
                            },
                            12.,
                            theme.text_placeholder,
                        ))
                        .child(sc.clone())
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.scope = Some(value.clone());
                            cx.notify()
                        }))
                }))
                .into_any_element()
        };

        let count = self.count;
        let stepper = div()
            .flex()
            .items_center()
            .gap(px(4.))
            .child(
                Button::icon_only("inst-minus", "minus")
                    .disabled(count <= 1)
                    .on_click(cx.listener(move |this, _, _, cx| this.set_count(count - 1, cx))),
            )
            .child(
                div()
                    .w(px(28.))
                    .flex()
                    .justify_center()
                    .font_family(mono_font())
                    .child(count.to_string()),
            )
            .child(
                Button::icon_only("inst-plus", "plus")
                    .disabled(count >= 16)
                    .on_click(cx.listener(move |this, _, _, cx| this.set_count(count + 1, cx))),
            );

        let mode_picker = self.mode_picker(&theme, machine, linux, cx);

        frame(
            &theme,
            format!("在 {machine_name} 上安装 Runner"),
            Some(
                match &platform {
                    Some(p) => format!(
                        "下载适用于 {p} 的最新 GitHub Actions Runner，注册到 GitHub 并启动。"
                    ),
                    None => "先检查机器以选择合适的 Runner 版本，然后下载、注册并启动。".into(),
                }
                .into(),
            ),
        )
        .child(dismiss_close("inst-close", cx))
        .child(field(&theme, "注册到", scope_picker, None))
        .child(
            div()
                .flex()
                .gap(px(14.))
                .child(
                    div()
                        .flex_none()
                        .child(field(&theme, "数量", stepper, None)),
                )
                .child(
                    div()
                        .flex_1()
                        .child(field(&theme, "名称", self.names.clone(), None)),
                ),
        )
        .child(field(
            &theme,
            "额外标签",
            self.labels.clone(),
            Some("GitHub 会自动添加 self-hosted、操作系统和架构标签。"),
        ))
        .child(field(&theme, "运行方式", mode_picker, None))
        .children(error_line(&theme, &self.error))
        .child(footer(vec![
            Button::new("inst-cancel", "取消")
                .style(ButtonStyle::Ghost)
                .on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed)))
                .into_any_element(),
            Button::new(
                "inst-go",
                if count == 1 {
                    "安装 Runner".to_string()
                } else {
                    format!("安装 {count} 个 Runner")
                },
            )
            .style(ButtonStyle::Primary)
            .disabled(self.scope.is_none())
            .on_click(cx.listener(|this, _, _, cx| this.submit(cx)))
            .into_any_element(),
        ]))
    }
}

impl InstallDialog {
    /// Auto / Service / Docker / Background / Kbox, with the last check's machine facts.
    fn mode_picker(
        &self,
        theme: &Theme,
        machine: Option<&crate::fleet::model::Machine>,
        linux: bool,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let probe = machine.and_then(|m| m.probe.as_ref()).filter(|p| p.ok);
        let docker = probe
            .and_then(|p| p.docker.as_deref())
            .map(|v| v.trim().to_string())
            .filter(|v| !v.is_empty());
        let sudo_ok = probe
            .and_then(|p| p.sudo.as_deref())
            .is_some_and(|s| matches!(s, "root" | "passwordless"));
        let service_works = !linux || sudo_ok;
        let auto_pick = if service_works {
            "系统服务"
        } else if docker.is_some() {
            "Docker"
        } else {
            "后台进程"
        };
        let options: [(ModeChoice, &'static str, &'static str, String, bool); 5] = [
            (
                ModeChoice::Auto,
                "自动",
                "zap",
                format!("最适合此机器的方式：{auto_pick}。"),
                true,
            ),
            (
                ModeChoice::Service,
                "系统服务",
                "server",
                if !linux {
                    "开机自动启动（macOS 使用 launchd，Windows 使用系统服务）。".into()
                } else if sudo_ok {
                    "使用 systemd 服务，开机自动启动。".into()
                } else {
                    "systemd 需要免密 sudo，此机器当前不允许。".into()
                },
                service_works,
            ),
            (
                ModeChoice::Docker,
                "Docker",
                "box",
                match &docker {
                    Some(v) => format!(
                        "Docker {v}：每个 Runner 使用独立容器，并随 Docker 重启，无需 sudo。"
                    ),
                    None => "上次检查时未找到 Docker。".into(),
                },
                docker.is_some(),
            ),
            (
                ModeChoice::Background,
                "后台进程",
                "play",
                "无需 root 权限，但机器重启后会停止。".into(),
                true,
            ),
            (
                ModeChoice::Kbox,
                "Kbox MicroVM",
                "hard-drive",
                "每个 Runner 一台 kbox MicroVM，不需要 Docker daemon；workflow 里的 container: / services: 作业无法运行。".into(),
                true,
            ),
        ];
        let card = |(choice, title, icon_name, detail, available): (
            ModeChoice,
            &'static str,
            &'static str,
            String,
            bool,
        ),
                    cx: &mut Context<Self>| {
            let selected = self.mode == choice;
            div()
                .id(title)
                .flex_1()
                .min_w(px(0.))
                .flex()
                .items_start()
                .gap(px(8.))
                .p(px(9.))
                .rounded(crate::ui::kit::corner(8.))
                .border_1()
                .cursor_pointer()
                .border_color(if selected {
                    theme.accent
                } else {
                    theme.border_variant
                })
                .bg(if selected {
                    theme.accent.opacity(0.10)
                } else {
                    theme.element
                })
                .when(!available, |d| d.opacity(0.6))
                .child(kit::color_tile(icon_name, 20.))
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .flex_1()
                        .min_w(px(0.))
                        .gap(px(2.))
                        .child(
                            div()
                                .text_size(px(12.5))
                                .font_weight(FontWeight::MEDIUM)
                                .child(title),
                        )
                        .child(
                            div()
                                .text_size(px(11.))
                                .text_color(theme.text_placeholder)
                                .child(detail),
                        ),
                )
                .on_click(cx.listener(move |this, _, _, cx| {
                    this.mode = choice;
                    cx.notify()
                }))
                .into_any_element()
        };
        let [a, b, c, d, e] = options;
        let row1 = div()
            .flex()
            .gap(px(8.))
            .child(card(a, cx))
            .child(card(b, cx));
        let row2 = div()
            .flex()
            .gap(px(8.))
            .child(card(c, cx))
            .child(card(d, cx));
        let row3 = div()
            .flex()
            .gap(px(8.))
            .child(card(e, cx));
        let socket = self.docker_socket;
        div()
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(row1)
            .child(row2)
            .child(row3)
            .when(self.mode == ModeChoice::Docker, |el| {
                el.child(self.image.clone()).child(checkbox(
                    theme,
                    "inst-docker-socket",
                    socket,
                    "允许任务使用机器的 Docker（挂载 socket，等同于 root 权限）",
                    cx.listener(|this, value: &bool, _, cx| {
                        this.docker_socket = *value;
                        cx.notify()
                    }),
                ))
            })
            .when(self.mode == ModeChoice::Kbox, |el| {
                el.child(self.image.clone())
            })
            .into_any_element()
    }
}

// ---------------------------------------------------------------------------

/// What a rename dialog renames, by id.
#[derive(Clone)]
pub enum RenameTarget {
    Machine(String),
    Session(String),
    /// A machine's display: (machine, display id).
    Display(String, String),
}

pub struct RenameDialog {
    engine: Arc<Engine>,
    target: RenameTarget,
    /// Where it lives, for the intro ("Beelink").
    machine: String,
    name: Entity<TextInput>,
    saving: bool,
    error: Option<String>,
    _subscriptions: Vec<Subscription>,
}

impl EventEmitter<DialogEvent> for RenameDialog {}

impl RenameDialog {
    pub fn new(
        engine: Arc<Engine>,
        target: RenameTarget,
        current: String,
        machine: String,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Self {
        let name = cx.new(|cx| {
            TextInput::new(cx, current.clone())
                .with_text(current)
                .selected()
        });
        let sub = cx.subscribe_in(
            &name,
            window,
            |this: &mut Self, _, e: &InputEvent, _, cx| match e {
                InputEvent::Submit => this.submit(cx),
                InputEvent::Cancel => cx.emit(DialogEvent::Dismissed),
                InputEvent::Changed => {
                    this.error = None;
                    cx.notify()
                }
            },
        );
        RenameDialog {
            engine,
            target,
            machine,
            name,
            saving: false,
            error: None,
            _subscriptions: vec![sub],
        }
    }

    pub fn first_focus(&self, cx: &App) -> FocusHandle {
        self.name.focus_handle(cx)
    }

    fn submit(&mut self, cx: &mut Context<Self>) {
        if self.saving {
            return;
        }
        let text = self.name.read(cx).text().trim().to_string();
        if text.is_empty() {
            self.error = Some("请输入名称。".into());
            cx.notify();
            return;
        }
        match self.target.clone() {
            RenameTarget::Machine(id) => match self.engine.rename_machine(&id, &text) {
                Ok(()) => cx.emit(DialogEvent::Dismissed),
                Err(e) => {
                    self.error = Some(e);
                    cx.notify();
                }
            },
            // The machine keeps it: one round trip.
            RenameTarget::Display(machine, display) => {
                self.saving = true;
                cx.notify();
                let engine = self.engine.clone();
                let job = engine.runtime().spawn({
                    let engine = engine.clone();
                    async move { engine.rename_display(&machine, &display, &text).await }
                });
                cx.spawn(async move |this, cx| {
                    let result = job.await.unwrap_or_else(|e| Err(e.to_string()));
                    let _ = this.update(cx, |this, cx| match result {
                        Ok(()) => cx.emit(DialogEvent::Dismissed),
                        Err(e) => {
                            this.saving = false;
                            this.error = Some(e);
                            cx.notify();
                        }
                    });
                })
                .detach();
            }
            // The agent on the machine keeps it: one round trip.
            RenameTarget::Session(id) => {
                self.saving = true;
                cx.notify();
                let engine = self.engine.clone();
                let job = engine.runtime().spawn({
                    let engine = engine.clone();
                    async move { engine.rename_session(&id, &text).await }
                });
                cx.spawn(async move |this, cx| {
                    let result = job.await.unwrap_or_else(|e| Err(e.to_string()));
                    let _ = this.update(cx, |this, cx| match result {
                        Ok(_) => cx.emit(DialogEvent::Dismissed),
                        Err(e) => {
                            this.saving = false;
                            this.error = Some(e);
                            cx.notify();
                        }
                    });
                })
                .detach();
            }
        }
    }
}

impl Render for RenameDialog {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let (title, intro, field_name) = match &self.target {
            RenameTarget::Machine(id) => (
                "重命名机器",
                format!(
                    "仅修改 KStudio 中显示的名称，其 ID（{id}）、Runner 和会话保持不变，机器本身不受影响。"
                ),
                "名称",
            ),
            RenameTarget::Display(..) => (
                "重命名显示器",
                format!(
                    "修改 KStudio 对 {} 上此显示器的称呼，窗口和设置保持不变。",
                    self.machine
                ),
                "名称",
            ),
            RenameTarget::Session(_) => (
                "重命名会话",
                format!(
                    "标题保存在 {} 的 KStudio 代理中，因此会在所有 KStudio 客户端同步，会话内容不受影响。",
                    self.machine
                ),
                "标题",
            ),
        };
        frame(&theme, title, Some(intro.into()))
        .child(dismiss_close("rn-close", cx))
            .child(field(&theme, field_name, self.name.clone(), None))
            .children(error_line(&theme, &self.error))
            .child(footer(vec![
                Button::new("rn-cancel", "取消")
                    .style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed)))
                    .into_any_element(),
                Button::new(
                    "rn-save",
                    if self.saving {
                        "正在保存…"
                    } else {
                        // Completes here — no further step (avoid 「重命名…」).
                        match &self.target {
                            RenameTarget::Session(_) => "保存标题",
                            _ => "保存名称",
                        }
                    },
                )
                .style(ButtonStyle::Primary)
                .loading(self.saving)
                .key_hint("↵")
                .on_click(cx.listener(|this, _, _, cx| this.submit(cx)))
                .into_any_element(),
            ]))
    }
}

// ---------------------------------------------------------------------------

/// Sizes to pick from for a virtual monitor.
const MONITOR_SIZES: &[(u32, u32)] = &[(1280, 720), (1920, 1080), (2560, 1440), (3840, 2160)];

pub struct AddDisplayDialog {
    engine: Arc<Engine>,
    machine: String,
    machine_name: String,
    name: Entity<TextInput>,
    /// The machine's password, when it asks for one (cleared once read).
    password: Entity<TextInput>,
    size: (u32, u32),
    /// The size of the machine's main monitor, which a new one starts at.
    main: Option<(u32, u32)>,
    adding: bool,
    /// The machine wants the password (sudo, on Linux): ask for it.
    asking: bool,
    error: Option<String>,
    _subscriptions: Vec<Subscription>,
}

impl EventEmitter<DialogEvent> for AddDisplayDialog {}

impl AddDisplayDialog {
    pub fn new(
        engine: Arc<Engine>,
        machine: String,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Self {
        let snap = engine.current();
        let m = snap.machines.iter().find(|m| m.id == machine);
        let machine_name = m.map(|m| m.name.clone()).unwrap_or_else(|| machine.clone());
        // Named like plugging in another one: "显示器 3" when there are two.
        let n = m
            .map(|m| m.displays.iter().filter(|d| d.id != "all").count())
            .unwrap_or(1)
            + 1;
        let screens: Vec<_> = m
            .map(|m| m.displays.iter().filter(|d| d.id != "all").collect())
            .unwrap_or_default();
        let main = screens
            .iter()
            .find(|d| d.main)
            .or(screens.first())
            .map(|d| (d.width.round() as u32, d.height.round() as u32))
            .filter(|(w, h)| *w >= 640 && *h >= 480);
        let name = cx.new(|cx| TextInput::new(cx, format!("显示器 {n}")));
        let password = cx.new(|cx| TextInput::new(cx, "密码").secret());
        let on_input = |this: &mut Self,
                        _: &Entity<TextInput>,
                        e: &InputEvent,
                        window: &mut Window,
                        cx: &mut Context<Self>| match e {
            InputEvent::Submit => this.submit(window, cx),
            InputEvent::Cancel => cx.emit(DialogEvent::Dismissed),
            InputEvent::Changed => {
                this.error = None;
                cx.notify()
            }
        };
        let subs = vec![
            cx.subscribe_in(&name, window, on_input),
            cx.subscribe_in(&password, window, on_input),
        ];
        AddDisplayDialog {
            engine,
            machine,
            machine_name,
            name,
            password,
            size: main.unwrap_or((1920, 1080)),
            main,
            adding: false,
            asking: false,
            error: None,
            _subscriptions: subs,
        }
    }

    pub fn first_focus(&self, cx: &App) -> FocusHandle {
        self.name.focus_handle(cx)
    }

    fn submit(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.adding {
            return;
        }
        if self.asking {
            // Read once, cleared from the field, kept only in memory while KStudio runs.
            let p = self.password.read(cx).text().to_string();
            if p.is_empty() {
                self.error = Some(format!("请输入你在 {} 上的密码。", self.machine_name));
                cx.notify();
                return;
            }
            self.password.update(cx, |i, cx| i.set_text("", cx));
            self.engine.remember_password(&self.machine, p);
        }
        self.adding = true;
        self.error = None;
        cx.notify();
        let typed = self.name.read(cx).text().trim().to_string();
        let (engine, machine, (w, h)) = (self.engine.clone(), self.machine.clone(), self.size);
        let job = engine.runtime().spawn({
            let (engine, machine) = (engine.clone(), machine.clone());
            async move {
                engine
                    .add_display(
                        &machine,
                        w,
                        h,
                        Some(&typed).filter(|t| !t.is_empty()).map(|t| t.as_str()),
                    )
                    .await
            }
        });
        cx.spawn_in(window, async move |this, cx| {
            let result = job.await.unwrap_or_else(|e| {
                Err(crate::fleet::desktop::AddDisplayError::Failed(
                    e.to_string(),
                ))
            });
            let _ = this.update_in(cx, |this, window, cx| {
                this.adding = false;
                match result {
                    Ok(d) => cx.emit(DialogEvent::DisplayAdded(machine, d.id)),
                    Err(crate::fleet::desktop::AddDisplayError::NeedsPassword(why)) => {
                        // Asked for the first time, or the one given didn't work.
                        if this.asking {
                            this.error = Some(why);
                        }
                        this.asking = true;
                        window.focus(&this.password.focus_handle(cx));
                    }
                    Err(e) => this.error = Some(e.to_string()),
                }
                cx.notify();
            });
        })
        .detach();
    }
}

impl Render for AddDisplayDialog {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        // The usual sizes, and the main monitor's when it's another.
        let mut choices = MONITOR_SIZES.to_vec();
        if let Some(main) = self.main.filter(|m| !choices.contains(m)) {
            choices.push(main);
            choices.sort_by_key(|(w, h)| w * h);
        }
        let main = self.main;
        let sizes: Vec<AnyElement> = choices
            .into_iter()
            .map(|(w, h)| {
                let on = self.size == (w, h);
                div()
                    .id(SharedString::from(format!("mon-{w}x{h}")))
                    .flex_1()
                    .flex()
                    .flex_col()
                    .items_center()
                    .gap(px(2.))
                    .py(px(8.))
                    .rounded(crate::ui::kit::corner(7.))
                    .border_1()
                    .border_color(if on {
                        theme.accent
                    } else {
                        theme.border_variant
                    })
                    .bg(if on {
                        theme.accent.opacity(0.1)
                    } else {
                        theme.element
                    })
                    .cursor_pointer()
                    .hover(|st| st.border_color(theme.accent.opacity(0.6)))
                    .child(
                        div()
                            .text_size(px(12.5))
                            .text_color(theme.text)
                            .child(format!("{w}×{h}")),
                    )
                    .child(
                        div()
                            .text_size(px(11.))
                            .text_color(theme.text_placeholder)
                            .child(match (w, h) {
                                _ if main == Some((w, h)) => "与主显示器相同",
                                (1280, 720) => "720p",
                                (1920, 1080) => "1080p",
                                (2560, 1440) => "1440p",
                                _ => "4K",
                            }),
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.size = (w, h);
                        cx.notify()
                    }))
                    .into_any_element()
            })
            .collect();
        if self.asking {
            return password_frame(&theme, &self.machine_name, "接入新显示器")
            .child(dismiss_close("ad-pw-close", cx))
                .child(field(&theme, "你的密码", self.password.clone(), None))
                .children(error_line(&theme, &self.error))
                .child(footer(vec![
                    Button::new("ad-cancel", "取消")
                        .style(ButtonStyle::Ghost)
                        .on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed)))
                        .into_any_element(),
                    Button::new(
                        "ad-pass",
                        if self.adding {
                            "正在添加…"
                        } else {
                            // Completes here — no further step (avoid 「添加显示器 →」).
                            "添加此显示器"
                        },
                    )
                    .style(ButtonStyle::Primary)
                    .loading(self.adding)
                    .key_hint("↵")
                    .on_click(cx.listener(|this, _, window, cx| this.submit(window, cx)))
                    .into_any_element(),
                ]))
                .into_any_element();
        }
        frame(
            &theme,
            "添加虚拟显示器",
            Some(format!("相当于为 {} 接入另一块屏幕：窗口可移入其中，KStudio 会单独显示。显示器会保留，直到你移除或机器重启。", self.machine_name).into()),
        )
        .child(dismiss_close("ad-close", cx))
        .child(field(&theme, "名称", self.name.clone(), None))
        .child(div().flex().flex_col().gap(px(6.)).child(label(&theme, "尺寸").text_size(px(12.)).text_color(theme.text_muted)).child(div().flex().gap(px(8.)).children(sizes)))
        .children(error_line(&theme, &self.error))
        .child(footer(vec![
            Button::new("ad-cancel", "取消").style(ButtonStyle::Ghost).on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed))).into_any_element(),
            Button::new(
                "ad-add",
                if self.adding {
                    "正在添加…"
                } else {
                    "添加此显示器"
                },
            )
                .style(ButtonStyle::Primary)
                .loading(self.adding)
                .key_hint("↵")
                .on_click(cx.listener(|this, _, window, cx| this.submit(window, cx)))
                .into_any_element(),
        ]))
        .into_any_element()
    }
}

/// Asking for the machine's password: what it's for, and where it goes.
fn password_frame(theme: &Theme, machine: &str, what: &str) -> gpui::Div {
    frame(
        theme,
        format!("你在 {machine} 上的密码"),
        Some(format!("{machine} 需要密码才能{what}。KStudio 会通过加密连接将其传给机器上的 sudo，并仅在退出前保存于内存中。").into()),
    )
}

/// The machine's password, to remove a virtual monitor (Linux asks sudo).
pub struct MonitorPasswordDialog {
    engine: Arc<Engine>,
    machine: String,
    machine_name: String,
    display: String,
    password: Entity<TextInput>,
    busy: bool,
    error: Option<String>,
    _subscriptions: Vec<Subscription>,
}

impl EventEmitter<DialogEvent> for MonitorPasswordDialog {}

impl MonitorPasswordDialog {
    pub fn new(
        engine: Arc<Engine>,
        machine: String,
        display: String,
        error: Option<String>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Self {
        let machine_name = engine
            .current()
            .machines
            .iter()
            .find(|m| m.id == machine)
            .map(|m| m.name.clone())
            .unwrap_or_else(|| machine.clone());
        let password = cx.new(|cx| TextInput::new(cx, "密码").secret());
        let sub = cx.subscribe_in(
            &password,
            window,
            |this: &mut Self, _, e: &InputEvent, _, cx| match e {
                InputEvent::Submit => this.submit(cx),
                InputEvent::Cancel => cx.emit(DialogEvent::Dismissed),
                InputEvent::Changed => {
                    this.error = None;
                    cx.notify()
                }
            },
        );
        // A password that didn't work says so; a first ask doesn't need to.
        let error = error.filter(|e| e.contains("操作失败"));
        MonitorPasswordDialog {
            engine,
            machine,
            machine_name,
            display,
            password,
            busy: false,
            error,
            _subscriptions: vec![sub],
        }
    }

    pub fn first_focus(&self, cx: &App) -> FocusHandle {
        self.password.focus_handle(cx)
    }

    fn submit(&mut self, cx: &mut Context<Self>) {
        if self.busy {
            return;
        }
        let p = self.password.read(cx).text().to_string();
        if p.is_empty() {
            self.error = Some(format!("请输入你在 {} 上的密码。", self.machine_name));
            cx.notify();
            return;
        }
        self.password.update(cx, |i, cx| i.set_text("", cx));
        self.engine.remember_password(&self.machine, p);
        self.busy = true;
        self.error = None;
        cx.notify();
        let (engine, machine, display) = (
            self.engine.clone(),
            self.machine.clone(),
            self.display.clone(),
        );
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.remove_display(&machine, &display).await }
        });
        cx.spawn(async move |this, cx| {
            let result = job.await.unwrap_or_else(|e| {
                Err(crate::fleet::desktop::AddDisplayError::Failed(
                    e.to_string(),
                ))
            });
            let _ = this.update(cx, |this, cx| match result {
                Ok(()) => cx.emit(DialogEvent::Dismissed),
                Err(e) => {
                    this.busy = false;
                    this.error = Some(e.to_string());
                    cx.notify();
                }
            });
        })
        .detach();
    }
}

impl Render for MonitorPasswordDialog {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        password_frame(&theme, &self.machine_name, "移除虚拟显示器")
        .child(dismiss_close("mp-close", cx))
            .child(field(&theme, "你的密码", self.password.clone(), None))
            .children(error_line(&theme, &self.error))
            .child(footer(vec![
                Button::new("mp-cancel", "取消")
                    .style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed)))
                    .into_any_element(),
                Button::new(
                    "mp-go",
                    if self.busy {
                        "正在移除…"
                    } else {
                        "移除显示器"
                    },
                )
                .style(ButtonStyle::Primary)
                .loading(self.busy)
                .key_hint("↵")
                .on_click(cx.listener(|this, _, _, cx| this.submit(cx)))
                .into_any_element(),
            ]))
    }
}

// ---------------------------------------------------------------------------

type ConfirmAction = Box<dyn Fn(bool, &Arc<Engine>) -> Result<Option<u64>, String>>;

pub struct ConfirmDialog {
    engine: Arc<Engine>,
    title: String,
    detail: String,
    confirm_label: &'static str,
    option_label: Option<&'static str>,
    option: bool,
    action: ConfirmAction,
    error: Option<String>,
    focus: FocusHandle,
}

impl EventEmitter<DialogEvent> for ConfirmDialog {}

impl ConfirmDialog {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        title: String,
        detail: String,
        confirm_label: &'static str,
        option_label: Option<&'static str>,
        action: impl Fn(bool, &Arc<Engine>) -> Result<Option<u64>, String> + 'static,
        engine: Arc<Engine>,
        _: &mut Window,
        cx: &mut Context<Self>,
    ) -> Self {
        ConfirmDialog {
            engine,
            title,
            detail,
            confirm_label,
            option_label,
            option: false,
            action: Box::new(action),
            error: None,
            focus: cx.focus_handle(),
        }
    }

    fn confirm(&mut self, cx: &mut Context<Self>) {
        match (self.action)(self.option, &self.engine) {
            Ok(Some(op)) => cx.emit(DialogEvent::OperationStarted(op)),
            Ok(None) => cx.emit(DialogEvent::Dismissed),
            Err(e) => {
                self.error = Some(e);
                cx.notify();
            }
        }
    }
}

impl Focusable for ConfirmDialog {
    fn focus_handle(&self, _: &App) -> FocusHandle {
        self.focus.clone()
    }
}

impl Render for ConfirmDialog {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let option = self.option;
        frame(&theme, self.title.clone(), Some(self.detail.clone().into()))
        .child(dismiss_close("cf-close", cx))
            .track_focus(&self.focus)
            .children(self.option_label.map(|l| {
                checkbox(
                    &theme,
                    "confirm-option",
                    option,
                    l,
                    cx.listener(|this, value: &bool, _, cx| {
                        this.option = *value;
                        cx.notify()
                    }),
                )
            }))
            .children(error_line(&theme, &self.error))
            .child(footer(vec![
                Button::new("cf-cancel", "取消")
                    .style(ButtonStyle::Ghost)
                    .on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed)))
                    .into_any_element(),
                Button::new("cf-go", self.confirm_label)
                    .style(ButtonStyle::Outlined)
                    .icon(crate::ops::action_contract::confirm_icon(self.confirm_label))
                    .on_click(cx.listener(|this, _, _, cx| this.confirm(cx)))
                    .into_any_element(),
            ]))
    }
}

// ---------------------------------------------------------------------------

/// Shutting down or restarting a machine: says what ends with it, and asks for
/// the user's password there only when the machine wants it (sudo).
pub struct PowerDialog {
    engine: Arc<Engine>,
    machine: String,
    machine_name: String,
    action: OsPower,
    detail: String,
    password: Entity<TextInput>,
    asking: bool,
    busy: bool,
    error: Option<String>,
    focus: FocusHandle,
    _subscriptions: Vec<Subscription>,
}

impl EventEmitter<DialogEvent> for PowerDialog {}

impl PowerDialog {
    pub fn new(
        engine: Arc<Engine>,
        machine: String,
        action: OsPower,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Self {
        let machine_name = engine
            .current()
            .machines
            .iter()
            .find(|m| m.id == machine)
            .map(|m| m.name.clone())
            .unwrap_or_else(|| machine.clone());
        let detail = engine.os_power_detail(&machine, action);
        let password = cx.new(|cx| TextInput::new(cx, "密码").secret());
        let sub = cx.subscribe_in(
            &password,
            window,
            |this: &mut Self, _, e: &InputEvent, window, cx| match e {
                InputEvent::Submit => this.submit(window, cx),
                InputEvent::Cancel => cx.emit(DialogEvent::Dismissed),
                InputEvent::Changed => {
                    this.error = None;
                    cx.notify()
                }
            },
        );
        PowerDialog {
            engine,
            machine,
            machine_name,
            action,
            detail,
            password,
            asking: false,
            busy: false,
            error: None,
            focus: cx.focus_handle(),
            _subscriptions: vec![sub],
        }
    }

    pub fn first_focus(&self, _: &App) -> FocusHandle {
        // Not a field: Return alone doesn't take a machine down.
        self.focus.clone()
    }

    fn submit(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.busy {
            return;
        }
        if self.asking {
            // Read once, cleared from the field, kept only in memory while KStudio runs.
            let typed = self.password.read(cx).text().to_string();
            if typed.is_empty() {
                self.error = Some(format!("请输入你在 {} 上的密码。", self.machine_name));
                cx.notify();
                return;
            }
            self.password.update(cx, |i, cx| i.set_text("", cx));
            self.engine.remember_password(&self.machine, typed);
        }
        self.busy = true;
        self.error = None;
        cx.notify();
        let (engine, machine, action) = (self.engine.clone(), self.machine.clone(), self.action);
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.machine_os_power(&machine, action).await }
        });
        cx.spawn_in(window, async move |this, cx| {
            let result = job.await.unwrap_or_else(|e| {
                Err(crate::fleet::desktop::AddDisplayError::Failed(
                    e.to_string(),
                ))
            });
            let _ = this.update_in(cx, |this, window, cx| {
                this.busy = false;
                match result {
                    Ok(op) => cx.emit(DialogEvent::OperationStarted(op)),
                    Err(crate::fleet::desktop::AddDisplayError::NeedsPassword(why)) => {
                        // Asked for the first time, or the one given didn't work.
                        if this.asking {
                            this.error = Some(why);
                        }
                        this.asking = true;
                        window.focus(&this.password.focus_handle(cx));
                    }
                    Err(e) => this.error = Some(e.to_string()),
                }
                cx.notify();
            });
        })
        .detach();
    }
}

impl Render for PowerDialog {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let help =
            "密码会通过 KStudio 的加密连接传给机器上的 sudo，仅在 KStudio 退出前保存于内存中。";
        frame(
            &theme,
            format!("{} {}?", self.action.label(), self.machine_name),
            Some(self.detail.clone().into()),
        )
        .child(dismiss_close("pw-close", cx))
        .track_focus(&self.focus)
        .when(self.asking, |d| {
            d.child(field(
                &theme,
                "你在该机器上的密码",
                self.password.clone(),
                Some(help),
            ))
        })
        .children(error_line(&theme, &self.error))
        .child(footer(vec![
            Button::new("power-cancel", "取消")
                .style(ButtonStyle::Ghost)
                .on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed)))
                .into_any_element(),
            Button::new("power-go", self.action.label())
                .style(ButtonStyle::Danger)
                .icon(if self.action == OsPower::Shutdown {
                    "power"
                } else {
                    "rotate-ccw"
                })
                .loading(self.busy)
                .on_click(cx.listener(|this, _, window, cx| this.submit(window, cx)))
                .into_any_element(),
        ]))
    }
}

// ---------------------------------------------------------------------------

pub struct NewWorkspaceDialog {
    engine: Arc<Engine>,
    /// None = let KStudio pick the least busy machine.
    machine: Option<String>,
    name: Entity<TextInput>,
    repo: Entity<TextInput>,
    git_ref: Entity<TextInput>,
    branch: Entity<TextInput>,
    /// Run inside a fresh Docker container instead of directly on the machine.
    docker: bool,
    image: Entity<TextInput>,
    docker_socket: bool,
    _subscriptions: Vec<Subscription>,
}

impl EventEmitter<DialogEvent> for NewWorkspaceDialog {}

/// Common images agents ask for; any image name works.
const IMAGE_PRESETS: &[&str] = &[
    "node:22",
    "python:3.13",
    "rust:1",
    "golang:1.25",
    DEFAULT_IMAGE,
];

impl NewWorkspaceDialog {
    pub fn new(
        engine: Arc<Engine>,
        machine: Option<String>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Self {
        let name = cx.new(|cx| TextInput::new(cx, "api-tests（可选）"));
        let repo = cx.new(|cx| TextInput::new(cx, "acme/api 或 Git URL（可选）").mono());
        let git_ref = cx.new(|cx| TextInput::new(cx, "main").mono());
        let branch = cx.new(|cx| TextInput::new(cx, "新分支（可选）").mono());
        let image = cx.new(|cx| TextInput::new(cx, DEFAULT_IMAGE).mono());
        let on_input = |_: &mut Self,
                        _: &Entity<TextInput>,
                        e: &InputEvent,
                        _: &mut Window,
                        cx: &mut Context<Self>| match e {
            InputEvent::Submit => cx.emit(DialogEvent::Dismissed),
            InputEvent::Cancel => cx.emit(DialogEvent::Dismissed),
            InputEvent::Changed => cx.notify(),
        };
        let subs = [&name, &repo, &git_ref, &branch, &image]
            .into_iter()
            .map(|i| cx.subscribe_in(i, window, on_input))
            .collect();
        NewWorkspaceDialog {
            engine,
            machine,
            name,
            repo,
            git_ref,
            branch,
            docker: false,
            image,
            docker_socket: false,
            _subscriptions: subs,
        }
    }

    pub fn first_focus(&self, cx: &App) -> FocusHandle {
        self.repo.focus_handle(cx)
    }

    pub fn set_docker(&mut self, docker: bool, cx: &mut Context<Self>) {
        self.docker = docker;
        cx.notify();
    }

    /// "直接在机器上" vs "在 Docker 容器中", with the image picker for the latter.
    fn environment_picker(&self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let option = |id: &'static str,
                      docker: bool,
                      icon_name: &'static str,
                      title: &'static str,
                      detail: &'static str,
                      cx: &mut Context<Self>| {
            let selected = self.docker == docker;
            div()
                .id(id)
                .flex_1()
                .min_w(px(0.))
                .flex()
                .items_start()
                .gap(px(10.))
                .p(px(10.))
                .rounded(crate::ui::kit::corner(8.))
                .border_1()
                .cursor_pointer()
                .border_color(if selected {
                    theme.accent
                } else {
                    theme.border_variant
                })
                .bg(if selected {
                    theme.accent.opacity(0.10)
                } else {
                    theme.element
                })
                .child(kit::color_tile(icon_name, 22.))
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .flex_1()
                        .min_w(px(0.))
                        .gap(px(2.))
                        .child(
                            div()
                                .text_size(px(12.5))
                                .font_weight(FontWeight::MEDIUM)
                                .child(title),
                        )
                        .child(
                            div()
                                .text_size(px(11.5))
                                .text_color(theme.text_placeholder)
                                .child(detail),
                        ),
                )
                .on_click(cx.listener(move |this, _, _, cx| {
                    this.docker = docker;
                    cx.notify()
                }))
        };
        let host = option(
            "env-host",
            false,
            "server",
            "直接在机器上",
            "以你的 SSH 用户身份运行，使用机器上的工具。",
            cx,
        );
        let docker = option(
            "env-docker",
            true,
            "box",
            "在 Docker 容器中",
            "每个工作区使用全新的隔离容器。",
            cx,
        );
        let socket = self.docker_socket;
        div()
            .flex()
            .flex_col()
            .gap(px(10.))
            .child(div().flex().gap(px(8.)).child(host).child(docker))
            .when(self.docker, |d| {
                d.child(self.image.clone())
                    .child(div().flex().flex_wrap().gap(px(6.)).children(
                        IMAGE_PRESETS.iter().enumerate().map(|(i, img)| {
                            let value = img.to_string();
                            div()
                                .id(("img-preset", i))
                                .h(px(22.))
                                .px(px(8.))
                                .flex()
                                .items_center()
                                .rounded(crate::ui::kit::corner(5.))
                                .border_1()
                                .border_color(theme.border_variant)
                                .bg(theme.element)
                                .cursor_pointer()
                                .hover(|st| st.bg(theme.element_hover))
                                .font_family(mono_font())
                                .text_size(px(11.5))
                                .text_color(theme.text_muted)
                                .child(*img)
                                .on_click(cx.listener(move |this, _, _, cx| {
                                    this.image.update(cx, |i, cx| i.set_text(value.clone(), cx))
                                }))
                        }),
                    ))
                    .child(checkbox(
                        theme,
                        "ws-docker-socket",
                        socket,
                        "共享机器的 Docker socket（Docker-in-Docker）",
                        cx.listener(|this, value: &bool, _, cx| {
                            this.docker_socket = *value;
                            cx.notify()
                        }),
                    ))
            })
            .into_any_element()
    }

    fn submit(&mut self, cx: &mut Context<Self>) {
        let text = |e: &Entity<TextInput>, cx: &Context<Self>| {
            Some(e.read(cx).text().trim().to_string()).filter(|t| !t.is_empty())
        };
        let iso = if self.docker {
            WorkspaceIsolation {
                isolation: Some("docker".into()),
                image: text(&self.image, cx),
                docker_socket: self.docker_socket,
            }
        } else {
            WorkspaceIsolation::default()
        };
        cx.emit(DialogEvent::CreateWorkspace(
            CreateWorkspace {
                machine: self.machine.clone(),
                platform: None,
                name: text(&self.name, cx),
                repo: text(&self.repo, cx),
                git_ref: text(&self.git_ref, cx),
                branch: text(&self.branch, cx),
                owner: Some("app".into()),
                worktree_of: None,
            },
            iso,
        ));
    }
}

impl Render for NewWorkspaceDialog {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let snapshot = self.engine.current();
        let choices: Vec<(Option<String>, String, bool)> =
            std::iter::once((None, "最空闲".to_string(), true))
                .chain(
                    snapshot
                        .machines
                        .iter()
                        .filter(|m| m.workspaces_allowed)
                        .map(|m| (Some(m.id.clone()), m.name.clone(), m.status == "online")),
                )
                .collect();
        let picker =
            div()
                .flex()
                .flex_wrap()
                .gap(px(6.))
                .children(
                    choices
                        .into_iter()
                        .enumerate()
                        .map(|(i, (id, label, online))| {
                            let selected = self.machine == id;
                            div()
                                .id(("ws-machine", i))
                                .flex()
                                .items_center()
                                .gap(px(6.))
                                .h(px(26.))
                                .px(px(10.))
                                .rounded(crate::ui::kit::corner(6.))
                                .border_1()
                                .cursor_pointer()
                                .border_color(if selected {
                                    theme.accent
                                } else {
                                    theme.border_variant
                                })
                                .bg(if selected {
                                    theme.accent.opacity(0.12)
                                } else {
                                    theme.element
                                })
                                .text_size(px(12.5))
                                .child(if id.is_none() {
                                    kit::color_icon(&theme, "zap", 12., theme.text_placeholder)
                                        .into_any_element()
                                } else {
                                    div()
                                        .size(px(7.))
                                        .rounded_full()
                                        .bg(if online {
                                            theme.success
                                        } else {
                                            theme.text_placeholder
                                        })
                                        .into_any_element()
                                })
                                .child(label)
                                .on_click(cx.listener(move |this, _, _, cx| {
                                    this.machine = id.clone();
                                    cx.notify()
                                }))
                        }),
                );
        frame(
            &theme,
            "新建工作区",
            Some(
                "在你的一台机器上创建文件夹，可选检出 Git 仓库，供智能体或你使用，直到你将其删除。"
                    .into(),
            ),
        )
        .child(dismiss_close("nw-close", cx))
        .child(field(&theme, "机器", picker, None))
        .child(field(
            &theme,
            "运行环境",
            self.environment_picker(&theme, cx),
            None,
        ))
        .child(field(
            &theme,
            "仓库",
            self.repo.clone(),
            Some("若机器无法克隆私有 GitHub 仓库，将使用你的 gh 登录凭据。"),
        ))
        .child(
            div()
                .flex()
                .gap(px(12.))
                .child(
                    div()
                        .flex_1()
                        .child(field(&theme, "检出", self.git_ref.clone(), None)),
                )
                .child(
                    div()
                        .flex_1()
                        .child(field(&theme, "分支", self.branch.clone(), None)),
                ),
        )
        .child(field(&theme, "名称", self.name.clone(), None))
        .child(footer(vec![
            Button::new("nw-cancel", "取消")
                .style(ButtonStyle::Ghost)
                .on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed)))
                .into_any_element(),
            Button::new("nw-create", "创建工作区")
                .style(ButtonStyle::Primary)
                .icon("terminal")
                .on_click(cx.listener(|this, _, _, cx| this.submit(cx)))
                .into_any_element(),
        ]))
    }
}

// ---------------------------------------------------------------------------

/// Start an agent CLI (or a shell) on a machine.
pub struct NewSessionDialog {
    engine: Arc<Engine>,
    machine: Option<String>,
    agent: &'static str,
    /// Chosen by hand; until then the default follows what's installed.
    agent_picked: bool,
    cwd: Entity<TextInput>,
    prompt: Entity<TextInput>,
    /// Set by whatever opened the dialog (an issue to fix, a workspace).
    prefill: Prefill,
    /// Where it works: a folder, a new worktree of a checkout there, or a
    /// fresh clone (`prefill.workspace`). See `place`.
    place: Place,
    branch: Entity<TextInput>,
    /// The folders where the Folder field points: (machine, folder) asked
    /// for, and the last listing that came back (for which machine and folder).
    folders_asked: Option<(String, String)>,
    folders: Option<((String, String), Load<Listing>)>,
    /// Start in a new Linux VM instead of a machine: (system, the machine it runs on).
    new_vm: Option<(String, Option<String>)>,
    _subscriptions: Vec<Subscription>,
}

/// Where a new session works.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
enum Place {
    /// A folder that's there (the Folder field).
    Folder,
    /// A new git worktree of a checkout on the machine: its own folder and branch.
    Worktree,
    /// A new workspace with a fresh clone of the repository (`prefill.workspace`).
    Clone,
}

/// What a caller already knows about the session to start.
#[derive(Clone, Default)]
pub struct Prefill {
    pub title: Option<String>,
    /// A first message prepared for the agent (the user can add to it).
    pub message: Option<String>,
    /// Where it came from, shown with the message ("ZenNotes/zennotes#632").
    pub source: Option<String>,
    /// The GitHub repository it's about: its checkouts are suggested as folders.
    pub repo: Option<String>,
    /// A command to run instead of an agent (a Docker workspace's shell).
    pub command: Option<(String, String)>,
    /// Offer a fresh workspace (a clone of the repository) as the place to work.
    pub workspace: Option<WorkspacePlan>,
}

/// A fresh workspace to start the session in: the repository cloned on the
/// chosen machine, on its own branch.
#[derive(Clone)]
pub struct WorkspacePlan {
    pub repo: String,
    /// What to check out ("pull/123/head" for a pull request from a fork).
    pub git_ref: Option<String>,
    /// A new branch to make; None works on `git_ref` itself (a pull request's branch).
    pub branch: Option<String>,
    pub name: String,
    /// Start with the workspace chosen, rather than a folder.
    pub preferred: bool,
}

impl EventEmitter<DialogEvent> for NewSessionDialog {}

impl NewSessionDialog {
    pub fn new(
        engine: Arc<Engine>,
        machine: Option<String>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Self {
        let cwd = cx.new(|cx| TextInput::new(cx, "~（用户主目录）").mono());
        let prompt = cx.new(|cx| TextInput::new(cx, "需要它处理什么？（可选）"));
        let branch = cx.new(|cx| TextInput::new(cx, "新分支（可选）").mono());
        let on_input = |this: &mut Self,
                        _: &Entity<TextInput>,
                        e: &InputEvent,
                        _: &mut Window,
                        cx: &mut Context<Self>| match e {
            InputEvent::Submit => this.submit(cx),
            InputEvent::Cancel => cx.emit(DialogEvent::Dismissed),
            InputEvent::Changed => cx.notify(),
        };
        // Typing a folder lists what's in it.
        let on_folder = move |this: &mut Self,
                              input: &Entity<TextInput>,
                              e: &InputEvent,
                              window: &mut Window,
                              cx: &mut Context<Self>| {
            if matches!(e, InputEvent::Changed) {
                this.list_folders(cx);
            }
            on_input(this, input, e, window, cx)
        };
        let subs = vec![
            cx.subscribe_in(&cwd, window, on_folder),
            cx.subscribe_in(&prompt, window, on_input),
            cx.subscribe_in(&branch, window, on_input),
        ];
        let snapshot = engine.current();
        let machine = machine.or_else(|| {
            session_machines(&snapshot)
                .into_iter()
                .find(|m| m.status == "online")
                .map(|m| m.id.clone())
        });
        let mut dialog = NewSessionDialog {
            engine,
            machine,
            agent: "shell",
            agent_picked: false,
            cwd,
            prompt,
            prefill: Prefill::default(),
            place: Place::Folder,
            branch,
            folders_asked: None,
            folders: None,
            new_vm: None,
            _subscriptions: subs,
        };
        dialog.agent = dialog.default_agent(&snapshot);
        dialog.list_folders(cx);
        dialog.load_checkouts(&snapshot);
        dialog
    }

    /// The chosen machine's git checkouts, when they haven't been looked at:
    /// a worktree of one is offered once they're known.
    fn load_checkouts(&self, s: &Snapshot) {
        let Some(machine) = self.machine.clone() else {
            return;
        };
        if s.checkouts.iter().any(|c| c.machine_id == machine)
            || s.machines.iter().any(|m| m.id == machine && m.is_down())
        {
            return;
        }
        let engine = self.engine.clone();
        engine.runtime().clone().spawn(async move {
            let _ = engine.refresh_checkouts(&machine).await;
        });
    }

    /// Lists the folder the Folder field points at, on the chosen machine,
    /// unless that's what's listed already.
    fn list_folders(&mut self, cx: &mut Context<Self>) {
        let Some(machine) = self.machine.clone() else {
            return;
        };
        if self.without_agent(&self.engine.current()) {
            self.folders_asked = None;
            return;
        }
        let (dir, _) = folder_query(self.cwd.read(cx).text());
        let key = (machine.clone(), dir.clone());
        if self.folders_asked.as_ref() == Some(&key) {
            return;
        }
        self.folders_asked = Some(key.clone());
        if self.folders.is_none() {
            self.folders = Some((key.clone(), Load::Loading));
        }
        let engine = self.engine.clone();
        let job = engine.runtime().spawn({
            let engine = engine.clone();
            async move { engine.list_files(&machine, &dir).await }
        });
        cx.spawn(async move |this, cx| {
            let result = job.await.unwrap_or_else(|e| Err(e.to_string()));
            let _ = this.update(cx, |this, cx| {
                if this.folders_asked.as_ref() == Some(&key) {
                    this.folders = Some((key, result.map_or_else(Load::Failed, Load::Ready)));
                    cx.notify();
                }
            });
        })
        .detach();
    }

    /// Puts `path` in the Folder field (which lists it).
    fn go_to_folder(&mut self, path: String, cx: &mut Context<Self>) {
        self.cwd.update(cx, |i, cx| i.set_text(path, cx));
    }

    /// Force a fresh listing of the current folder.
    fn refresh_folders(&mut self, cx: &mut Context<Self>) {
        self.folders_asked = None;
        self.list_folders(cx);
    }

    pub fn first_focus(&self, cx: &App) -> FocusHandle {
        self.cwd.focus_handle(cx)
    }

    pub fn with_agent(mut self, agent: &'static str) -> Self {
        self.agent = agent;
        self.agent_picked = true;
        self
    }

    /// Starts from a folder and what the caller prepared (title, first message, command).
    pub fn prefill(&mut self, cwd: Option<String>, prefill: Prefill, cx: &mut Context<Self>) {
        if let Some(cwd) = cwd {
            self.cwd.update(cx, |i, cx| i.set_text(cwd, cx));
        }
        if prefill.message.is_some() {
            self.prompt.update(cx, |i, cx| {
                i.set_placeholder("还有什么要补充？（可选）", cx)
            });
        }
        if prefill.command.is_some() {
            self.agent = "shell";
            self.agent_picked = true;
        }
        if let Some(plan) = &prefill.workspace {
            // A checkout of it there: a worktree of that (see `place`); else a clone, when that's preferred.
            self.place = if plan.preferred {
                Place::Clone
            } else {
                Place::Worktree
            };
            let (text, hint) = match &plan.branch {
                Some(b) => (b.clone(), "新分支（可选）".to_string()),
                None => (
                    String::new(),
                    format!(
                        "保持在 {}",
                        plan.git_ref.clone().unwrap_or_else(|| "默认分支".into())
                    ),
                ),
            };
            self.branch.update(cx, |i, cx| {
                i.set_text(text, cx);
                i.set_placeholder(hint, cx);
            });
        }
        self.prefill = prefill;
        cx.notify();
    }

    /// The first agent CLI the machine has, else a shell.
    fn default_agent(&self, s: &Snapshot) -> &'static str {
        // A new VM comes with whichever is picked.
        if self.new_vm.is_some() {
            return "claude";
        }
        let installed = self
            .machine
            .as_ref()
            .and_then(|id| s.machines.iter().find(|m| &m.id == id))
            .map(|m| m.agents.clone())
            .unwrap_or_default();
        AGENTS
            .iter()
            .find(|a| installed.iter().any(|i| i == a.id))
            .map(|a| a.id)
            .unwrap_or("shell")
    }

    /// The chosen machine can't keep sessions in KStudio's agent (Windows, for now).
    fn without_agent(&self, s: &Snapshot) -> bool {
        self.machine
            .as_ref()
            .and_then(|id| s.machines.iter().find(|m| &m.id == id))
            .is_some_and(super::sessions::runs_in_app)
    }

    fn submit(&mut self, cx: &mut Context<Self>) {
        // A new VM: its id is its name's, and it's made first.
        let vm = self.new_vm.clone().and_then(|(system, host)| {
            let host = host?;
            let name = vm_name(&self.engine.current(), &system);
            Some(crate::ops::vm::VmCreate {
                name: name.clone(),
                system,
                host: Some(host),
                cpus: Some(4),
                memory_gb: Some(8),
                disk_gb: None,
                install: if self.agent == "shell" {
                    Vec::new()
                } else {
                    vec![self.agent.to_string()]
                },
            })
        });
        if self.new_vm.is_some() && vm.is_none() {
            return;
        }
        let Some(machine_id) = vm
            .as_ref()
            .map(|v| crate::util::slug(&v.name))
            .or_else(|| self.machine.clone())
        else {
            return;
        };
        let direct = vm.is_none() && self.without_agent(&self.engine.current());
        let text = |e: &Entity<TextInput>, cx: &Context<Self>| {
            Some(e.read(cx).text().trim().to_string()).filter(|t| !t.is_empty())
        };
        // The prepared message, then whatever the user added.
        let message = match (self.prefill.message.clone(), text(&self.prompt, cx)) {
            (Some(m), Some(extra)) => Some(format!("{m}\n\n{extra}")),
            (m, extra) => m.or(extra),
        };
        let title = self.prefill.title.clone().map(|t| {
            match (
                &self.prefill.command,
                crate::fleet::sessions::agent(self.agent),
            ) {
                (None, Some(kind)) if kind.id != "shell" => format!("{} · {t}", kind.name),
                _ => t,
            }
        });
        let session = StartSession {
            machine_id: machine_id.clone(),
            agent: self.agent.to_string(),
            cwd: text(&self.cwd, cx)
                .map(|t| {
                    if t.len() > 1 {
                        t.trim_end_matches('/').to_string()
                    } else {
                        t
                    }
                })
                .unwrap_or_else(|| "~".into()),
            title,
            prompt: if self.agent == "shell" { None } else { message },
            cols: 0,
            rows: 0,
            direct,
            command: self.prefill.command.as_ref().map(|(c, _)| c.clone()),
            typed: None,
        };
        let snapshot = self.engine.current();
        let plan = self.prefill.workspace.clone();
        match (self.place(&snapshot, cx), plan) {
            (Place::Clone, Some(plan)) => {
                if vm.is_none() && !self.workspaces_allowed(&snapshot) {
                    return;
                }
                let workspace = CreateWorkspace {
                    machine: Some(machine_id),
                    platform: None,
                    name: Some(plan.name),
                    repo: Some(plan.repo),
                    git_ref: plan.git_ref,
                    branch: text(&self.branch, cx),
                    owner: Some("app".into()),
                    worktree_of: None,
                };
                match vm {
                    Some(vm) => cx.emit(DialogEvent::StartInNewVm(vm, Some(workspace), session)),
                    None => cx.emit(DialogEvent::StartInWorkspace(workspace, session)),
                }
            }
            (Place::Worktree, plan) => {
                let Some(source) = self.worktree_source(&snapshot, cx) else {
                    return;
                };
                if !self.workspaces_allowed(&snapshot) {
                    return;
                }
                let branch = text(&self.branch, cx);
                let folder = source
                    .path
                    .trim_end_matches('/')
                    .rsplit('/')
                    .next()
                    .unwrap_or("worktree")
                    .to_string();
                let name = plan
                    .as_ref()
                    .map(|p| p.name.clone())
                    .unwrap_or_else(|| match &branch {
                        Some(b) => format!("{folder} · {b}"),
                        None => folder,
                    });
                let workspace = CreateWorkspace {
                    machine: Some(machine_id),
                    platform: None,
                    name: Some(name),
                    repo: source.repo.clone(),
                    git_ref: plan.and_then(|p| p.git_ref),
                    branch,
                    owner: Some("app".into()),
                    worktree_of: Some(source.path),
                };
                cx.emit(DialogEvent::StartInWorkspace(workspace, session));
            }
            _ => match vm {
                Some(vm) => cx.emit(DialogEvent::StartInNewVm(vm, None, session)),
                None => cx.emit(DialogEvent::StartSession(session)),
            },
        }
    }

    /// The checkout a worktree would come from, on the chosen machine: one of
    /// the repository it's about (a clean one first, not a workspace itself),
    /// else the one the Folder field points at.
    fn worktree_source(&self, s: &Snapshot, cx: &App) -> Option<crate::fleet::model::Checkout> {
        let machine = self.machine.as_ref().filter(|_| self.new_vm.is_none())?;
        let here = s.checkouts.iter().filter(|c| &c.machine_id == machine);
        match &self.prefill.workspace {
            Some(plan) => here
                .filter(|c| {
                    c.repo
                        .as_deref()
                        .is_some_and(|r| r.eq_ignore_ascii_case(&plan.repo))
                        && !c.path.contains("/kstudio/workspaces/")
                })
                .min_by_key(|c| c.dirty)
                .cloned(),
            None => {
                let typed = self.cwd.read(cx).text().trim().to_string();
                here.into_iter()
                    .find(|c| {
                        !typed.is_empty() && crate::fleet::workspaces::same_folder(&c.path, &typed)
                    })
                    .cloned()
            }
        }
    }

    /// Where it works, as chosen: a worktree needs a checkout there and a
    /// clone needs a repository, else it's the folder.
    fn place(&self, s: &Snapshot, cx: &App) -> Place {
        match self.place {
            Place::Worktree if self.worktree_source(s, cx).is_some() => Place::Worktree,
            Place::Worktree | Place::Clone
                if self
                    .prefill
                    .workspace
                    .as_ref()
                    .is_some_and(|p| p.preferred || self.place == Place::Clone) =>
            {
                Place::Clone
            }
            _ => Place::Folder,
        }
    }

    fn workspaces_allowed(&self, s: &Snapshot) -> bool {
        self.machine
            .as_ref()
            .and_then(|id| s.machines.iter().find(|m| &m.id == id))
            .is_some_and(|m| m.workspaces_allowed)
    }
}

/// What the Folder field points at: the folder to list ("~/code") and the
/// start of a name in it ("ap" in "~/code/ap").
fn folder_query(text: &str) -> (String, String) {
    let t = text.trim();
    if t.is_empty() || t == "~" {
        return ("~".into(), String::new());
    }
    let (dir, name) = match t.rsplit_once('/') {
        Some(("", name)) => ("/", name),
        Some((dir, name)) => (dir, name),
        // A bare name is in the home folder, where sessions start.
        None => ("~", t),
    };
    (dir.to_string(), name.to_string())
}

/// `name` inside `dir`, ending in a slash so its folders list next.
fn folder_path(dir: &str, name: &str) -> String {
    if dir == "/" {
        format!("/{name}/")
    } else {
        format!("{}/{name}/", dir.trim_end_matches('/'))
    }
}

impl NewSessionDialog {
    /// The folders where the Folder field points: click one to go into it.
    /// Every state of the browser keeps the same frame: section title, a
    /// message, and one unambiguous action. Never collapse into a bare line.
    fn folder_browser_message(
        &self,
        theme: &Theme,
        cx: &mut Context<Self>,
        message: AnyElement,
    ) -> AnyElement {
        let (dir, _) = folder_query(self.cwd.read(cx).text());
        let here = if dir == "~" {
            "~（用户主目录）".to_string()
        } else {
            dir.clone()
        };
        let use_dir = format!("{}/", dir.trim_end_matches('/'));
        div()
            .flex()
            .flex_col()
            .gap(px(8.))
            .p(px(10.))
            .rounded(crate::ui::kit::corner(7.))
            .border_1()
            .border_color(theme.border_variant)
            .child(
                label(theme, "此目录中的文件夹")
                    .text_size(px(11.5))
                    .text_color(theme.text_muted),
            )
            .child(message)
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .child(
                        Button::new("ns-use-here", "使用当前文件夹")
                            .icon("check")
                            .style(ButtonStyle::Primary)
                            .on_click(cx.listener(move |this, _, _, cx| {
                                this.go_to_folder(use_dir.clone(), cx)
                            })),
                    )
                    .child(
                        div()
                            .min_w(px(0.))
                            .truncate()
                            .text_size(px(11.))
                            .text_color(theme.text_placeholder)
                            .child(format!("会话将在 {here} 中创建")),
                    ),
            )
            .into_any_element()
    }

    fn folder_browser(&self, theme: &Theme, cx: &mut Context<Self>) -> Option<AnyElement> {
        let quiet = |text: String| {
            div()
                .px(px(2.))
                .text_size(px(11.5))
                .text_color(theme.text_placeholder)
                .child(text)
                .into_any_element()
        };

        let Some(asked) = self.folders_asked.clone() else {
            return Some(self.folder_browser_message(
                theme,
                cx,
                quiet("当前机器暂不支持目录浏览。可输入完整路径后点「前往」，或直接使用当前位置。".into()),
            ));
        };
        let Some((shown, load)) = self.folders.as_ref() else {
            return Some(self.folder_browser_message(
                theme,
                cx,
                quiet("正在准备目录…".into()),
            ));
        };
        // Still showing the last folder while the next one loads: not clickable.
        let stale = *shown != asked;
        let (dir, typed) = folder_query(self.cwd.read(cx).text());
        let listing = match load {
            Load::Ready(l) => l,
            Load::Loading => {
                return Some(self.folder_browser_message(
                    theme,
                    cx,
                    div()
                        .flex()
                        .items_center()
                        .gap(px(6.))
                        .child(kit::spinner("ns-folders", 11., theme.text_placeholder))
                        .child(quiet("正在查找…".into()))
                        .into_any_element(),
                ));
            }
            Load::Failed(e) => {
                return Some(self.folder_browser_message(theme, cx, quiet(e.clone())))
            }
        };
        let needle = typed.to_lowercase();
        let mut found: Vec<&str> = listing
            .entries
            .iter()
            .filter(|e| e.folder && (needle.starts_with('.') || !e.name.starts_with('.')))
            .map(|e| e.name.as_str())
            .filter(|n| n.to_lowercase().contains(&needle))
            .collect();
        found.sort_by_key(|n| !n.to_lowercase().starts_with(&needle));
        const SHOWN: usize = 24;
        let more = found.len().saturating_sub(SHOWN);
        // A directory browser is a list of rows, not a cloud of chips: each
        // row has an icon, a name, hover feedback and an "enter" affordance.
        let rows: Vec<AnyElement> = found
            .iter()
            .take(SHOWN)
            .enumerate()
            .map(|(i, name)| {
                let next = folder_path(&dir, name);
                div()
                    .id(("ns-dir", i))
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .h(px(30.))
                    .px(px(8.))
                    .rounded(crate::ui::kit::corner(5.))
                    .border_1()
                    .border_color(theme.border_variant)
                    .when(stale, |d| d.opacity(0.5))
                    .when(!stale, |d| {
                        d.cursor_pointer().hover(|st| st.bg(theme.element_hover))
                    })
                    .child(kit::color_icon(theme, "folder", 13., theme.text_muted))
                    .child(
                        div()
                            .flex_1()
                            .min_w(px(0.))
                            .truncate()
                            .font_family(mono_font())
                            .text_size(px(12.))
                            .child(name.to_string()),
                    )
                    .child(kit::icon("arrow-right", 11., theme.text_placeholder))
                    .on_click(cx.listener(move |this, _, _, cx| {
                        if !stale {
                            this.go_to_folder(next.clone(), cx)
                        }
                    }))
                    .into_any_element()
            })
            .collect();

        // Clickable breadcrumbs: every segment jumps back to that level.
        let here = super::files::display(listing);
        let display = super::files::tilde(&listing.path, &listing.home);
        let names: Vec<String> = display
            .split('/')
            .filter(|part| !part.is_empty())
            .map(String::from)
            .collect();
        let mut acc = String::new();
        let mut crumbs: Vec<AnyElement> = Vec::new();
        for (i, name) in names.iter().enumerate() {
            let target = if i == 0 {
                "~/".to_string()
            } else {
                folder_path(acc.trim_end_matches('/'), name)
            };
            acc = target.clone();
            if i > 0 {
                crumbs.push(
                    div()
                        .text_size(px(11.5))
                        .text_color(theme.text_placeholder)
                        .child("/")
                        .into_any_element(),
                );
            }
            crumbs.push(
                div()
                    .id(("ns-crumb", i))
                    .px(px(4.))
                    .rounded(crate::ui::kit::corner(4.))
                    .cursor_pointer()
                    .hover(|st| st.bg(theme.element_hover))
                    .text_size(px(11.5))
                    .font_family(mono_font())
                    .text_color(theme.text)
                    .child(name.clone())
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.go_to_folder(target.clone(), cx)
                    }))
                    .into_any_element(),
            );
        }
        let parent = match listing.path.trim_end_matches('/').rsplit_once('/') {
            _ if listing.path == "/" => None,
            Some(("", _)) => Some("/".to_string()),
            Some((up, _)) => Some(super::files::tilde(up, &listing.home) + "/"),
            None => None,
        };
        let header = div()
            .flex()
            .items_center()
            .gap(px(6.))
            .h(px(24.))
            .child(
                div()
                    .flex_1()
                    .min_w(px(0.))
                    .flex()
                    .items_center()
                    .gap(px(2.))
                    .children(crumbs),
            )
            .when(stale, |d| {
                d.child(kit::spinner("ns-folders", 11., theme.text_placeholder))
            })
            .children(parent.map(|up| {
                Button::icon_only("ns-up", "arrow-up")
                    .tooltip("上一级文件夹")
                    .disabled(stale)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.go_to_folder(up.clone(), cx)
                    }))
            }))
            .child(
                Button::icon_only("ns-refresh", "refresh-cw")
                    .tooltip("刷新")
                    .disabled(stale)
                    .on_click(cx.listener(|this, _, _, cx| this.refresh_folders(cx))),
            );
        let body = if rows.is_empty() {
            quiet(if needle.is_empty() {
                "此处没有文件夹，可直接使用当前位置。".into()
            } else {
                format!("没有匹配“{typed}”的文件夹。")
            })
        } else {
            div()
                .flex()
                .flex_col()
                .gap(px(2.))
                .children(rows)
                .into_any_element()
        };
        // One unambiguous final action: commit the folder being browsed,
        // instead of leaving the typed path as an implicit selection.
        let use_dir = format!("{}/", dir.trim_end_matches('/'));
        let use_here = div()
            .flex()
            .items_center()
            .gap(px(8.))
            .pt(px(4.))
            .child(
                Button::new("ns-use-here", "使用当前文件夹")
                    .icon("check")
                    .style(ButtonStyle::Primary)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.go_to_folder(use_dir.clone(), cx)
                    })),
            )
            .child(
                div()
                    .min_w(px(0.))
                    .truncate()
                    .text_size(px(11.))
                    .text_color(theme.text_placeholder)
                    .child(format!("会话将在 {here} 中创建")),
            );
        Some(
            div()
                .flex()
                .flex_col()
                .gap(px(8.))
                .p(px(10.))
                .rounded(crate::ui::kit::corner(7.))
                .border_1()
                .border_color(theme.border_variant)
                .child(header)
                .child(
                    label(theme, "此目录中的文件夹")
                        .text_size(px(11.5))
                        .text_color(theme.text_muted),
                )
                .child(body)
                .when(more > 0, |d| {
                    d.child(quiet(format!("另有 {more} 项，请输入文字缩小范围。")))
                })
                .child(use_here)
                .into_any_element(),
        )
    }

    /// Where it works: a new worktree of a checkout there, a new workspace
    /// with a fresh clone, or a folder that's already there.
    fn where_choice(
        &self,
        theme: &Theme,
        place: Place,
        source: Option<&crate::fleet::model::Checkout>,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let plan = self.prefill.workspace.as_ref();
        let option = |id: &'static str,
                      glyph: &'static str,
                      title: &'static str,
                      note: SharedString,
                      value: Place,
                      cx: &mut Context<Self>| {
            let selected = place == value;
            div()
                .id(id)
                .flex_1()
                .min_w(px(0.))
                .flex()
                .items_center()
                .gap(px(10.))
                .p(px(10.))
                .rounded(crate::ui::kit::corner(8.))
                .border_1()
                .cursor_pointer()
                .border_color(if selected {
                    theme.accent
                } else {
                    theme.border_variant
                })
                .bg(if selected {
                    theme.accent.opacity(0.10)
                } else {
                    theme.element
                })
                .child(kit::color_tile(glyph, 26.))
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .min_w(px(0.))
                        .child(
                            div()
                                .text_size(px(12.5))
                                .font_weight(FontWeight::MEDIUM)
                                .child(title),
                        )
                        .child(
                            div()
                                .text_size(px(11.))
                                .text_color(theme.text_placeholder)
                                .truncate()
                                .child(note),
                        ),
                )
                .on_click(cx.listener(move |this, _, _, cx| {
                    this.place = value;
                    cx.notify()
                }))
                .into_any_element()
        };
        let mut options = Vec::new();
        if source.is_some() {
            options.push(option(
                "ns-where-wt",
                "git-branch",
                "新建 worktree",
                "使用独立分支".into(),
                Place::Worktree,
                cx,
            ));
        }
        if plan.is_some() {
            options.push(option(
                "ns-where-ws",
                "layers",
                "全新克隆",
                "创建新的副本".into(),
                Place::Clone,
                cx,
            ));
        }
        let folder_note = if plan.is_some() {
            "选择已有文件夹"
        } else {
            "就在此处"
        };
        options.push(option(
            "ns-where-folder",
            "folder-open",
            "文件夹",
            folder_note.into(),
            Place::Folder,
            cx,
        ));
        div()
            .flex()
            .gap(px(8.))
            .children(options)
            .into_any_element()
    }

    /// The branch to work on, and whether the machine takes workspaces.
    fn workspace_fields(
        &self,
        theme: &Theme,
        place: Place,
        source: Option<&crate::fleet::model::Checkout>,
        machine: Option<&crate::fleet::model::Machine>,
        cx: &mut Context<Self>,
    ) -> AnyElement {
        let name = machine
            .map(|m| m.name.clone())
            .unwrap_or_else(|| "机器".into());
        let plan = self.prefill.workspace.as_ref();
        let what = match (place, source, plan) {
            (Place::Worktree, Some(c), plan) => {
                let from = match plan.and_then(|p| p.git_ref.as_deref()) {
                    Some(r) if r.starts_with("pull/") => "拉取请求".to_string(),
                    Some(r) => r.to_string(),
                    None => "默认分支".to_string(),
                };
                format!(
                    "在 {name} 上为 {} 创建 Git worktree：使用独立文件夹，并从 {from} 创建独立分支。原仓库保持不变，其他智能体也可继续使用。",
                    c.path
                )
            }
            (_, _, Some(plan)) => match &plan.git_ref {
                Some(r) if r.starts_with("pull/") => {
                    format!("在 {name} 上克隆 {} 并检出拉取请求。", plan.repo)
                }
                Some(r) => format!("在 {name} 上克隆 {} 并检出 {r}。", plan.repo),
                None => format!("在 {name} 上克隆 {}。", plan.repo),
            },
            _ => String::new(),
        };
        let off = machine.filter(|m| !m.workspaces_allowed).map(|m| {
            let id = m.id.clone();
            div()
                .flex()
                .items_center()
                .gap(px(10.))
                .p(px(10.))
                .rounded(crate::ui::kit::corner(6.))
                .bg(theme.warning.opacity(0.10))
                .text_size(px(12.5))
                .child(icon("info", 14., theme.warning))
                .child(
                    div()
                        .flex_1()
                        .min_w(px(0.))
                        .child(format!("{} 已禁用工作区。", m.name)),
                )
                .child(
                    Button::new("ns-allow-ws", "启用工作区").on_click(cx.listener(
                        move |this, _, _, cx| {
                            if let Err(e) = this.engine.set_workspaces_allowed(&id, true) {
                                tracing::warn!("启用工作区：{e}");
                            }
                            cx.notify()
                        },
                    )),
                )
        });
        // No checkout of it found there: say how to point KStudio at one.
        let missing = plan.filter(|_| source.is_none()).map(|p| {
            div().text_size(px(11.5)).text_color(theme.text_placeholder).child(format!(
                "未在 {name} 上找到 {} 的仓库。如果已有仓库，请在“设置 › 通用 › 代码文件夹”中添加其路径后重试；智能体将基于它创建独立分支的 worktree，而不是重新克隆。",
                p.repo
            ))
        });
        div()
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(field(theme, "分支", self.branch.clone(), None))
            .child(
                div()
                    .text_size(px(11.5))
                    .text_color(theme.text_placeholder)
                    .child(what),
            )
            .children(missing)
            .children(off)
            .into_any_element()
    }
}

/// The window height a dialog's title, intro, buttons and margins take.
pub(super) const MODAL_CHROME: f32 = 300.;

/// "ubuntu-1", "debian-2": the first name of that kind not taken yet.
fn vm_name(s: &Snapshot, system: &str) -> String {
    let base = system.split('-').next().unwrap_or("vm");
    let taken: Vec<String> = s.machines.iter().map(|m| m.name.to_lowercase()).collect();
    (1..)
        .map(|n| format!("{base}-{n}"))
        .find(|n| !taken.contains(n))
        .unwrap_or_else(|| base.to_string())
}

/// Machines that can run sessions: any with a host (or this computer).
fn session_machines(s: &Snapshot) -> Vec<&crate::fleet::model::Machine> {
    s.machines.iter().filter(|m| !m.host.is_empty()).collect()
}

impl Render for NewSessionDialog {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let snapshot = self.engine.current();
        if !self.agent_picked {
            // What's installed often arrives after the dialog opens.
            self.agent = self.default_agent(&snapshot);
        }
        let machine = self
            .machine
            .as_ref()
            .and_then(|id| snapshot.machines.iter().find(|m| &m.id == id))
            .cloned();
        let checked = machine
            .as_ref()
            .is_some_and(|m| m.agent_version.is_some() || m.sessions_error.is_some());
        let installed: Vec<String> = machine
            .as_ref()
            .map(|m| m.agents.clone())
            .unwrap_or_default();

        // Machines of their own first; the VMs and containers inside one
        // under it ("在 Beelink 上"); then a new VM, made for this.
        let all = session_machines(&snapshot);
        let host_of = |m: &crate::fleet::model::Machine| {
            m.parent
                .as_ref()
                .filter(|p| p.inside() && all.iter().any(|h| h.id == p.machine_id))
                .map(|p| p.machine_id.clone())
        };
        let machine_chip = |i: usize, m: &crate::fleet::model::Machine, cx: &mut Context<Self>| {
            let selected = self.new_vm.is_none() && self.machine.as_deref() == Some(m.id.as_str());
            let id = m.id.clone();
            let kind = m
                .parent
                .as_ref()
                .filter(|p| p.inside())
                .map(|p| if p.relation == "vm" { "VM" } else { "容器" });
            div()
                .id(("ns-machine", i))
                .flex()
                .items_center()
                .gap(px(6.))
                .h(px(26.))
                .px(px(10.))
                .rounded(crate::ui::kit::corner(6.))
                .border_1()
                .cursor_pointer()
                .border_color(if selected {
                    theme.accent
                } else {
                    theme.border_variant
                })
                .bg(if selected {
                    theme.accent.opacity(0.12)
                } else {
                    theme.element
                })
                .text_size(px(12.5))
                .child(
                    div()
                        .size(px(7.))
                        .rounded_full()
                        .bg(theme.machine_status(m)),
                )
                .child(m.name.clone())
                .children(kind.map(|k| {
                    div()
                        .text_size(px(11.))
                        .text_color(theme.text_placeholder)
                        .child(k)
                }))
                .on_click(cx.listener(move |this, _, _, cx| {
                    this.machine = Some(id.clone());
                    this.new_vm = None;
                    this.agent_picked = false;
                    this.list_folders(cx);
                    this.load_checkouts(&this.engine.current());
                    // Find out what's installed there if we don't know yet.
                    let engine = this.engine.clone();
                    let id = id.clone();
                    engine.runtime().clone().spawn(async move {
                        let _ = engine.refresh_sessions(&id).await;
                    });
                    cx.notify()
                }))
                .into_any_element()
        };
        let mut i = 0;
        let mut own: Vec<AnyElement> = Vec::new();
        for m in all.iter().filter(|m| host_of(m).is_none()) {
            own.push(machine_chip(i, m, cx));
            i += 1;
        }
        // Linux VMs need a machine with Docker.
        let vm_hosts: Vec<crate::ops::vm::VmHost> = self
            .engine
            .vm_options()
            .hosts
            .into_iter()
            .filter(|h| h.systems.iter().any(|s| s.starts_with("ubuntu")))
            .collect();
        if !vm_hosts.is_empty() {
            let on = self.new_vm.is_some();
            let best = vm_hosts
                .iter()
                .max_by_key(|h| h.memory_free.unwrap_or(0))
                .map(|h| h.machine_id.clone());
            own.push(
                div()
                    .id("ns-new-vm")
                    .flex()
                    .items_center()
                    .gap(px(6.))
                    .h(px(26.))
                    .px(px(10.))
                    .rounded(crate::ui::kit::corner(6.))
                    .border_1()
                    .border_dashed()
                    .cursor_pointer()
                    .border_color(if on { theme.accent } else { theme.border })
                    .bg(if on {
                        theme.accent.opacity(0.12)
                    } else {
                        theme.element
                    })
                    .text_size(px(12.5))
                    .text_color(if on { theme.text } else { theme.text_muted })
                    .child(icon(
                        "box",
                        12.,
                        if on { theme.text } else { theme.text_muted },
                    ))
                    .child("新建虚拟机")
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.new_vm = Some(("ubuntu-24.04".into(), best.clone()));
                        this.agent_picked = false;
                        cx.notify()
                    }))
                    .into_any_element(),
            );
        }
        let mut groups: Vec<AnyElement> = Vec::new();
        for h in all.iter().filter(|m| host_of(m).is_none()) {
            let guests: Vec<&&crate::fleet::model::Machine> = all
                .iter()
                .filter(|g| host_of(g).as_deref() == Some(h.id.as_str()))
                .collect();
            if guests.is_empty() {
                continue;
            }
            let mut chips: Vec<AnyElement> = Vec::new();
            for g in guests {
                chips.push(machine_chip(i, g, cx));
                i += 1;
            }
            groups.push(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .child(
                        div()
                            .flex_none()
                            .flex()
                            .items_center()
                            .gap(px(4.))
                            .text_size(px(11.5))
                            .text_color(theme.text_placeholder)
                            .child(icon("corner-down-right", 11., theme.text_placeholder))
                            .child(format!("位于 {}", h.name)),
                    )
                    .child(div().flex().flex_wrap().gap(px(6.)).children(chips))
                    .into_any_element(),
            );
        }
        let vm_form = self.new_vm.clone().map(|(system, host)| {
            let chip = |id: SharedString, text: String, selected: bool| {
                div()
                    .id(id)
                    .h(px(24.))
                    .px(px(8.))
                    .flex()
                    .items_center()
                    .rounded(crate::ui::kit::corner(5.))
                    .border_1()
                    .cursor_pointer()
                    .text_size(px(12.))
                    .border_color(if selected { theme.accent } else { theme.border_variant })
                    .bg(if selected { theme.accent.opacity(0.10) } else { theme.element })
                    .text_color(if selected { theme.text } else { theme.text_muted })
                    .child(text)
            };
            let systems: Vec<AnyElement> = crate::ops::vm::SYSTEMS
                .iter()
                .filter(|s| s.os == "linux" && vm_hosts.iter().any(|h| h.systems.iter().any(|x| x == s.id)))
                .map(|s| {
                    let id = s.id.to_string();
                    chip(SharedString::from(format!("ns-vs-{id}")), s.name.to_string(), system == id)
                        .on_click(cx.listener(move |this, _, _, cx| {
                            if let Some(v) = this.new_vm.as_mut() {
                                v.0 = id.clone();
                            }
                            cx.notify()
                        }))
                        .into_any_element()
                })
                .collect();
            let hosts: Vec<AnyElement> = vm_hosts
                .iter()
                .filter(|h| h.systems.iter().any(|x| *x == system))
                .map(|h| {
                    let id = h.machine_id.clone();
                    chip(SharedString::from(format!("ns-vh-{id}")), format!("位于 {}", h.name), host.as_deref() == Some(id.as_str()))
                        .on_click(cx.listener(move |this, _, _, cx| {
                            if let Some(v) = this.new_vm.as_mut() {
                                v.1 = Some(id.clone());
                            }
                            cx.notify()
                        }))
                        .into_any_element()
                })
                .collect();
            let name = vm_name(&snapshot, &system);
            let with = match crate::fleet::sessions::agent(self.agent) {
                Some(k) if k.id != "shell" => format!("，预装 {}", k.name),
                _ => String::new(),
            };
            div()
                .flex()
                .flex_col()
                .gap(px(8.))
                .p(px(10.))
                .rounded(crate::ui::kit::corner(8.))
                .border_1()
                .border_color(theme.border_variant)
                .bg(theme.element.opacity(0.5))
                .child(div().flex().flex_wrap().gap(px(6.)).children(systems))
                .child(div().flex().flex_wrap().gap(px(6.)).children(hosts))
                .child(div().text_size(px(11.5)).text_color(theme.text_placeholder).child(format!(
                    "将创建名为 {name} 的 Linux 容器{with}，几分钟内就绪并加入机器列表。用完后可在其页面销毁。"
                )))
        });
        let picker = div()
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(div().flex().flex_wrap().gap(px(6.)).children(own))
            .children(groups)
            .children(vm_form);

        // Agents, three to a row.
        let card =
            |i: usize, kind: &'static crate::fleet::sessions::AgentKind, cx: &mut Context<Self>| {
                let selected = self.agent == kind.id;
                let found = kind.id == "shell" || installed.iter().any(|a| a == kind.id);
                let (icon_name, (from, to)) = super::kit::agent_look(kind.id);
                let new_vm = self.new_vm.is_some();
                let found = found || new_vm;
                let note = match (kind.id, found, checked) {
                    ("shell", _, _) => "你的登录 Shell",
                    (_, _, _) if new_vm => "随虚拟机安装",
                    (_, true, _) => "已安装",
                    (_, false, true) => "未安装",
                    (_, false, false) => "正在检查…",
                };
                div()
                    .id(("ns-agent", i))
                    .flex_1()
                    .min_w(px(0.))
                    .flex()
                    .items_center()
                    .gap(px(6.))
                    .p(px(8.))
                    .rounded(crate::ui::kit::corner(8.))
                    .border_1()
                    .cursor_pointer()
                    .border_color(if selected {
                        theme.accent
                    } else {
                        theme.border_variant
                    })
                    .bg(if selected {
                        theme.accent.opacity(0.10)
                    } else {
                        theme.element
                    })
                    .when(!found && checked, |d| d.opacity(0.55))
                    .child(super::kit::tile(icon_name, from, to, 28.))
                    .child(
                        div()
                            .flex_1()
                            .min_w(px(0.))
                            .flex()
                            .flex_col()
                            .child(
                                // Keep every label on one line: a long product
                                // name must not make its row taller. The full
                                // name is always available on hover.
                                div()
                                    .id(("ns-agent-name", i))
                                    .text_size(px(12.))
                                    .font_weight(FontWeight::MEDIUM)
                                    .truncate()
                                    .tooltip(move |window, cx| {
                                        kit::Tooltip::view(kind.name.into(), window, cx)
                                    })
                                    .child(kind.name),
                            )
                            .child(
                                div()
                                    .text_size(px(11.))
                                    .text_color(theme.text_placeholder)
                                    .child(note),
                            ),
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.agent = kind.id;
                        this.agent_picked = true;
                        cx.notify()
                    }))
            };
        // One flat two-column grid, in registry order; no group labels. Two
        // columns give every product name enough room to stay on one line
        // (DeepSeek Harness was wrapping / truncating at three columns), and
        // the fixed-height scroll band below keeps the dialog compact.
        let mut rows = Vec::new();
        for (r, chunk) in AGENTS.chunks(2).enumerate() {
            let cards: Vec<AnyElement> = chunk
                .iter()
                .enumerate()
                .map(|(c, k)| card(r * 2 + c, k, cx).into_any_element())
                .collect();
            // Fixed row height makes the scroll band's max height an exact
            // multiple of a row, so no card is ever clipped mid-way.
            rows.push(
                div()
                    .flex_none()
                    .h(px(48.))
                    .flex()
                    .gap(px(8.))
                    .children(cards)
                    .into_any_element(),
            );
        }

        // Checkouts of the repository at hand, then where sessions run on this
        // machine, then workspace folders there.
        let on_machine = |id: &str| self.machine.as_deref() == Some(id);
        let mut folders: Vec<String> = Vec::new();
        for path in snapshot
            .checkouts
            .iter()
            .filter(|c| {
                on_machine(&c.machine_id)
                    && self.prefill.repo.is_some()
                    && c.repo.as_deref().map(str::to_lowercase)
                        == self.prefill.repo.as_deref().map(str::to_lowercase)
            })
            .map(|c| c.path.clone())
            .chain(
                snapshot
                    .sessions
                    .iter()
                    .filter(|x| on_machine(&x.machine_id) && !matches!(x.cwd.as_str(), "" | "~"))
                    .map(|x| x.cwd.clone()),
            )
            .chain(
                snapshot
                    .workspaces
                    .iter()
                    .filter(|w| on_machine(&w.machine_id))
                    .map(|w| w.path.clone()),
            )
        {
            if folders.len() < 5 && !folders.contains(&path) {
                folders.push(path);
            }
        }
        // Shown as ~/... once the machine's home folder is known.
        let home = match &self.folders {
            Some(((m, _), Load::Ready(l))) if self.machine.as_ref() == Some(m) => l.home.clone(),
            _ => String::new(),
        };
        let has_recent = !folders.is_empty();
        let folder_chips =
            div()
                .flex()
                .flex_col()
                .gap(px(4.))
                .when(has_recent, |d| {
                    d.child(
                        label(&theme, "最近使用")
                            .text_size(px(11.5))
                            .text_color(theme.text_muted),
                    )
                })
                .children(folders.into_iter().enumerate().map(|(i, path)| {
                    let path = super::files::tilde(&path, &home);
                    let value = path.clone();
                    div()
                        .id(("ns-folder", i))
                        .h(px(28.))
                        .px(px(8.))
                        .flex()
                        .items_center()
                        .gap(px(8.))
                        .child(kit::color_icon(
                            &theme,
                            "clock",
                            12.,
                            theme.text_placeholder,
                        ))
                        .rounded(crate::ui::kit::corner(5.))
                        .border_1()
                        .border_color(theme.border_variant)
                        .bg(theme.element)
                        .cursor_pointer()
                        .hover(|st| st.bg(theme.element_hover))
                        .child(
                            div()
                                .flex_1()
                                .min_w(px(0.))
                                .truncate()
                                .font_family(mono_font())
                                .text_size(px(11.5))
                                .text_color(theme.text_muted)
                                .child(path),
                        )
                        .child(kit::icon("arrow-right", 11., theme.text_placeholder))
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.cwd.update(cx, |i, cx| i.set_text(value.clone(), cx))
                        }))
                }));

        // Without the agent the session lives in this window only; say so.
        let in_app = self.without_agent(&snapshot);
        let machine_name = machine.as_ref().map(|m| m.name.clone()).unwrap_or_default();
        let in_app_note = in_app.then(|| {
            div()
                .flex()
                .items_start()
                .gap(px(10.))
                .p(px(10.))
                .rounded(crate::ui::kit::corner(6.))
                .bg(theme.warning.opacity(0.10))
                .text_size(px(12.5))
                .text_color(theme.text)
                .child(div().pt(px(1.)).child(icon("info", 14., theme.warning)))
                .child(div().flex_1().min_w(px(0.)).child(format!(
                    "{machine_name} 上的会话仅在 KStudio 打开时运行，暂不支持在后台持续运行。"
                )))
        });
        let place = self.place(&snapshot, cx);
        let source = self.worktree_source(&snapshot, cx);
        let into_workspace = place != Place::Folder;
        let can_start = match &self.new_vm {
            Some((_, host)) => host.is_some(),
            None => {
                self.machine.is_some() && (!into_workspace || self.workspaces_allowed(&snapshot))
            }
        };
        let start_label = match (self.new_vm.is_some(), into_workspace) {
            (true, true) => "创建虚拟机和工作区并启动",
            (true, false) => "创建虚拟机并启动",
            (false, true) if place == Place::Worktree => "创建 worktree 并启动",
            (false, true) => "创建工作区并启动",
            (false, false) => "启动会话",
        };

        // The buttons stay in view; what's between them and the title scrolls.
        let body_max = (f32::from(window.viewport_size().height) - MODAL_CHROME).max(220.);
        // The agent catalog scrolls in a band of its own, so adding more CLIs
        // never pushes the folder picker / first message / footer off screen.
        // Snap the height to whole rows (48px card + 8px gap, both explicit
        // above) so the band never cuts a card in half.
        let agent_row = 56.;
        let agent_rows = (f32::from(window.viewport_size().height) * 0.30 / agent_row)
            .floor()
            .clamp(3., 5.);
        let agents_max = agent_rows * agent_row - 8.;
        let fields = div()
            .flex()
            .flex_col()
            .gap(px(14.))
            .child(field(&theme, "机器", picker, None))
            .map(|d| match &self.prefill.command {
                // A prepared command (a Docker workspace's shell) instead of an agent.
                Some((_, what)) => d.child(field(
                    &theme,
                    "运行内容",
                    div()
                        .text_size(px(12.5))
                        .text_color(theme.text_muted)
                        .child(what.clone()),
                    None,
                )),
                None => d.child(field(
                    &theme,
                    "智能体",
                    div()
                        .id("ns-agents")
                        .flex()
                        .flex_col()
                        .justify_start()
                        .gap(px(8.))
                        .max_h(px(agents_max))
                        .overflow_y_scroll()
                        .children(rows),
                    None,
                )),
            })
            .when(self.prefill.workspace.is_some() || source.is_some(), |d| {
                d.child(field(
                    &theme,
                    "工作位置",
                    self.where_choice(&theme, place, source.as_ref(), cx),
                    None,
                ))
            })
            .map(|d| match place {
                Place::Worktree | Place::Clone => d.child(self.workspace_fields(
                    &theme,
                    place,
                    source.as_ref(),
                    machine.as_ref(),
                    cx,
                )),
                Place::Folder if self.new_vm.is_some() => d,
                Place::Folder => {
                    let dir_now = folder_query(self.cwd.read(cx).text()).0;
                    let current = if dir_now == "~" {
                        "~（用户主目录）".to_string()
                    } else {
                        dir_now.clone()
                    };
                    let use_now = format!("{}/", dir_now.trim_end_matches('/'));
                    d.child(field(
                    &theme,
                    "文件夹",
                    div()
                        .flex()
                        .flex_col()
                        .gap(px(8.))
                        .child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(6.))
                                .child(div().flex_1().min_w(px(0.)).child(self.cwd.clone()))
                                .child(
                                    Button::new("ns-folder-go", "前往")
                                        .icon("arrow-right")
                                        .style(ButtonStyle::Ghost)
                                        .on_click(cx.listener(|this, _, _, cx| {
                                            let text = this.cwd.read(cx).text().trim().to_string();
                                            let (target, _) = folder_query(&text);
                                            this.go_to_folder(
                                                format!("{}/", target.trim_end_matches('/')),
                                                cx,
                                            );
                                        })),
                                ),
                        )
                        .child(
                            div()
                                .text_size(px(11.))
                                .text_color(theme.text_placeholder)
                                .child("输入路径后回车或点「前往」；下方浏览目录并进入子文件夹"),
                        )
                        .child(
                            div()
                                .flex()
                                .items_center()
                                .gap(px(6.))
                                .child(kit::icon("check", 11., theme.success))
                                .child(
                                    div()
                                        .text_size(px(11.5))
                                        .text_color(theme.text_muted)
                                        .child(format!("当前位置：{current}")),
                                )
                                .child(div().flex_1())
                                .child(
                                    Button::new("ns-use-now", "使用当前位置")
                                        .icon("check")
                                        .style(ButtonStyle::Outlined)
                                        .on_click(cx.listener(move |this, _, _, cx| {
                                            this.go_to_folder(use_now.clone(), cx)
                                        })),
                                ),
                        )
                        .child(folder_chips)
                        .children(self.folder_browser(&theme, cx)),
                    None,
                    ))
                }
            })
            .when(self.agent != "shell", |d| {
                let prepared = self.prefill.message.clone().map(|m| {
                    // An excerpt (the agent gets all of it). No scroll box of its own:
                    // one inside the dialog's makes the wheel stick.
                    let lines: Vec<&str> = m.lines().filter(|l| !l.trim().is_empty()).collect();
                    let mut shown: String = lines
                        .iter()
                        .take(5)
                        .copied()
                        .collect::<Vec<_>>()
                        .join("\n")
                        .chars()
                        .take(480)
                        .collect();
                    if lines.len() > 5 || shown.chars().count() >= 480 {
                        shown.push_str(" …");
                    }
                    div()
                        .p(px(10.))
                        .rounded(crate::ui::kit::corner(6.))
                        .bg(theme.element)
                        .border_1()
                        .border_color(theme.border_variant)
                        .flex()
                        .flex_col()
                        .gap(px(6.))
                        .children(self.prefill.source.clone().map(|s| {
                            div()
                                .text_size(px(11.))
                                .text_color(theme.text_placeholder)
                                .child(format!("来自 {s}"))
                        }))
                        .child(
                            div()
                                .w_full()
                                .text_size(px(12.))
                                .text_color(theme.text_muted)
                                .child(shown),
                        )
                });
                d.child(field(
                    &theme,
                    "第一条消息",
                    div()
                        .flex()
                        .flex_col()
                        .gap(px(8.))
                        .children(prepared)
                        .child(self.prompt.clone()),
                    None,
                ))
            })
            .children(in_app_note);
        // A scroll area around one column (as a column itself it squeezes its children).
        let body = div()
            .id("ns-body")
            .max_h(px(body_max))
            .overflow_y_scroll()
            .child(fields);
        frame(
            &theme,
            "新建会话",
            Some("在你的一台机器上通过终端运行智能体或 Shell。关闭 KStudio 后会话仍会继续，可从侧边栏返回。".into()),
        )
        .child(dismiss_close("ns-close", cx))
        .child(body)
        .child(footer(vec![
            Button::new("ns-cancel", "取消").style(ButtonStyle::Ghost).on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed))).into_any_element(),
            Button::new("ns-start", start_label)
                .style(ButtonStyle::Primary)
                .icon(if into_workspace { "layers" } else { "square-terminal" })
                .disabled(!can_start)
                .on_click(cx.listener(|this, _, _, cx| this.submit(cx)))
                .into_any_element(),
        ]))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_folder_field_points_at_a_folder_and_a_name() {
        let q = |t: &str| folder_query(t);
        assert_eq!(q(""), ("~".into(), "".into()));
        assert_eq!(q("~"), ("~".into(), "".into()));
        assert_eq!(q("~/"), ("~".into(), "".into()));
        assert_eq!(q("~/code/"), ("~/code".into(), "".into()));
        assert_eq!(q("~/code/ap"), ("~/code".into(), "ap".into()));
        assert_eq!(q("co"), ("~".into(), "co".into()));
        assert_eq!(q("/"), ("/".into(), "".into()));
        assert_eq!(q("/us"), ("/".into(), "us".into()));
        assert_eq!(folder_path("~", "code"), "~/code/");
        assert_eq!(folder_path("/", "usr"), "/usr/");
        assert_eq!(folder_path("~/code/", "api"), "~/code/api/");
    }
}
