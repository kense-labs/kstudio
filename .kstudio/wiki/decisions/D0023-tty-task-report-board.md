# D0023 — 派工/短报可读工单面

- **状态：** accepted（2026-11-15 修订：去线框；续订压缩短报）
- **日期：** 2026-11-15
- **产品权威：** `docs/agent-report-copy-format.md` §0.1

## 决策

派工/短报用**普通人话工单**：

- 派工：`机器` / `做` / `不要`（无「不要」则省略）  
- 短报：首行 `**席位** · 机器 · **结果** · 代价`；其余有值才写；重点加粗  
- 进度：`tty-fmt.py bar` · 短报样例：`tty-fmt.py report`

**不要**线框、`diff` 伪着色、或「刀 / 禁」口癖。`tty-fmt.py` 与 `print-paste.sh` 输出即权威样例。

**续订：** 军事简报口吻、代价 `$… USD tokens`、规划前读短报 → **[D0024](D0024-military-brief-usd-lessons.md)**；字段压缩 → **[D0021](D0021-short-report-must-state-what-done.md)**。
