//! Action contracts: what an action *is*, separated from what the GUI *does*.
//!
//! A button press is a state transition, not a pixel. GPUI's self-drawn window
//! exposes no accessibility tree, so observing behaviour from outside the app
//! can only ever produce screenshots. This module moves the decision to a pure
//! layer: one value table says which actions exist, whether they need a
//! confirmation, what they are called, and how their result is reported. UI
//! handlers delegate to `plan_action` / `notice_spec`; `scripts/e2e/` generates
//! a manifest from `ACTIONS` and a gate checks that every handler delegates.
//!
//! Deliberately outside `src/ui/`: `mod ui` is gated behind the `gui` feature,
//! so these tests also run in the headless (`--no-default-features`) build.
//! Adding an action here without regenerating the manifest fails CI, and
//! adding a raw action string in a handler without registering it fails the
//! gate. Behaviour is verified in-process, with no window, AX or screenshots.

/// One action, as a value. `ACTIONS` is the single source of truth.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ActionSpec {
    pub id: &'static str,
    pub page: &'static str,
    pub engine_call: &'static str,
    pub needs_confirm: bool,
    /// The concrete verb shown on the confirmation button. Never "确定".
    pub verb: &'static str,
    pub success_notice: &'static str,
    pub icon: &'static str,
    pub irreversible: bool,
}

impl ActionSpec {
    pub const fn new(
        id: &'static str,
        page: &'static str,
        engine_call: &'static str,
        needs_confirm: bool,
        verb: &'static str,
        success_notice: &'static str,
        icon: &'static str,
        irreversible: bool,
    ) -> Self {
        Self {
            id,
            page,
            engine_call,
            needs_confirm,
            verb,
            success_notice,
            icon,
            irreversible,
        }
    }
}

/// Every action whose behaviour is contracted. The generator reads this table;
/// do not add a stringly-typed action to a `cx.listener` without adding it here.
pub const ACTIONS: &[ActionSpec] = &[
    ActionSpec::new("schedule.run", "schedules", "schedule_run", false, "运行", "已启动，完成后会在此显示输出。", "play", false),
    ActionSpec::new("schedule.delete", "schedules", "schedule_delete", true, "删除", "已删除", "trash-2", true),
    ActionSpec::new("service.start", "services", "service_action", false, "启动", "已启动", "play", false),
    ActionSpec::new("service.stop", "services", "service_action", true, "停止", "已停止", "square", false),
    ActionSpec::new("service.restart", "services", "service_action", true, "重启", "已重启", "rotate-ccw", false),
    ActionSpec::new("service.remove", "services", "service_action", true, "移除", "已移除", "trash-2", true),
    ActionSpec::new("service.prune", "services", "service_action", true, "清理", "已清理", "trash-2", true),
    ActionSpec::new("service.kill", "services", "service_action", true, "强制结束", "已结束", "zap", true),
    ActionSpec::new("compose.start", "services", "compose_service_action", false, "启动", "已启动", "play", false),
    ActionSpec::new("compose.stop", "services", "compose_service_action", true, "停止", "已停止", "square", false),
    ActionSpec::new("compose.restart", "services", "compose_service_action", false, "重启", "已重启", "rotate-ccw", false),
    ActionSpec::new("schedule.toggle", "schedules", "schedule_save", false, "调整", "已更新", "sliders-horizontal", false),
    ActionSpec::new("session.commit", "sessions", "session_action", false, "提交", "已提交", "git-commit-horizontal", false),
    ActionSpec::new("session.push", "sessions", "session_action", false, "推送", "已推送", "arrow-up", false),
    ActionSpec::new("session.review", "sessions", "session_action", false, "审查", "已开始审查", "search", false),
    ActionSpec::new("session.stop", "sessions", "session_stop", true, "结束", "已结束", "square", true),
    ActionSpec::new("session.restart", "sessions", "session_restart", true, "重启", "已重启", "rotate-ccw", false),
    ActionSpec::new("session.rename", "sessions", "session_rename", false, "重命名", "已重命名", "pencil", false),
    ActionSpec::new("session.handoff", "sessions", "session_handoff", false, "交接", "已交接", "arrow-right-left", false),
    ActionSpec::new("box.pause", "boxes", "box_pause", false, "暂停", "已暂停", "pause", false),
    ActionSpec::new("box.destroy", "boxes", "box_destroy", true, "销毁", "已销毁", "trash-2", true),
    ActionSpec::new("box.send", "boxes", "box_send", false, "发送", "已发送", "send", false),
    ActionSpec::new("runner.install", "runners", "install_runners", false, "安装", "已开始安装", "plus", false),
    ActionSpec::new("runner.stop", "runners", "runner_action", true, "停止", "已停止", "square", false),
    ActionSpec::new("runner.restart", "runners", "runner_action", true, "重启", "已重启", "rotate-ccw", false),
    ActionSpec::new("runner.remove", "runners", "runner_action", true, "移除", "已移除", "trash-2", true),
    ActionSpec::new("machine.remove", "machines", "remove_machine", true, "移除", "已移除", "trash-2", true),
    ActionSpec::new("machine.rename", "machines", "rename_machine", false, "重命名", "已重命名", "pencil", false),
    ActionSpec::new("workspace.destroy", "workspaces", "workspace_destroy", true, "销毁", "已销毁", "trash-2", true),
    ActionSpec::new("cloud.destroy", "cloud", "cloud_destroy", true, "销毁", "已销毁", "trash-2", true),
    ActionSpec::new("vm.destroy", "vm", "vm_destroy", true, "销毁", "已销毁", "trash-2", true),
    ActionSpec::new("image.prune", "runtime", "kbox_action", true, "清理", "已清理", "trash-2", true),
    ActionSpec::new("machine.connect", "machines", "connect_machine", false, "连接", "已连接", "plug", false),
    ActionSpec::new("machine.disconnect", "machines", "connect_machine", true, "断开", "已断开", "unplug", false),
    ActionSpec::new("workspace.create", "workspaces", "workspace_create", false, "新建", "已创建", "plus", false),
    ActionSpec::new("workspace.sync", "workspaces", "workspace_sync", false, "同步", "已同步", "refresh-cw", false),
    ActionSpec::new("files.copy", "files", "copy_files", false, "复制", "已复制", "copy", false),
    ActionSpec::new("session.start", "sessions", "session_start", false, "启动", "已启动", "play", false),
    ActionSpec::new("session.send", "sessions", "session_send", false, "发送", "已发送", "send", false),
    ActionSpec::new("session.answer", "sessions", "session_answer", false, "回答", "已回答", "message-square", false),
    ActionSpec::new("github.favorite", "github", "github_favorite", false, "收藏", "已收藏", "star", false),
    ActionSpec::new("github.use-account", "github", "github_use_account", false, "切换账号", "已切换", "user-round", false),
    ActionSpec::new("service.enable", "services", "service_action", false, "启用", "已启用", "check", false),
    ActionSpec::new("service.disable", "services", "service_action", true, "停用", "已停用", "ban", false),
    ActionSpec::new("image.pull", "runtime", "kbox_action", false, "拉取", "已拉取", "arrow-down", false),
    ActionSpec::new("compose.up", "services", "compose_action", false, "启动", "已启动", "play", false),
    ActionSpec::new("compose.down", "services", "compose_action", true, "停止并移除", "已停止并移除", "circle-stop", true),
    ActionSpec::new("box.remove", "runtime", "kbox_action", true, "删除容器", "已删除容器", "trash-2", true),
    ActionSpec::new("box.stop", "runtime", "kbox_action", false, "停止容器", "已停止容器", "square", false),
    ActionSpec::new("box.start", "runtime", "kbox_action", false, "启动容器", "已启动容器", "play", false),
    ActionSpec::new("image.remove", "runtime", "kbox_action", true, "删除镜像", "已删除镜像", "trash-2", true),
    ActionSpec::new("volume.remove", "runtime", "kbox_action", true, "删除卷", "已删除卷", "trash-2", true),
    ActionSpec::new("network.remove", "runtime", "kbox_action", true, "删除网络", "已删除网络", "trash-2", true),
    ActionSpec::new("snapshot.restore", "runtime", "kbox_action", true, "恢复快照", "已恢复快照", "rotate-ccw", true),
    ActionSpec::new("snapshot.remove", "runtime", "kbox_action", true, "删除快照", "已删除快照", "trash-2", true),
    ActionSpec::new("compose.remove", "runtime", "kbox_action", true, "删除项目", "已删除项目", "trash-2", true),
    ActionSpec::new("pool.clear", "runtime", "kbox_action", true, "清理预热池", "已清理预热池", "trash-2", true),

];

pub fn spec(id: &str) -> Option<&'static ActionSpec> {
    ACTIONS.iter().find(|a| a.id == id)
}

/// Unknown actions conservatively keep the old (no-confirmation) behaviour,
/// but the wiring gate forbids unregistered literals in handlers.
pub fn needs_confirm(id: &str) -> bool {
    spec(id).is_some_and(|a| a.needs_confirm)
}

/// One severity vocabulary for the whole app. The runtime page renders its
/// own notice card, but it uses these same levels and the same "errors are
/// sticky" rule; there is no second severity system.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NoticeLevel {
    Info,
    Success,
    Error,
}

/// One notification, decided before it reaches any rendering code.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NoticeSpec {
    pub level: NoticeLevel,
    pub text: String,
    /// Errors stay until dismissed. Losing a failed command's stderr after six
    /// seconds is the bug this field exists to prevent.
    pub sticky: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ConfirmSpec {
    pub title: String,
    pub detail: String,
    pub confirm_label: String,
    pub icon: &'static str,
    pub irreversible: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ActionPlan {
    Confirm(ConfirmSpec),
    Execute {
        engine_call: &'static str,
        success: NoticeSpec,
    },
}

/// The whole decision for a press, with no `&self`, `Window`, `Context` or IO.
/// `target` is required so a confirmation can never omit what it will change.
pub fn plan_action(id: &str, target: &str, confirmed: bool) -> Result<ActionPlan, String> {
    let action = spec(id).ok_or_else(|| format!("unknown action: {id}"))?;
    if action.needs_confirm && !confirmed {
        return Ok(ActionPlan::Confirm(confirm_spec(id, target)?));
    }
    Ok(ActionPlan::Execute {
        engine_call: action.engine_call,
        success: notice_spec(id, true, "")?,
    })
}

pub fn confirm_spec(id: &str, target: &str) -> Result<ConfirmSpec, String> {
    let action = spec(id).ok_or_else(|| format!("unknown action: {id}"))?;
    if !action.needs_confirm {
        return Err(format!("{id} does not need confirmation"));
    }
    let detail = if action.irreversible {
        format!("此操作将{}「{}」，且不可撤销。", action.verb, target)
    } else {
        format!("此操作将{}「{}」。", action.verb, target)
    };
    Ok(ConfirmSpec {
        title: format!("{} {}？", action.verb, target),
        detail,
        confirm_label: format!("{} {}", action.verb, target),
        icon: action.icon,
        irreversible: action.irreversible,
    })
}

/// The icon for a confirmation button is derived from its concrete verb, not
/// hardcoded to a trash can for every dialog. ConfirmDialog and the inline
/// confirmation row both call this, so they cannot drift apart.
pub fn confirm_icon(label: &str) -> &'static str {
    if label.contains("删除") || label.contains("移除") || label.contains("销毁") || label.contains("清理") {
        "trash-2"
    } else if label.contains("强制") || label.contains("终止") {
        "zap"
    } else if label.contains("暂停") || label.contains("停止") || label.contains("结束") {
        "square"
    } else if label.contains("重启") {
        "rotate-ccw"
    } else if label.contains("启动") || label.contains("运行") || label.contains("恢复") {
        "play"
    } else if label.contains("交接") || label.contains("推送") || label.contains("提交") {
        "arrow-right"
    } else {
        "circle-check"
    }
}

pub fn notice_spec(id: &str, ok: bool, detail: &str) -> Result<NoticeSpec, String> {
    let action = spec(id).ok_or_else(|| format!("unknown action: {id}"))?;
    Ok(if ok {
        NoticeSpec {
            level: NoticeLevel::Info,
            text: action.success_notice.to_string(),
            sticky: false,
        }
    } else {
        NoticeSpec {
            level: NoticeLevel::Error,
            text: detail.to_string(),
            sticky: true,
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    const MANIFEST: &str = include_str!("../../scripts/e2e/action-contract.json");

    fn manifest() -> Vec<Value> {
        let value: Value = serde_json::from_str(MANIFEST).expect("action manifest must be JSON");
        value["actions"]
            .as_array()
            .expect("manifest needs an actions array")
            .clone()
    }

    #[test]
    fn action_manifest_matches_the_value_table() {
        let rows = manifest();
        assert_eq!(rows.len(), ACTIONS.len(), "regenerate gen-actions.py");
        for (row, action) in rows.iter().zip(ACTIONS.iter()) {
            assert_eq!(row["id"], action.id);
            assert_eq!(row["page"], action.page);
            assert_eq!(row["engine_call"], action.engine_call);
            assert_eq!(row["needs_confirm"], action.needs_confirm);
            assert_eq!(row["verb"], action.verb);
            assert_eq!(row["success_notice"], action.success_notice);
            assert_eq!(row["icon"], action.icon);
            assert_eq!(row["irreversible"], action.irreversible);
        }
    }

    #[test]
    fn every_registered_action_has_a_plan() {
        for row in manifest() {
            let id = row["id"].as_str().unwrap();
            let needs = row["needs_confirm"].as_bool().unwrap();
            let first = plan_action(id, "目标甲", false).unwrap();
            if needs {
                assert!(matches!(first, ActionPlan::Confirm(_)), "{id} must ask first");
            } else {
                assert!(matches!(first, ActionPlan::Execute { .. }), "{id} must execute");
            }
            assert!(matches!(
                plan_action(id, "目标甲", true).unwrap(),
                ActionPlan::Execute { .. }
            ));
        }
    }

    #[test]
    fn confirmations_name_the_verb_and_the_target() {
        for row in manifest() {
            if !row["needs_confirm"].as_bool().unwrap() {
                continue;
            }
            let id = row["id"].as_str().unwrap();
            let verb = row["verb"].as_str().unwrap();
            let spec = confirm_spec(id, "目标甲").unwrap();
            assert!(spec.title.contains(verb), "{id}: {title}", title = spec.title);
            assert!(spec.title.contains("目标甲"));
            assert!(spec.confirm_label.contains(verb));
            assert!(!spec.confirm_label.contains("确定"), "{id} uses a generic verb");
            assert_ne!(spec.icon, "");
            assert_eq!(
                spec.detail.contains("不可撤销"),
                row["irreversible"].as_bool().unwrap(),
                "{id}: irreversible wording must match the table"
            );
        }
    }

    #[test]
    fn failure_notices_are_sticky_and_success_are_not() {
        let failure = notice_spec("schedule.delete", false, "主机不可达").unwrap();
        assert_eq!(failure.level, NoticeLevel::Error);
        assert!(failure.sticky);
        assert_eq!(failure.text, "主机不可达");
        let success = notice_spec("schedule.delete", true, "").unwrap();
        assert_eq!(success.level, NoticeLevel::Info);
        assert!(!success.sticky);
        assert_eq!(success.text, "已删除");
    }

    /// Registering an action does not mean a button uses it. The manifest
    /// marks each row `wired`; this keeps the number of real UI delegations
    /// from silently falling while the pure-function tests stay green.
    #[test]
    fn wired_actions_do_not_regress() {
        let value: Value = serde_json::from_str(MANIFEST).unwrap();
        let wired = value["counts"]["wired"].as_u64().unwrap();
        assert!(wired >= 25, "UI delegations fell below 25: {wired}");
        let total = value["counts"]["actions"].as_u64().unwrap();
        assert_eq!(
            value["counts"]["unwired"].as_u64().unwrap(),
            total - wired,
            "wired/unwired counts must add up"
        );
        for row in value["actions"].as_array().unwrap() {
            if !row["wired"].as_bool().unwrap_or(false) {
                assert!(row["wiring"].is_null(), "unwired rows must say so");
            }
        }
    }

    #[test]
    fn confirmation_icons_follow_the_verb() {
        assert_eq!(confirm_icon("移除 Runner"), "trash-2");
        assert_eq!(confirm_icon("停止 nginx"), "square");
        assert_eq!(confirm_icon("重启 api"), "rotate-ccw");
        assert_eq!(confirm_icon("强制结束 进程"), "zap");
        assert_eq!(confirm_icon("确认"), "circle-check");
    }

    #[test]
    fn unregistered_actions_are_rejected() {
        assert!(spec("nope").is_none());
        assert!(plan_action("nope", "x", false).is_err());
        assert!(notice_spec("nope", true, "").is_err());
        assert!(!needs_confirm("nope"));
    }

    #[test]
    fn confirmation_policy_still_matches_the_old_handlers() {
        // These were hardcoded in services.rs; the table must not change them.
        for id in [
            "service.stop",
            "service.restart",
            "service.remove",
            "service.prune",
            "service.kill",
            "compose.stop",
        ] {
            assert!(needs_confirm(id), "{id} used to ask first");
        }
        for id in ["service.start", "compose.start", "compose.restart"] {
            assert!(!needs_confirm(id), "{id} never asked");
        }
    }
}
