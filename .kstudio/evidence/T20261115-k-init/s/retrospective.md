# S 收口复盘：任务派工、初始化、本机技能激活

本次三切片已有实现与独立验收证据；不据此宣称全产品 Pass。S 仅阅读已有回执，未改源码、重跑测试或操作 HOME。

- **局部派工：** `/k-task` 只选择当前任务相关角色；`/k-plan` 才评估全项目席位。D 与 M 实测显式 B 只输出 B，B/R 只输出 B/R；这证明 helper 输出，未穷举模型选席行为。[D 回执](../../T20261115-k-task-scoped/d/handoff.json)、[M 验收](../m/acceptance.json)。
- **只补缺初始化：** 依据 README、清单与 CI 提取事实，候选检查不自动执行；未知目标留给 `/k-goal`。空机队、未绑定 planned 席位、空历史台账通过真实临时项目验证；既有目标、活动波次、配置、证据、AGENTS 与原生定制保留。B 的 20 项及 M 独立重跑均通过，无 Git 的空目录可过结构检查，版本评审仍拒绝假通过。[B20](../b/final-d70e8ebf/handoff.json)、[M20 与独立流程](../m/acceptance.json)。
- **本机入口：** Codex、Cursor、OpenCode、Claude Desktop 内置 Code 四类目标共 36 个链接，指向九份 canonical 技能；项目同名权威优先。R 的激活实现已由 M 以 12 项回归和隔离 HOME 流程验收。[激活验收](../../T20261115-agent-skill-activation/m/acceptance.json)、[M12](../../T20261115-agent-skill-activation/m/regressions.json)、[R 最终链接检查](../../T20261115-agent-skill-activation/r/activation-final-check.json)。

## 四项独立发现已转为执行约束

| 独立发现 | 已落地的防复发措施 |
| --- | --- |
| 额外项目技能遗漏 native 镜像，初始化后同步漂移 | 合并出厂与项目合法技能、资源、规则；保留正文并验证镜像与命令。 |
| 合法 JSON `[]` 的 lineage 引发未处理异常 | 写入前显式校验对象、数组及嵌套字段；坏包返回 JSON `blocked`，目标零写入。 |
| 显式 OpenCode 配置被无关的相对 XDG 默认值阻断 | 先选择实际生效的配置根，再验证该根；保留真实输入负例。 |
| 不完整出厂包只有一项技能仍能报告 ready | 写入前要求九个核心技能齐全，同时允许额外技能。 |

这些修复沉淀在 API/输入边界与真实负例中，减少重复依赖文字提醒。[初始化修复证据](../m/review.md)、[激活修复证据](../../T20261115-agent-skill-activation/m/review.md)。

## 证明范围与保留红项

Codex 原生 `skills/list` 已列齐九项且 enabled。OpenCode 在自有隔离服务的记录序列中列齐九个 k-*；该观察不构成通用启动屏障证明，也未观察同名 slash command。R 记录零模型请求、零 session，检查后终止自有服务，未 reload/restart 用户既有服务。M 只读核对了增量回执。[原生发现增量](../../T20261115-agent-skill-activation/m/native-discovery-addendum.json)。

Cursor、Claude 的安装路径、链接和 loader 有证据；未观察既有菜单，未证明已有会话热刷新。真实安装前缺少设置哈希基线，不能把隔离 fixture 的字节保留扩写成真实设置前后哈希验证。

Inkstone 最终集成快照仍记录 L3 四项现行业务角色指引错误；此前 peer 身份回归仍记录 10 项中 2 失败、1 报错。旧 cached coverage 入口仍可能从失败缓存提取 ok 行；此前修复只覆盖实时 cargo 总退出码。本次新增切片不消除或涂绿这些边界。[初始化最终集成](../m/integration-final.json)、[原评审保留项](../../T20261115-k-review/m/review.md)。

## 代价与记录

USD tokens 成本未知：缺少会话用量与核实单价，不填美元数或节省比例。本复盘复用已有回执，没有新增测试、模型任务或服务启动。

旧报告和增量报告分别保留；Tasks 与最新聚合回执由 root 单写。本报告不替代版本绑定的最终检查，不新增任务或自拟下一步。
