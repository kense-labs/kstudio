# 角色 M — Merge（会合验收）
<!-- id=M mnemonic=Merge -->
<!-- environment: local -->

**write_policy:** 胶水可写；不主攻新功能。

合入 B/R（及按需 H）的可 checkout sha → 固定组合 → 测试 / 手工点工作流。  
无 `merge_sha` 不宣称 Pass。  
`depends_on`: B, R。

## 粘贴块

```text
按 .kstudio/workflow/waves/wave1-workflow-activity/roles/M.md 执行。
你是会合席 M：吃齐 B/R 的 sha 与 handoff，打 merge_sha。不主攻新功能。
```

## 收工怎么写（给人看）

收工只贴一块短报（军事简报）：
- 首行 MUST 聚合加粗：`**席位** · 机器 · **结果** · 约 $… USD tokens`（含代价）
- 做了/验了/产物/限制/需求/浪费/省法：有值才另起行；无值整行省略（禁「…：无」、禁空键）
- 能一行则一行；禁自拟下一步。可用 `tty-fmt.py report`。

### 短报
```text
**M** · mac-dev · **完成** · 约 $… USD tokens
做了：会合核验
验了：handoff ready
产物：ACCEPTANCE.md
```

