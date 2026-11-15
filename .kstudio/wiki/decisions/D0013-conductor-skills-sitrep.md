# D0013 — `k-*` Skill + 斜杠自动加载（P15）

- **状态：** accepted
- **日期：** 2026-11-15
- **产品权威：** `docs/conductor-skills.md`

## 决策

1. 权威：`.kstudio/skills/k-status|k-plan|k-task`。  
2. 斜杠名 = skill 名。  
3. `sync-k-skills.py` 同步到 Agent 可见目录；L3 校验。  
4. `sitrep.py` 只读态势；%≠Pass。  
5. `/k-goal` 海龟汤 UX 见 **D0017**（一题一原生表单；不扩产品边界；`conductor-skills.md` §4.1）。

## 否决

- 斜杠名与 skill 名不一致。  
- 无 sync / 无闸门。  
- skill 硬编码下游业务路径。
