# R — k-loop 本机接入交接

R 已冻结并停止源码、全局入口和同步写入。激活器最低核心从 9 扩至 10，13 项隔离回归通过，包含缺少 `k-loop` 时写入前拒绝的负例。

四类已安装 agent 各有 10 个 canonical 技能，共 40 个入口；激活器只新增 4 条 `k-loop` symlink，原 36 个目标保持原样。全局 `--check` 退出 0。

Codex 原生 `skills/list` 在全新空目录列齐 10 个 enabled user 技能；OpenCode 在自有隔离 loopback 服务的同一空目录原生目录列齐 10 个技能。首次冷读为空的现象与后续成功结果均保留；没有重载用户既有服务。

| 宿主 | 原生调用 |
| --- | --- |
| Codex | `$k-loop` 或 `/skills` 选择 |
| Cursor / Claude Code | 原生 `/k-loop` 技能；既有会话菜单未观察 |
| OpenCode | 原生 skill 工具按 `k-loop` ID 加载；未宣称同名 slash 注册 |

两仓 13 个通用工具、10 份技能及 2 份规则均与 canonical 同字节；Cursor 技能和命令哈希已核。两仓同步、同步检查、L3 均退出 0。
Git index 字节与本席起工基线一致；未执行 index、HEAD、Tasks、提交或推送修改。

证据：[完整回执](verification.json) · [源码哈希矩阵](final-source-hashes.json) · [两仓接线](project-ten-skill-integration.json) · [安装结果](activation-summary.json) · [Codex 原生发现](codex-native-ten.json) · [OpenCode 原生发现](opencode-native-ten.json)。

本任务只创建并接入能力，没有启动任何真实工程 loop、spec 或 controller，没有发模型请求或创建 agent session。测试原生进程均已结束，用户既有服务保持原样。
旧 9 技能证据及发布备份未覆盖。美元 token 用量和单价不可得，未编造估算；后续台账与发布由 root/M 单写。
