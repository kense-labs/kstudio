//! One-click things to ask a session's agent: commit, open a pull request,
//! review, fix the review's comments, ... Each is a prompt typed into the
//! agent. The user can change any of them in Settings (`[settings.prompts]`
//! in config.toml); `{branch}`, `{base}` and `{pull}` are filled in from the
//! session's git (see git.rs).

use std::sync::Arc;

use super::Control;
use super::git::GitStatus;
use crate::fleet::Engine;

pub struct SessionAction {
    pub id: &'static str,
    pub label: &'static str,
    pub icon: &'static str,
    /// KStudio's own prompt.
    pub prompt: &'static str,
    /// What it needs to make sense.
    pub needs: Needs,
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum Needs {
    Nothing,
    /// A git checkout.
    Git,
    /// A branch of its own, not the default one.
    Branch,
    /// An open pull request for the branch.
    Pull,
}

pub const ACTIONS: &[SessionAction] = &[
    SessionAction {
        id: "commit",
        label: "提交更改",
        icon: "circle-dot",
        prompt: "提交你所做的更改，提交说明应清楚描述改了什么以及为什么。暂时不要推送。",
        needs: Needs::Git,
    },
    SessionAction {
        id: "commit_push",
        label: "提交并推送",
        icon: "arrow-up",
        prompt: "用清楚的提交说明提交你所做的更改，然后推送当前分支。",
        needs: Needs::Git,
    },
    SessionAction {
        id: "pull_request",
        label: "创建拉取请求",
        icon: "git-pull-request",
        prompt: "推送当前分支（{branch}），并使用 GitHub CLI（gh pr create）为它创建拉取请求。标题和描述应说明改了什么以及为什么。如果已有拉取请求，请改为更新其描述。",
        needs: Needs::Branch,
    },
    SessionAction {
        id: "review",
        label: "审查更改",
        icon: "search",
        prompt: "像严谨的审查者一样，检查当前分支相对于 {base} 的更改：缺陷、边界情况、缺失的测试以及不清楚之处。按重要性从高到低列出发现，暂时不要修改代码。",
        needs: Needs::Git,
    },
    SessionAction {
        id: "fix_comments",
        label: "处理审查意见",
        icon: "message-square",
        prompt: "使用 GitHub CLI 阅读当前分支拉取请求（{pull}）中的审查意见。按要求修复，逐条回复说明所做的处理，然后推送。",
        needs: Needs::Pull,
    },
    SessionAction {
        id: "conflicts",
        label: "解决冲突",
        icon: "git-merge",
        prompt: "将当前分支更新到与 {base} 同步并解决所有冲突，保留双方的原本意图。运行测试，然后告诉我你改了什么。",
        needs: Needs::Branch,
    },
    SessionAction {
        id: "recap",
        label: "撰写总结",
        icon: "scroll-text",
        prompt: "简要总结本次会话：你改了什么、还剩什么待办，以及我需要检查什么。",
        needs: Needs::Nothing,
    },
];

pub fn action(id: &str) -> Option<&'static SessionAction> {
    ACTIONS.iter().find(|a| a.id == id)
}

impl SessionAction {
    /// Whether it makes sense for a session working on `git` (None outside a checkout).
    pub fn fits(&self, git: Option<&GitStatus>) -> bool {
        match self.needs {
            Needs::Nothing => true,
            Needs::Git => git.is_some(),
            Needs::Branch => git.is_some_and(|g| !g.on_base()),
            Needs::Pull => git
                .and_then(|g| g.pull.as_ref())
                .is_some_and(|p| p.state == "open" || p.state == "draft"),
        }
    }

    /// "Update the pull request" once there is one.
    pub fn label_for(&self, git: Option<&GitStatus>) -> String {
        match (self.id, git.and_then(|g| g.pull.as_ref())) {
            ("pull_request", Some(p)) if p.state == "open" || p.state == "draft" => {
                format!("更新拉取请求 #{}", p.number)
            }
            _ => self.label.to_string(),
        }
    }
}

/// An action's prompt (the user's, else KStudio's) with the session's branch,
/// base and pull request filled in.
pub fn prompt(action: &SessionAction, custom: Option<&str>, git: Option<&GitStatus>) -> String {
    let text = custom
        .map(str::trim)
        .filter(|t| !t.is_empty())
        .unwrap_or(action.prompt);
    let branch = git
        .map(|g| g.branch.as_str())
        .filter(|b| !b.is_empty())
        .unwrap_or("当前分支");
    let base = git.and_then(|g| g.base.as_deref()).unwrap_or("默认分支");
    let pull = git
        .and_then(|g| g.pull.as_ref())
        .map(|p| p.url.as_str())
        .unwrap_or("当前分支的拉取请求");
    text.replace("{branch}", branch)
        .replace("{base}", base)
        .replace("{pull}", pull)
}

impl Engine {
    /// Asks a session's agent to do one of the actions: types its prompt in.
    /// Returns what was sent.
    pub async fn session_action(
        self: &Arc<Self>,
        id: &str,
        action_id: &str,
    ) -> Result<String, String> {
        let action = action(action_id).ok_or_else(|| {
            format!(
                "“{action_id}”不是会话操作。请使用：{}。",
                ACTIONS.iter().map(|a| a.id).collect::<Vec<_>>().join(", ")
            )
        })?;
        let find = || {
            self.current()
                .sessions
                .iter()
                .find(|s| s.id == id)
                .cloned()
                .ok_or_else(|| format!("没有名为 {id} 的会话。"))
        };
        let mut session = find()?;
        // Its branch and pull request go into the prompt: look at them first unless that was just now.
        if session.git.is_none()
            && self
                .git_looked_at(&session.machine_id)
                .is_none_or(|t| t.elapsed() > std::time::Duration::from_secs(20))
        {
            let _ = self.look_at_git(&session.machine_id).await;
            session = find()?;
        }
        if session.agent == "shell" || session.agent.is_empty() {
            return Err(format!(
                "{} 是 Shell：操作仅适用于智能体会话。",
                session.title
            ));
        }
        if session.status != "running" {
            return Err(format!("{} 已退出。", session.title));
        }
        let custom = self.settings().prompts.get(action.id).cloned();
        let text = prompt(action, custom.as_deref(), session.git.as_ref());
        self.control_session(
            id,
            Control::Send {
                text: &text,
                enter: true,
            },
        )
        .await?;
        Ok(text)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::github::hub::BranchPull;

    fn git(branch: &str, pull: Option<&str>) -> GitStatus {
        GitStatus {
            branch: branch.into(),
            base: Some("origin/main".into()),
            pull: pull.map(|state| BranchPull {
                number: 12,
                title: "Fix".into(),
                state: state.into(),
                url: "https://github.com/acme/api/pull/12".into(),
                checks: Default::default(),
            }),
            ..Default::default()
        }
    }

    #[test]
    fn fills_in_the_branch_base_and_pull_request() {
        let a = action("pull_request").unwrap();
        assert!(
            prompt(a, None, Some(&git("fix-login", None))).starts_with("推送当前分支（fix-login）")
        );
        let r = prompt(
            action("review").unwrap(),
            None,
            Some(&git("fix-login", None)),
        );
        assert!(r.contains("相对于 origin/main"), "{r}");
        let f = prompt(
            action("fix_comments").unwrap(),
            None,
            Some(&git("fix-login", Some("open"))),
        );
        assert!(f.contains("（https://github.com/acme/api/pull/12）"), "{f}");
        // Outside a checkout, in words.
        assert!(prompt(action("conflicts").unwrap(), None, None).contains("默认分支"));
    }

    #[test]
    fn the_users_own_prompt_wins_unless_its_empty() {
        let a = action("commit").unwrap();
        assert_eq!(
            prompt(a, Some("Commit on {branch}."), Some(&git("x", None))),
            "Commit on x."
        );
        assert_eq!(prompt(a, Some("  "), None), a.prompt);
    }

    #[test]
    fn offers_what_fits() {
        let fits = |id: &str, g: Option<&GitStatus>| action(id).unwrap().fits(g);
        assert!(fits("recap", None) && !fits("commit", None));
        assert!(
            fits("commit", Some(&git("main", None)))
                && !fits("pull_request", Some(&git("main", None)))
        );
        assert!(
            fits("pull_request", Some(&git("fix", None)))
                && !fits("fix_comments", Some(&git("fix", None)))
        );
        assert!(
            fits("fix_comments", Some(&git("fix", Some("open"))))
                && !fits("fix_comments", Some(&git("fix", Some("merged"))))
        );
        assert_eq!(
            action("pull_request")
                .unwrap()
                .label_for(Some(&git("fix", Some("draft")))),
            "更新拉取请求 #12"
        );
        assert_eq!(
            ACTIONS
                .iter()
                .map(|a| a.id)
                .collect::<std::collections::HashSet<_>>()
                .len(),
            ACTIONS.len()
        );
    }
}
