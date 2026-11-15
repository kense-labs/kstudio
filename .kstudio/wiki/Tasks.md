# 任务与产物

按任务查看已交付结果、产物与验证；最新完成记录在前。

## T20261116-k-loop — 当前任务有限持久循环（完成）

- 记录日期：2026-11-16。
- 结果：十技能设计、持久状态控制器及两仓接线已发布；独立实用验收通过。同一任务四回执、六次累计动作完成拒绝→真实负例→修复→接受→恢复，started_at 与预算未重置。
- 产物：[技能](../skills/k-loop/SKILL.md)、[产品规范](../../docs/task-engineering-loop.md)、[独立闭环](../evidence/T20261116-k-loop/m/post-repair/same-run-journey.json)、[干净组合验证](../evidence/T20261116-ai-eng-main-publish/combined-ten-verification.json)、[发布回执](../evidence/T20261116-ai-eng-main-publish/first-push-receipt.json)。
- 验证与限制：循环 35 项、review 29 项、init 20 项、activation 13 项专项通过；保留 index 漂移、无时区反馈与已证实改善误判振荡的旧红及修复证据。本机 40 入口与 Codex/OpenCode 原生 10 技能有记录；Cursor/Claude 当前菜单、旧会话刷新未证。未在真实项目启动循环、模型或服务，不称整产品 Pass，美元 token 成本未知。

## T20261116-ai-eng-main-publish — 十技能 AI 工程 main 发布（完成）

- 记录日期：2026-11-16。
- 结果：已在现有 main 正常提交并推送 [功能提交 667827d4ab8e](https://github.com/kense-labs/kstudio/commit/667827d4ab8e01928e5591ae569bcf3cae2d47aa)；远端 refs/heads/main 已用 ls-remote 独立确认。
- 产物：[首推回执](../evidence/T20261116-ai-eng-main-publish/first-push-receipt.json)、[远端确认](../evidence/T20261116-ai-eng-main-publish/feature-push-confirmed.json)、[干净组合验证](../evidence/T20261116-ai-eng-main-publish/combined-ten-verification.json)、[公开范围与本地保留](../evidence/T20261116-ai-eng-main-publish/publication-availability.json)。
- 验证与限制：干净组合树专项 97 项通过，两仓 sync/L3 通过；Inkstone 既有 peer 身份回归 10 项中 9 失败保留。正常 hook 提示缺 lefthook 后返回 0，未绕过；手工门禁留有日志。业务未提交改动、private-baseline 与完整临时项目快照保留本地；未验 App/Windows/硬件，不称整产品 Pass，美元 token 成本未知。

## T20261115-agent-skill-activation — 本机四类 Agent 全局技能入口

- 完成日期：2026-11-15。
- 完成结果：为本机已安装的 Codex、Cursor Agent、OpenCode 及 Claude Desktop 内置 Claude Code 安装全部九个 k-skills，共 36 个可追溯原生链接；项目权威优先，全局入口用于发现与空项目 bootstrap。
- 产物：[激活工具](../workflow/activate-k-skills.py)、[产品规范](../../docs/project-initialization.md)、[独立验收](../evidence/T20261115-agent-skill-activation/m/acceptance.json)、[原生发现增量](../evidence/T20261115-agent-skill-activation/m/native-discovery-addendum.json)、[最终汇总](../evidence/T20261115-k-init/root/acceptance.md)。
- 验证与限制：12 项回归及独立临时 home 流程通过；Codex/OpenCode 在空目录的原生接口均列齐九技能。Cursor/Claude 已核安装路径、链接与加载器，未观察已有会话菜单；未重载用户既有服务、未运行模型任务。其余 Agent 未发现当前安装，不按历史目录冒认已启用。保留配置、自定义冲突和旧回执；美元 token 成本未知，不代表产品 Pass。

## T20261115-k-init — 项目与空目录 AI 工程初始化

- 完成日期：2026-11-15。
- 完成结果：新增 `/k-init`、只创建缺失文件的初始化器与完整通用出厂骨架，接入产品设计和两仓；未知目标保持待澄清，空机队和未绑定角色，不复制真实项目历史。
- 产物：[技能](../skills/k-init/SKILL.md)、[产品设计](../../docs/project-initialization.md)、[初始化工具](../workflow/init-kstudio.py)、[B 交接](../evidence/T20261115-k-init/b/final-d70e8ebf/handoff.json)、[M 独立验收](../evidence/T20261115-k-init/m/acceptance.json)、[最终汇总](../evidence/T20261115-k-init/root/acceptance.md)。
- 验证与限制：20 项回归及独立真实流程通过；无 Git、中文空格目录可预览、补建并通过同步和 L3；重复执行、额外项目技能、配置/AGENTS/目标/活动波次/证据保护及损坏出厂包负例均验证。未重建真实两仓、未初始化 Git、未运行项目候选命令。最后整套回执另存，不复写此前验收；不表示产品验收，美元 token 成本未知。

## T20261115-k-task-scoped — 定向派工与全局规划分界

- 完成日期：2026-11-15。
- 完成结果：`/k-task` 只为当前任务选择相关角色，显式传递所选席位；`/k-plan` 保留完整编制评估。产品规范、路由及两仓技能同步。
- 产物：[k-task](../skills/k-task/SKILL.md)、[k-plan](../skills/k-plan/SKILL.md)、[技能规范](../../docs/conductor-skills.md)、[P18 范围](../../docs/full-seat-utilization.md)、[本次交接](../evidence/T20261115-k-task-scoped/d/handoff.json)。
- 验证与限制：两仓实际执行显式 `B` 仅输出 B，`B R` 仅输出 B/R；六份技能结构校验、三方原件与 Cursor 镜像一致，交付时两仓同步和 L3 通过。未改 helper 全局默认、业务波次、既有 `/k-review` 或 `/k-clean`；后续 `/k-init` 增量另存证据。不代表产品验收，美元 token 成本未知。

## T20261115-k-review — 验证优先设计与 /k-review、/k-clean 双仓落地

- 完成日期：2026-11-15。
- 完成结果：将信任分层、可执行纠错和验证优先接入 P20 产品设计；新增 `/k-review`，升级 `/k-clean` 的错误代码与垃圾清理流程；交付版本绑定检查回执、精确清理计划、负例与 CI，并同步 KStudio 和 Inkstone。
- 产物：[产品设计](../../docs/ai-engineering-review.md)、[评审技能](../skills/k-review/SKILL.md)、[清理技能](../skills/k-clean/SKILL.md)、[评审工具](../workflow/review.py)、[清理工具](../workflow/clean-kstudio.py)、[本次验收](../evidence/T20261115-k-review/root/acceptance.md)、[M 独立验收](../evidence/T20261115-k-review/m/acceptance.json)。
- 验证与限制：29 项回归及独立临时项目行为验收通过；三方工具、技能和规则同字节，两仓技能同步与配置校验通过。完整运行结果与时点见[最终验证记录](../evidence/T20261115-k-review/root/verification.json)；Inkstone 既有角色文件及测试探针红项单列。仅实时 cargo 分支补整体失败拒绝，旧 `--skip-tests` 缓存入口仍有证据边界。未执行真实清扫、应用构建或 Windows/Linux/VM 验收；未提交推送，不代表整产品 Pass，美元 token 成本未知。

## T20261115-k-wiki-main-publish — 发布 Wiki 与任务台账到 main

- 完成日期：2026-11-15。
- 完成结果：按授权提交 Wiki、任务台账及必要 AI 工程基础共 192 个文件，并正常快进推送至 `origin/main`；既有 15 个 main 提交一并发布，其余 46 个已修改路径与 25 个未跟踪路径原样保留。
- 产物：[功能提交 b71d75e](https://github.com/kense-labs/kstudio/commit/b71d75e848f6c35c139c297df03eceed03de82c1)、[发布回执](../evidence/k-wiki-main-publish/git-receipt.json)。
- 验证：干净索引导出中，14 项回归测试、L3 与 Wiki 构建通过；90 个 HTML 的 15142 条本地引用无错误，92 份打包原件字节一致。Root 独立查询远端，确认功能提交已位于 `origin/main`。
- 限制：既有 Git hooks 返回 0，但报告缺少 `lefthook`；已完成手工范围检查。未重复应用构建或运行时测试；Inkstone 不在此次 Git 发布范围，不据此宣称产品 Pass。本回执仅证明功能首推，不包含后续台账归档提交 SHA。

## T20261115-completed-task-ledger — 交付任务台账与产物追溯

- 完成日期：2026-11-15。
- 完成结果：交付“任务与产物”菜单与台账，回填本仓 17 项有回执或验收支持的历史；接入收工登记、并行单写入者和分任务保留旧验收规则。
- 产物：[任务台账](Tasks.md)、[Wiki 入口](README.md)、[生成器](../workflow/wiki-site.py)、[收工规则](../../AGENTS.md)、[短报规范](../../docs/agent-report-copy-format.md)、[空出厂模板](../../share/kstudio-project-skeleton/wiki/Tasks.md)、[回归测试](../../scripts/test_wiki_site.py)。
- 验证与限制：[本次验收报告](../evidence/k-wiki-task-ledger/acceptance.html)、[本次验证记录](../evidence/k-wiki-task-ledger/verification.json)记载 14 项回归测试通过；补本条前，两站本地引用检查均为 0 错误。Safari 已验证两站菜单、本条之前的历史任务产物、原 13 项测试报告和 Inkstone 真实交接 JSON 可打开。全局门禁另计：KStudio L3 通过；Inkstone L3 失败，并发工作流反复替换 `roles/B.md` 后缺少“有值才写”规则。本项仅完成 Wiki 台账交付，不表示应用产品 Pass，未重复应用或运行时测试。

## T20261115-k-wiki-menu-and-project-references — Wiki 菜单、内容与项目引用

- 完成日期：2026-11-15。
- 完成结果：保留白色 KRun 风格，优化用途分组与阅读层级；交付源码行号阅读页及站内原件打包，支持离线打开报告和图片。
- 产物：[生成器](../workflow/wiki-site.py)、[出厂生成器](../../share/kstudio-workflow-tools/wiki-site.py)、[Wiki 补充样式](../workflow/wiki-assets/wiki.css)、[回归测试](../../scripts/test_wiki_site.py)、[生成站点](site/index.html)。
- 验证与限制：[验收报告](../evidence/k-wiki-docs/acceptance.html)、[验证记录](../evidence/k-wiki-docs/verification.json)记载 13 项测试通过、两仓 132 个 HTML 的本地引用检查无错误；Safari 验证源码、PNG、带样式报告、窄屏目录与键盘操作。此项为生成器验证，未运行应用构建；源码页为构建时快照，未打包运行时网络请求或外部资源。

## T20261115-k-goal-native-form-no-boundary-expand — 目标表单与产品边界规则纠偏

- 完成日期：2026-11-15。
- 完成结果：将目标提问改为一题一原生表单，明确不扩产品边界；同步目标读取与技能。
- 产物：[k-goal 技能](../skills/k-goal/SKILL.md)、[目标读取工具](../workflow/progress-scan.py)、[D0017](decisions/D0017-k-goal-turtle-soup-one-form.md)。
- 验证与限制：[迁移回执](../migration/2026-11-15-k-goal-native-form-no-boundary-expand.md)。回执记载同步后 L3 PASS；不代表产品功能验收。

## T20261115-compact-short-report — 压缩席位短报格式

- 完成日期：2026-11-15。
- 完成结果：将短报首行聚合席位、机器、结果与代价，省略空字段；同步文档、工具和角色提示。
- 产物：[短报规范](../../docs/agent-report-copy-format.md)、[短报格式工具](../workflow/tty-fmt.py)。
- 验证与限制：[迁移回执](../migration/2026-11-15-compact-short-report.md)。回执记载 verify-ai-eng --level L3 PASS。

## T20261115-plain-work-order — 派工便签改为可读工单

- 完成日期：2026-11-15。
- 完成结果：将派工改为做/不要等人话字段，去除线框及刀/禁字段。
- 产物：[便签规范](../../docs/agent-report-copy-format.md)、[派工工具](../workflow/print-paste.sh)。
- 验证与限制：[迁移回执](../migration/2026-11-15-plain-work-order.md)。回执记载 print-paste、tty-fmt 输出检查及双仓技能同步；替代此前 TTY 线框样例。

## T20261115-military-brief-usd-p19 — 统一代价单位与规划前读短报

- 完成日期：2026-11-15。
- 完成结果：将代价统一为约美元 tokens；把 P19 教训要求接入角色、技能规则和检查工具。
- 产物：[代价规范](../../docs/token-cost-after-action.md)、[指挥提示](../workflow/waves/wave1-workflow-activity/roles/O.md)、[检查工具](../workflow/verify-ai-eng.py)。
- 验证与限制：[迁移回执](../migration/2026-11-15-military-brief-usd-p19.md)。回执记载双仓 sync 与 L3 检查；未单列命令退出结果。

## T20261115-tty-task-report-board — TTY 工单与进度输出落地

- 完成日期：2026-11-15。
- 完成结果：交付 TTY 工具、进度条和当时的短报模板，并同步本仓与出厂模板。
- 产物：[TTY 工具](../workflow/tty-fmt.py)、[D0023](decisions/D0023-tty-task-report-board.md)。
- 验证与限制：[迁移回执](../migration/2026-11-15-tty-task-report-board.md)。回执记载 L3 Pass；其中线框格式后来被可读工单任务取代。

## T20261115-ai-eng-resync-short-report-ops — 短报与七个技能入口再同步

- 完成日期：2026-11-15。
- 完成结果：同步作战短报要求及 k-task、k-progress、k-wiki 等技能和工具。
- 产物：[k-wiki 技能](../skills/k-wiki/SKILL.md)、[技能同步工具](../workflow/sync-k-skills.py)。
- 验证与限制：[迁移回执](../migration/2026-11-15-ai-eng-resync-short-report-ops.md)。回执记载已写入且 L3 可验；未提供独立运行结果。

## T20261115-p15-p18-resync-2 — 再次同步 P15–P18 与路径说明

- 完成日期：2026-11-15。
- 完成结果：同步产品修订与技能，明确出厂配置中的盘符为目标机器本地路径。
- 产物：[出厂配置示例](../../share/kstudio-config/config.kcl.example)、[技能同步戳](../workflow/SYNC-SKILLS.stamp)。
- 验证与限制：[迁移回执](../migration/2026-11-15-p15-p18-resync-2.md)。回执记载同步戳与 L3 PASS；当前戳可能已被后续同步更新。

## T20261115-p15-p18-resync — 同步全席利用率规则

- 完成日期：2026-11-15。
- 完成结果：将 P18 席位利用率写入产品文档、出厂技能规则与本仓同步入口。
- 产物：[全席利用率规范](../../docs/full-seat-utilization.md)、[技能规则](../agent-rules/k-skills.mdc)。
- 验证与限制：[迁移回执](../migration/2026-11-15-p15-p18-resync.md)。回执记载双仓同步与 L3 PASS。

## T20261115-p15-p17-full-land — P15–P17 技能与分支纪律落地

- 完成日期：2026-11-15。
- 完成结果：对齐技能、机队 connect/use 配置和禁止私开分支规则，生成可见技能镜像。
- 产物：[分支纪律](../../docs/git-branch-discipline.md)、[机队配置](../config.kcl)、[技能同步工具](../workflow/sync-k-skills.py)。
- 验证与限制：[迁移回执](../migration/2026-11-15-p15-p17-full-land.md)。回执记载本仓 L3 Pass 与技能已同步。

## T20261115-p15-p16-ai-eng-landed — 自举技能族与机队配置

- 完成日期：2026-11-15。
- 完成结果：交付本仓 k-* 技能、配置样例、sitrep、配置加载与同步工具。
- 产物：[技能规范](../../docs/conductor-skills.md)、[配置加载工具](../workflow/load-config.py)、[配置样例](../config.kcl.example)。
- 验证与限制：[迁移回执](../migration/2026-11-15-p15-p16-ai-eng-landed.md)。回执记录产物与闸门接入；未给独立退出结果，本次仅核对文件存在。

## T20261115-p10f-p14-ai-eng — 接替规则与第一性原理规划对齐

- 完成日期：2026-11-15。
- 完成结果：将接替与第一性原理引用写入 MANIFEST、指挥提示和合规检查入口。
- 产物：[MANIFEST](../MANIFEST.json)、[规划规范](../../docs/conductor-first-principles.md)、[接替规范](../../docs/conductor-elevation.md)。
- 验证与限制：[迁移回执](../migration/2026-11-15-p10f-p14-ai-eng.md)。回执列出 L3 验证命令，未给退出结果；不据此新增 Pass。

## T20261115-i-s-p13-landed — 增加研究员、参谋长与派工避冲突规则

- 完成日期：2026-11-15。
- 完成结果：将 I/S 职责及 P13 规则接入产品文档、通用席位与本仓 ADR。
- 产物：[派工避冲突规范](../../docs/assignment-conflict-avoidance.md)、[通用席位](../workflow/billets.json)、[D0011](decisions/D0011-investigator-and-chief-of-staff.md)。
- 验证与限制：[迁移回执](../migration/2026-11-15-i-s-p13-landed.md)。回执记载 L3 Pass，席位为 O/B/R/M/I/S/D。

## T20261115-p10e-p12-landed — 升席与机器环境提示落地

- 完成日期：2026-11-15。
- 完成结果：交付升席、机器提示文档，并接入 MANIFEST、角色提示和便签工具。
- 产物：[机器环境规范](../../docs/environment-prompt.md)、[升席规范](../../docs/conductor-elevation.md)、[派工工具](../workflow/print-paste.sh)。
- 验证与限制：[迁移回执](../migration/2026-11-15-p10e-p12-landed.md)。回执记载本仓 L3 Pass。

## T20261115-ai-eng-l3-landed — 完成本仓 AI 工程 L3 自举

- 完成日期：2026-11-15。
- 完成结果：对齐职责席位、角色提示、出厂模板、执行卡与 L3 声明。
- 产物：[MANIFEST](../MANIFEST.json)、[执行卡](../workflow/waves/wave1-workflow-activity/ROUND.md)、[合规检查工具](../workflow/verify-ai-eng.py)。
- 验证与限制：[迁移回执](../migration/2026-11-15-ai-eng-l3-landed.md)。回执明确写入当时的 L3 Pass；不表示 wave1 实现完成。

## T20261115-l3-conformance — 建立 AI 工程合规描述与席位注册

- 完成日期：2026-11-15。
- 完成结果：写入 billets 与 MANIFEST.ai_engineering，建立合规专文并对齐 Wiki 入口。
- 产物：[合规文档](../../docs/ai-engineering-conformance.md)、[通用席位](../workflow/billets.json)、[D0003](decisions/D0003-aril-role-ids.md)。
- 验证与限制：[迁移回执](../migration/2026-11-15-l3-conformance.md)。回执记录已写入文件并指向合规自检章节；未提供独立运行结果。

## T20261115-ai-eng-bootstrap — 建立本仓 .kstudio 工程根

- 完成日期：2026-11-15。
- 完成结果：按产品规划建立稳定核、扩展带与 Conductor 入口。
- 产物：[工程根说明](../README.md)、[工程使用说明](../ENGINEERING.md)、[MANIFEST](../MANIFEST.json)。
- 验证与限制：[迁移回执](../migration/2026-11-15-ai-eng-bootstrap.md)。回执为迁移说明；本次确认入口文件存在，未记录运行门禁或产品验收。

## 登记说明

这里记录有实际产物与回执支持的已交付任务。每个 H2 的 `T日期-slug` 是稳定任务 ID；新完成任务置于最前，保留旧记录。历史同日任务按可核对的演进关系整理，不补造小时级先后。

单人任务可在最终“完成”短报前自行登记；并行时由指定的 D/O 或台账写入者汇总真实交付，避免同时抢写。按本页格式记录任务 ID、完成日期、具体结果、可打开的产物和验证依据/限制。每项保留独立的任务验收路径；后续任务不得覆盖旧验收报告。证据不足的内容只能标为部分完成或未验证，不能补成完成记录。

历史产物链接指向当前文件，历史结论以对应回执或验收快照为准；旧格式可能已被后续任务取代。以下迁移项只证明控制面文件交付；L3 与 Wiki 验证均不等于应用产品 Pass。本仓 wave1 席位仍为 prompted，本页不将其实现或会合记为完成。
