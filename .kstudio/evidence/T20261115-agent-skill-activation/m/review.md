# M 独立验收：本机九技能激活

**结论：激活工具实现与入口部署可接受；全部原生 picker 就绪尚未建立证据。** 正式范围与限制见 [acceptance.json](acceptance.json)，不把 symlink ready 当作已有会话热刷新。

[12 项 supplied 回归](regressions.json) 独立实跑为 0；[临时 HOME 参数流程](independent-results.json) 实测四适配器 36 链接、dry-run/check 零写、重复幂等、设置/AGENTS 字节保留、原生自定义目录/坏链/父 symlink 保护、未知配置拒绝、额外技能支持。未修改系统 HOME/CODEX_HOME 或真实 native 设置。

M 复现并交 R 修复：显式 OpenCode 配置根被无关的相对 XDG 默认值拦截；不完整 factory 只有 1 个技能却报告 ready。当前 API 实测优先显式根，九核心缺任一均在写前拒绝；仍允许额外 k-*。见 [旧结果](activation-edge-before.json) / [最终独立结果](independent-results.json)。

M [只读核对真实安装](real-native-links-check.json)：本机检测到 Codex、Cursor、OpenCode、Claude Desktop 内置 Code 的 36 个全局链接均指向真实 factory，九技能正文具备先读项目同名权威且不递归的 bootstrap 规则；自定义项目技能和 native 镜像/资源另由初始化实跑验证。M 未发模型任务，故不声称已证明所有模型一定服从路由。

原生发现需分别报告：R 的 [Codex skills/list](../r/codex-native-discovery.json) 已在空目录列齐 9 enabled；Cursor/Claude 仅核对应安装路径与链接，未观察 picker 刷新；OpenCode 目录链接齐，但 R 的 catalog/command 探针仍空，持久服务探针遇到鉴权，I/R 仍在调查。此记录不把 OpenCode native catalog 就绪记绿，后续若有新证据应另存增量，不覆盖本记录。

真实配置安装前没有哈希基线；仅能证明 installer 的写域为缺失技能入口，且隔离 fixture 自定义设置字节保留，不能宣称真实设置前后哈希已核验。未热刷新既有会话，未操作 App/VM、远程/云 agent、Windows/Linux host，也未提交推送。生成/验证 token 与美元成本未知；Tasks 由 root 统一登记。
