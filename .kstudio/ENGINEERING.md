# AI 工程控制面 — kstudio 仓（L3）

权威根：本目录上级 `.kstudio/`。  
产品设计：`docs/product-design-plan.md` · DDD：`docs/ddd-product-design.md` · 合规：`docs/ai-engineering-conformance.md`。

## 主智能体（Conductor = O）

- `write_policy=orchestrate_only`
- `elevation=on_planning_request`（**P10e**）
- `succession=on_resume_or_crash`（**P10f**）
- 可：读状态、改 `.kstudio` 编排元数据、绑定角色、启动 Implementer、读证据
- 禁：编辑 `src/`、`agent/` 等产品源码；禁止「顺手修」
- **输出：** `docs/conductor-output-profile.md` — stc-answer × TTY
- **升席 / 接替：** `docs/conductor-elevation.md`
- **第一性原理：** `docs/conductor-first-principles.md`（P14）
- **Skill / 斜杠：** `/k-init` `/k-status` `/k-progress` `/k-plan` `/k-task` `/k-loop` `/k-goal` `/k-wiki` `/k-clean` `/k-review`（P15）
- **验证优先：** `docs/ai-engineering-review.md`（P20）；审源码、运行适用检查、核对回执；L3/检查通过/产品验收分别报告。
- **`/k-goal`：** 一题一原生表单；不扩产品边界；禁聊天 JSON；对用户说「总体目标」非「北辰」（D0017 · `docs/conductor-skills.md` §4.1）
- **机队配置：** `config.kcl`（P16）；密钥 `env()`；晚绑定
- **机器提示：** `docs/environment-prompt.md`（P12）
- **复制便签：** `docs/agent-report-copy-format.md`（短报首行 `**席位**·机器·**结果**·代价`；无值省略；重点加粗；P19；禁自拟下一步）· `print-paste.sh` · `tty-fmt.py report`
- **闸门：** `python3 .kstudio/workflow/verify-ai-eng.py --level L3`
- **收工登记：** 最终完成短报前，按 [任务与产物](wiki/Tasks.md) 留存任务、产物与验证；并行时由指定写入者汇总，分任务保留旧验收，证据不足不记完成。

## 怎么用

| 你要 | 去哪 |
| --- | --- |
| 产品原则 | `docs/product-design-plan.md` |
| `/k-init` 初始化当前项目或空目录 | `skills/k-init` · `workflow/init-kstudio.py`；预览/只补缺，不重建已有波次 |
| `/k-status` 波次态势 | `skills/k-status` · `workflow/sitrep.py` |
| `/k-progress` 整仓完成度% | `skills/k-progress` · `workflow/progress-scan.py` |
| `/k-plan` 全项目/下一轮角色规划 | `skills/k-plan` · P18 全席评估 |
| `/k-task` 当前任务定向派工 | `skills/k-task` · `print-paste.sh <所选席>`；不列无关席 |
| `/k-loop` 当前任务持续执行 | `skills/k-loop` · `workflow/loop-kstudio.py`；有限预算与持久检查点，不承诺离线守护 |
| `/k-wiki` 文档站 | `skills/k-wiki` · `workflow/wiki-site.py` |
| `/k-review` 代码与证据审查 | `skills/k-review` · `workflow/review.py` · `workflow/review-checks.json` |
| `/k-clean` 清错误代码和垃圾 | `skills/k-clean` · M 组织取证与复验，B/R/I 修源码；默认 dry-run |
| 同步斜杠 | `workflow/sync-k-skills.py` |
| 机队/模型 | `config.kcl` · `workflow/load-config.py` |
| 派工/短报 | `print-paste.sh` · `tty-fmt.py task|report`（压缩军事简报） |
| 合规自检 | `verify-ai-eng.py --level L3` |
| 席位注册 | `workflow/billets.json` |
| 衍进/ADR | `wiki/`（短报 D0021/D0022；TTY D0023；代价 D0006；P15–P19） |
| 出厂模板 | `share/kstudio-skills` · `share/kstudio-config` · `share/kstudio-workflow-tools` |

## 席位（ARIL）

口诀：O 指挥 · B 主攻 · R 侧翼 · M 会合 · I 研究 · S 参谋 · D 史政。

**P17：** 禁止私自开 git 分支 / worktree；只用指定或 lineage 已绑分支。见产品 `git-branch-discipline.md`。
