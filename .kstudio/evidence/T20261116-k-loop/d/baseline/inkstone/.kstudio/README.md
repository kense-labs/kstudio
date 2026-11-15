# `.kstudio` — 本仓 AI 工程根（合规 L3）

每个项目一份。**本目录是编排权威存储**；`krun/docs/` 只留产品文档与 stub。  
产品规范权威在姊妹仓 `kense/kstudio/docs/`（本仓只外链 + 本地 ADR）。

完整说明：[ENGINEERING.md](ENGINEERING.md) · [MANIFEST.json](MANIFEST.json) · [wiki/](wiki/)

## 目录

| 路径 | 用途 |
| --- | --- |
| [`workflow/`](workflow/) | 并行波次：`HEAD` / `billets.json` / `waves` / lineage / verify / sitrep |
| [`skills/`](skills/) | 指挥 skill（P15）：`k-init` · `k-status` · `k-progress` · `k-plan` · `k-task` · `k-goal` · `k-wiki` · `k-review` · `k-clean` |
| [`config.kcl`](config.kcl) / [`config.kcl.example`](config.kcl.example) | 机队/模型/席位偏好（P16 · Kense KCL） |
| [`workflows/`](workflows/) | 产品多工作流 prefs |
| [`lanes/`](lanes/) | 旁路车道 |
| [`wiki/`](wiki/) | Chronicle + ADR（含 D0017 升席、D0018 机器提示） |
| [`evidence/`](evidence/) | 证据索引 |
| [`extensions/`](extensions/) | 扩展带 |
| [`contexts/`](contexts/) | BC 投影 |
| [`migration/`](migration/) | 落地回执 |
| [`local/`](local/) | 本机覆盖（不入库） |

## 立刻可用

```bash
python3 .kstudio/workflow/sync-k-skills.py    # → /k-init /k-status /k-progress /k-plan /k-task /k-goal /k-wiki /k-review /k-clean
python3 .kstudio/workflow/load-config.py      # 解析 config.kcl（P16）
python3 .kstudio/workflow/sitrep.py
.kstudio/workflow/print-paste.sh B            # 当前任务示例：只打印所选 B 席
python3 .kstudio/workflow/verify-ai-eng.py --level L3
python3 .kstudio/workflow/review.py          # 采集当前改动，检查状态为 not_run
python3 .kstudio/workflow/review.py --run    # 执行 review-checks.json 中的本仓检查
```

时序：[workflow/LINEAGE.md](workflow/LINEAGE.md)  
合规 / P15–P16：`kense/kstudio/docs/ai-engineering-conformance.md` · `conductor-skills.md` · `project-config-kcl.md` · `agent-report-copy-format.md`（短报作战回传）  
升席：`kense/kstudio/docs/conductor-elevation.md`（P10e）  
机器：`kense/kstudio/docs/environment-prompt.md`（P12）；偏好机队见 `config.kcl`

评审：[`skills/k-review/SKILL.md`](skills/k-review/SKILL.md)；本仓检查配置为 [`workflow/review-checks.json`](workflow/review-checks.json)。
产品规范见 [KStudio P20](../../kense/kstudio/docs/ai-engineering-review.md)，本仓不分叉其语义。
回执绑定当前源码与平台；`checks_passed` 仅表示声明检查通过，仍需代码审查和适用环境的产品验收。

## 分工

| 位置 | 内容 |
| --- | --- |
| `<repo>/.kstudio/` | 跟仓：波次、席位、绑定、证据索引 |
| `~/.kstudio/` | 可选全局默认模板 |
| `kense/kstudio/docs/` | 产品规划 / ARIL / 升席 / 机器提示 / 输出规范 / 合规清单 |

智能体 × 模型 × 环境只写在 lineage **binding**，不写进提示词默认值。  
派工用能力类提示机器（P12），不把具体主机名写进席位模板默认。

派工范围：`/k-task` 只选择当前任务相关席；全项目/下一轮角色评估用 `/k-plan`。产品定义见 `kense/kstudio/docs/conductor-skills.md`。

初始化：[`k-init`](skills/k-init/SKILL.md) 只补缺，保留本仓目标、绑定和活动波次；产品契约见 [KStudio 初始化](../../kense/kstudio/docs/project-initialization.md)。
