---
name: k-task
description: >-
  Prints and pastes conductor 发给 X task/dispatch blocks with machine lines and
  conflict check. Use when the user runs /k-task, or asks to dispatch, paste 发给,
  open executor seats, or assign tasks. Does not write business source; never 发给 O.
---

# k-task

Slash: **`/k-task`**  
（旧名 `/k-dispatch` 已删除，勿再使用。）

军事口吻：短、实、突出重点。不要线框、不要抽象。

## Steps (MUST)

1. If context is cold: `python3 .kstudio/workflow/sitrep.py`  
2. If planning-adjacent（用户要新任务而非只重打某席）：先扫近期短报写一句 **教训**（P19），再派。  
3. Run:

```bash
.kstudio/workflow/print-paste.sh
```

4. Paste short plain `### 发给 X`（机器 / 做 / 不要）。可用 `tty-fmt.py task`。提醒收工短报首行：`**席位** · 机器 · **结果** · 约 $… USD tokens`（无值省略；`tty-fmt.py report`）。  
5. Conflict check. No 发给 O. No business source.  
6. No private git branch/worktree (P17).
