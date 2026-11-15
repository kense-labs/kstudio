# 本机 coding agent 技能接入交接

R 已冻结源码和全局写入。四类已安装 agent 各接入九个 canonical 技能，共 36 个可逆 symlink；最终 `--check` 退出 0。新增 activation 工具及两仓镜像同字节，12 项隔离回归通过。

| Agent | 原生入口 | 验证边界 |
| --- | --- | --- |
| Codex CLI 0.169.0 | `$k-init`、`$k-review`，或 `/skills` 选择 | 原生 `skills/list` 在空目录列齐 9 个 enabled user 技能 |
| Cursor Agent / Cursor.app | `/k-init`、`/k-review` 等 | 官方路径、本机 loader 和 native symlink 已核；未观察现有会话菜单 |
| Claude Code 2.1.308（Desktop 内嵌） | `/k-init`、`/k-review` 等 | 内嵌 CLI 已执行版本/帮助确认；官方 personal symlink/原生 slash 能力及链接已核，菜单未观察 |
| OpenCode 2.2.5 | 原生 skill 工具按 `k-*` ID 加载 | 自有隔离服务的原生目录列齐 9 个技能；同名 slash command 未出现在 command catalog |

[完整验证](verification.json)包含全部路径清单、命令、结果和未验项。
[安装前清点](inventory-before.json)与[最终原生链接检查](activation-final-check.json)保留实际全局路径。
[Codex 原生发现](codex-native-discovery.json)与[OpenCode 原生发现](opencode-owned-server-discovery.json)均使用空目录，没有自动初始化项目或发送模型请求。

OpenCode 首次 API 读空属于本机版本的 catalog 激活时序现象。已保留早期空结果；后一份成功回执来自同一自有服务与同一显式位置，未重载或重启用户现有服务，也不把一次 metadata 调用宣称为通用 activation barrier。
同名原生调用形式见 [OpenCode invocation 回执](opencode-native-invocation.json)。

两仓九技能同步与 `--check` 均通过，KStudio L3 通过。Inkstone 的现行业务角色指引仍有红项，按记录时结果保留，R 未改角色或波次。
[两仓同步](project-nine-skill-sync.json)与[12 个通用工具镜像](final-tool-mirrors.json)独立留存。

个人配置、全局 AGENTS、登录与权限设置均未在本任务写域内。未采集真实 config/settings 的前后字节哈希；保留性依据实际写入清单及隔离 fixture，不能宣称完成了真实配置哈希审计。
未安装其他 agent CLI；Gemini/Antigravity 历史配置目录不被当作已安装证明。未声明旧会话菜单热更新或云端生效。
美元 token 用量及单价不可得，未编造估算。后续台账由 root 单写；R 不再修改源码、HOME 或两仓编排状态。
