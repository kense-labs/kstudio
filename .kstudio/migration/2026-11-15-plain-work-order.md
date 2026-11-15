# 迁移回执 · 可读工单（去线框 / 去刀禁）

**日期：** 2026-11-15  
**产品权威：** `docs/agent-report-copy-format.md` · D0023（修订）

## 做了什么

1. 产品 docs：`agent-report-copy-format` / `conductor-output-profile` / `product-design-plan` P10a·P10b / `ai-engineering-conformance` / `conductor-skills` 改为普通人话工单。  
2. 出厂：`share/kstudio-workflow-tools/{tty-fmt.py,print-paste.sh}`；`share/kstudio-skills/{k-plan,k-task}`。  
3. 本仓 `.kstudio` + inkstone `.kstudio` 同步；波次 roles / HOLD 粘贴块去线框。

## 验了

- `print-paste.sh B` → `text` + `做`/`不要`  
- `tty-fmt.py task` → 无 `┌` / 无「刀」  
- `sync-k-skills.py` 双仓 EFFECTIVE  

## 不要

- 把旧 `diff` 线框样例当现行  
- 用「刀 / 禁」当派工字段名  
