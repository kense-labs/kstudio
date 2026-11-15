# AI 工程控制面（本仓）

**唯一权威根：** [`.kstudio/`](README.md)（仓库根隐藏目录）。  
`krun/docs/` 保留产品/架构正文与 stub；**不再**作为并行提示词主存。

## 怎么用

| 你要 | 去哪 |
| --- | --- |
| 现行并行 O/B/R/M/I/S/D | `cat .kstudio/workflow/HEAD` → `roles/{O,B,R,M,I,S,D}.md`（ARIL；**O=指挥**；H→I） |
| 席位注册表 | [workflow/billets.json](workflow/billets.json) |
| 合规级别 | MANIFEST `ai_engineering.conformance` → **L3**；清单 `kense/kstudio/docs/ai-engineering-conformance.md` |
| RoleID 法则 | 产品权威 `kense/kstudio/docs/agent-role-id-law.md` · 本仓 [D0011](wiki/decisions/D0011-agent-role-id-law-military-c2.md) |
| 升席（P10e） / 接替（P10f） | `kense/kstudio/docs/conductor-elevation.md` · [D0017](wiki/decisions/D0017-conductor-elevation-on-planning.md) · [D0020](wiki/decisions/D0020-conductor-succession-and-first-principles.md) |
| 第一性原理（P14） | `kense/kstudio/docs/conductor-first-principles.md` · [D0020](wiki/decisions/D0020-conductor-succession-and-first-principles.md) |
| 机器提示（P12） | `kense/kstudio/docs/environment-prompt.md` · [D0018](wiki/decisions/D0018-environment-prompt-on-assign.md) |
| 指挥 Skill / 斜杠 | `k-init` · `k-status` · `k-progress` · `k-plan` · `k-task` · `k-goal` · `k-wiki` · `k-review` · `k-clean` |
| `/k-goal` 规矩 | 一题一原生表单；不扩产品边界；禁聊天 JSON；对用户说「总体目标」非「北辰」· [D0025](wiki/decisions/D0025-k-goal-turtle-soup-one-form.md) |
| 同步到 Cursor | `python3 .kstudio/workflow/sync-k-skills.py` |
| 机队/模型配置（P16） | `.kstudio/config.kcl` · `config.kcl.example` · [D0022](wiki/decisions/D0022-project-config-kcl.md) |
| 解析配置 | `python3 .kstudio/workflow/load-config.py` |
| 真实进度脚本 | `python3 .kstudio/workflow/sitrep.py` |
| 完成度% | `/k-progress` · `workflow/progress-scan.py` |
| 文档站 | `/k-wiki` · `workflow/wiki-site.py`（对齐 KRun docs 风格） |
| 派工/短报/态势 | `print-paste.sh` · `tty-fmt.py task|report`（首行席位·机器·结果·代价；无值省略；P19） |
| 出厂模板 | `kense/kstudio/share/kstudio-skills/` · `share/kstudio-config/` |
| L3 闸门 | `python3 .kstudio/workflow/verify-ai-eng.py --level L3` |
| 代码与证据评审 | `/k-review` · [技能](skills/k-review/SKILL.md) · [项目检查](workflow/review-checks.json) · `python3 .kstudio/workflow/review.py --run` |
| 评审后清理 | `/k-clean` · 先列代码清理建议和工程垃圾 dry-run；产品源码由执行席处理 |
| 汇报便签规范 | `kense/kstudio/docs/agent-report-copy-format.md` · [D0013](wiki/decisions/D0013-agent-report-copy-blocks.md) · [D0029](wiki/decisions/D0029-short-report-must-state-what-done.md) · [D0030](wiki/decisions/D0030-short-report-no-self-planning.md) · [D0031](wiki/decisions/D0031-tty-task-report-board.md) |
| 时序/关联 | [workflow/LINEAGE.md](workflow/LINEAGE.md) |
| 开跑绑定智能体×模型×环境 | 写 `waves/<id>/lineage.json` → `binding` + `append-event.sh` |
| 旁路不撞锁 | [lanes/safe/](lanes/safe/) |
| 产品多工作流实例 | [workflows/](workflows/) |
| 证据索引 | [evidence/index.json](evidence/index.json) |
| **衍进与决策** | [wiki/Home.md](wiki/Home.md) · [Chronicle](wiki/Chronicle.md) · [Decisions](wiki/Decisions.md) |
| **DDD / 扩展** | [D0009](wiki/decisions/D0009-ddd-and-dot-kstudio-extensibility.md) · [extensions/](extensions/) · [contexts/](contexts/) |
| 排期/%（产品文档） | `krun/docs/progress-audit-2026-11-15-work-plan.md`（仍在 docs） |
| 计划索引 | `krun/docs/next-work-plan.md`（入口已指回本目录） |

## 时序

`planned → prompted → bound → coding → evidenced → documented → merged`

不可跳级宣称 Pass。详见 LINEAGE。

## 本仓评审接入

规范仅引用 [KStudio P20](../../kense/kstudio/docs/ai-engineering-review.md)。
`review-checks.json` 复用本仓架构边界、合同同步与临时夹具回归测试，不启动真实应用或 VM。
`review.py` 默认只采集范围；`--run` 保存命令、完整退出码、源码指纹和日志。
`--verify <receipt.json>` 检查当前版本与日志，拒绝复用过期或被修改的证据。
Windows、libkrun 与装机 E2E 仍须对应机器的真实验收；本机检查通过不能代替。

## 主智能体（Conductor）

**永远不写业务/产品代码。** 只编排、绑定、启动 Implementer、读证据、更新 `.kstudio` 元数据。见 [wiki/decisions/D0010](wiki/decisions/D0010-conductor-never-writes-code.md) · KStudio P10。  
席位码按军事 C2 分层（席位≠呼号）：[D0011](wiki/decisions/D0011-agent-role-id-law-military-c2.md)。  
**对外输出：** stc-answer + 默认终端友好简报：[D0012](wiki/decisions/D0012-conductor-stc-tty-output.md) · 产品文 `kense/kstudio/docs/conductor-output-profile.md`。  
**升席：** 用户向谁要规划，谁升为指挥（[D0017](wiki/decisions/D0017-conductor-elevation-on-planning.md) · P10e）。  
**接替：** 崩溃后续干重读 lineage/证据，不重开已完成切片（[D0020](wiki/decisions/D0020-conductor-succession-and-first-principles.md) · P10f）。  
**规划：** 先钉硬目标与因果链；真相=lineage+证据（同 D0020 · P14）。`/k-plan` 评估全项目/下一轮角色；`/k-task` 只给当前任务相关席拆任务和贴块，不列无关席持守。  
**机器：** 派工须写清 `机器：`（[D0018](wiki/decisions/D0018-environment-prompt-on-assign.md) · P12）；机队/模型偏好在 `config.kcl`（[D0022](wiki/decisions/D0022-project-config-kcl.md) · P16），不静默绑定。

## 与 git 的关系

- 工程实现分支：角色提示词内声明 / `lineage.code.branch`
- 波次切换：改 `workflow/HEAD`（像 checkout）
- 收口：`refs/tags/<wave>-complete`

**P17：** 禁止私自开 git 分支 / worktree；只用指定或 lineage 已绑分支。见产品 `git-branch-discipline.md`。

`/k-init` 用于当前项目或空目录的事实驱动补缺初始化，不重建已有业务波次。产品定义见 `kense/kstudio/docs/project-initialization.md`。
