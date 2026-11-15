# Inkstone — Agent 入口

本仓 **AI 工程根：** [`.kstudio/`](.kstudio/README.md)（合规 **L3**）。

**收工登记：** 最终完成短报前，按 [任务与产物](.kstudio/wiki/Tasks.md) 的 ID/日期/结果格式记录真实产物与验证；并行时由指定台账写入者汇总。各任务证据分路径保留，不覆盖旧验收，证据不足不记完成。

```bash
python3 .kstudio/workflow/sync-k-skills.py   # 立即生效 → /k-init /k-status /k-progress /k-plan /k-task /k-goal /k-wiki /k-review /k-clean + rules
python3 .kstudio/workflow/sitrep.py
.kstudio/workflow/print-paste.sh B   # 当前任务示例：只打印所选 B 席
python3 .kstudio/workflow/verify-ai-eng.py --level L3
```

**斜杠（任意智能体）：** `/k-init`（从项目事实或空目录补建工程根）· `/k-status`（波次态势）· `/k-progress`（整仓完成度% · GOALS×源码）· `/k-plan`（下一步规划）· `/k-task`（仅当前任务相关角色的定向派工）· `/k-goal`（总体目标 · S · 海龟汤 · **一题一原生表单** · 不扩产品边界）· `/k-wiki`（DeepWiki 文档站 · `file://`）· `/k-review`（代码与验证证据评审）· `/k-clean`（评审后代码清理与工程垃圾 dry-run）  
权威正文：`.kstudio/skills/<name>/SKILL.md`；会话应自动加载（见 `.cursor/rules/k-skills.mdc`）。目标：`.kstudio/workflow/GOALS.md`。清理：`workflow/clean-kstudio.py`。

**产品规范权威（勿在本仓分叉改义）：** 姊妹仓 `kense/kstudio/docs/`

| 文档 | 用途 |
| --- | --- |
| `product-design-plan.md` | 产品总控 |
| `agent-role-id-law.md` | RoleID（ARIL · O/B/R/M/I/S/D；H→I） |
| `conductor-output-profile.md` | 指挥席输出（stc-answer × TTY） |
| `conductor-elevation.md` | **P10e / P10f** |
| `conductor-first-principles.md` | **P14** |
| `conductor-skills.md` | **P15：** `/k-status` `/k-progress` `/k-plan` `/k-goal` + sync |
| `project-config-kcl.md` | **P16：** `.kstudio/config.kcl` 机队/模型/偏好 |
| `git-branch-discipline.md` | **P17：** 禁私自 git branch / worktree |
| `full-seat-utilization.md` | **P18：** 规划尽量全席有活 |
| `environment-prompt.md` | **P12** |
| `assignment-conflict-avoidance.md` | **P13** |
| `agent-report-copy-format.md` | **P10c** |
| `token-cost-after-action.md` | **P11** |
| `ai-engineering-conformance.md` | 合规清单 |
| `ai-engineering-review.md` | **P20：** 约束优先、证据评审与 `/k-review` |

出厂模板：`kense/kstudio/share/kstudio-skills/` · `share/kstudio-config/`

本仓 wiki ADR：`.kstudio/wiki/Decisions.md`（含 D0017–D0032；D0029=短报首行席位·机器·结果·代价、无值省略；D0030=禁自拟下一步；D0031=TTY 工单面）。  
**短报 / 派工 / 态势 / 进度：** 军事简报（短、实、突出重点；不要线框/抽象）；短报 MUST 席位+机器；无值整行省略；能一行则聚合；重点 `**加粗**`；代价写 **约 `$… USD tokens`**；`/k-plan` 前必读短报写「教训」（P19）。权威：D0029/D0031/D0032 + `kense/kstudio/docs/agent-report-copy-format.md`。 
席位 **O** 永不写业务源码；改代码交给 B/R/I。  
**I**=研究员（疑难）；**S**=参谋长（复盘）。  
用户向本会话要规划时，本会话即指挥（P10e）；崩溃后续干即接替（P10f）；先钉硬目标再派工（P14）；**任意智能体**遇 `/k-init`|`/k-status`|`/k-progress`|`/k-plan`|`/k-task`|`/k-goal`|`/k-wiki`|`/k-review`|`/k-clean` 或自然语言完成度·百分比/波次态势/DeepWiki·文档站/规划/总体目标/代码与证据评审/清理整理 MUST 执行对应 `.kstudio/skills`（P15）；`/k-goal` 以 S 钉总体目标（海龟汤一题一原生表单；不扩产品边界；禁聊天假表单；见 D0025）；`/k-review` 运行本仓声明检查并核验当前版本证据，检查通过不等于产品 Pass；`/k-clean` 先列代码清理建议和工程垃圾 dry-run，产品源码交执行席；机队/模型写在 `.kstudio/config.kcl`（P16，密钥用 `env()`）；派工须写清机器类（P12）并做冲突检查（P13）。  
**P17：** 指挥与全体执行席 **禁止私自** `git switch -c` / `checkout -b` / `worktree add`；只用派工或 lineage 已绑分支（见 `git-branch-discipline.md` · D0023）。  
`/k-init` 仅补缺工程文件，保留既有目标、绑定、活动波次和历史；权威说明见 `kense/kstudio/docs/project-initialization.md`。

**P18：** `/k-plan` 负责全项目/下一轮的全席真活或持守评估（见 `full-seat-utilization.md` · D0024）；`/k-task` 只选当前任务相关席，不给无关席派工或写持守；禁假活填席。

子树另有 `core/AGENTS.md` · `krun/AGENTS.md` · `web/AGENTS.md` 等域说明。
