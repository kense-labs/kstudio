# LINEAGE — 时序与关联

时序：`planned → prompted → bound → coding → evidenced → documented → merged`

| 席 | 职责 | 写策略 |
| --- | --- | --- |
| O | 指挥 | `orchestrate_only` · 输出见 `docs/conductor-output-profile.md` |
| B | 主攻实现 | `code_ok`；`escalates_to` I |
| R | 侧翼实现 | `code_ok`；`escalates_to` I |
| M | 会合验收 | 胶水；`depends_on` B,R |
| I | 研究员 | 疑难杂症；旧 H |
| S | 参谋长 | 复盘总结；`docs_ok` |
| D | 史政文档 | docs only |

O 不得进入 coding 写 `src/`。  
呼号层只写 `lineage.roles[].binding`。  
席位注册表：`billets.json`。  
法则：`docs/agent-role-id-law.md` · 合规：`docs/ai-engineering-conformance.md`。  
升席：`docs/conductor-elevation.md`（P10e）· 机器：`docs/environment-prompt.md`（P12）· 避冲突：`docs/assignment-conflict-avoidance.md`（P13）。
