# D0015 — 禁私自 git 分支 / worktree（P17）

- **状态：** accepted
- **日期：** 2026-11-15
- **产品权威：** `docs/git-branch-discipline.md`

## 决策

1. O 与全体执行席 MUST NOT 私自新建 branch / worktree。  
2. 只用用户/指挥当回合指定或 lineage 已绑分支。  
3. 防会合功能回退。

## 否决

- 执行中偷开 `agent/*` 分支。  
- 静默 `worktree add` 当默认工位。
