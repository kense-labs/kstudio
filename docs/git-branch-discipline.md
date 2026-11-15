# Git 分支 / worktree 纪律（AI 工程）

**状态：** accepted  
**日期：** 2026-11-15  
**原则编号：P17**  
**总控：** [product-design-plan.md](product-design-plan.md)  
**配套：** [assignment-conflict-avoidance.md](assignment-conflict-avoidance.md)（P13）· [agent-report-copy-format.md](agent-report-copy-format.md)

## 1. 问题

智能体（含指挥 O 与执行席）若 **私自** `git switch -c` / `checkout -b` / `git worktree add`，容易：

- 与 lineage 已绑分支分叉，会合时「功能回退」或丢提交  
- 多席各开私支，M 无法吃齐  
- 用户工作区被静默切走，看起来像代码消失  

## 2. 原则 P17

**指挥席与所有其它角色智能体执行时，MUST NOT 私自新建 git 分支或 worktree；MUST 只在用户/指挥已指定、或 lineage 已绑定的分支（及既有 worktree）上工作。**

| MUST | MUST NOT |
| --- | --- |
| 开工前读 `lineage.roles[].code.branch`（若有）与派工便签里的分支行 | 未经用户或指挥当回合明确授权就 `git branch` / `switch -c` / `checkout -b` |
| 需要新分支时：**先问用户**（或指挥在「发给 X」里写明分支名）再创建，并写入 lineage | 私自 `git worktree add` 另起沙盒当默认执行面 |
| 短报写清 **实际所在分支**（与绑定一致或经批准变更） | 用私支「先做着」却不回报，导致合流回退 |
| 发现工作区已在错误分支：停手，报告，等用户/指挥裁定 | 为「方便」硬切分支丢掉用户未提交改动 |

## 3. 谁可以指定分支

1. **用户**当回合口头/书面指定。  
2. **指挥（O）**在「发给 X」或 roles 提示里写明唯一分支名（P13：一席一支）。  
3. **lineage 已 bound** 的 `code.branch`（接替会话续用，不另开）。  

M 会合用已公布的 sha/分支；M 也 MUST NOT 为「试合并」私开 worktree 当长期工位（一次性只读检出若用户批准除外，且不得当默认写入口）。

## 4. 派工便签（建议句）

「发给 X」块 SHOULD 含：

```text
分支：仅使用 <name>（或 lineage 已绑分支）。禁止私自新建 branch / worktree。
```

若尚未指定：写 `分支：待指挥/用户指定 — 指定前禁止自开分支`。

## 5. 与 P13

P13 管「别撞」；P17 管「别偷开」。两席可以并行，但每席分支必须 **预声明**，不能执行中私造第三条线。

## 6. 修订

| 日期 | 说明 |
| --- | --- |
| 2026-11-15 | 首版 P17：禁私自 branch/worktree，防功能回退 |
