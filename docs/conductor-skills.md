# 指挥席 Skill 包（AI 工程）

**状态：** accepted  
**日期：** 2026-11-15  
**原则编号：P15**  
**总控：** [product-design-plan.md](product-design-plan.md) · 合规：[ai-engineering-conformance.md](ai-engineering-conformance.md)

## 1. 问题

任意智能体（不限指挥会话）都需要能 **斜杠调用** 与 **自动发现** 同一套能力：总结真实进度、下一步规划、派工、**总体目标（野心版）**。  
权威在项目 `.kstudio`，不得过拟合单仓业务路径；名称统一 `k-` 前缀，便于 `/k-status`、`/k-plan`、`/k-goal` 一类入口。

## 2. 原则 P15

**KStudio AI 工程 MUST 在 `.kstudio/skills/` 提供 `k-*` skill，并要求下游把它们同步到智能体可发现目录，使任意会话都能用 `/k-status`、`/k-plan`（等）加载；问进度/规划时 MUST 自动选用对应 skill。**

| MUST | MUST NOT |
| --- | --- |
| 目录名与 `name` 匹配 `^k-[a-z0-9-]+$` | 无 `k-` 前缀的指挥 skill |
| 权威正文 = `.kstudio/skills/<name>/SKILL.md` | 只把正文放在应用仓或 IDE 私货目录 |
| 斜杠名 = skill 名：`/k-init`、`/k-status`、`/k-progress`、`/k-plan`、`/k-go`、`/k-yolo`、`/k-task`、`/k-loop`、`/k-goal`、`/k-wiki`、`/k-clean`、`/k-review` | 斜杠名与 skill 名不一致；把 `k-progress` 误做成 `k-status` 别名 |
| 提供 `workflow/sync-k-skills.py`（或等价）同步到 Agent 可见树 | 依赖人工复制且无闸门 |
| 问真实进度 / 下一步规划 / 总体目标时自动加载对应 skill（描述可发现；勿默认 `disable-model-invocation: true`） | 把进度 % 写成 Pass；用 skill 授权写业务源码 |
| `/k-goal` 以 **S** 澄清**既有产品边界内**的总体目标；海龟汤 yes/no；**一题一原生表单**；不扩产品面 | 把聊天 JSON/`json-render` 当表单；对用户说「北辰」；**扩大产品边界**；同回复甩一整串题 |
| 文案只引用 `.kstudio/**` 与产品 docs | 硬编码下游业务路径 |

## 3. 布局与斜杠

```text
<repo>/.kstudio/skills/
  k-init/SKILL.md        # /k-init      从项目事实或空目录补建工程根
  k-status/SKILL.md      # /k-status    波次/席位/证据态势
  k-progress/SKILL.md    # /k-progress  整仓完成度%（GOALS×真实源码）
  k-plan/SKILL.md        # /k-plan      下一步规划
  k-go/SKILL.md          # /k-go        规划后同会话按序做完所有发给任务
  k-yolo/SKILL.md        # /k-yolo      总体目标无人值守；快赢；单切片硬阻换路；禁闲停
  k-task/SKILL.md    # /k-task  派工便签
  k-loop/SKILL.md        # /k-loop      当前任务持续执行；有限预算/持久检查点
  k-goal/SKILL.md        # /k-goal      总体目标（S · 海龟汤 · 野心）
  k-wiki/SKILL.md        # /k-wiki      DeepWiki 风格文档站（整理+HTML）
  k-clean/SKILL.md       # /k-clean     整理清理（M · dry-run→apply）
  k-review/SKILL.md      # /k-review    源码审查 + 可核验证据（P20）
  README.md

<repo>/.kstudio/workflow/
  init-kstudio.py        # /k-init 预览/只创建缺失文件
  loop-kstudio.py        # /k-loop 有限预算、进展/回放保护与状态恢复
  GOALS.md               # /k-goal 维护的总体目标与硬目标（跨波次）
  progress-scan.py       # /k-progress 输入扫描（不发明%）
  tty-fmt.py             # 进度条 / 工单字段（P10a TTY）
  wiki-site.py           # /k-wiki 静态站生成 → wiki/site/index.html
  clean-kstudio.py       # /k-clean 助手（默认 dry-run）
  review.py             # /k-review 快照、检查执行与回执核验
  review-checks.json     # 项目声明的 argv 检查及适用环境

# 同步目标（Cursor 示例；其它 Agent 对等目录）
<repo>/.cursor/skills/k-*/SKILL.md     # 与权威同步的全文或等价
<repo>/.cursor/commands/k-*.md         # 可选：显式 / 命令入口
```

出厂模板：[`share/kstudio-skills/`](../share/kstudio-skills/)  
**`k-progress` 是一等 skill**（整仓完成度%），**不是** `k-status` 别名。
## 4. 出厂清单

| Skill / 斜杠 | 触发 | 能力 |
| --- | --- | --- |
| **k-init** `/k-init` | 初始化项目 AI 工程、建立 `.kstudio`、空项目起步 | 读项目事实；预览→安全补缺；保留自定义目标/绑定/活动波次/历史；不冒充验收 |
| **k-status** `/k-status` | 波次态势、sitrep、席位、dispatch/hold | 跑 `sitrep.py`；波次%≠Pass |
| **k-progress** `/k-progress` | 完成度、百分比进度、整体进度、还差多少 | 对照 `GOALS.md` + **真实源码/测试** 估总体%与分项；总体%≠Pass；≠ sitrep |
| **k-plan** `/k-plan` | 全项目、下一轮、全角色规划 | P14 → sitrep → **P19 读短报写教训** → P18 全席评估 → 冲突检查 → 贴发给 X（军事简报） |
| **k-go** `/k-go` | 规划后自动做完、一口气干完、同会话执行整波 | 完整跑一次 `/k-plan` → 按 `发给` 顺序在**同一会话**做完；单任务持久循环仍用 `/k-loop`；禁递归、禁静默再规划扩 scope |
| **k-yolo** `/k-yolo` | 全自动、无人值守、不完成不要停、YOLO | 以 `GOALS.md` **总体目标**为靶；优先快赢；自主重规划；自由组合其它 `/k-*`；总体未达标不得闲停；单切片硬阻先换路；禁递归 `/k-yolo`；不可逆操作仍服从底层确认 |
| **k-task** `/k-task` | 当前任务、指定角色、局部派工 | 只选任务相关执行席并贴工单；机器、证据、冲突、代价齐全；不列无关席或其持守 |
| **k-loop** `/k-loop` | 明确要求执行或恢复某项任务的持久循环；讨论/创建技能不启动任务 | `/k-task` 限范围 → 实际实现 → `/k-review` → 累计有限预算/进展保护；不止于计划，不作全局排兵 |
| **k-goal** `/k-goal` | 总体目标、愿景、硬目标、定目标 | **S** 立场；海龟汤 yes/no · **一题一原生表单**；更新 `workflow/GOALS.md`；不扩产品边界 |
| **k-wiki** `/k-wiki` | DeepWiki、文档站、整理 wiki、可打开 HTML | 刷新 `.kstudio/wiki` → `wiki-site.py`（含 Kense OS 风格架构/流程/时序图、知识图谱与任务轨迹回放）→ 给出 `file://…/site/index.html`；wiki≠Pass |
| **k-clean** `/k-clean` | 清理错误代码、重复实现、死代码、临时补丁、垃圾文件 | **M** 组织 `/k-review` 取证；默认 dry-run；执行席按已审范围修根因；安全垃圾按精确清单删除；重验 |
| **k-review** `/k-review` | 审查改动、代码评审、AI 工程可信性审查 | 检查实际调用链与版本绑定证据；问题按影响排序；纠错优先沉淀为类型/API/检查/测试；不自动修复 |

`/k-task` 未指定角色时按当前任务自主选席；单席请求只输出该席。
仅有当前具体工作时才加直接协作者或验收席，不扩大为 P18 全局规划。
调用 helper 必须显式传所选席，如 `print-paste.sh B` 或 `print-paste.sh B R`；不得裸调用。
helper 的全量默认保留给全局工作流，不承担局部任务选席。

`/k-init` 的工具定位、全局 bootstrap、已有工程保护及空项目语义见 [项目初始化](project-initialization.md)。

`/k-loop` 的循环、进展证据、停止条件及宿主能力边界见 [任务工程循环](task-engineering-loop.md)。
它不改变 `/k-task` 仅选相关角色、`/k-plan` 全局评估的边界。

### 4.6 `/k-yolo` 硬规矩（摘要）

1. **靶心：** `.kstudio/workflow/GOALS.md` **总体目标**（用户点名的更窄 YOLO 范围除外）；近期硬目标是刀尖，**单独绿 ≠ 战役 Done**；不扩产品边界。  
2. **自主：** 可反复 `/k-status` `/k-progress` `/k-plan` `/k-task` `/k-go` `/k-loop` `/k-review` `/k-clean` `/k-wiki` 等；**优先快赢**可验收切片；队列空/陈旧且总体未达标时允许重规划。  
3. **不停：** 总体目标（或点名范围）未达标时，不得因客气、空队列、「等确认」、近期硬目标已绿、波次收工、「下一刀延后」、或**单切片**公证/推送/密钥硬阻而闲停；立即下一轮 sense→plan→act→verify。  
4. **硬阻先局部：** 缺密钥/付费/不可逆意图 → 停放该切片并换下一条能抬总体完成度的路径；**战役 Hard block** 仅当总体/点名范围下已无剩余可生产替代。  
5. **停止仅：** 有证据的**总体**完成（或点名范围）、用户取消、穷尽替代后的战役硬阻、或宿主无法继续（留检查点；不承诺关机后续跑）。  
6. **禁止：** 递归 `/k-yolo`；削弱检查；私开 branch/worktree；把 % / L3 / 近期末刀当 Pass。讨论/创建本技能 ≠ 开战。

### 4.5 `/k-go` 硬规矩（摘要）

1. **组合：** 先完整执行 `/k-plan`（含 sitrep、P19、P18、冲突检查），再执行本回合真实 `### 发给 X` 队列。  
2. **同会话：** 不得把队列停在「请用户粘贴到别的聊天」；按粘贴顺序在本会话（或本会话拉起的执行席子代理）做完。持守席不入队。  
3. **单任务循环：** 某一发给项需要持久实现/验证时，对该项调用 `/k-loop`（有限预算）；该项终态后再开下一项。  
4. **有限停：** 队空、用户取消、或缺用户新意图的硬阻塞即停；**禁止**递归 `/k-go`；**禁止**静默再跑 `/k-plan` 扩 scope。讨论/创建本技能 ≠ 授权开打产品战役。  
5. **权限：** 不新增推送、机器或私开分支权利；P17/P13 仍生效。规划阶段不写业务 `src/`。

### 4.3 `/k-wiki` 硬规矩（摘要）

1. **权威叙事：** `.kstudio/wiki`（Home / Tasks / Chronicle / Decisions）；不替代 lineage/evidence。  
2. **整理：** 对齐 HEAD / GOALS / ADR 索引；可修坏链；Chronicle 只追加。  
3. **站点：** 跑 `wiki-site.py` 生成本地静态站；**视觉 MUST 对齐 KRun 文档站**（复用 `styles.css` 与同一套 docs chrome），禁止另做一套皮肤。  
4. **图解 / 图谱 / 轨迹：** 构建时生成 Kense OS 纸面风格架构·业务流程·时序 SVG（`.kstudio/wiki/diagrams/`）；知识图谱为浅色 Obsidian 式力导向交互；按 `Tasks.md` + `.kstudio/evidence/<id>/` 生成任务轨迹分析与回放。图解/图谱/轨迹 **≠ Pass**。  
5. **保留视觉：** 沿用原白色 KRun 三栏框架、基础字体、颜色与间距；使用原组件优化菜单和内容层级，不另造主题或附带新增搜索界面。菜单按用途分组，标签简洁且不改正文完整 H1；保留真实 `D####`，移除无意义的全站页码。分组用原生折叠，当前页所在组展开；明确当前页及面包屑。  
6. **文档质量：** 每页一个 H1，H2/H3 页内目录层级清晰，标题锚点唯一且可跳转；不自动重复首段。来源与构建信息置于页脚；渲染和链接改写保留代码示例。保留跳到正文和可见焦点。  
7. **项目引用：** 技术结论链接到实际项目文件或产物，路径相对原 Markdown 解析；源码行号用经核对的 `#Lx` / `#Lx-Ly`。文本文件可进入带行号的本地阅读页；仅将被引用的项目原件及必要 HTML/CSS/图片/脚本资源随站点保存，使原件在站内以 `file://` 打开，并保留真实仓库相对路径标识。每页仅列实际引用，缺失或越界不得伪造；不跟随仓外符号链接、不复制整仓。不得虚构证据或 Pass，历史报告与证据索引不代表新验收。无需服务端或远程集成。  
8. **验收：** 检查 `file://` 首页与 `pages/` 的相对链接、锚点及源码/产物目标，包含真实 PNG 和带本地样式的 HTML 产物；生成器改动须有回归测试。以桌面、窄屏浏览器核验菜单、引用及键盘导航，并对照原 KRun 截图确认视觉风格保留。出厂复制完整 `wiki-assets/`（含 `wiki-graph.js` / `wiki-trajectory.js`）；菜单和内容所需的少量 wiki 补充样式，在复用 runtime 基础样式时也须复制。  
9. **收工登记：** 最终完成短报前，按 `.kstudio/wiki/Tasks.md` 格式记录任务与实际产物/验证。并行时由指定台账写入者汇总，避免多席同写；D/O 可据真实回执回填。任务证据分路径保存，保留旧验收；证据不足不列为完成。`/k-wiki` 刷新入口并随站打包引用，无需新任务引擎或数据仓。  
10. **交付：** 回复里必须给出可直接打开的 **绝对 `file://` HTML 地址**（`…/wiki/site/index.html`），说明已验与未验项。  
11. wiki / 站点 **≠ Pass**；不写业务 `src/`。


### 4.1 `/k-goal` 硬规矩（摘要）

1. **席位语义：** 本回合按 **S（参谋长）** 做目标分析与落盘；不改业务源码。  
2. **不扩产品边界：** 用户首述 = 产品面；可把「生产可用」等标准钉清楚，MUST NOT 另造相邻产品/平台/任意仓编排终局。对用户用语用「总体目标 / 硬目标」，**禁止**说「北辰」。  
3. **海龟汤：** 在用户产品面内持有更清楚的终局（汤底），用短序列 **是/否**（或 A/B）剥开硬约束 vs 自我效能。Prefer ≤7 题；汤清即停。  
4. **一题一原生表单（MUST）：** 禁止同回复甩一整串题；**禁止**把 JSON / `json-render` 围栏贴进聊天冒充表单。  
   - 每轮一道题：读主机 **`ask-form`** → 调用工具 **`ask_user_form`**（参数里才放 JSON Render；聊天里不贴）。或主机等价问卷工具（如 `AskQuestion`）。  
   - 用户提交后写入 `GOALS.md` Open turtle-soup，再出下一道。  
   - 主机无表单工具：本回合只问一句明文 yes/no，等下一条消息；仍禁止批量、禁止贴表单 JSON。  
5. **落盘：** `.kstudio/workflow/GOALS.md`（无则创建）；答够或用户说「按我说的直接写」后再锁总体目标；sitrep / 后续 `/k-plan` 应能读到。

### 4.2 `/k-clean` 硬规矩（摘要）

1. **职责：** M 组织取证、清单和复验；业务源码修复交 B/R/I。O 保持 `orchestrate_only`，不因清理而获得源码写权限。  
2. **范围：** 结合 `/k-review` 检查已证实错误、重复实现、无用代码、临时补丁及可确认垃圾。不能凭「AI 写的」、注释多、文件大或静态搜索无命中删代码；动态加载、反射、生成器与配置引用须核实。  
3. **先 dry-run：** 按风险列具体路径、原因、引用证据、预计变更和验证。源码问题须修根因并尽量沉淀为类型/API/检查/小负例；只写规则不算修复。证据不足的内容标为候选。  
4. **执行：** 用户已授权执行清理时，按其范围继续，不重复索要许可。工具垃圾删除使用 `clean-kstudio.py --apply --plan <已审清单.json>`；应用前重核内容、Git 状态和边界，不重扫扩大删除。源码由执行席按同一已审范围改动，helper 不自动推断死代码。  
5. **保护：** 不擅删历史证据、lineage/timeline、`GOALS.md`、密钥、第三方源码或用户未提交工作；不扩产品边界、不私开分支、不推送。  
6. **收尾：** 跑受影响行为检查和 `/k-review` 回执核验；涉及工程入口时再 sync + L3。按任务独立保留证据，明确成本及未验项。

### 4.4 `/k-review` 硬规矩（摘要）

1. 默认评审本地未提交改动；用户指定提交/分支/仓库范围时按指定范围，说明本地回执覆盖什么。  
2. 先读实际源码、调用者与近期失败，再运行适用检查并核验版本、配置、平台、完整退出码和日志。  
3. 输出真实问题、位置、触发条件、用户影响和证据；指出适合沉淀的最小可执行约束。  
4. `checks_passed`、L3、语义审查和产品验收分别报告；77/SKIP/缺环境/陈旧证据不通过。  
5. 评审不自动修复；`/k-clean` 消费其证据执行已授权清理。完整产品契约见 [P20](ai-engineering-review.md)。

应用 skill **kstudio**（控制台）保留，**不**冒充本包。

## 5. 自动加载与同步（下游 MUST）

项目同步保留现有默认行为。本机全局入口只分发可追溯的出厂技能，用于各 coding agent 发现及空项目 bootstrap；项目已有 `.kstudio/skills` 时以项目正文为准。全局安装与原生 picker 刷新分别报告，不因入口缺失而自动初始化无关项目。

全局激活使用 `activate-k-skills.py`：默认只清点已安装适配目标，`--apply` 创建入口，`--check` 只读核验；细节见 [项目初始化](project-initialization.md#发现与权威)。原生调用形式按宿主，不假定所有 coding agent 都支持同一个 slash picker。

1. **权威 → 可见（立即生效）：** `python3 .kstudio/workflow/sync-k-skills.py`  
   - 将 `.kstudio/skills/k-*` 同步到 `.cursor/skills/k-*`（全文）  
   - 生成 `.cursor/commands/k-*.md`（body 指向执行该 skill）  
   - 同步 `share/kstudio-agent-rules/*.mdc` → `.cursor/rules/`（alwaysApply）  
   - 写 `.kstudio/workflow/SYNC-SKILLS.stamp`  
2. **AGENTS.md / 项目 always-apply 规则** MUST 写明：  
   - 用户输入 `/k-init`|`/k-status`|`/k-progress`|`/k-plan`|`/k-go`|`/k-yolo`|`/k-task`|`/k-loop`|`/k-goal`|`/k-wiki`|`/k-clean`|`/k-review` → 立即 Read 并执行对应 `.kstudio/skills/.../SKILL.md`；空项目由全局 bootstrap 定位出厂技能  
   - 自然语言：初始化项目 AI 工程/建立 `.kstudio` → `k-init`；完成度·百分比 → `k-progress`；波次态势·sitrep → `k-status`；DeepWiki·文档站·整理 wiki → `k-wiki`；规划后自动做完/一口气干完 → `k-go`；全自动/无人值守/不完成不要停/YOLO → `k-yolo`；全项目/下一轮规划（只要计划） → `k-plan`；当前任务/指定角色派工 → `k-task`；明确要求持续执行当前任务 → `k-loop`；愿景 → `k-goal`；清理错误代码/垃圾 → `k-clean`；代码评审/验证可信性 → `k-review`  
   - 会话开始 SHOULD 跑一次 sync（或 verify 已证明同步）  
3. **L3 verify** MUST 检查：`k-init`、`k-status`、`k-progress`、`k-plan`、`k-go`、`k-yolo`、`k-task`、`k-loop`、`k-goal`、`k-wiki`、`k-clean`、`k-review` 存在；sync 后 `.cursor/skills` 与权威一致（或命令可生成）。  
4. Skill frontmatter：**不要**设 `disable-model-invocation: true`（以便描述触发自动选用）；斜杠仍可用 `/k-status` / `/k-progress` / `/k-wiki` 显式调用。

## 6. 稳定核脚本

| 路径 | 作用 |
| --- | --- |
| `workflow/init-kstudio.py` | `/k-init` 项目事实预览与只补缺初始化；缺出厂包时显式 `--factory` |
| `workflow/loop-kstudio.py` | `/k-loop` 有限循环检查点/证据保护；控制点判定，不是后台调度器 |
| `workflow/activate-k-skills.py` | 可选的本机原生发现适配；显式激活，默认不修改全局目录 |
| `workflow/sitrep.py` | 只读态势（项目无关）；可读 `GOALS.md` 摘要 |
| `workflow/progress-scan.py` | `/k-progress` 输入（GOALS + progress_refs；不发明%） |
| `workflow/wiki-site.py` | `/k-wiki` 静态站 → `wiki/site/index.html` + `file://` |
| `workflow/sync-k-skills.py` | 权威 skill → Agent 可见 + commands |
| `workflow/print-paste.sh` | 普通人话派工/短报 |
| `workflow/tty-fmt.py` | 进度条 / 工单字段 |
| `workflow/verify-ai-eng.py` | L3 含 P15 / sync 检查 |
| `workflow/clean-kstudio.py` | `/k-clean` 清理助手（默认 dry-run） |
| `workflow/review.py` | `/k-review` 本地快照、检查执行与回执核验 |
| `workflow/review-checks.json` | 项目检查声明；不把下游路径带入 KStudio 核心 |

可选：`MANIFEST.ai_engineering.progress_refs` 列出进度说明文（相对仓库根）。

## 7. 修订

| 日期 | 说明 |
| --- | --- |
| 2026-11-15 | 首版；后改 `.kstudio/skills` + `k-*` |
| 2026-11-15 | **自动加载：** `/k-status` `/k-plan`；`sync-k-skills`；曾误将 `k-progress` 并入 `k-status` |
| 2026-11-15 | **`/k-progress` 恢复一等：** 整仓完成度%（GOALS×真实源码）；≠ sitrep；+ `progress-scan.py` |
| 2026-11-15 | **`/k-wiki`：** wiki 整理 + 本地 HTML 站（**对齐 KRun docs 风格**）+ `file://` |
| 2026-11-15 | **`/k-wiki` 视觉：** 复用 `runtime/docs/assets/styles.css`；禁自造主题 |
| 2026-11-15 | **`/k-wiki` 文档质量：** 保留白色 KRun 品牌与三栏；优化菜单分组、标签和内容层级，补链接、锚点、首段去重及浏览器验收 |
| 2026-11-15 | **`/k-wiki` 项目引用：** 真实源码行号、本地阅读页与产物原文件链接；不把引用当新验收 |
| 2026-11-15 | **`/k-goal`：** S · 海龟汤 · 总体目标 → `workflow/GOALS.md` |
| 2026-11-15 | **`/k-goal` 海龟汤 UX：** 一题一原生表单（工具调用；禁聊天贴 JSON；禁扩产品边界；禁对用户说「北辰」） |
| 2026-11-15 | **`/k-clean`：** M · 清理过时 AI 工程/项目 junk → dry-run→apply |
| 2026-11-15 | **`/k-dispatch` 改名 `/k-task`：** 不保留旧 skill / 别名 |
| 2026-11-16 | **`/k-go`：** 一次 `/k-plan` 后同会话按序完成所有 `发给`；禁递归、禁静默扩 scope |
| 2026-11-16 | **`/k-yolo`：** GOALS 驱动无人值守；优先快赢；组合其它 `/k-*`；未完成不得闲停 |
| 2026-11-16 | **`/k-yolo` 停机收紧：** 总体目标为 Done 靶；近期硬目标/单切片硬阻 ≠ 战役停；硬阻先局部换路 |
| 2026-11-16 | **`/k-wiki` 图解扩展：** Kense OS 架构/流程/时序 SVG + 知识图谱与任务轨迹回放 |
