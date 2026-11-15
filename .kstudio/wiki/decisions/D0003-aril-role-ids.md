# D0003 — RoleID 采用 ARIL

- **状态：** accepted  
- **日期：** 2026-11-15  
- **产品权威：** `docs/agent-role-id-law.md`

## 决策

本仓工程波次与出厂模板使用 ARIL 通用保留席 **O/B/R/M/H/D**。  
权威 ID 为单字母；绑定与平台不得写入 RoleID。

## 后果

`workflow/billets.json` 为席位注册表；旧 ABCDE 模板不得再作出厂默认。
