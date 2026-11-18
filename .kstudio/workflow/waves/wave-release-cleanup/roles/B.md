# 角色 B — Builder（发布清理）
<!-- id=B mnemonic=Builder -->
<!-- environment: local -->

**write_policy:** `code_ok`（仅授权的发布清理文件）
**escalates_to:** I

负责 0.3.0 发布清理、版本同步、失效引用修正和静态检查。不得修改历史 wave 或历史证据，不运行重型构建。

```write-paths
Cargo.toml
Cargo.lock
docs/
scripts/bundle-macos.sh
.kstudio/workflow/HEAD
.kstudio/workflow/waves/wave-release-cleanup/
.kstudio/evidence/T20261118-release-cleanup/b/
```

## 粘贴块

```text
按 .kstudio/workflow/waves/wave-release-cleanup/roles/B.md 执行。
你是主攻席 B：完成 0.3.0 发布清理与静态检查。卡住升级 I。
```

## 收工怎么写（给人看）

收工只贴一块短报（军事简报）：
- 首行 MUST 聚合加粗：`**席位** · 机器 · **结果** · 约 $… USD tokens`（含代价）
- 做了/验了/产物/限制/需求/浪费/省法：有值才另起行；无值整行省略（禁空键）
- 能一行则一行；禁自拟下一步。可用 `tty-fmt.py report`。

### 短报
```text
**B** · mac-dev · **完成** · 约 $… USD tokens
做了：0.3.0 发布清理
验了：静态检查通过
产物：发布清理报告
```
