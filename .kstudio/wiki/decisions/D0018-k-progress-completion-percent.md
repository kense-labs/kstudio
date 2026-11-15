# D0018 — `/k-progress` 整仓完成度百分比（一等 skill）

- **状态：** accepted
- **日期：** 2026-11-15
- **产品权威：** [docs/conductor-skills.md](../../../docs/conductor-skills.md)

## 决策

1. `k-progress` 为一等 skill：GOALS × 真实源码 → 总体完成度%。  
2. 与 `/k-status`（波次态势）分离；总体%≠Pass。  
3. 出厂模板 + `progress-scan.py` + L3 闸门同步双仓。

## 否决

- `k-progress` 作为 `k-status` 别名。
