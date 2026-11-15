# Wave1 — Workflow ActivityBar 实现

**HEAD 现行。** 总控：`docs/product-design-plan.md` 阶段 B · `docs/workflow-activity-bar-work-plan.md`。  
**RoleID：** [ARIL](../../../../docs/agent-role-id-law.md)（军事 C2 席位码 · 1 字母 · v1.1）。

| 席位 | 职责 | write_policy |
| --- | --- | --- |
| O | 指挥 / Conductor 编排 | orchestrate_only |
| B | W0/W1 壳+多实例列表（主攻） | code_ok |
| R | W2 角色板+默认模板（侧翼） | code_ok |
| M | 合并验收（会合） | glue_ok |
| I | 研究员（疑难杂症；旧 H） | code_ok |
| S | 参谋长（复盘总结） | docs_ok |
| D | 文档（史政） | docs only |

O **禁止**写 `src/`。B∥R∥D 可并行（无写域冲突时）；M 吃齐 sha。升级 → **I**。收口复盘 → **S**。派工避冲突（P13）。
