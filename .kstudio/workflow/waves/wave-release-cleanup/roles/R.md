# 角色 R — Remote（测试与候选包验收）
<!-- id=R mnemonic=Remote -->
<!-- environment: local -->

**write_policy:** `verify_only`（仅写本波与本席验收证据）
**escalates_to:** I

负责 0.3.0 测试和候选包验收。记录版本、环境、命令、结果与限制；当前不运行重型构建，未执行的测试或候选验收必须明确标注，不得以 L3 或静态检查代替产品验收。

```write-paths
.kstudio/workflow/waves/wave-release-cleanup/
.kstudio/evidence/T20261118-release-cleanup/r/
```

## 粘贴块

```text
按 .kstudio/workflow/waves/wave-release-cleanup/roles/R.md 执行。
你是侧翼席 R：执行经授权的 0.3.0 测试与候选包验收。卡住升级 I。
```

## 收工怎么写（给人看）

收工只贴一块短报（军事简报）：
- 首行 MUST 聚合加粗：`**席位** · 机器 · **结果** · 约 $… USD tokens`（含代价）
- 做了/验了/产物/限制/需求/浪费/省法：有值才另起行；无值整行省略（禁空键）
- 能一行则一行；禁自拟下一步。可用 `tty-fmt.py report`。

### 短报
```text
**R** · mac-dev · **受阻** · 约 $… USD tokens
做了：登记测试与候选包验收项
验了：静态检查不替代产品验收
限制：重型构建与候选验收未运行
```
