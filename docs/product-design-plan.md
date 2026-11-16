# KStudio 产品设计规划（总控）

日期：2026-11-15。  
**权威仓：** `kense/kstudio`（本文件只在本仓维护；下游仓仅外链）。  
**%≠Pass。无口令不 commit/push。**

本页是 **产品设计规划入口**：愿景 → 原则 → DDD → `.kstudio` → 席位与汇报 → 交付路线。  
实现提示词不替代本规划；改原则先改本页与配套专文。

---

## 0. 文档地图

| 文档 | 角色 |
| --- | --- |
| **本页** | 产品设计总控与路线 |
| [ddd-product-design.md](ddd-product-design.md) | DDD：统一语言、限界上下文、聚合、事件、防腐 |
| [agent-role-id-law.md](agent-role-id-law.md) | **ARIL：** RoleID 命名法则（军事 C2 · 1 字母席位码） |
| [role-id-convention.md](role-id-convention.md) | ARIL 作战速查 |
| [conductor-output-profile.md](conductor-output-profile.md) | **指挥席：** stc-answer × 终端友好简报 |
| [conductor-elevation.md](conductor-elevation.md) | **P10e：向谁要规划，谁升为指挥** · **P10f：指挥接替** |
| [conductor-first-principles.md](conductor-first-principles.md) | **P14 + P19：** 第一性原理；真相=lineage+证据；规划前读短报吸取教训 |
| [conductor-skills.md](conductor-skills.md) | **P15：** 十二技能 `/k-*`（含 `/k-go` `/k-yolo`）+ sync + 本机激活 |
| [project-initialization.md](project-initialization.md) | **`/k-init`：** 从项目事实或空目录补建工程根；保留既有状态 |
| [task-engineering-loop.md](task-engineering-loop.md) | **`/k-loop`：** 当前任务的有限、持久执行与验证循环 |
| [conductor-skills.md](conductor-skills.md) §4.5 | **`/k-go`：** 一次 `/k-plan` 后同会话按序完成所有 `发给` |
| [conductor-skills.md](conductor-skills.md) §4.6 | **`/k-yolo`：** 总体目标驱动无人值守；优先快赢；单切片硬阻换路；组合其它 `/k-*` 直到总体完成 |
| [project-config-kcl.md](project-config-kcl.md) | **P16：** `.kstudio/config.kcl` 机队/模型/偏好 |
| [git-branch-discipline.md](git-branch-discipline.md) | **P17：** 禁私自 git branch / worktree |
| [full-seat-utilization.md](full-seat-utilization.md) | **P18：** 规划尽量全席有活 |
| [agent-report-copy-format.md](agent-report-copy-format.md) | **全席汇报：** 发给 / 压缩短报（席位·机器·结果·代价首行聚合；无值省略；重点加粗）/ 交给；禁自拟下一步 |
| [token-cost-after-action.md](token-cost-after-action.md) | **P11：Token = 士兵生命；代价写约 `$… USD tokens`** |
| [environment-prompt.md](environment-prompt.md) | **P12：需机器环境执行时必须提示用户** |
| [assignment-conflict-avoidance.md](assignment-conflict-avoidance.md) | **P13：指挥派工尽量避冲突** |
| [ai-engineering-conformance.md](ai-engineering-conformance.md) | **AI 工程合规** L0–L3（本仓 + 下游同一套） |
| [ai-engineering-review.md](ai-engineering-review.md) | **P20：** 验证优先、可执行纠错；`/k-review` 与证据绑定 |
| [workflow-activity-bar-work-plan.md](workflow-activity-bar-work-plan.md) | 「工作流」ActivityBar 功能与 W0–W4 |
| [implementation-prompt-workflow-activity.md](implementation-prompt-workflow-activity.md) | 实现总提示词（→ W1/W2/W3） |
| [../contracts/kstudio-project-layout.v1.json](../contracts/kstudio-project-layout.v1.json) | `<repo>/.kstudio` 布局 / MANIFEST 合同 |
| [../contracts/kstudio-extension-pack.v1.json](../contracts/kstudio-extension-pack.v1.json) | 扩展包贡献点合同 |
| [../share/workflow-templates/](../share/workflow-templates/) | 出厂无绑定模板（ARIL 席位） |
| [../share/kstudio-skills/](../share/kstudio-skills/) | 出厂 `k-*` skill（P15） |
| [../share/kstudio-config/](../share/kstudio-config/) | 出厂 `config.kcl.example`（P16） |
| [../share/kstudio-workflow-tools/](../share/kstudio-workflow-tools/) | 出厂 sitrep / sync / load-config / verify / clean / print-paste / **tty-fmt** |
| [../share/kstudio-agent-rules/](../share/kstudio-agent-rules/) | 出厂 always-apply（`k-skills` · P17） |

`AGENTS.md` 首段链到本页。下游工程实践（如 inkstone `.kstudio/`）**不是**产品类型来源。

### 本仓与姊妹仓的 AI 工程自举

| 仓 | 合规 | 现行 HEAD | 指挥席 |
| --- | --- | --- | --- |
| **本仓 kstudio** | **L3**（P15–P20） | `wave1-workflow-activity` | O · P10…P20 · ARIL O/B/R/M/I/S/D |
| **inkstone**（实践参考） | **L3**（P15–P20） | 以该仓 `.kstudio/workflow/HEAD` 为准 | 同上（本地 ADR 外链本仓专文） |
| **aster**（实践参考） | **L3**（P15–P20） | 以该仓 `.kstudio/workflow/HEAD` 为准 | 同上（本地 ADR 外链本仓专文） |

三仓均（**项目内立即生效 = sync**；**本机各智能体 = activate**）：

```bash
python3 .kstudio/workflow/sync-k-skills.py  # → 十二技能含 /k-go /k-yolo
python3 .kstudio/workflow/sitrep.py
python3 .kstudio/workflow/load-config.py [--machine <id>|--role X]
.kstudio/workflow/print-paste.sh            # 普通人话派工/短报 + 短机器 id
.kstudio/workflow/tty-fmt.py                # 进度条 / 工单字段
python3 .kstudio/workflow/clean-kstudio.py  # /k-clean dry-run
python3 .kstudio/workflow/verify-ai-eng.py --level L3
# 本机四类 Agent 全局入口（出厂 share；不覆盖自定义）：
python3 .kstudio/workflow/activate-k-skills.py --factory <kstudio>/share --apply
python3 .kstudio/workflow/activate-k-skills.py --factory <kstudio>/share --check
# /k-plan 须含席位利用率（P18）；/k-go 一波做完
# /k-yolo：总体目标未达标不得闲停；近期硬目标绿 / 单切片硬阻 ≠ 战役停（§4.6）
```

原则速查：P10e/P10f · P11（`$ USD tokens`）· P12 · P13 · P14 · **P15** [conductor-skills.md](conductor-skills.md)（十二技能：含 `/k-go` `/k-yolo` 停机纪律 `/k-goal` `/k-clean`）· **P16** [project-config-kcl.md](project-config-kcl.md)（`connect`/`use`）· **P17** [git-branch-discipline.md](git-branch-discipline.md) · **P18** [full-seat-utilization.md](full-seat-utilization.md) · **P19** 规划前读短报 · **P20** 验证优先。  
合规细则：[ai-engineering-conformance.md](ai-engineering-conformance.md)。

---

## 1. 愿景与问题

**愿景：** KStudio 成为用户舰队上的 **人机共操编排台**：机器、智能体、工作区、会话、工作流、证据同一套模型；MCP≡CLI≡UI。

**要解决的产品问题：**

1. 能力堆在 ActivityBar，缺少限界 → 文案把「角色」写成某机/某 CLI。  
2. 跟仓编排状态散落 → 需要稳定的 `<repo>/.kstudio`。  
3. 下游定制（模板/wiki/门禁）不能挤占内核路径 → 需要扩展带。  
4. 多角色工程需要 **多工作流实例** + 晚绑定 + 证据门禁，而不是单例看板。  
5. 用户要把指挥结论和各席收工结果 **粘到其它智能体** → 需要人话、整块可复制的便签，而不是机器协议。  
6. Token 昂贵 → 每次任务必须 **复盘代价**，否则只会越打越费。

---

## 2. 设计原则（硬）

| # | 原则 | 落地 |
| --- | --- | --- |
| P1 | **角色 ≠ 机器 ≠ 智能体** | RoleSlot 只表达 duty；Binding 运行时填写 |
| P1a | **RoleID = 编制席位码（ARIL）** | 恰好 1 大写字母；军事 C2：席位≠呼号≠平台；通用保留席 O/B/R/M/I/S/D（H→I 别名） |
| P2 | **晚绑定** | 模板无 `agent_id`/`environment_ref`；禁止静默 fallback |
| P3 | **多实例** | 可同时存在多条 WorkflowInstance |
| P4 | **默认可自定义** | 新建 ← `default_template_id`；用户可改默认 |
| P5 | **跟仓真相** | 项目编排状态优先 `<repo>/.kstudio`；`~/.kstudio` 仅全局偏好 |
| P6 | **稳定核 / 扩展带** | 核路径语义不改；新能力进 `extensions/<id>` |
| P7 | **防腐** | 下游项目专名/accept/% 不进 KStudio 核心类型 |
| P8 | **同形表面** | 新 API：CLI≡MCP≡（最终）UI |
| P9 | **证据门禁** | 无证据不写 Pass；77/SKIP≠Pass |
| P10 | **主智能体永不写代码** | Conductor 只编排；实现交给 Implementer 会话 |
| P10a | **指挥席输出 = stc-answer × 军事简报** | BLUF；事实优先；终端友好普通人话；不要线框/`diff`/抽象口号；工具 `tty-fmt.py` |
| P10b | **汇报与派工是短工单** | 「发给 X / 短报 / 交给 X」宜短；字段用「做 / 不要」。短报首行 MUST：`**席位** · 机器 · **结果** · 约 `$…` USD tokens`；其余有值才写；无值整行省略；重点加粗；禁空「…：无」；禁自拟下一步；一席一块 |
| P10c | **当面交付可复制块** | 规划/指挥/收工的**同一条回复里**必须直接贴出便签；禁止只写「见 ROUND」「去跑 print-paste」让用户自己拼。见 [agent-report-copy-format.md](agent-report-copy-format.md) §2 |
| P10d | **不给当前会话自己派工** | 用户已在跟指挥对话时，**不要**再贴「发给指挥/O」。只贴需要用户新开的执行席（B/R/M/I/S/D…）。见同文 §2.1 |
| P10e | **要规划者即指挥** | 用户向**谁**请求任务规划/编排/下一轮派工，**该会话自动升为指挥席**（Conductor），不必另开「发给 O」。见 [conductor-elevation.md](conductor-elevation.md) |
| P10f | **指挥可接替** | 会话崩溃或换人后续干时，新会话升席并重读 lineage/证据；续开放派工，禁止重开已完成切片。见同文 §接替 |
| P11 | **Token = 士兵生命；代价用美金** | 短报**首行**必含 **约 `$…` USD tokens**（与席位·机器·结果聚合）；浪费/省法有值才写；禁「浪费：无」；指挥简报含代价节。见 [token-cost-after-action.md](token-cost-after-action.md) |
| P12 | **需机器环境则提示用户** | 任务依赖主机能力时，结论与「发给 X」必须写清机器类；先选机器再开会话。见 [environment-prompt.md](environment-prompt.md) |
| P13 | **派工尽量避冲突** | 指挥分配须检查写域/分支/机器/时间窗；能拆则拆，不能则串行；结论写冲突检查。见 [assignment-conflict-avoidance.md](assignment-conflict-avoidance.md) |
| P14 | **第一性原理规划** | 先钉硬目标与最小因果链，再派工；真相优先级 lineage+证据 > 短报教训 > STATUS > 聊天。见 [conductor-first-principles.md](conductor-first-principles.md) |
| P19 | **规划前读短报吸取教训** | `/k-plan` / 新令前 MUST 检查近期短报（代价/浪费/省法/限制）；结论写「教训：…」；同一浪费二次出现必须改派法。见同文 |
| P15 | **指挥席 Skill 包（`k-*` + 斜杠）** | `.kstudio/skills/k-*` 十二技能（含 `/k-go` 同会话做完、`/k-yolo` **总体目标**无人值守：近期硬目标/单切片硬阻 ≠ 战役停，硬阻先换路）；`sync-k-skills` → 项目 Agent 树；`activate-k-skills` → 本机各智能体；任意会话自动加载。见 [conductor-skills.md](conductor-skills.md) §4.6 |
| P16 | **项目 `config.kcl`** | `.kstudio/config.kcl`（Kense KCL）配置机队/模型/席位偏好；密钥用 `env()`；晚绑定不静默。见 [project-config-kcl.md](project-config-kcl.md) |
| P17 | **禁私自 git 分支 / worktree** | O 与全体执行席 MUST NOT 私开 branch/worktree；只用用户/指挥指定或 lineage 已绑分支。见 [git-branch-discipline.md](git-branch-discipline.md) |
| P18 | **规划尽量全席有活** | `/k-plan` 时尽量让 B/R/M/I/S/D 都有真贡献或写明持守；禁假活与冲突填席。见 [full-seat-utilization.md](full-seat-utilization.md) |
| P20 | **验证优先与可执行纠错** | 先提高内循环质量再扩并行；纠错优先沉淀为 API/类型/检查/测试；`/k-review` 核证据，`/k-clean` 修根因，`/k-loop` 在有限预算和持久检查点内持续执行；L3、检查通过、产品验收分别报告。见 [ai-engineering-review.md](ai-engineering-review.md) |

### 2.1 通用保留席（口诀）

| 席 | 职称 | 一句话 |
| --- | --- | --- |
| **O** | 指挥 | 只编排；永不写业务/产品源码 |
| **B** | 主攻 | 主实现 |
| **R** | 侧翼 | 并行/异地实现 |
| **M** | 会合 | 吃齐 sha → 合并验收 |
| **I** | 研究员 | 疑难杂症（旧 H） |
| **S** | 参谋长 | 复盘总结 |
| **D** | 史政 | 只改文档与入口 |

口诀：**O 指挥 · B 主攻 · R 侧翼 · M 会合 · I 研究 · S 参谋 · D 史政。**  
权威法则：[agent-role-id-law.md](agent-role-id-law.md)。

### 2.2 指挥席（P10…P10f + P11 + P12 + P13 + P14 + P19）

**P10e：** 用户向谁请求任务规划/编排/派工，**该会话自动升为指挥**。不必另开「发给 O」。细则见 [conductor-elevation.md](conductor-elevation.md)。  
**P10f：** 指挥会话崩溃或换会话后，接替者升席并续派；聊天丢失不取消 lineage。见同文 §接替。  
**P12：** 任务需机器环境时，**必须提示用户**选哪类/哪台机再开执行会话。细则见 [environment-prompt.md](environment-prompt.md)。  
**P13：** 派工前做冲突检查；尽量避免写域/分支/机器互踩。细则见 [assignment-conflict-avoidance.md](assignment-conflict-avoidance.md)。  
**P14 / P19：** 规划前先做第一性原理分析；以 lineage+证据为真相；**必须先读近期短报并写教训**。细则见 [conductor-first-principles.md](conductor-first-principles.md)。  
**P15：** `.kstudio/skills/k-*` 十二技能（`/k-init`…`/k-go` `/k-yolo`…）；`/k-yolo` 以总体目标为 Done 靶，单切片硬阻先换路（§4.6）；项目 `sync` + 本机 `activate`；任意智能体自动加载。细则见 [conductor-skills.md](conductor-skills.md)。  
**P16：** 用户用 `config.kcl` 声明机队与模型偏好；细则见 [project-config-kcl.md](project-config-kcl.md)。  
**P17：** 全体席位禁止私自开 git 分支 / worktree；细则见 [git-branch-discipline.md](git-branch-discipline.md)。  
**P18：** `/k-plan` 全项目/下一轮规划评估全席；`/k-task` 只规划当前任务相关席，不为无关席派工或写持守。细则见 [full-seat-utilization.md](full-seat-utilization.md)。

| 可以 | 禁止 |
| --- | --- |
| 读状态与证据；更新 `.kstudio` 编排元数据 | 编辑 `src/`、业务/产品源码 |
| 建/改工作流实例、绑定、启动执行席 | 在自己会话里直接改码并当交付 |
| 写提示词、退回缺陷、升级 **I**（研究员） | 「顺手修一下」冒充实现席 |
| 合并门禁结论（不替代 M 的固定组合职责） | 无证据写 Pass |
| 人话简报 + **当面**贴出「发给 X」便签 | 协议头、键值堆、默认 HTML 派工 |
| 汇总各席约 `$… USD tokens`，改打法省钱 | 只报战果、不报消耗 |
| 规划前读短报写「教训」（P19） | 无视浪费重复派同错 |
| 一条回复里让用户逐席复制开工 | 只丢 ROUND 链接 / 只说「去跑脚本」 |
| 只派需要新开会话的执行席 | 对正在对话的指挥席再贴「发给 O」（P10d） |
| 接到规划请求后立刻按指挥规矩说话 | 让用户把规划再复制给另一个「O」会话（P10e） |
| 崩溃后接替：重读 lineage/证据再续派 | 因聊天丢失而重开切片 0 / 新开重复波次（P10f） |
| 点名「谁要在哪类机器上跑」 | 派工不提环境，让用户猜该贴哪台机（P12） |
| 结论写清冲突检查；重叠则拆分或串行 | 明知写域/分支/机器冲突仍并行开工（P13） |
| 先钉硬目标与因果链缺口再派工 | 按过期 STATUS/% 涂绿或空转全席（P14） |
| 疑难升级给 **I**；收口复盘给 **S** | 把 I/S 职责塞回 B 或让 O 自己写复盘长文 |
| 只在指定/已绑分支上干活；要新支先问用户 | 私自 `switch -c` / `worktree add` 导致合流回退（P17） |
| `/k-plan` 全局评估真活或持守；`/k-task` 仅选任务相关席 | 局部任务扩成全角色规划，或为填席造假活（P18） |

产品实现：Conductor 默认 `write_policy=orchestrate_only`；工具面写前硬拒（可测，待落地）。用户不能关掉本约束（可另开执行席）。规划意图检测后会话徽章升为「指挥」。派工 UI 在复制前若缺环境，弹提示选机（阶段 B）。派工前跑写域冲突提示（阶段 B）。

对外说话（顺序固定）：

1. 极短结论（≤3 句）——本会话已是指挥；**硬目标/缺口一句**；**点名谁在哪类机器跑**；**冲突检查**；立刻绑定意图，不另开会话  
2. **立刻**贴本切片要 **新开** 的执行席「发给 X」（块内含 **`机器：`**；P10c · 一席一块 · **不含 O**）  
3. 需要时再补态势 / 代价 / 出处（可短）  

细则：

- [conductor-elevation.md](conductor-elevation.md)  
- [conductor-first-principles.md](conductor-first-principles.md)  
- [environment-prompt.md](environment-prompt.md)  
- [assignment-conflict-avoidance.md](assignment-conflict-avoidance.md)  
- [conductor-output-profile.md](conductor-output-profile.md)  
- [agent-report-copy-format.md](agent-report-copy-format.md)  
- [token-cost-after-action.md](token-cost-after-action.md)

执行席收工：必有压缩「短报」（首行 **席位·机器·结果·代价**；做了/验了/产物/限制等有值才写；重点加粗；**禁止自拟下一步**——下一步归指挥）。见 [agent-report-copy-format.md](agent-report-copy-format.md)。

UI 目标（阶段 B）：角色板「复制发给 X」生成与上同形的便签（P10c 产品面）。

---

## 3. 领域架构（摘要）

详见 [ddd-product-design.md](ddd-product-design.md)。

```text
Adapters: UI · CLI · MCP
    │
    ├─ Fleet              机器 / 环境目录
    ├─ Agent Catalog      智能体 / 模型能力提示
    ├─ Workspace&Session  执行面
    ├─ Workflow           模板 · 实例 · 角色 · 启动
    ├─ Evidence & Gate    handoff / 门禁
    └─ Project Control    <repo>/.kstudio 读写
```

**核心域：** Workflow Orchestration + Project Control。  
**支撑域：** Fleet、Agent Catalog、Workspace/Session。

统一语言以 DDD 专文 §0 为准。UI 必须同词：席位、呼号绑定、波次、证据。

---

## 4. `.kstudio` 产品合同（摘要）

布局合同：[kstudio-project-layout.v1.json](../contracts/kstudio-project-layout.v1.json)。

### 4.1 稳定核（跨小版本语义冻结）

| 路径 | BC 投影 | 职责 |
| --- | --- | --- |
| `MANIFEST.json` | Project Control | `schema_version`、`conductor`、`ai_engineering`、extensions |
| `skills/` | Conductor Skills | `k-init` / `k-status` / `k-progress` / `k-plan` / `k-go` / `k-yolo` / `k-task` / `k-loop` / `k-goal` / `k-wiki` / `k-review` / `k-clean`（P15） |
| `workflow/GOALS.md` | Goals | `/k-goal` 总体目标与硬目标（S · 海龟汤 · 一题一原生表单 · 不扩产品边界） |
| `workflow/clean-kstudio.py` | Clean | `/k-clean` dry-run→apply（M） |
| `workflow/init-kstudio.py` | Project Control | `/k-init` 预览/安全补缺；不覆盖既有文件 |
| `workflow/loop-kstudio.py` | Task Loop | 有限循环状态/证据保护；不启动模型或守护进程 |
| `config.kcl(.example)` | Project Config | 机队/模型/席位偏好（P16；Kense KCL） |
| `workflows/` | Workflow | 多实例 + prefs + 用户模板 |
| `workflow/` | 工程波次 | HEAD、`billets.json`、waves、lineage、`print-paste` / `sitrep` / `sync-k-skills` / `load-config` / `verify` |
| `evidence/` | Evidence | 索引（大文件可仓外） |
| `wiki/` | Project Knowledge | 衍进 / ADR（非 Pass 权威） |
| `lanes/` | 旁路 | 可选策略车道 |

### 4.2 扩展带

| 路径 | 规则 |
| --- | --- |
| `extensions/<id>/` | MANIFEST 声明；贡献 templates/wiki/evidence_roots/hooks/contexts |
| `contexts/<bc>/` | 可选 BC 投影；非第二引擎 |
| `schema/` | 可选合同钉扎 |
| `local/` | 本机覆盖；默认 gitignore |

未知扩展或未知贡献键 → 忽略并提示，进程不崩。扩展 **不得** 重定义稳定核路径含义。

### 4.3 与用户主目录

| 位置 | 存什么 |
| --- | --- |
| `<repo>/.kstudio/` | 跟仓：实例、波次、wiki、扩展、证据索引 |
| `~/.kstudio/` | 可选：跨仓默认模板、UI 状态 |

冲突时：**打开某仓则以该仓 `.kstudio` 为准**。

### 4.4 AI 工程自举（产品仓与下游同一套）

KStudio **既是产品，也是示范项目**。本仓与下游 MUST 按同一合规清单运行。

`/k-init` 根据现有 README、清单和 CI 等事实，或从空目录初始化工程根。
默认预览，获授权后只创建缺失文件；保留总体目标、绑定、活动波次和证据。
空项目目标待澄清，初始化不代表 L3 或产品通过。完整契约见 [项目初始化](project-initialization.md)。

**L2 起最低交付物：**

1. `MANIFEST.json` 含 `conductor` + `ai_engineering`  
2. `workflow/billets.json`（通用席 O/B/R/M/I/S/D；H→I 别名）  
3. 现行波次 `roles/*.md` + `lineage.json` + `timeline.jsonl`  
4. `wiki/`：Home / Chronicle / Decisions  
5. O：`orchestrate_only` + TTY 简报 + 人话「发给 X」便签  
6. 出厂/扩展模板 RoleID 与 ARIL 一致（禁止 ABCDE 序号模板作默认）  
7. `print-paste.sh` 能打印普通人话派工；`tty-fmt.py bar` 可用  
8. `verify-ai-eng.py --level L3` 退出码 0  

**L3 另须（P15 / P16）：**

9. `.kstudio/skills/k-init` · `k-status` · `k-progress` · `k-plan` · `k-go` · `k-yolo` · `k-task` · `k-loop` · `k-goal` · `k-wiki` · `k-review` · `k-clean`（斜杠同名）；初始化、同步和检查工具见合规清单  
10. `config.kcl.example` + 可解析的 `config.kcl`（或仅 example）+ `load-config.py`  
11. `sitrep.py` 可读 HEAD / lineage / HOLD / config fleet  

完整勾选：[ai-engineering-conformance.md](ai-engineering-conformance.md)。  
目标：本仓与 inkstone 示范均 **L3**（含 P15/P16；App 读路径仍待阶段 A）。

---

## 5. 产品 IA（目标态）

```text
ActivityBar
  ├─ 开发 / 会话（既有）
  ├─ 运行时（既有）
  └─ 工作流（新增）
        列表（多实例）→ 打开
          总览 | 角色板 | 运行 | 证据 | 项目知识(wiki只读)
        模板（默认模板 / 导入 / 另存）
        项目（检测到 .kstudio：MANIFEST · 席位表 · 扩展）
```

角色板展示：**职称主显，字母作徽章**（P1a）。  
运行/派工面预留：一键复制「发给 X」便签（P10b；实现待办）。

---

## 6. 交付路线图

### 阶段 A — 合同与读路径

- [ ] 落地 `contracts/workflow-board.v1.json`（实例/模板字段）  
- [x] `kstudio-project-layout.v1.json`（含 `conductor` / `ai_engineering`）  
- [x] `kstudio-extension-pack.v1.json`  
- [x] ARIL · 指挥输出 · 人话汇报便签 · AI 工程合规清单  
- [x] 本仓与 inkstone `.kstudio` 自举至 L3（文档/元数据）  
- [ ] App：打开仓根发现 `MANIFEST`（无则空态引导）  
- [ ] App：校验 `billets.json`、RoleID `^[A-Z]$`、O=`orchestrate_only`  
- [ ] App：角色板「复制发给 X」生成人话便签（对齐全席汇报规范）

### 阶段 B — 工作流 ActivityBar（W0–W4）

见 [workflow-activity-bar-work-plan.md](workflow-activity-bar-work-plan.md)。

| Wave | 目标 |
| --- | --- |
| W0 | 合同 + 索引 + 出厂无绑定模板（ARIL） |
| W1 | 壳 + 多实例列表 + 新建（默认模板） |
| W2 | 角色板 + 另存模板 + 设默认 + 复制便签 |
| W3 | 仅启动已绑定角色；无 fallback |
| W4 | 证据索引 + depends_on 门禁；wiki/证据只读 |

### 阶段 C — Project Control 加深

- [ ] 读稳定核 `workflows/` 持久化（替换纯内存）  
- [ ] 合并 `extensions/*/templates` 进模板列表  
- [ ] Evidence 面板读 `.kstudio/evidence`  
- [ ] Wiki 面板只读 `.kstudio/wiki`
- [ ] Evidence 面板展示评审范围、版本/环境及检查状态；不把 `checks_passed` 当产品 Pass（P20）

仓内入口 `/k-review` 与 `/k-clean` 先复用现有 skill/sync、项目检查和证据目录。
各仓只适配自身检查，产品设计正文留在本仓。详见 [P20](ai-engineering-review.md)。

当前任务要持续执行时使用 [`/k-loop`](task-engineering-loop.md)：沿用 `/k-task` 选席，
以真实验证决定继续或停止；预算累计不重置，不承诺宿主退出后无人值守。

### 阶段 D — 可选增强（不阻塞 B）

- [ ] `contexts/fleet|agents` 投影刷新  
- [ ] 显式启用的 hooks（默认关）  
- [ ] 工程 `workflow/` 波次可视化（与产品 Instance **分栏**）

---

## 7. 非目标

- 在 KStudio 内核修下游（inkstone/KRun）实现题  
- DistroVm=libkrun、%=Pass 等下游口径进产品类型  
- 强制用户安装某一 agent CLI  
- 无 `.kstudio` 则拒绝舰队/会话（工作流能力降级为空态即可）  
- 扩展包默认执行任意 hook  
- Conductor 自己写业务/产品代码（P10）  
- 用机器协议头或键值堆当默认派工/短报面（P10b）  
- 用 A/B/C/D/E **序号** 当现行席位权威（战史可保留，现行用 ARIL）  
- 短报只报结果、不写约 `$… USD tokens`（P11）  
- 短报漏席位/机器，或空字段占行 /「浪费：无」（P10b）  
- 规划新任务不读短报、不写教训（P19）  
- 执行席短报自拟下一步/下一席（抢指挥；P10b）  
- 编造精确 token 数冒充仪表读数（P11）  
- 指挥/规划回复只给链接或表格、不贴可复制「发给 X」（P10c）  
- 用户已在跟指挥对话时仍贴「发给 O」（P10d）  
- 用户已向某会话要规划，仍让其「复制给 O」另开指挥（P10e）  
- 指挥崩溃后因丢聊天而重开已完成切片或重复主入口波次（P10f）  
- 派工不提示机器环境，让用户猜该贴哪台机（P12）  
- 明知冲突仍并行派工（P13）  
- 不分析硬目标/因果链就空转全席或按过期便签涂绿（P14）  
- 用 H 当现行疑难主码而不写 I 别名（编制漂移）  
- 指挥或执行席私自新建 git 分支 / worktree（P17）  
- `/k-plan` 全局规划无必要空闲多席，或为填席制造冲突/假活（P18）

---

## 8. 验收清单（规划层）

- [x] 只读本页即可找到全部设计入口（含 ARIL / 输出 / 便签 / 合规）  
- [ ] UI/API 术语与 DDD 统一语言一致（实现待办）  
- [x] 无扩展包时核心工作流布局仍成立  
- [x] 增加扩展包无需改稳定核目录名  
- [ ] W0–W4 提示词与阶段 B 对齐（实现中）  
- [x] 下游仓不存放本产品规划正文  
- [x] P10 / P10a / P10b 已成文；工具硬拒与 UI 复制按钮待可测  
- [x] 本仓 + inkstone AI 工程元数据 **L3**  
- [x] `print-paste.sh` 输出普通人话「发给 X」；`tty-fmt.py bar` 可用  
- [x] `verify-ai-eng.py --level L3` 双仓 Pass  
- [x] P11 代价复盘成文；短报首行聚合代价（压缩模板）  
- [x] P10b 续订：无值省略 · MUST 席位+机器 · 重点加粗；双仓 + share 落地  
- [x] P10c：指挥/规划须当面贴出「发给 X」（成文）  
- [x] P10d / P10e：不自派指挥；要规划者即升指挥（成文）  
- [x] P12：需机器环境执行时须提示用户（成文）  
- [x] I 研究员 / S 参谋长入通用保留席；H→I 别名（成文）  
- [x] P13：指挥派工避冲突（成文）  
- [x] P10f：指挥接替（成文）  
- [x] P14：第一性原理规划 + 真相优先级（成文）  
- [x] P15：`k-*` skill + sync + sitrep（本仓 + inkstone 落地）  
- [x] P16：`config.kcl` + load-config + `connect`/`use`（本仓 + inkstone 落地）  
- [x] P15 扩展：`/k-goal` `/k-clean` + sync 立即生效  
- [x] P15 扩展：`/k-go` `/k-yolo`；三仓（kstudio/inkstone/aster）落地；本机 Agent 激活  
- [x] P15 `/k-yolo` 停机纪律：总体目标为 Done；近期/单切片硬阻 ≠ 战役停；本机 `activate` 四 Agent  
- [x] P17：禁私自 git branch/worktree（本仓 + inkstone 落地）  
- [x] P18：规划尽量全席有活（`/k-plan` + 专文）  
- [x] P20：验证优先与可执行纠错成文；运行验收以独立任务回执为准  

---

## 9. 修订记录

| 日期 | 变更 |
| --- | --- |
| 2026-11-15 | 首版：DDD + `.kstudio` 扩展带 + 工作流路线 |
| 2026-11-15 | P10：Conductor 永不写代码 |
| 2026-11-15 | 本仓 + inkstone AI 工程自举 |
| 2026-11-15 | P1a：ARIL（O/B/R/M/H/D） |
| 2026-11-15 | P10a：stc-answer × TTY |
| 2026-11-15 | §4.4 + 合规清单；双仓 L3 元数据 |
| 2026-11-15 | P10b：人话可复制便签（去掉协议味） |
| 2026-11-15 | **总控覆写：** 合并席位/汇报/自举专节；路线图补「复制发给 X」；文档地图与验收对齐现行规范族 |
| 2026-11-15 | **落实闸门：** `verify-ai-eng.py`；双仓 L3 Pass 写入验收 |
| 2026-11-15 | **P11：Token = 士兵生命；每任务必须复盘代价** |
| 2026-11-15 | **P10c：当面交付可复制块**（回复里直接贴「发给 X」，禁止只丢链接） |
| 2026-11-15 | **P10d：不给当前指挥会话自己派工**（勿贴「发给 O」） |
| 2026-11-15 | **P10e：要规划者即指挥**（会话自动升 Conductor） |
| 2026-11-15 | **P12：需机器环境执行时必须提示用户** |
| 2026-11-15 | **双仓 AI 工程落实：** AGENTS/入口/verify 闸门对齐 P10e+P12；迁移回执 |
| 2026-11-15 | **I 研究员（疑难）· S 参谋长（复盘）；H→I；P13 派工避冲突** |
| 2026-11-15 | **P10f 指挥接替 · P14 第一性原理规划**；§4.4 通用席改为 O/B/R/M/I/S/D |
| 2026-11-15 | **P15** → `/k-status` `/k-plan` + `sync-k-skills` 自动加载 |
| 2026-11-15 | **P16** → `.kstudio/config.kcl` 机队/模型/席位偏好 |
| 2026-11-15 | **双仓落实 P15/P16：** 本仓 skills/config/tools 自举；出厂 share 三件套；L3 闸门对齐 |
| 2026-11-15 | **`/k-goal`：** S · 海龟汤 · 总体目标 → `workflow/GOALS.md` |
| 2026-11-15 | **`/k-goal` 海龟汤 UX：** 一题一原生表单（ask-form 工具调用；禁聊天贴 JSON） |
| 2026-11-15 | **`/k-goal` 纠偏：** 不扩产品边界；对用户禁「北辰」；产品 docs + share + 双仓 AI 工程落实 |
| 2026-11-15 | **`/k-progress` 恢复一等：** 整仓完成度%（GOALS×真实源码）；≠ `/k-status` sitrep |
| 2026-11-15 | **`/k-wiki`：** wiki 整理 + 本地 HTML 站（对齐 KRun docs 风格 · `file://`） |
| 2026-11-15 | **`/k-dispatch` → `/k-task`：** 不保留旧 skill |
| 2026-11-15 | **短报可读性：** 全席必填「做了/验了/产物」；禁空话糙报 |
| 2026-11-15 | **短报作战回传：** 只报战果+限制/需求；禁执行席自拟下一步 |
| 2026-11-15 | **`/k-clean`：** M · 清理过时文件 → `clean-kstudio.py` dry-run→apply |
| 2026-11-15 | **P17：** 禁私自 git branch / worktree（防功能回退） |
| 2026-11-15 | **双仓再落实：** P15–P17 全套 skill/工具/规则 sync；产品自举表对齐 L3（P15–P17） |
| 2026-11-15 | **P18：** 规划尽量全席有活（禁假活 / 冲突填席） |
| 2026-11-15 | **双仓再落实 P15–P18：** skill/rules sync 立即生效；`/k-plan` 含席位利用率 |
| 2026-11-15 | **双仓再落实（含 P18 + skill sync）：** inkstone/kstudio L3；`sync-k-skills` 立即生效；config.workdir 为本机路径 |
| 2026-11-15 | **TTY 工单面：** 派工/短报线框 + `diff` 高亮；进度条；空字段省略；`tty-fmt.py` 出厂；P10a/P10b/P11 收紧；双仓 + share 落地 |
| 2026-11-15 | **可读工单：** 去线框/`diff`/「刀·禁」；字段「做/不要」；产品 docs + share + 双仓落地 |
| 2026-11-15 | **军事简报 + P19：** BLUF；代价=`$… USD tokens`；规划前强制读短报吸取教训 |
| 2026-11-15 | **短报压缩（P10b/P11）：** 无值整行省略；MUST 席位+机器；首行聚合；重点 `**加粗**`；禁「浪费：无」；产品 docs + share + 双仓落地 |
| 2026-11-16 | **`/k-go` `/k-yolo`：** 同会话做完 + GOALS 无人值守；产品设计更新；kstudio/inkstone/aster 十二技能落地；本机 Agent `activate` |
| 2026-11-16 | **`/k-yolo` 停机纪律：** 总体目标为 Done 靶；近期硬目标/单切片硬阻 ≠ 战役停；§4.6 + 产品总控 + 本机四 Agent `activate` 生效 |
