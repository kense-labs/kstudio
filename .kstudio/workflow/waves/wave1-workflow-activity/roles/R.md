# 角色 R — Remote（侧翼实现）
<!-- id=R mnemonic=Remote -->
<!-- environment: local -->

**write_policy:** `code_ok`  
**escalates_to:** I

提示词：`docs/implementation-prompt-workflow-w2-role-board.md`

```write-paths
src/ui/workflow*.rs
src/fleet/workflow*.rs
src/config.rs
contracts/
src/mcp.rs
src/cli.rs
src/api.rs
.kstudio/workflows/
```

## 粘贴块

```text
按 .kstudio/workflow/waves/wave1-workflow-activity/roles/R.md 执行。
你是侧翼席 R：实现角色板与默认模板。卡住升级 H。
```

## 收工怎么写（给人看）

收工只贴一块短报（军事简报）：
- 首行 MUST 聚合加粗：`**席位** · 机器 · **结果** · 约 $… USD tokens`（含代价）
- 做了/验了/产物/限制/需求/浪费/省法：有值才另起行；无值整行省略（禁「…：无」、禁空键）
- 能一行则一行；禁自拟下一步。可用 `tty-fmt.py report`。

### 短报
```text
**R** · win-gates · **受阻** · 约 $… USD tokens
做了：钉诚实格
验了：Blocked/77
限制：缺后端
```

