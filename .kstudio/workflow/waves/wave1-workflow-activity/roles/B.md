# 角色 B — Builder（主攻实现）
<!-- id=B mnemonic=Builder -->
<!-- environment: local -->

**write_policy:** `code_ok`（仅工作流壳写域）  
**escalates_to:** I

提示词：`docs/implementation-prompt-workflow-w1-rail-page.md`  
总控：`docs/product-design-plan.md` 阶段 B。

```write-paths
src/ui/activity_bar.rs
src/ui/workflow*.rs
src/ui/root.rs
src/ui/runtime.rs
contracts/
share/workflow-templates/
.kstudio/workflow/waves/wave1-workflow-activity/
```

## 粘贴块

```text
按 .kstudio/workflow/waves/wave1-workflow-activity/roles/B.md 执行。
你是主攻席 B：实现 W0/W1 壳与多实例列表。卡住升级 H。
```

## 收工怎么写（给人看）

收工只贴一块短报（军事简报）：
- 首行 MUST 聚合加粗：`**席位** · 机器 · **结果** · 约 $… USD tokens`（含代价）
- 做了/验了/产物/限制/需求/浪费/省法：有值才另起行；无值整行省略（禁「…：无」、禁空键）
- 能一行则一行；禁自拟下一步。可用 `tty-fmt.py report`。

### 短报
```text
**B** · mac-dev · **完成** · 约 $… USD tokens
做了：实现切片；accept=0
验了：相关门绿
产物：sha · evidence/
```

