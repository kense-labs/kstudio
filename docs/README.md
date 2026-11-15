# KStudio docs

## 产品设计（现行）

| 文档 | 说明 |
| --- | --- |
| **[product-design-plan.md](product-design-plan.md)** | **产品设计规划总控** |
| [ddd-product-design.md](ddd-product-design.md) | DDD 限界上下文与统一语言 |
| [agent-role-id-law.md](agent-role-id-law.md) | ARIL：RoleID 命名法则（军事 C2 · 1 字母） |
| [role-id-convention.md](role-id-convention.md) | ARIL 速查 |
| [conductor-output-profile.md](conductor-output-profile.md) | 指挥席：stc-answer × 军事简报 |
| [conductor-elevation.md](conductor-elevation.md) | **P10e：** 向谁要规划，谁升为指挥 · **P10f：** 指挥接替 |
| [conductor-first-principles.md](conductor-first-principles.md) | **P14 + P19：** 第一性原理；规划前读短报吸取教训 |
| [conductor-skills.md](conductor-skills.md) | **P15：** `/k-status` `/k-plan` + sync 自动加载 |
| [project-config-kcl.md](project-config-kcl.md) | **P16：** `.kstudio/config.kcl` 机队/模型/偏好 |
| [git-branch-discipline.md](git-branch-discipline.md) | **P17：** 禁私自 git branch / worktree |
| [full-seat-utilization.md](full-seat-utilization.md) | **P18：** 规划尽量全席有活 |
| [token-cost-after-action.md](token-cost-after-action.md) | **P11：** 代价约 `$… USD tokens` |
| [../share/kstudio-skills/](../share/kstudio-skills/) | 出厂 `k-*`（P15） |
| [../share/kstudio-config/](../share/kstudio-config/) | 出厂 config 样例（P16） |
| [../share/kstudio-workflow-tools/](../share/kstudio-workflow-tools/) | 出厂 sitrep / sync / verify |
| [environment-prompt.md](environment-prompt.md) | **P12：** 需机器环境则提示用户 |
| [assignment-conflict-avoidance.md](assignment-conflict-avoidance.md) | **P13：** 指挥派工尽量避冲突 |
| [agent-report-copy-format.md](agent-report-copy-format.md) | 军事简报便签；短报首行席位·机器·结果·代价；无值省略；当面贴（P10c）；P19 |
| [ai-engineering-conformance.md](ai-engineering-conformance.md) | AI 工程合规 L0–L3 |
| [workflow-activity-bar-work-plan.md](workflow-activity-bar-work-plan.md) | 工作流 ActivityBar 功能计划 |
| [implementation-prompt-workflow-activity.md](implementation-prompt-workflow-activity.md) | 工作流实现提示词入口 |

合同：`contracts/kstudio-project-layout.v1.json` · `contracts/kstudio-extension-pack.v1.json`。  
出厂模板：`share/workflow-templates/`（ARIL 席位）。

## 其它

运行时 / E2E / UX 审计等历史计划见同目录其余文件；**跟仓编排与工作流新产品以「产品设计」表为准**。
