//! The workflow list and role board own their view state; fleet::workflow owns persisted data.
use super::{
    input::{InputEvent, TextInput},
    kit::{Button, ButtonStyle, card},
    overview::page,
    root::Root,
    theme::{ActiveTheme, Theme},
};
use crate::{
    api::{
        self, ApiResult, WorkflowBinding, WorkflowInstance, WorkflowRole, WorkflowSkippedRole,
        WorkflowTemplatesOut,
    },
    fleet::{
        Engine,
        sessions::AGENTS,
        workflow::{Prefs, State, WorkspacePolicy},
    },
};
use gpui::{
    AnyElement, Context, Entity, FocusHandle, Focusable, FontWeight, ScrollHandle, Subscription,
    Window, div, prelude::*, px,
};
use std::{path::Path, sync::Arc};

/// Cap notice length so toast/status stays readable.
const ROLE_SKIP_NOTICE_MAX: usize = 240;

/// Repo-relative path check (mirrors fleet::workflow::relative for UI feedback).
fn prompt_path_ok(value: &str) -> bool {
    !value.is_empty()
        && !Path::new(value).is_absolute()
        && Path::new(value).components().all(|c| {
            !matches!(
                c,
                std::path::Component::ParentDir
                    | std::path::Component::Prefix(_)
                    | std::path::Component::RootDir
            )
        })
        && !value.contains(['\0', '\r', '\n'])
}

fn prompt_status_label(role: &WorkflowRole) -> String {
    if let Some(path) = role
        .prompt_path
        .as_ref()
        .map(|s| s.trim())
        .filter(|s| !s.is_empty())
    {
        return format!("提示词路径：{path}");
    }
    if let Some(uri) = role
        .prompt_uri
        .as_ref()
        .map(|s| s.trim())
        .filter(|s| !s.is_empty())
    {
        if let Some(body) = uri.strip_prefix("inline:") {
            let body = body.trim();
            let short: String = body.chars().take(48).collect();
            let more = if body.chars().count() > 48 { "…" } else { "" };
            return format!("粘贴提示词：{short}{more}");
        }
        return format!("提示词：{uri}");
    }
    "尚未设置提示词".into()
}

fn skipped_role_line(role: &WorkflowSkippedRole) -> String {
    if role.missing.is_empty() {
        if role.reason.is_empty() {
            role.role_id.clone()
        } else {
            format!("{} {}", role.role_id, role.reason)
        }
    } else {
        let miss = role.missing.join("、");
        if role.reason.is_empty() {
            format!("{} 缺{miss}", role.role_id)
        } else {
            format!("{} 缺{miss}（{}）", role.role_id, role.reason)
        }
    }
}

/// Prefix counts, then list skipped/blocked roles with missing/reason; truncate if long.
fn role_outcome_notice(
    prefix: String,
    label: &str,
    roles: &[WorkflowSkippedRole],
) -> String {
    if roles.is_empty() {
        return prefix;
    }
    let detail = roles
        .iter()
        .map(skipped_role_line)
        .collect::<Vec<_>>()
        .join("；");
    let full = format!("{prefix}。{label}：{detail}");
    let count = full.chars().count();
    if count <= ROLE_SKIP_NOTICE_MAX {
        return full;
    }
    let keep = ROLE_SKIP_NOTICE_MAX.saturating_sub(1);
    format!("{}…", full.chars().take(keep).collect::<String>())
}

#[derive(Clone, Copy, PartialEq)]
enum Screen {
    List,
    Instance,
    Templates,
}
pub struct WorkflowPage {
    engine: Arc<Engine>,
    focus: FocusHandle,
    scroll: ScrollHandle,
    screen: Screen,
    items: Vec<WorkflowInstance>,
    templates: WorkflowTemplatesOut,
    current: Option<WorkflowInstance>,
    busy: bool,
    error: Option<String>,
    notice: Option<String>,
    confirm_delete: bool,
    /// Role id whose prompt path editor is open (inline TextInput, same pattern as settings).
    prompt_edit_role: Option<String>,
    prompt_input: Option<Entity<TextInput>>,
    _prompt_sub: Option<Subscription>,
}
impl WorkflowPage {
    pub fn new(engine: Arc<Engine>, cx: &mut Context<Self>) -> Self {
        let mut page = Self {
            engine,
            focus: cx.focus_handle(),
            scroll: ScrollHandle::new(),
            screen: Screen::List,
            items: Vec::new(),
            templates: WorkflowTemplatesOut {
                templates: Vec::new(),
                prefs: Prefs::default(),
            },
            current: None,
            busy: false,
            error: None,
            notice: None,
            confirm_delete: false,
            prompt_edit_role: None,
            prompt_input: None,
            _prompt_sub: None,
        };
        page.reload(cx);
        page
    }
    fn close_prompt_edit(&mut self) {
        self.prompt_edit_role = None;
        self.prompt_input = None;
        self._prompt_sub = None;
    }
    fn work<T: Send + 'static>(
        &mut self,
        cx: &mut Context<Self>,
        job: impl FnOnce(Arc<Engine>) -> ApiResult<T> + Send + 'static,
        done: impl FnOnce(&mut Self, T, &mut Context<Self>) + 'static,
    ) {
        if self.busy {
            return;
        }
        self.busy = true;
        self.error = None;
        let engine = self.engine.clone();
        let task = self.engine.runtime().spawn_blocking(move || job(engine));
        cx.spawn(async move |this, cx| {
            let result = task
                .await
                .unwrap_or_else(|e| Err(api::ApiError::operation_failed(e.to_string())));
            let _ = this.update(cx, |this, cx| {
                this.busy = false;
                match result {
                    Ok(value) => done(this, value, cx),
                    Err(e) => this.error = Some(e.to_string()),
                }
                cx.notify();
            });
        })
        .detach();
        cx.notify();
    }
    pub fn show_list(&mut self, cx: &mut Context<Self>) {
        self.screen = Screen::List;
        self.current = None;
        self.confirm_delete = false;
        self.close_prompt_edit();
        self.reload(cx);
        cx.notify();
    }
    pub fn show_templates(&mut self, cx: &mut Context<Self>) {
        self.screen = Screen::Templates;
        self.confirm_delete = false;
        self.close_prompt_edit();
        self.reload(cx);
        cx.notify();
    }
    fn reload(&mut self, cx: &mut Context<Self>) {
        self.work(
            cx,
            |engine| {
                Ok((
                    api::workflow_list(&engine)?,
                    api::workflow_list_templates(&engine)?,
                ))
            },
            |this, (items, templates), _| {
                this.items = items.workflows;
                this.templates = templates;
            },
        );
    }
    fn create(&mut self, template_id: Option<String>, cx: &mut Context<Self>) {
        self.work(
            cx,
            move |engine| {
                api::workflow_create(
                    &engine,
                    api::WorkflowCreateRequest {
                        title: None,
                        template_id,
                        repo_root: None,
                    },
                )
            },
            |this, instance, _| {
                this.items.push(instance.clone());
                this.current = Some(instance);
                this.screen = Screen::Instance;
                this.notice = Some("已创建独立工作流，智能体与环境均未绑定".into());
            },
        );
    }
    fn open(&mut self, id: String, cx: &mut Context<Self>) {
        self.work(
            cx,
            move |engine| api::workflow_get(&engine, api::WorkflowRequest { workflow_id: id }),
            |this, instance, _| {
                this.current = Some(instance);
                this.screen = Screen::Instance;
                this.confirm_delete = false;
                this.close_prompt_edit();
            },
        );
    }
    fn archive(&mut self, id: String, cx: &mut Context<Self>) {
        self.work(
            cx,
            move |engine| api::workflow_archive(&engine, api::WorkflowRequest { workflow_id: id }),
            |this, instance, cx| {
                this.current = Some(instance);
                this.notice = Some("已归档工作流；会话与工作区保留".into());
                this.reload(cx);
            },
        );
    }
    fn delete(&mut self, id: String, cx: &mut Context<Self>) {
        self.work(
            cx,
            move |engine| {
                api::workflow_delete(
                    &engine,
                    api::WorkflowDeleteRequest {
                        workflow_id: id,
                        confirmed: true,
                    },
                )
            },
            |this, _, cx| {
                this.current = None;
                this.screen = Screen::List;
                this.confirm_delete = false;
                this.notice = Some("已删除工作流记录；会话与工作区保留".into());
                this.reload(cx);
            },
        );
    }
    fn template_default(&mut self, id: String, cx: &mut Context<Self>) {
        self.work(
            cx,
            move |engine| {
                api::workflow_set_default_template(
                    &engine,
                    api::WorkflowTemplateRequest { template_id: id },
                )
            },
            |this, prefs, _| {
                this.templates.prefs = prefs;
                this.notice = Some("已设为新建默认，已有工作流保持原职责与绑定".into());
            },
        );
    }
    fn set_repo_here(&mut self, id: String, cx: &mut Context<Self>) {
        let root = std::env::current_dir()
            .ok()
            .map(|p| p.to_string_lossy().into_owned());
        self.work(
            cx,
            move |engine| {
                api::workflow_update(
                    &engine,
                    api::WorkflowUpdateRequest {
                        workflow_id: id,
                        title: None,
                        repo_root: root,
                        roles: None,
                        evidence_glob: None,
                        expected_revision: None,
                    },
                )
            },
            |this, instance, _| {
                this.current = Some(instance);
                this.notice = Some("已绑定本机当前目录为仓库根".into());
            },
        );
    }
    /// Bind an agent from the AGENTS registry, or clear (`None` = 未选择). No silent substitute.
    fn set_agent(
        &mut self,
        workflow_id: String,
        role_id: String,
        agent_id: Option<String>,
        cx: &mut Context<Self>,
    ) {
        let Some(instance) = self.current.clone() else {
            return;
        };
        let current = instance
            .binding(&role_id)
            .and_then(|b| b.agent_id.clone());
        if current == agent_id {
            return;
        }
        self.apply_binding(workflow_id, role_id, move |b| b.agent_id = agent_id, cx);
    }
    /// Bind an environment from the current machines list, or clear (`None` = 未选择).
    fn set_env(
        &mut self,
        workflow_id: String,
        role_id: String,
        environment_ref: Option<String>,
        cx: &mut Context<Self>,
    ) {
        let Some(instance) = self.current.clone() else {
            return;
        };
        let current = instance
            .binding(&role_id)
            .and_then(|b| b.environment_ref.clone());
        if current == environment_ref {
            return;
        }
        if environment_ref.is_some()
            && !self
                .engine
                .current()
                .machines
                .iter()
                .any(|m| Some(&m.id) == environment_ref.as_ref())
        {
            self.notice = Some("所选机器不在当前列表；未改绑定".into());
            cx.notify();
            return;
        }
        self.apply_binding(
            workflow_id,
            role_id,
            move |b| b.environment_ref = environment_ref,
            cx,
        );
    }
    /// Open inline editor to set a repo-relative `prompt_path` (or short `inline:`).
    fn open_prompt_path_editor(
        &mut self,
        role_id: String,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let Some(instance) = self.current.as_ref() else {
            return;
        };
        let Some(role) = instance.roles.iter().find(|r| r.id == role_id) else {
            return;
        };
        let initial = role
            .prompt_path
            .clone()
            .or_else(|| {
                role.prompt_uri
                    .as_ref()
                    .filter(|u| u.starts_with("inline:"))
                    .cloned()
            })
            .unwrap_or_default();
        let input = cx.new(|cx| {
            TextInput::new(cx, "相对路径，如 prompts/role.md；或 inline:短文")
                .mono()
                .with_text(initial)
                .selected()
        });
        let sub = cx.subscribe_in(&input, window, |this, _, e: &InputEvent, _, cx| match e {
            InputEvent::Submit => this.save_prompt_path(cx),
            InputEvent::Cancel => {
                this.close_prompt_edit();
                cx.notify();
            }
            InputEvent::Changed => cx.notify(),
        });
        window.focus(&input.focus_handle(cx));
        self.prompt_edit_role = Some(role_id);
        self.prompt_input = Some(input);
        self._prompt_sub = Some(sub);
        cx.notify();
    }
    fn save_prompt_path(&mut self, cx: &mut Context<Self>) {
        let Some(role_id) = self.prompt_edit_role.clone() else {
            return;
        };
        let Some(input) = self.prompt_input.clone() else {
            return;
        };
        let text = input.read(cx).text().trim().to_string();
        if text.is_empty() {
            self.notice = Some("请输入相对仓库根的提示词路径，或 inline:正文".into());
            cx.notify();
            return;
        }
        let Some(workflow_id) = self.current.as_ref().map(|i| i.id.clone()) else {
            return;
        };
        if text.starts_with("inline:") {
            let body = text
                .trim_start_matches("inline:")
                .trim()
                .to_string();
            if body.is_empty() {
                self.notice = Some("inline: 后须有正文".into());
                cx.notify();
                return;
            }
            self.apply_role_prompt(
                workflow_id,
                role_id,
                move |role| {
                    role.prompt_path = None;
                    role.prompt_uri = Some(format!("inline:{body}"));
                },
                "已保存粘贴提示词",
                cx,
            );
            return;
        }
        if !prompt_path_ok(&text) {
            self.notice = Some("提示词路径须相对仓库根目录，不能含 .. 或绝对路径".into());
            cx.notify();
            return;
        }
        self.apply_role_prompt(
            workflow_id,
            role_id,
            move |role| {
                role.prompt_uri = None;
                role.prompt_path = Some(text);
            },
            "已设置提示词路径",
            cx,
        );
    }
    fn clear_prompt(&mut self, workflow_id: String, role_id: String, cx: &mut Context<Self>) {
        self.apply_role_prompt(
            workflow_id,
            role_id,
            |role| {
                role.prompt_path = None;
                role.prompt_uri = None;
            },
            "已清除提示词",
            cx,
        );
    }
    /// Optional demo fill: only when the role has no prompt yet.
    fn ensure_inline_prompt(&mut self, workflow_id: String, role_id: String, cx: &mut Context<Self>) {
        let Some(instance) = self.current.clone() else {
            return;
        };
        let Some(role) = instance.roles.iter().find(|r| r.id == role_id) else {
            return;
        };
        if role
            .prompt_path
            .as_ref()
            .or(role.prompt_uri.as_ref())
            .is_some_and(|s| !s.trim().is_empty())
        {
            self.notice = Some("该角色已有提示词".into());
            cx.notify();
            return;
        }
        let uri = format!("inline:（工作流 {workflow_id}）请按职责 {role_id} 执行。");
        self.apply_role_prompt(
            workflow_id,
            role_id,
            move |role| {
                role.prompt_path = None;
                role.prompt_uri = Some(uri);
            },
            "已写入演示提示词（inline）",
            cx,
        );
    }
    fn apply_role_prompt(
        &mut self,
        workflow_id: String,
        role_id: String,
        edit: impl FnOnce(&mut WorkflowRole) + Send + 'static,
        notice: &'static str,
        cx: &mut Context<Self>,
    ) {
        let Some(instance) = self.current.clone() else {
            return;
        };
        let Some(mut role) = instance.roles.iter().find(|r| r.id == role_id).cloned() else {
            return;
        };
        edit(&mut role);
        let binding = instance
            .binding(&role_id)
            .cloned()
            .unwrap_or(WorkflowBinding {
                role_id: role_id.clone(),
                agent_id: None,
                model: None,
                environment_ref: None,
                workspace_policy: WorkspacePolicy::Cwd,
                enabled: true,
            });
        self.work(
            cx,
            move |engine| {
                api::workflow_set_role(
                    &engine,
                    api::WorkflowRoleRequest {
                        workflow_id,
                        binding,
                        role: Some(role),
                        expected_revision: None,
                    },
                )
            },
            move |this, instance, _| {
                this.current = Some(instance);
                this.close_prompt_edit();
                this.notice = Some(notice.into());
            },
        );
    }
    fn apply_binding(
        &mut self,
        workflow_id: String,
        role_id: String,
        edit: impl FnOnce(&mut WorkflowBinding) + Send + 'static,
        cx: &mut Context<Self>,
    ) {
        let Some(instance) = self.current.clone() else {
            return;
        };
        let mut binding = instance
            .binding(&role_id)
            .cloned()
            .unwrap_or(WorkflowBinding {
                role_id: role_id.clone(),
                agent_id: None,
                model: None,
                environment_ref: None,
                workspace_policy: WorkspacePolicy::Cwd,
                enabled: true,
            });
        edit(&mut binding);
        self.work(
            cx,
            move |engine| {
                api::workflow_set_role(
                    &engine,
                    api::WorkflowRoleRequest {
                        workflow_id,
                        binding,
                        role: None,
                        expected_revision: None,
                    },
                )
            },
            |this, instance, _| {
                this.current = Some(instance);
                this.notice = Some("已更新绑定（未改其它角色）".into());
            },
        );
    }
    fn verify(&mut self, id: String, cx: &mut Context<Self>) {
        self.work(
            cx,
            move |engine| {
                api::workflow_verify(
                    &engine,
                    api::WorkflowVerifyRequest {
                        workflow_id: id,
                        role_id: None,
                        expected_revision: None,
                    },
                )
            },
            |this, out, cx| {
                this.current = Some(out.workflow);
                this.notice = Some(role_outcome_notice(
                    format!(
                        "证据核对：{} 通过，{} 受阻",
                        out.verified.len(),
                        out.blocked.len()
                    ),
                    "受阻",
                    &out.blocked,
                ));
                this.reload(cx);
            },
        );
    }
    fn start(&mut self, id: String, cx: &mut Context<Self>) {
        if self.busy {
            return;
        }
        self.busy = true;
        self.error = None;
        let engine = self.engine.clone();
        let runtime = self.engine.runtime().clone();
        cx.spawn(async move |this, cx| {
            let result = runtime
                .spawn(async move {
                    api::workflow_start(
                        &engine,
                        api::WorkflowStartRequest {
                            workflow_id: id,
                            role_ids: None,
                        },
                        "app",
                        api::Surface::Cli,
                    )
                    .await
                })
                .await
                .unwrap_or_else(|e| Err(api::ApiError::operation_failed(e.to_string())));
            let _ = this.update(cx, |this, cx| {
                this.busy = false;
                match result {
                    Ok(out) => {
                        this.current = Some(out.workflow);
                        let started = out.started.len();
                        let skipped = out.skipped.len();
                        this.notice = Some(role_outcome_notice(
                            format!(
                                "启动完成：{started} 个角色已启动/复用，{skipped} 个跳过（未改绑）"
                            ),
                            "跳过",
                            &out.skipped,
                        ));
                        this.reload(cx);
                    }
                    Err(e) => this.error = Some(e.to_string()),
                }
                cx.notify();
            });
        })
        .detach();
        cx.notify();
    }
    fn list(&self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let mut body = div().flex().flex_col().gap(px(12.));
        if self.items.is_empty() {
            body = body.child(
                card(theme)
                    .p(px(24.))
                    .gap(px(14.))
                    .child("还没有工作流")
                    .child(
                        div()
                            .text_color(theme.text_muted)
                            .child("从默认职责模板新建；每个工作流单独选择仓库、智能体和环境。"),
                    )
                    .child(
                        Button::new("workflow-empty-create", "新建工作流")
                            .icon("plus")
                            .style(ButtonStyle::Primary)
                            .disabled(self.busy)
                            .on_click(cx.listener(|this, _, _, cx| this.create(None, cx))),
                    ),
            );
        }
        for instance in &self.items {
            let id = instance.id.clone();
            body = body.child(
                card(theme)
                    .p(px(18.))
                    .gap(px(12.))
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap(px(12.))
                            .child(
                                div()
                                    .flex_1()
                                    .min_w(px(0.))
                                    .text_size(px(16.))
                                    .font_weight(FontWeight::SEMIBOLD)
                                    .child(instance.title.clone()),
                            )
                            .child(
                                div()
                                    .text_size(px(12.))
                                    .text_color(theme.text_muted)
                                    .child(state_label(instance.state)),
                            ),
                    )
                    .child(
                        div().text_color(theme.text_muted).child(
                            instance
                                .repo_root
                                .clone()
                                .unwrap_or_else(|| "尚未选择仓库根目录".into()),
                        ),
                    )
                    .child(
                        div()
                            .flex()
                            .flex_wrap()
                            .items_center()
                            .gap(px(12.))
                            .child(format!("{} 个角色 · 独立职责与绑定", instance.roles.len()))
                            .child(
                                Button::new(
                                    gpui::SharedString::from(format!("workflow-open-{id}")),
                                    "打开",
                                )
                                .icon("folder-open")
                                .disabled(self.busy)
                                .on_click(
                                    cx.listener(move |this, _, _, cx| this.open(id.clone(), cx)),
                                ),
                            ),
                    ),
            );
        }
        body.into_any_element()
    }
    fn templates(&self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let mut body = div().flex().flex_col().gap(px(12.)).child(
            div()
                .text_color(theme.text_muted)
                .child("模板只保存职责。设为默认后只影响之后新建的工作流。"),
        );
        for template in &self.templates.templates {
            let id = template.id.clone();
            let create = id.clone();
            let default = id == self.templates.prefs.default_template_id;
            body = body.child(
                card(theme)
                    .p(px(18.))
                    .gap(px(12.))
                    .child(
                        div()
                            .text_size(px(16.))
                            .font_weight(FontWeight::SEMIBOLD)
                            .child(template.title.clone()),
                    )
                    .child(div().text_color(theme.text_muted).child(format!(
                        "{} 个职责 · 无智能体或环境绑定{}",
                        template.roles.len(),
                        if default {
                            " · 当前新建默认"
                        } else {
                            ""
                        }
                    )))
                    .child(
                        div()
                            .flex()
                            .flex_wrap()
                            .gap(px(8.))
                            .child(
                                Button::new(
                                    gpui::SharedString::from(format!(
                                        "workflow-template-create-{id}"
                                    )),
                                    "从此模板新建",
                                )
                                .disabled(self.busy)
                                .on_click(cx.listener(
                                    move |this, _, _, cx| this.create(Some(create.clone()), cx),
                                )),
                            )
                            .child(
                                Button::new(
                                    gpui::SharedString::from(format!("workflow-default-{id}")),
                                    "设为新建默认",
                                )
                                .disabled(self.busy || default)
                                .on_click(cx.listener(
                                    move |this, _, _, cx| this.template_default(id.clone(), cx),
                                )),
                            ),
                    ),
            );
        }
        body.into_any_element()
    }
    fn instance(&self, theme: &Theme, cx: &mut Context<Self>) -> AnyElement {
        let Some(instance) = &self.current else {
            return div().child("请返回列表选择工作流").into_any_element();
        };
        let archive = instance.id.clone();
        let remove = archive.clone();
        let mut body = div()
            .flex()
            .flex_col()
            .gap(px(18.))
            .child(
                Button::new("workflow-back", "返回工作流列表")
                    .icon("arrow-left")
                    .on_click(cx.listener(|this, _, _, cx| this.show_list(cx))),
            )
            .child(
                card(theme)
                    .p(px(20.))
                    .gap(px(12.))
                    .child(
                        div()
                            .text_size(px(20.))
                            .font_weight(FontWeight::SEMIBOLD)
                            .child(instance.title.clone()),
                    )
                    .child(state_label(instance.state))
                    .child(
                        div().text_color(theme.text_muted).child(
                            instance
                                .repo_root
                                .clone()
                                .unwrap_or_else(|| "尚未选择仓库根目录".into()),
                        ),
                    )
                    .child({
                        let repo_id = instance.id.clone();
                        Button::new("workflow-repo-here", "绑定本机当前目录")
                            .disabled(self.busy || instance.state == State::Archived)
                            .on_click(cx.listener(move |this, _, _, cx| {
                                this.set_repo_here(repo_id.clone(), cx)
                            }))
                    }),
            )
            .child(
                div()
                    .text_size(px(16.))
                    .font_weight(FontWeight::SEMIBOLD)
                    .child("角色与绑定"),
            );
        let locked = self.busy || instance.state == State::Archived;
        let machines = self.engine.current().machines.clone();
        // Chip select (same pattern as schedule / new-session dialogs): pick from
        // AGENTS registry and current machines; 未选择 stays a valid empty bind.
        let bind_chip = |id: gpui::SharedString, label: String, selected: bool| {
            div()
                .id(id)
                .h(px(26.))
                .px(px(9.))
                .flex()
                .items_center()
                .rounded(super::kit::corner(6.))
                .border_1()
                .text_size(px(12.5))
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
                .when(!locked, |d| d.cursor_pointer())
                .when(locked, |d| d.opacity(0.55))
                .child(label)
        };
        for role in &instance.roles {
            let binding = instance.binding(&role.id);
            let missing = instance.missing(role);
            let current_agent = binding.and_then(|b| b.agent_id.clone());
            let current_env = binding.and_then(|b| b.environment_ref.clone());
            let agent_label = current_agent
                .as_deref()
                .and_then(|id| AGENTS.iter().find(|a| a.id == id).map(|a| a.name.to_string()))
                .or_else(|| current_agent.clone())
                .unwrap_or_else(|| "未选择".into());
            let env_label = current_env
                .as_deref()
                .and_then(|id| {
                    machines
                        .iter()
                        .find(|m| m.id == id)
                        .map(|m| m.name.clone())
                })
                .or_else(|| current_env.clone())
                .unwrap_or_else(|| "未选择".into());
            let wf_prompt = instance.id.clone();
            let rid_prompt = role.id.clone();
            let has_prompt = role
                .prompt_path
                .as_ref()
                .or(role.prompt_uri.as_ref())
                .is_some_and(|s| !s.trim().is_empty());
            let prompt_label = prompt_status_label(role);
            let editing_this = self.prompt_edit_role.as_deref() == Some(role.id.as_str());
            let prompt_field = self.prompt_input.clone();
            let mut agent_chips: Vec<AnyElement> = Vec::new();
            {
                let wf = instance.id.clone();
                let rid = role.id.clone();
                let selected = current_agent.is_none();
                agent_chips.push(
                    bind_chip(
                        gpui::SharedString::from(format!("workflow-agent-{rid}-none")),
                        "未选择".into(),
                        selected,
                    )
                    .when(!locked, |d| {
                        d.on_click(cx.listener(move |this, _, _, cx| {
                            this.set_agent(wf.clone(), rid.clone(), None, cx)
                        }))
                    })
                    .into_any_element(),
                );
            }
            for agent in AGENTS {
                let wf = instance.id.clone();
                let rid = role.id.clone();
                let id = agent.id.to_string();
                let selected = current_agent.as_deref() == Some(agent.id);
                agent_chips.push(
                    bind_chip(
                        gpui::SharedString::from(format!("workflow-agent-{rid}-{id}")),
                        agent.name.to_string(),
                        selected,
                    )
                    .when(!locked, |d| {
                        d.on_click(cx.listener(move |this, _, _, cx| {
                            this.set_agent(wf.clone(), rid.clone(), Some(id.clone()), cx)
                        }))
                    })
                    .into_any_element(),
                );
            }
            let mut env_chips: Vec<AnyElement> = Vec::new();
            {
                let wf = instance.id.clone();
                let rid = role.id.clone();
                let selected = current_env.is_none();
                env_chips.push(
                    bind_chip(
                        gpui::SharedString::from(format!("workflow-env-{rid}-none")),
                        "未选择".into(),
                        selected,
                    )
                    .when(!locked, |d| {
                        d.on_click(cx.listener(move |this, _, _, cx| {
                            this.set_env(wf.clone(), rid.clone(), None, cx)
                        }))
                    })
                    .into_any_element(),
                );
            }
            if machines.is_empty() {
                env_chips.push(
                    div()
                        .text_size(px(12.))
                        .text_color(theme.text_muted)
                        .child("当前没有机器可绑定；请先在总览添加机器")
                        .into_any_element(),
                );
            } else {
                for machine in &machines {
                    let wf = instance.id.clone();
                    let rid = role.id.clone();
                    let mid = machine.id.clone();
                    let selected = current_env.as_deref() == Some(machine.id.as_str());
                    env_chips.push(
                        bind_chip(
                            gpui::SharedString::from(format!("workflow-env-{rid}-{mid}")),
                            machine.name.clone(),
                            selected,
                        )
                        .when(!locked, |d| {
                            d.on_click(cx.listener(move |this, _, _, cx| {
                                this.set_env(wf.clone(), rid.clone(), Some(mid.clone()), cx)
                            }))
                        })
                        .into_any_element(),
                    );
                }
            }
            body = body.child(
                card(theme)
                    .p(px(16.))
                    .gap(px(8.))
                    .child(format!("{} · {}", role.id, role.title))
                    .child(
                        div().text_color(theme.text_muted).child(format!(
                            "智能体：{agent_label} · 环境：{env_label}"
                        )),
                    )
                    .child(
                        div()
                            .text_color(theme.text_muted)
                            .child(if missing.is_empty() {
                                "字段已配置，启动前仍需检查可用性".into()
                            } else {
                                format!("待配置：{}", missing.join("、"))
                            }),
                    )
                    .child(
                        div()
                            .flex()
                            .flex_col()
                            .gap(px(6.))
                            .child(
                                div()
                                    .text_size(px(12.))
                                    .text_color(theme.text_muted)
                                    .child("智能体"),
                            )
                            .child(div().flex().flex_wrap().gap(px(6.)).children(agent_chips)),
                    )
                    .child(
                        div()
                            .flex()
                            .flex_col()
                            .gap(px(6.))
                            .child(
                                div()
                                    .text_size(px(12.))
                                    .text_color(theme.text_muted)
                                    .child("环境"),
                            )
                            .child(div().flex().flex_wrap().gap(px(6.)).children(env_chips)),
                    )
                    .child(
                        div()
                            .text_size(px(12.))
                            .text_color(theme.text_muted)
                            .child(prompt_label),
                    )
                    .child(if editing_this {
                        let field = prompt_field.clone();
                        div()
                            .flex()
                            .flex_col()
                            .gap(px(8.))
                            .child(
                                div()
                                    .text_size(px(12.))
                                    .text_color(theme.text_muted)
                                    .child("提示词路径（相对仓库根）"),
                            )
                            .children(field.map(|input| {
                                div()
                                    .w_full()
                                    .child(input)
                                    .into_any_element()
                            }))
                            .child(
                                div()
                                    .flex()
                                    .flex_wrap()
                                    .gap(px(8.))
                                    .child(
                                        Button::new(
                                            gpui::SharedString::from(format!(
                                                "workflow-prompt-save-{rid_prompt}"
                                            )),
                                            "保存",
                                        )
                                        .style(ButtonStyle::Primary)
                                        .disabled(locked || self.busy)
                                        .on_click(cx.listener(|this, _, _, cx| {
                                            this.save_prompt_path(cx)
                                        })),
                                    )
                                    .child(
                                        Button::new(
                                            gpui::SharedString::from(format!(
                                                "workflow-prompt-cancel-{rid_prompt}"
                                            )),
                                            "取消",
                                        )
                                        .on_click(cx.listener(|this, _, _, cx| {
                                            this.close_prompt_edit();
                                            cx.notify();
                                        })),
                                    ),
                            )
                            .into_any_element()
                    } else {
                        let rid_set = rid_prompt.clone();
                        let wf_clear = wf_prompt.clone();
                        let rid_clear = rid_prompt.clone();
                        let wf_demo = wf_prompt.clone();
                        let rid_demo = rid_prompt.clone();
                        div()
                            .flex()
                            .flex_wrap()
                            .gap(px(8.))
                            .child(
                                Button::new(
                                    gpui::SharedString::from(format!(
                                        "workflow-prompt-set-{rid_set}"
                                    )),
                                    "设置提示词路径",
                                )
                                .style(ButtonStyle::Primary)
                                .disabled(locked)
                                .on_click(cx.listener(move |this, _, window, cx| {
                                    this.open_prompt_path_editor(rid_set.clone(), window, cx)
                                })),
                            )
                            .child(
                                Button::new(
                                    gpui::SharedString::from(format!(
                                        "workflow-prompt-clear-{rid_clear}"
                                    )),
                                    "清除提示词",
                                )
                                .disabled(locked || !has_prompt)
                                .on_click(cx.listener(move |this, _, _, cx| {
                                    this.clear_prompt(wf_clear.clone(), rid_clear.clone(), cx)
                                })),
                            )
                            .child(
                                Button::new(
                                    gpui::SharedString::from(format!(
                                        "workflow-prompt-demo-{rid_demo}"
                                    )),
                                    "写入演示提示词",
                                )
                                .style(ButtonStyle::Ghost)
                                .disabled(locked || has_prompt)
                                .on_click(cx.listener(move |this, _, _, cx| {
                                    this.ensure_inline_prompt(
                                        wf_demo.clone(),
                                        rid_demo.clone(),
                                        cx,
                                    )
                                })),
                            )
                            .into_any_element()
                    }),
            );
        }
        let start_id = instance.id.clone();
        // Always offer start: incomplete roles are skipped with reasons (W3), never auto-bound.
        let _readiness = instance.startable_roles().len();
        body = body.child(
            div()
                .flex()
                .flex_wrap()
                .gap(px(8.))
                .child(
                    Button::new("workflow-start", "启动已绑定角色")
                        .style(ButtonStyle::Primary)
                        .disabled(self.busy || instance.state == State::Archived)
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.start(start_id.clone(), cx)
                        })),
                )
                .child({
                    let verify_id = instance.id.clone();
                    Button::new("workflow-verify", "核对证据")
                        .disabled(self.busy || instance.state == State::Archived)
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.verify(verify_id.clone(), cx)
                        }))
                })
                .child(
                    Button::new("workflow-archive", "归档")
                        .disabled(
                            self.busy || instance.active() || instance.state == State::Archived,
                        )
                        .on_click(
                            cx.listener(move |this, _, _, cx| this.archive(archive.clone(), cx)),
                        ),
                )
                .child(
                    Button::new("workflow-delete", "删除记录…")
                        .style(ButtonStyle::Danger)
                        .disabled(self.busy || instance.active())
                        .on_click(cx.listener(|this, _, _, cx| {
                            this.confirm_delete = true;
                            cx.notify();
                        })),
                ),
        );
        if self.confirm_delete {
            body = body.child(
                card(theme)
                    .p(px(16.))
                    .gap(px(12.))
                    .child("确认删除这条工作流记录？会话与工作区不会被删除。")
                    .child(
                        div()
                            .flex()
                            .gap(px(8.))
                            .child(Button::new("workflow-delete-cancel", "取消").on_click(
                                cx.listener(|this, _, _, cx| {
                                    this.confirm_delete = false;
                                    cx.notify();
                                }),
                            ))
                            .child(
                                Button::new("workflow-delete-confirm", "确认删除记录")
                                    .style(ButtonStyle::Danger)
                                    .disabled(self.busy)
                                    .on_click(cx.listener(move |this, _, _, cx| {
                                        this.delete(remove.clone(), cx)
                                    })),
                            ),
                    ),
            );
        }
        body.into_any_element()
    }
}
pub fn state_label(state: State) -> &'static str {
    match state {
        State::Draft => "待配置",
        State::Configured => "字段已配置",
        State::Running => "运行中",
        State::Blocked => "待处理",
        State::Verifying => "待验收",
        State::Done => "已验收",
        State::Archived => "已归档",
    }
}
impl Focusable for WorkflowPage {
    fn focus_handle(&self, _: &gpui::App) -> FocusHandle {
        self.focus.clone()
    }
}
impl Render for WorkflowPage {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let theme = cx.theme();
        let body = match self.screen {
            Screen::List => self.list(&theme, cx),
            Screen::Templates => self.templates(&theme, cx),
            Screen::Instance => self.instance(&theme, cx),
        };
        page("workflow-page", &self.scroll)
            .key_context("Workflow")
            .track_focus(&self.focus)
            .child(
                div()
                    .flex()
                    .flex_wrap()
                    .items_center()
                    .gap(px(12.))
                    .child(
                        div()
                            .flex_1()
                            .text_size(px(26.))
                            .font_weight(FontWeight::SEMIBOLD)
                            .child(if self.screen == Screen::Templates {
                                "工作流模板"
                            } else {
                                "工作流"
                            }),
                    )
                    .child(
                        Button::new("workflow-refresh", "刷新")
                            .icon("refresh-cw")
                            .loading(self.busy)
                            .on_click(cx.listener(|this, _, _, cx| this.reload(cx))),
                    )
                    .when(self.screen == Screen::List && !self.items.is_empty(), |d| {
                        d.child(
                            Button::new("workflow-create", "新建工作流")
                                .style(ButtonStyle::Primary)
                                .icon("plus")
                                .disabled(self.busy)
                                .on_click(cx.listener(|this, _, _, cx| this.create(None, cx))),
                        )
                    }),
            )
            .children(
                self.error
                    .clone()
                    .map(|e| div().text_color(theme.error).child(e)),
            )
            .children(
                self.notice
                    .clone()
                    .map(|n| div().text_color(theme.text_muted).child(n)),
            )
            .child(body)
    }
}
impl Root {
    pub(super) fn render_workflow_sidebar(&self, cx: &mut Context<Self>) -> AnyElement {
        let theme = cx.theme();
        div()
            .id("workflow-sidebar")
            .flex()
            .flex_col()
            .flex_none()
            .w(px(self.sidebar_width))
            .h_full()
            .bg(theme.sidebar)
            .border_r_1()
            .border_color(theme.border_variant)
            .child(
                div()
                    .h(px(super::activity_bar::TITLEBAR_HEIGHT))
                    .px(px(16.))
                    .flex()
                    .items_center()
                    .border_b_1()
                    .border_color(theme.border_variant)
                    .child("工作流"),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap(px(8.))
                    .p(px(12.))
                    .child(
                        Button::new("workflow-nav-list", "工作流列表")
                            .icon("list")
                            .on_click(cx.listener(|this, _, window, cx| {
                                this.workflow.update(cx, |page, cx| page.show_list(cx));
                                window.focus(&this.workflow.focus_handle(cx));
                            })),
                    )
                    .child(
                        Button::new("workflow-nav-templates", "职责模板")
                            .icon("layers")
                            .on_click(cx.listener(|this, _, window, cx| {
                                this.workflow.update(cx, |page, cx| page.show_templates(cx));
                                window.focus(&this.workflow.focus_handle(cx));
                            })),
                    ),
            )
            .into_any_element()
    }
}
