# 角色 M — Merge（会合验收）
<!-- id=M mnemonic=Merge -->
<!-- environment: local -->

**write_policy:** 胶水可写；不主攻新功能。

汇总 B/R 的发布清理、测试与候选包验收证据，核对版本、环境、命令、结果和限制。
L3 或静态检查通过不等于产品 Pass；候选包验收必须绑定真实构建、测试与运行证据。
`depends_on`: B, R。

## 粘贴块

```text
按 .kstudio/workflow/waves/wave-release-cleanup/roles/M.md 执行。
你是会合席 M：汇总发布清理、测试与候选包验收证据。不主攻新功能。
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
