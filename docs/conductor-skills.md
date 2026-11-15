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
| 斜杠名 = skill 名：`/k-status`、`/k-progress`、`/k-plan`、`/k-task`、`/k-goal`、`/k-wiki`、`/k-clean` | 斜杠名与 skill 名不一致；把 `k-progress` 误做成 `k-status` 别名 |
| 提供 `workflow/sync-k-skills.py`（或等价）同步到 Agent 可见树 | 依赖人工复制且无闸门 |
| 问真实进度 / 下一步规划 / 总体目标时自动加载对应 skill（描述可发现；勿默认 `disable-model-invocation: true`） | 把进度 % 写成 Pass；用 skill 授权写业务源码 |
| `/k-goal` 以 **S** 澄清**既有产品边界内**的总体目标；海龟汤 yes/no；**一题一原生表单**；不扩产品面 | 把聊天 JSON/`json-render` 当表单；对用户说「北辰」；**扩大产品边界**；同回复甩一整串题 |
| 文案只引用 `.kstudio/**` 与产品 docs | 硬编码下游业务路径 |

## 3. 布局与斜杠

```text
<repo>/.kstudio/skills/
  k-status/SKILL.md      # /k-status    波次/席位/证据态势
  k-progress/SKILL.md    # /k-progress  整仓完成度%（GOALS×真实源码）
  k-plan/SKILL.md        # /k-plan      下一步规划
  k-task/SKILL.md    # /k-task  派工便签
  k-goal/SKILL.md        # /k-goal      总体目标（S · 海龟汤 · 野心）
  k-wiki/SKILL.md        # /k-wiki      DeepWiki 风格文档站（整理+HTML）
  k-clean/SKILL.md       # /k-clean     整理清理（M · dry-run→apply）
  README.md

<repo>/.kstudio/workflow/
  GOALS.md               # /k-goal 维护的总体目标与硬目标（跨波次）
  progress-scan.py       # /k-progress 输入扫描（不发明%）
  tty-fmt.py             # 进度条 / 工单字段（P10a TTY）
  wiki-site.py           # /k-wiki 静态站生成 → wiki/site/index.html
  clean-kstudio.py       # /k-clean 助手（默认 dry-run）

# 同步目标（Cursor 示例；其它 Agent 对等目录）
<repo>/.cursor/skills/k-*/SKILL.md     # 与权威同步的全文或等价
<repo>/.cursor/commands/k-*.md         # 可选：显式 / 命令入口
```

出厂模板：[`share/kstudio-skills/`](../share/kstudio-skills/)  
**`k-progress` 是一等 skill**（整仓完成度%），**不是** `k-status` 别名。
## 4. 出厂清单

| Skill / 斜杠 | 触发 | 能力 |
| --- | --- | --- |
| **k-status** `/k-status` | 波次态势、sitrep、席位、dispatch/hold | 跑 `sitrep.py`；波次%≠Pass |
| **k-progress** `/k-progress` | 完成度、百分比进度、整体进度、还差多少 | 对照 `GOALS.md` + **真实源码/测试** 估总体%与分项；总体%≠Pass；≠ sitrep |
| **k-plan** `/k-plan` | 下一步、规划 | P14 → sitrep → **P19 读短报写教训** → P18 → 冲突检查 → 贴发给 X（军事简报） |
| **k-task** `/k-task` | 派工、发给谁 | 普通人话工单；当面贴块；短 `机器` id；代价提醒 `$` |
| **k-goal** `/k-goal` | 总体目标、愿景、硬目标、定目标 | **S** 立场；海龟汤 yes/no · **一题一原生表单**；更新 `workflow/GOALS.md`；不扩产品边界 |
| **k-wiki** `/k-wiki` | DeepWiki、文档站、整理 wiki、可打开 HTML | 刷新 `.kstudio/wiki` → `wiki-site.py` → 给出 `file://…/site/index.html`；wiki≠Pass |
| **k-clean** `/k-clean` | 清理、整理、过时文件、合流前场地 | **M** 立场；`clean-kstudio.py` dry-run→apply；再 sync + L3 |

### 4.3 `/k-wiki` 硬规矩（摘要）

1. **权威叙事：** `.kstudio/wiki`（Home / Tasks / Chronicle / Decisions）；不替代 lineage/evidence。  
2. **整理：** 对齐 HEAD / GOALS / ADR 索引；可修坏链；Chronicle 只追加。  
3. **站点：** 跑 `wiki-site.py` 生成本地静态站；**视觉 MUST 对齐 KRun 文档站**（复用 `styles.css` 与同一套 docs chrome），禁止另做一套皮肤。  
4. **保留视觉：** 沿用原白色 KRun 三栏框架、基础字体、颜色与间距；使用原组件优化菜单和内容层级，不另造主题或附带新增搜索界面。菜单按用途分组，标签简洁且不改正文完整 H1；保留真实 `D####`，移除无意义的全站页码。分组用原生折叠，当前页所在组展开；明确当前页及面包屑。  
5. **文档质量：** 每页一个 H1，H2/H3 页内目录层级清晰，标题锚点唯一且可跳转；不自动重复首段。来源与构建信息置于页脚；渲染和链接改写保留代码示例。保留跳到正文和可见焦点。  
6. **项目引用：** 技术结论链接到实际项目文件或产物，路径相对原 Markdown 解析；源码行号用经核对的 `#Lx` / `#Lx-Ly`。文本文件可进入带行号的本地阅读页；仅将被引用的项目原件及必要 HTML/CSS/图片/脚本资源随站点保存，使原件在站内以 `file://` 打开，并保留真实仓库相对路径标识。每页仅列实际引用，缺失或越界不得伪造；不跟随仓外符号链接、不复制整仓。不得虚构证据或 Pass，历史报告与证据索引不代表新验收。无需服务端或远程集成。  
7. **验收：** 检查 `file://` 首页与 `pages/` 的相对链接、锚点及源码/产物目标，包含真实 PNG 和带本地样式的 HTML 产物；生成器改动须有回归测试。以桌面、窄屏浏览器核验菜单、引用及键盘导航，并对照原 KRun 截图确认视觉风格保留。出厂复制完整 `wiki-assets/`；菜单和内容所需的少量 wiki 补充样式，在复用 runtime 基础样式时也须复制。  
8. **收工登记：** 最终完成短报前，按 `.kstudio/wiki/Tasks.md` 格式记录任务与实际产物/验证。并行时由指定台账写入者汇总，避免多席同写；D/O 可据真实回执回填。任务证据分路径保存，保留旧验收；证据不足不列为完成。`/k-wiki` 刷新入口并随站打包引用，无需新任务引擎或数据仓。  
9. **交付：** 回复里必须给出可直接打开的 **绝对 `file://` HTML 地址**（`…/wiki/site/index.html`），说明已验与未验项。  
10. wiki / 站点 **≠ Pass**；不写业务 `src/`。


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

1. **席位语义：** 本回合按 **M（会合）** 做场地清理，使 AI 工程与项目树可合流。  
2. **先 dry-run：** 默认只列清单；用户确认后再 `--apply`。  
3. **可删：** 废弃 skill 别名、权威外孤儿 `.cursor` 镜像、`__pycache__`、编辑器备份 junk。  
4. **不可擅自删：** lineage/timeline、仍被引用的证据、`GOALS.md` 总体目标、业务 `src/`。  
5. **收尾：** `sync-k-skills.py` + `verify-ai-eng.py --level L3`；写短 migration 回执。

应用 skill **kstudio**（控制台）保留，**不**冒充本包。

## 5. 自动加载与同步（下游 MUST）

1. **权威 → 可见（立即生效）：** `python3 .kstudio/workflow/sync-k-skills.py`  
   - 将 `.kstudio/skills/k-*` 同步到 `.cursor/skills/k-*`（全文）  
   - 生成 `.cursor/commands/k-*.md`（body 指向执行该 skill）  
   - 同步 `share/kstudio-agent-rules/*.mdc` → `.cursor/rules/`（alwaysApply）  
   - 写 `.kstudio/workflow/SYNC-SKILLS.stamp`  
2. **AGENTS.md / 项目 always-apply 规则** MUST 写明：  
   - 用户输入 `/k-status`|`/k-progress`|`/k-plan`|`/k-task`|`/k-goal`|`/k-wiki`|`/k-clean` → 立即 Read 并执行对应 `.kstudio/skills/.../SKILL.md`  
   - 自然语言：完成度·百分比 → `k-progress`；波次态势·sitrep → `k-status`；DeepWiki·文档站·整理 wiki → `k-wiki`；规划 → `k-plan`；愿景 → `k-goal`；清理 junk → `k-clean`  
   - 会话开始 SHOULD 跑一次 sync（或 verify 已证明同步）  
3. **L3 verify** MUST 检查：`k-status`、`k-progress`、`k-plan`、`k-goal`、`k-wiki`、`k-clean` 存在；sync 后 `.cursor/skills` 与权威一致（或命令可生成）。  
4. Skill frontmatter：**不要**设 `disable-model-invocation: true`（以便描述触发自动选用）；斜杠仍可用 `/k-status` / `/k-progress` / `/k-wiki` 显式调用。

## 6. 稳定核脚本

| 路径 | 作用 |
| --- | --- |
| `workflow/sitrep.py` | 只读态势（项目无关）；可读 `GOALS.md` 摘要 |
| `workflow/progress-scan.py` | `/k-progress` 输入（GOALS + progress_refs；不发明%） |
| `workflow/wiki-site.py` | `/k-wiki` 静态站 → `wiki/site/index.html` + `file://` |
| `workflow/sync-k-skills.py` | 权威 skill → Agent 可见 + commands |
| `workflow/print-paste.sh` | 普通人话派工/短报 |
| `workflow/tty-fmt.py` | 进度条 / 工单字段 |
| `workflow/verify-ai-eng.py` | L3 含 P15 / sync 检查 |
| `workflow/clean-kstudio.py` | `/k-clean` 清理助手（默认 dry-run） |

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
