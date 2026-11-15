# AI 工程技能整套交付与本机激活

本报告聚合四个独立任务，保留此前所有验收、失败和运行时点。

## 已交付

1. [验证优先设计与评审/清理](../../T20261115-k-review/root/acceptance.md)：P20、`/k-review`、证据清理流程、29 项保护回归及独立行为验证。
2. [定向派工](../../T20261115-k-task-scoped/d/handoff.json)：`/k-task` 只面向相关角色；`/k-plan` 继续做全局编制规划。实际单席和双席输出已核验。
3. [项目初始化设计](../../../../docs/project-initialization.md)与 [M 验收](../m/acceptance.json)：`/k-init` 默认预览，授权后仅补缺；20 项回归与独立无 Git、中文空格路径及已有项目流程通过。
4. [本机激活验收](../../T20261115-agent-skill-activation/m/acceptance.json)与[原生发现增量](../../T20261115-agent-skill-activation/m/native-discovery-addendum.json)：12 项回归、独立临时 home 保护测试及实际四类 Agent 的 36 个原生链接。

全部九技能：`k-init`、`k-status`、`k-progress`、`k-plan`、`k-task`、`k-goal`、`k-wiki`、`k-clean`、`k-review`。

全局入口指向 KStudio 出厂权威；项目有对应 `.kstudio/skills` 时按项目正文执行一次，不递归，也不静默初始化无关项目。新增工具不安装依赖、启动模型或改 Git 历史。

## 本机原生发现

- Codex：[原生空目录发现](../../T20261115-agent-skill-activation/r/codex-native-discovery.json)列齐九个 enabled 技能。
- OpenCode：[自有隔离服务实测](../../T20261115-agent-skill-activation/r/opencode-owned-server-discovery.json)在同一空目录最终列齐九个 k-skills；首读为空的旧记录保留，不把中间 metadata 调用当成确定的激活屏障。未重启或 reload 用户既有服务。
- Cursor Agent、Claude Desktop 内置 Claude Code：已核原生路径、链接和加载器，未观察现有菜单或会话热刷新。
- [I 调查](../../T20261115-agent-skill-activation/i/research.md)区分原生 API 冷启动就绪与旧服务缓存；本次无需重载用户服务。

原生调用形式按宿主：Codex 使用 `$k-init` 或 `/skills` 选择；Cursor/Claude 使用各自原生技能入口；OpenCode 可由 native skill 工具加载。不能把所有宿主都描述成相同的 slash picker。

## 版本、证据与限制

出厂、KStudio、Inkstone 的九份技能及十二个通用工具已核同字节。两仓九技能同步通过。最终整套项目检查与回执核验写入本目录 `verification.json`，每仓回执位于本任务 `final-review/receipt.json`；记录台账后再捕获，不复用此前版本。

本次没有修复 Inkstone 正在进行的业务波次：其角色规则、测试探针身份回归等既有红项，以最终回执逐项呈现。旧 `check-coverage.py --skip-tests` 缓存入口仍缺完整退出码/版本证据，本轮只修实时 cargo 分支。

未实际清扫或重建两仓、未运行应用或真实 Windows/Linux/libkrun/装机 E2E；未提交推送。初始化器的原子发布依赖目标文件系统硬链接支持。哈希用于发现漂移，不是签名或沙箱保证。Codex/OpenCode 的发现验证没有模型请求或会话创建，不能据此声称所有现有 picker 已刷新。

美元 token 成本未知：没有会话用量及已核单价仪表。收口复盘另存 `../s/retrospective.md`。
