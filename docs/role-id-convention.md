# 角色 ID 速查（ARIL）

**权威法则：** [agent-role-id-law.md](agent-role-id-law.md)（Agent Role Identifier Law v1.1）。  
**总控：** [product-design-plan.md](product-design-plan.md)。

本页只作作战卡片；冲突时以 ARIL 为准。

## 铁律（压缩）

1. **权威 ID = 恰好 1 个大写字母** `^[A-Z]$`（电台简语 / paste token）。  
2. **ID = 编制席位，≠ 呼号，≠ 平台，≠ 模型。**  
3. **按 CDV 助记选字，禁止 A、B、C 当序号。**  
4. **改字母语义 = 改编制：** 新波次 + alias 表。  
5. **O 永不写业务代码**（`orchestrate_only`）。  
6. **谁被叫来规划，谁的会话坐上 O 坑**（P10e · [conductor-elevation.md](conductor-elevation.md)）。  
7. **派工须提示机器类**（P12 · [environment-prompt.md](environment-prompt.md)）；不把 machine_id 写进席位默认。  
8. **派工尽量避冲突**（P13 · [assignment-conflict-avoidance.md](assignment-conflict-avoidance.md)）。

## 通用保留席

| ID | 助记 | Title | 军事类比 |
| --- | --- | --- | --- |
| **O** | Orchestrator | 编排 / Conductor | 指挥所 |
| **B** | Builder | 主实现 | 主攻 |
| **R** | Remote | 并行/异地 | 侧翼/detached |
| **M** | Merge | 合并验收 | 会合/巩固 |
| **I** | Investigate | **研究员** / 疑难杂症 | 情报研判 |
| **S** | Staff | **参谋长** / 复盘总结 | 参谋长 |
| **D** | Docs | 文档与目标 | 史政/计划记录 |

口诀：**O 指挥 · B 主攻 · R 侧翼 · M 会合 · I 研究 · S 参谋 · D 史政。**

## 旧码 → 现行

| 旧 | 新 |
| --- | --- |
| O | O |
| A | **B** |
| B | **R** |
| C | **M** |
| D（旧疑难） | **H** → **I** |
| E | **D** |
| H | **I** |
| （新） | **S** |

注意：新 **D** = Docs；**I** = 研究员（疑难）；**S** = 参谋长（复盘）。  
`escalates_to` 默认 **I**，不得指向 D 或 S。
