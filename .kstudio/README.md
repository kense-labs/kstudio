# `.kstudio` — KStudio 本仓 AI 工程根（L3）

本仓既是 **产品** 也是按自身规范运行的 **示范项目**。

| 路径 | 用途 |
| --- | --- |
| `MANIFEST.json` | 布局 + `ai_engineering` + `conductor` |
| `skills/` | 工程 skill（P15）：`k-init` · `k-status` · `k-progress` · `k-plan` · `k-go` · `k-yolo` · `k-task` · `k-loop` · `k-goal` · `k-wiki` · `k-clean` · `k-review` |
| `workflow/GOALS.md` | 总体目标（`/k-goal` · S · 海龟汤） |
| `config.kcl` / `config.kcl.example` | 机队/模型/席位偏好（P16 · Kense KCL） |
| `workflow/` | HEAD / billets / waves / lineage / print-paste / sitrep / sync / load-config / verify |
| `workflows/` | 产品多工作流 prefs |
| `wiki/` | Chronicle + ADR |
| `evidence/` | 证据索引 |
| `extensions/` | 扩展带 |
| `contexts/` | BC 投影 |
| `migration/` | 落地回执 |
| `local/` | 本机覆盖（不入库） |

**硬约束：** P10…P20（升席/接替/机器/避冲突/第一性原理/Skill/`config.kcl`/分支纪律/全席利用率）；短报=作战回传（禁自拟下一步）。

```bash
python3 .kstudio/workflow/sync-k-skills.py   # → /k-init /k-status /k-progress /k-plan /k-go /k-yolo /k-task /k-loop /k-goal /k-wiki /k-clean /k-review
python3 .kstudio/workflow/load-config.py
python3 .kstudio/workflow/sitrep.py
.kstudio/workflow/print-paste.sh B           # 当前任务示例：只打印所选 B 席
python3 .kstudio/workflow/verify-ai-eng.py --level L3
```

产品规划：`docs/product-design-plan.md`  
派工范围：`/k-task` 只选当前任务相关席；`/k-plan` 评估全项目/下一轮角色。  
P15：`docs/conductor-skills.md` · P16：`docs/project-config-kcl.md`  
合规：`docs/ai-engineering-conformance.md`  
评审与清理：`docs/ai-engineering-review.md`（P20）；`review.py --run` 执行项目声明检查，检查通过≠产品验收；`/k-clean` 默认先给已取证清单。  
出厂：`share/kstudio-skills/` · `share/kstudio-config/` · `share/kstudio-workflow-tools/`

初始化：`/k-init` 从当前项目事实或指定空目录补建工程根，已有文件保留；见 `docs/project-initialization.md`。

持续执行：`/k-loop` 在当前任务范围内执行/验证/纠错，用有限预算和持久检查点防空转；产品契约见 [任务工程循环](../docs/task-engineering-loop.md)。
