# 本回合 · KStudio 产品自举执行卡

日期：2026-11-15。  
**模板：** `share/workflow-templates/parallel-lanes-example.v1.json`（ARIL）  
**席位：** [billets.json](../../billets.json) · O/B/R/M/I/S/D（H→I）  
**总控：** [work-plan.md](work-plan.md) · 产品 [docs/product-design-plan.md](../../../../docs/product-design-plan.md)

## 目标

把 Workflow ActivityBar（W0–W4）按席位推进；合流前不要宣称产品 Pass。

| 席 | 任务 | 出口 |
| --- | --- | --- |
| O | 填绑定；发「发给 X」便签；不改源码；冲突检查 | 各席 bound |
| B | W0/W1 壳 + 多实例列表 | 可演示列表 |
| R | W2 角色板 + 默认模板 + 复制便签 | 角色板可用 |
| M | 吃齐 B/R 提交后合入验收 | merge_sha 或受阻说明 |
| I | 研究员：按需疑难杂症 | 单题关闭 |
| S | 参谋长：切片/波次复盘 | Chronicle 复盘 |
| D | 文档与入口对齐总控 | docs 指向现行 HEAD |

## 派工规则

- **P10e：** 用户向谁要规划，谁就是指挥；本会话直接编排，不贴「发给 O」。  
- **P10c：** 当面贴「发给执行席」。  
- **P12：** 结论点名谁在哪类机器跑；每块含 `机器：`；先选机器再开会话。  
- **P13：** 冲突检查；重叠则拆分或串行。  
- **P11：** 短报必含代价/浪费/下次。  
- 疑难 → **I**；复盘 → **S**（H 仅别名）。

```bash
.kstudio/workflow/print-paste.sh
python3 .kstudio/workflow/verify-ai-eng.py --level L3
```

### 发给 B（主攻）
```text
按 .kstudio/workflow/waves/wave1-workflow-activity/roles/B.md 执行。

机器：能跑产品源码与本地测试的工作机（先选定再开会话）。请先选定机器再开本会话。
无口令不推 main。
做完请用「短报」代码块回复（必须含做了/验了/产物/限制/需求+代价/浪费/省法；禁自拟下一步；依赖主机则补机器行）。
```

### 发给 R（侧翼）
```text
按 .kstudio/workflow/waves/wave1-workflow-activity/roles/R.md 执行。

机器：与主攻不同轴的工作机或并行会话环境（先选定再开会话）。请先选定机器再开本会话。
无口令不推 main。
做完请用「短报」代码块回复（必须含做了/验了/产物/限制/需求+代价/浪费/省法；禁自拟下一步；依赖主机则补机器行）。
```

### 发给 D（史政）
```text
按 .kstudio/workflow/waves/wave1-workflow-activity/roles/D.md 执行。

机器：任意可写仓的工作机即可。请先选定机器再开本会话。
无口令不推 main。
做完请用「短报」代码块回复（必须含做了/验了/产物/限制/需求+代价/浪费/省法；禁自拟下一步）。
```
