# D0012 — 指挥接替（P10f）与第一性原理规划（P14）

- **状态：** accepted  
- **日期：** 2026-11-15  
- **产品权威：** `docs/conductor-elevation.md` · `docs/conductor-first-principles.md` · `docs/product-design-plan.md`

## 上下文

inkstone Wave2 指挥会话崩溃后需接替；过期 STATUS 与 lineage 冲突。  
规划若不以硬目标与证据为准，会空转全席或重开已完成切片。

## 决策

1. **P10f：** 接替会话升为指挥；重读 lineage/证据；续开放派工；禁止因丢聊天重开已完成切片。  
2. **P14：** 指挥 MUST 先钉硬目标与最小因果链再派工。  
3. **真相优先级：** lineage + 证据 > STATUS > 聊天。  
4. 上游 `head_sha` 须在会合环境可 checkout，否则不得宣称齐套。

## 后果

出厂/扩展模板 `escalates_to` 现行为 **I**；合规清单与总控已同步。

## 否决

- 用聊天记忆覆盖 lineage  
- 接替时重写 ROUND / 新开重复主入口波次  
