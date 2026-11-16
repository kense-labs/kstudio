//! Move a session to another machine: its work goes along (commits that aren't
//! on origin, uncommitted changes, new files) and an agent there picks it up,
//! with a note of the conversation so far (see fleet::sessions::handoff).

use std::sync::Arc;

use gpui::{
    AnyElement, App, Context, EventEmitter, FocusHandle, Focusable, SharedString, Window, div,
    prelude::*, px,
};

use super::dialogs::{DialogEvent, field, footer, frame};
use super::kit::{self, Button, ButtonStyle};
use super::theme::ActiveTheme;
use crate::fleet::Engine;
use crate::fleet::sessions::{AGENTS, SessionInfo};

pub struct MoveDialog {
    engine: Arc<Engine>,
    session: SessionInfo,
    /// The machine it moves to.
    machine: String,
    agent: String,
    keep: bool,
    focus: FocusHandle,
}

impl EventEmitter<DialogEvent> for MoveDialog {}

impl MoveDialog {
    pub fn new(
        engine: Arc<Engine>,
        session: SessionInfo,
        machine: String,
        cx: &mut Context<Self>,
    ) -> Self {
        let there = agents_on(&engine, &machine);
        // The same agent when it's there too.
        let agent = if there.contains(&session.agent.as_str()) {
            session.agent.clone()
        } else {
            there
                .first()
                .map(|a| a.to_string())
                .unwrap_or_else(|| session.agent.clone())
        };
        MoveDialog {
            engine,
            session,
            machine,
            agent,
            keep: false,
            focus: cx.focus_handle(),
        }
    }

    pub fn first_focus(&self, _: &App) -> FocusHandle {
        self.focus.clone()
    }
}

impl Focusable for MoveDialog {
    fn focus_handle(&self, _: &App) -> FocusHandle {
        self.focus.clone()
    }
}

/// The agent CLIs KStudio found on a machine.
fn agents_on(engine: &Engine, machine: &str) -> Vec<&'static str> {
    let s = engine.current();
    let found: Vec<String> = s
        .machines
        .iter()
        .find(|m| m.id == machine)
        .map(|m| m.agents.clone())
        .unwrap_or_default();
    AGENTS
        .iter()
        .filter(|a| !a.command.is_empty() && found.iter().any(|f| f == a.id))
        .map(|a| a.id)
        .collect()
}

impl Render for MoveDialog {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let s = self.engine.current();
        let there = s
            .machines
            .iter()
            .find(|m| m.id == self.machine)
            .map(|m| m.name.clone())
            .unwrap_or_else(|| self.machine.clone());
        let here = s
            .machines
            .iter()
            .find(|m| m.id == self.session.machine_id)
            .map(|m| m.name.clone())
            .unwrap_or_default();
        let quiet = |text: String| {
            div()
                .w_full()
                .min_w(px(0.))
                .flex_wrap()
                .text_size(px(11.5))
                .text_color(theme.text_placeholder)
                .child(text)
        };
        let chip = |id: SharedString, selected: bool| {
            div()
                .id(id)
                .h(px(26.))
                .px(px(9.))
                .pl(px(4.))
                .flex()
                .items_center()
                .gap(px(6.))
                .rounded(crate::ui::kit::corner(6.))
                .border_1()
                .text_size(px(12.5))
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
                .text_color(if selected {
                    theme.text
                } else {
                    theme.text_muted
                })
        };

        let agents: Vec<AnyElement> = agents_on(&self.engine, &self.machine)
            .into_iter()
            .filter_map(crate::fleet::sessions::agent)
            .map(|a| {
                let (glyph, (from, to)) = kit::agent_look(a.id);
                let id = a.id.to_string();
                chip(SharedString::from(format!("mv-a-{id}")), self.agent == id)
                    .child(kit::tile(glyph, from, to, 18.))
                    .child(a.name)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        this.agent = id.clone();
                        cx.notify()
                    }))
                    .into_any_element()
            })
            .collect();
        let none = agents.is_empty();
        // Primary stays disabled with no agents; say why next to the button (not only above).
        let disable_reason = none.then(|| {
            format!("在{there}上未发现可用智能体，请先安装 Claude Code、Codex 等")
        });
        let agent = div()
            .flex()
            .flex_col()
            .gap(px(8.))
            .child(div().flex().flex_wrap().gap(px(6.)).children(agents))
            .when(none, |d| {
                d.child(quiet(format!(
                    "KStudio 尚未在{there}发现智能体 CLI：请先安装一个（Claude Code、Codex 等）。"
                )))
            });

        // What goes along, and where it lands: the session as it is now (its git may come in after the dialog opens).
        let current = s.sessions.iter().find(|x| x.id == self.session.id);
        let git = current
            .and_then(|x| x.git.as_ref())
            .or(self.session.git.as_ref());
        let what = match git {
            Some(g) => {
                let mut parts = vec![if g.branch.is_empty() {
                    "其提交".to_string()
                } else {
                    format!("分支 {}", g.branch)
                }];
                if g.uncommitted > 0 {
                    parts.push(format!(
                        "{} 个未提交文件{}",
                        g.uncommitted,
                        if g.uncommitted == 1 { "" } else { "" }
                    ));
                }
                format!(
                    "{}，以及尚未推送到 GitHub 的提交和新文件。",
                    parts.join(", ")
                )
            }
            None => "尚未推送到远端的提交、未提交更改和新文件（来自 Git 检出）。".to_string(),
        };
        let checkout = git.and_then(|g| g.repo.as_ref()).and_then(|r| {
            s.checkouts.iter().find(|c| {
                c.machine_id == self.machine
                    && c.repo.as_deref().is_some_and(|x| x.eq_ignore_ascii_case(r))
            })
        });
        let lands = match (checkout, git.and_then(|g| g.repo.as_ref())) {
            (Some(c), _) => format!(
                "在{there}创建 {} 的新 worktree，使用同一分支的独立文件夹。",
                c.path
            ),
            (None, Some(r)) => {
                format!("在{there}全新克隆 {r}（使用你的 GitHub 登录），并检出同一分支。")
            }
            (None, None) => format!("在{there}复制此仓库：有远端时从远端克隆，否则复制完整历史。"),
        };
        let name = crate::fleet::sessions::agent(&self.agent)
            .map(|k| k.name)
            .unwrap_or("智能体");
        let keep = self.keep;

        frame(
            &theme,
            format!("移动到{there}"),
            Some(
                format!(
                    "{name} 将在 {there} 接手，并附带当前对话记录。{here} 上的文件夹保持不变。"
                )
                .into(),
            ),
        )
        .child(super::dialogs::dismiss_close("mv-close", cx))
        .child(field(&theme, "智能体", agent, None))
        .child(field(&theme, "随会话转移的内容", quiet(what), None))
        .child(field(
            &theme,
            "目标位置",
            quiet(lands),
            Some("会显示在“任务箱 › 智能体工作区”中，工作完成后可清理。"),
        ))
        .child(kit::checkbox(
            &theme,
            "mv-keep",
            keep,
            format!("同时保留{here}上的当前会话"),
            cx.listener(|this, value: &bool, _, cx| {
                this.keep = *value;
                cx.notify()
            }),
        ))
        .child({
            let mut foot: Vec<AnyElement> = vec![
                Button::new("mv-cancel", "取消")
                    .on_click(cx.listener(|_, _, _, cx| cx.emit(DialogEvent::Dismissed)))
                    .into_any_element(),
            ];
            if let Some(reason) = disable_reason.clone() {
                foot.push(
                    div()
                        .id("mv-go-reason")
                        .max_w(px(280.))
                        .truncate()
                        .text_size(px(12.))
                        .text_color(theme.text_muted)
                        .child(reason)
                        .into_any_element(),
                );
            }
            foot.push(
                Button::new("mv-go", "移动")
                    .icon("arrow-right-left")
                    .style(ButtonStyle::Primary)
                    .disabled(none)
                    .tooltip(
                        disable_reason
                            .unwrap_or_else(|| "将会话移动到目标机器".into()),
                    )
                    .on_click(cx.listener(|this, _, _, cx| {
                        cx.emit(DialogEvent::Handoff {
                            session: this.session.id.clone(),
                            agent: this.agent.clone(),
                            machine: Some(this.machine.clone()),
                            keep: this.keep,
                        })
                    }))
                    .into_any_element(),
            );
            footer(foot)
        })
    }
}
