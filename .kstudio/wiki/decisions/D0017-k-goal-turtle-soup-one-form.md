# D0017 — `/k-goal` 海龟汤一题一原生表单

- **状态：** accepted
- **日期：** 2026-11-15
- **产品权威：** `kense/kstudio/docs/conductor-skills.md` §4.1

## 上下文

海龟汤若在同一回复批量抛题，用户认知负担高。把 JSON / `json-render` 贴进聊天也不构成可提交的用户表单，且会扩大误解。另：`/k-goal` 若借「野心」另造产品面，则偏离用户产品边界。

## 决策

1. `/k-goal` 海龟汤 MUST **一题一原生表单**（工具 `ask_user_form` / `AskQuestion` 等；**工具调用**，非聊天贴 JSON）。  
2. 主机无表单工具：每回合最多一句明文 yes/no；MUST NOT 贴表单 JSON / `json-render` 围栏。  
3. MUST NOT 在同一回复甩 ≥2 道海龟汤探测题。  
4. MUST NOT 扩大产品边界；对用户禁说「北辰」；用「总体目标 / 硬目标」。  
5. 答够或用户说「按我说的直接写」后再锁 `workflow/GOALS.md` 总体目标。  
6. 出厂模板 `share/kstudio-skills/k-goal` 与 AI 工程同步此规矩。

## 后果

- 近端「尽快可交付」写 Near-term；总体目标仍落在用户给出的产品面内，只把标准钉清楚。

## 否决

- 同回复列出 5–7 道是/否题让用户一次答完。  
- 聊天里生成 JSON 冒充表单。  
- 借目标分析另开新产品/平台终局。
