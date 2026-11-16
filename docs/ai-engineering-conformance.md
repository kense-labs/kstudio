# KStudio AI 工程合规清单

**状态：** accepted  
**日期：** 2026-11-15  
**总控：** [product-design-plan.md](product-design-plan.md)

任何启用 `<repo>/.kstudio` 的项目（含 **本仓 kstudio** 与下游如 inkstone、aster）MUST 按本清单自检。  
产品类型仍以本仓 `docs/` + `contracts/` 为准；下游只外链，不分叉改义。

规范性用语：MUST / MUST NOT / SHOULD / MAY（RFC 2119）。

---

## 1. 规范族（权威入口）

| 规范 | 文档 |
| --- | --- |
| 产品总控 | [product-design-plan.md](product-design-plan.md) |
| DDD / 统一语言 | [ddd-product-design.md](ddd-product-design.md) |
| RoleID（军事 C2 · 1 字母） | [agent-role-id-law.md](agent-role-id-law.md) |
| 指挥席输出 | [conductor-output-profile.md](conductor-output-profile.md) + [stc-answer](https://github.com/A3S-Lab/stc-answer) |
| 指挥升席 / 接替 | [conductor-elevation.md](conductor-elevation.md)（P10e / P10f） |
| 第一性原理规划 | [conductor-first-principles.md](conductor-first-principles.md)（P14） |
| 指挥席 Skill 包 | [conductor-skills.md](conductor-skills.md)（P15） |
| 项目初始化 | [project-initialization.md](project-initialization.md)（`/k-init`） |
| 有限任务循环 | [task-engineering-loop.md](task-engineering-loop.md)（`/k-loop`） |
| 项目 config.kcl | [project-config-kcl.md](project-config-kcl.md)（P16） |
| Git 分支纪律 | [git-branch-discipline.md](git-branch-discipline.md)（P17） |
| 全席有活 | [full-seat-utilization.md](full-seat-utilization.md)（P18） |
| 验证优先与可执行纠错 | [ai-engineering-review.md](ai-engineering-review.md)（P20） |
| 机器环境提示 | [environment-prompt.md](environment-prompt.md)（P12） |
| 派工避冲突 | [assignment-conflict-avoidance.md](assignment-conflict-avoidance.md)（P13） |
| 全席汇报便签 | [agent-report-copy-format.md](agent-report-copy-format.md)（发给 / 短报 / 交给） |
| Token 代价复盘 | [token-cost-after-action.md](token-cost-after-action.md)（P11） |
| 布局合同 | [../contracts/kstudio-project-layout.v1.json](../contracts/kstudio-project-layout.v1.json) |
| 扩展包合同 | [../contracts/kstudio-extension-pack.v1.json](../contracts/kstudio-extension-pack.v1.json) |
| 出厂模板 | [../share/workflow-templates/](../share/workflow-templates/) |

---

## 2. 磁盘稳定核（MUST）

仓库根 MUST 存在 `.kstudio/`，且至少包含：

| 路径 | 要求 |
| --- | --- |
| `MANIFEST.json` | `schema=kstudio.project-manifest.v1`；声明 `conductor`；声明 ARIL/输出引用 |
| `workflow/HEAD` | 指向现行波次目录名 |
| `workflow/waves/<id>/` | `work-plan.md` · `STATUS.md` · `lineage.json` · `roles/*.md` · `timeline.jsonl` |
| `workflow/print-paste.sh` | 打印普通人话「发给 X」/短报 |
| `workflow/tty-fmt.py` | 进度条 / 工单字段辅助（P10a） |
| `skills/` | 指挥 skill；MUST `k-*`；至少 `k-init`、`k-status`、`k-progress`、`k-plan`、`k-go`、`k-yolo`、`k-task`、`k-loop`、`k-goal`、`k-wiki`、`k-clean`、`k-review`；斜杠同名（P15） |
| `workflow/init-kstudio.py` | `/k-init` 预览与只创建缺失工程文件；L3 只检查工具存在 |
| `workflow/loop-kstudio.py` | `/k-loop` 有限状态/证据控制；L3 不启动循环，也不代替其行为验收 |
| `workflow/GOALS.md` | `/k-goal` 维护的总体目标（S · 海龟汤 · **一题一原生表单** · 不扩产品边界；见 [conductor-skills.md](conductor-skills.md) §4.1） |
| `workflow/clean-kstudio.py` | `/k-clean` 清理助手（默认 dry-run；M） |
| `workflow/review.py` | `/k-review` 范围快照、检查执行与回执核验 |
| `workflow/review-checks.json` | 项目检查声明；L3 校验其结构，检查执行结果另计 |
| `config.kcl.example` | 项目配置样例（P16；Kense KCL） |
| `config.kcl` | 可选入库的机队/模型/偏好（无密钥） |
| `workflow/sitrep.py` | 只读态势（项目无关） |
| `workflow/progress-scan.py` | `/k-progress` 输入扫描（GOALS；不发明%） |
| `workflow/wiki-site.py` | `/k-wiki` 静态站生成（DeepWiki 风格；输出 `wiki/site/`） |
| `workflow/load-config.py` | 解析 `config.kcl`（P16） |
| `workflow/sync-k-skills.py` | 同步到 Agent 可见目录 + `/` 命令（P15） |
| `workflow/verify-ai-eng.py` | 本机 L2/L3 机器校验（落地闸门） |
| `workflow/billets.json` | 本仓席位注册表（通用保留席 + 扩展席） |
| `workflows/prefs.toml` | `default_template_id`；可选 `default_wave_ref` |
| `wiki/Home.md` · `Chronicle.md` · `Decisions.md` | 衍进与 ADR 索引 |
| `evidence/` | 至少有索引或 README |
| `extensions/` | 可空，但目录存在或 MANIFEST 声明无扩展 |
| `local/` | gitignore；不入库 |

稳定核路径语义 MUST NOT 被扩展包重定义。

---

## 3. 席位与绑定（MUST）

1. 现行波次 RoleID 匹配 `^[A-Z]$`，按 [ARIL](agent-role-id-law.md) 选字。  
2. 若使用默认作战编制，席位为 **O/B/R/M/I/S/D**，语义与通用保留席一致（**H→I** 别名；**S**=参谋长复盘）。  
3. **O** 的 `write_policy` MUST 为 `orchestrate_only`；O MUST NOT 改业务/产品源码。  
4. 智能体×模型×环境 MUST 只写在 `lineage.roles[].binding`（呼号层）。  
5. 模板与 `roles/*.md` MUST NOT 预填具体机名/CLI 为强制默认。  
6. `escalates_to` 指向疑难席时 MUST 为现行 **I**（研究员；战史 MAY 写 H 作 alias）；MUST NOT 指向 Docs 席 **D** 或参谋席 **S**。  
7. Merge 席 **M** 的 `depends_on` SHOULD 为实现对（通常 B、R）。  
8. **P17：** 任一席位（含 O）MUST NOT 私自新建 git 分支或 worktree；MUST 只用用户/指挥指定或 lineage 已绑定的分支。见 [git-branch-discipline.md](git-branch-discipline.md)。  
9. **P18：** `/k-plan` 全局规划 SHOULD 尽量让 B/R/M/I/S/D 都有真贡献或写明持守；局部 `/k-task` 只选择当前任务相关席。MUST NOT 假活填席或制造 P13 冲突。见 [full-seat-utilization.md](full-seat-utilization.md)。

---

## 4. 指挥席与全席汇报（MUST）

O 对外说话 MUST 遵守 [conductor-output-profile.md](conductor-output-profile.md)：

- 继承 stc-answer（STC【必须】）。  
- 默认 **TTY Profile**：结论 → 态势 → 席位表 → 令 → 风险 → 出处。  
- MUST NOT 在终端信道默认输出 HTML 卡片。  
- 回复里 MUST **当面**贴出要新开的执行席「发给 X」（P10b / P10c）。  
- 用户已在跟指挥对话时 MUST NOT 再贴「发给 O」（P10d）。  
- 用户向某会话请求任务规划时，该会话 MUST 升为指挥并按本条规矩派工；MUST NOT 再让用户复制「发给 O」（P10e · [conductor-elevation.md](conductor-elevation.md)）。  
- 指挥会话崩溃或换会话后，接替会话 MUST 升席、重读 lineage/证据并续派；MUST NOT 因丢聊天而重开已完成切片（P10f）。  
- 规划 MUST 先钉硬目标与最小因果链；真相优先级 MUST 为 lineage+证据 > STATUS > 聊天（P14 · [conductor-first-principles.md](conductor-first-principles.md)）。  
- `/k-plan` 全局规划 SHOULD 评估现行编制全席的真活或持守；`/k-task` MUST 仅针对当前任务相关角色，不遍历全席或给无关席写持守。MUST NOT 为填席造假活（P18 · [full-seat-utilization.md](full-seat-utilization.md)）。  
- 用户输入 `/k-init`|`/k-status`|`/k-progress`|`/k-plan`|`/k-go`|`/k-yolo`|`/k-task`|`/k-loop`|`/k-goal`|`/k-wiki`|`/k-clean`|`/k-review` 或自然语言问完成度·百分比 / 波次态势 / DeepWiki·文档站 / 下一步 / 规划后自动做完 / 全自动·无人值守 / 总体目标 / 清理错误代码或垃圾 / 代码评审时，任意智能体 MUST 执行对应 `.kstudio/skills/k-*/SKILL.md`（P15）。`/k-progress` MUST 按 `GOALS.md` + **真实源码**估总体完成度%；MUST NOT 与 `/k-status` sitrep 混用。`/k-wiki` MUST 整理 `.kstudio/wiki`、生成本地 HTML 站并给出可打开的 `file://` 地址；wiki≠Pass。`/k-goal` MUST 以 **S** 钉**既有产品边界内**总体目标并用海龟汤（一题一原生表单 / 工具调用；禁聊天贴 JSON；禁对用户说「北辰」）；MUST NOT 扩大产品边界。`/k-clean` MUST 由 **M** 组织有证据的清理，默认 dry-run；源码修复交 B/R/I，工具删除消费已审精确计划，已有授权不重复确认；MUST NOT 擅自删证据/lineage/用户工作。`/k-review` MUST 核源码语义及版本绑定证据，不自动修复，检查通过不等于产品验收。下游 MUST 提供 `sync-k-skills.py` 并将 skill 同步到 Agent 可见树。MUST NOT 把进度%写成 Pass。  
- 任一席（含 O）MUST NOT 私自新建 git 分支或 worktree；需要新分支 MUST 经用户或指挥当回合指定并写入 lineage（P17 · [git-branch-discipline.md](git-branch-discipline.md)）。  
- 任务需机器环境时 MUST 在结论与「发给 X」中提示用户（`机器：` 能力类）；MUST NOT 让用户猜该贴哪台机（P12 · [environment-prompt.md](environment-prompt.md)）。  
- 派工 MUST 尽量避免写域/分支/机器冲突；结论 MUST 含冲突检查（P13 · [assignment-conflict-avoidance.md](assignment-conflict-avoidance.md)）。  
- 疑难升级 MUST 指向 **I**（研究员）；复盘总结 MUST 可派 **S**（参谋长）。战史 **H** 仅作 I 的 alias。  
- MUST NOT 只丢 ROUND/脚本路径让用户自己拼派工。  
- MUST NOT 使用协议头或 `key=value` 堆当派工/短报面。

执行席收工 MUST 在同一条回复输出「短报」；有下一席再输出「交给 X」。  
短报 **首行 MUST** 一行聚合：`**席位** · 机器 · **结果** · 约 $… USD tokens`（席位与结果加粗；P11/P12）。  
`做了` / `验了` / `产物` / `限制` / `需求` / `浪费` / `省法`：**有值才写**；无值 MUST 整行省略。  
派工与短报 SHOULD 用军事简报口吻（短、实、突出重点；能一行则一行）；进度/态势同此；**%≠Pass**。  
`/k-plan` MUST 先读近期短报并写「教训」（P19）。  
MUST NOT 用线框、`diff`、抽象口号；MUST NOT 空键占位或「浪费：无」「需求：无」「省法：无」「限制：无」；MUST NOT 漏写席位/机器；MUST NOT 自拟下一步；MUST NOT 代价只写轮次不写美金。见 [agent-report-copy-format.md](agent-report-copy-format.md)。  
工具：`tty-fmt.py report` · `print-paste.sh`。

---

## 5. 时序与证据（MUST）

1. 阶段顺序：`planned → prompted → bound → coding → evidenced → documented → merged`。  
2. 无证据 MUST NOT 写 Pass；77/SKIP ≠ Pass。评审回执须匹配来源/配置/平台；陈旧、未运行和缺环境不得转成通过。  
3. M 宣称 `merged` 前 MUST 有可核对的 `merge_sha`（或诚实 Blocked）。  
4. 大证据文件可仓外；`.kstudio/evidence` 保留索引引用。  
5. 编排真相源 MUST 以 `lineage.json` + 证据/handoff 为准；`STATUS.md` 冲突时 MUST 覆写对齐（P14）。  
6. M 消费的上游 `head_sha` MUST 在会合环境可 checkout；仅 Win 本机对象、会合机不可取 → MUST NOT 宣称已齐。

---

## 6. 合规级别

| 级别 | 含义 |
| --- | --- |
| **L0** | 有 `.kstudio` + HEAD + 单字母角色文件 |
| **L1** | L0 + O=`orchestrate_only` + binding 分离 + 无模板预填机/CLI |
| **L2** | L1 + ARIL 通用席 O/B/R/M/I/S/D + billets.json + wiki ADR + lineage/timeline + print-paste |
| **L3** | L2 + 扩展包合同 + 出厂/扩展模板同 CDV + Conductor TTY + 人话汇报便签 + MANIFEST 引用齐全 + **P15**（`skills/k-*` · sitrep · sync）+ **P16**（`config.kcl.example` · load-config）+ `verify-ai-eng.py` Pass |

**产品目标：** 本仓与示范下游均达到 **L3**。

**P20：** L3 只证明控制面合规。`/k-review` 的 `checks_passed` 只证明声明检查结果；源码语义审查与真实用户流程验收分别报告。`/k-clean` 先核证据、列范围，执行后重验受影响行为；不得以来源为 AI、注释数量或静态搜索无命中作为删代码依据。

---

## 7. 自检命令（MUST 落地）

在仓库根执行：

```bash
python3 .kstudio/workflow/sync-k-skills.py
python3 .kstudio/workflow/sitrep.py | head
python3 .kstudio/workflow/load-config.py | head
python3 .kstudio/workflow/verify-ai-eng.py --level L3
.kstudio/workflow/print-paste.sh B | head
```

`verify-ai-eng.py` 退出码 0 才算本仓 AI 工程闸门绿（含 P15 sync 与 P16 解析）。  
现行波次角色文件名须与 `lineage.json` / `billets.json` 一致。

评审与清理的命令、结论边界及负例要求见 [P20](ai-engineering-review.md)。

---

## 8. 示范仓状态（本修订日）

| 仓 | 目标级别 | HEAD |
| --- | --- | --- |
| `kense/kstudio` | L3 | `wave1-workflow-activity` |
| `inkstone` | L3 | 以该仓 `.kstudio/workflow/HEAD` 为准 |
| `aster` | L3 | 以该仓 `.kstudio/workflow/HEAD` 为准 |

战史波次（如 inkstone `wave1-abcde`）可保留旧字母；现行 HEAD MUST 用 ARIL。  
P15 出厂十二技能（含 `/k-go` `/k-yolo`；`/k-yolo` 总体目标未达标不得闲停、单切片硬阻先换路）；项目 `sync-k-skills` + 本机 `activate-k-skills --factory <kstudio>/share`。

---

## 9. 修订记录

| 日期 | 变更 |
| --- | --- |
| 2026-11-16 | 十二技能（`/k-go` `/k-yolo`）；示范仓扩至 aster；本机激活入口 |
| 2026-11-16 | `/k-yolo` 停机纪律入产品设计与 L3；本机四 Agent `activate` 对齐出厂技能 |
| 2026-11-15 | 首版：L0–L3 清单；对齐 ARIL / P10 / P10a / 布局合同 |
| 2026-11-15 | 加入人话汇报便签 + `verify-ai-eng.py` 落地闸门 |
| 2026-11-15 | `escalates_to`→**I**；P10f / P14；真相优先级与 sha 可 checkout |
| 2026-11-15 | L3 纳入 P15/P16；双仓自举 + 出厂 share 三件套 |
| 2026-11-15 | P17：禁私自 git branch/worktree |
| 2026-11-15 | P18：规划尽量全席有活 |
| 2026-11-15 | TTY 工单面：短报瘦字段；派工 `diff` 线框；`tty-fmt.py`；P10a/P10b/P11 |
| 2026-11-15 | 可读工单：去线框/`diff`/「刀·禁」；字段「做/不要」 |
| 2026-11-15 | P11 美金代价；P19 规划前读短报；军事 BLUF |
