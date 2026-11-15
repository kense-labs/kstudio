# 角色 D — Docs（史政 / 文档与目标）
<!-- id=D mnemonic=Docs -->
<!-- environment: local -->

**write_policy:** docs only

只改 `docs/` 与 `.kstudio/wiki`（及本波元数据入口）；不改产品源码。  
对齐 `product-design-plan` / DDD / ARIL / 合规清单。  
注意：本席 **D ≠ Hard-case**（Hard-case 是 **H**）。

## 粘贴块

```text
按 .kstudio/workflow/waves/wave1-workflow-activity/roles/D.md 执行。
你是史政席 D：只改文档与 wiki；不改 src/。
```

## 收工怎么写（给人看）

收工只贴一块短报（军事简报）：
- 首行 MUST 聚合加粗：`**席位** · 机器 · **结果** · 约 $… USD tokens`（含代价）
- 做了/验了/产物/限制/需求/浪费/省法：有值才另起行；无值整行省略（禁「…：无」、禁空键）
- 能一行则一行；禁自拟下一步。可用 `tty-fmt.py report`。

### 短报
```text
**D** · docs-any · **完成** · 约 $… USD tokens
做了：入口/文档对齐
产物：docs 路径
```

