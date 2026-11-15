# kstudio-agent-rules — 出厂 always-apply 规则

复制到 `<repo>/.cursor/rules/`（或由 `sync-k-skills.py` 自动同步）：

| 文件 | 作用 |
| --- | --- |
| `k-skills.mdc` | `/k-status` `/k-plan` `/k-task` `/k-goal` `/k-clean` 立即加载 |
| `git-branch-discipline.mdc` | P17 禁私自 branch/worktree |

```bash
python3 .kstudio/workflow/sync-k-skills.py   # 同步 skills + commands + 本目录规则
```
