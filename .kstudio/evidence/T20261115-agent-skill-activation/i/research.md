# OpenCode 原生技能发现诊断（I）

**结论：本机 OpenCode 2.2.5 能原生发现全部 9 个 k-* 技能。** 早期空列表属于冷目录/插件注册尚未完成的观测，不能等同于安装失败。
R 在同一自有 loopback 服务、同一明确空目录中依次读到 skill=0、agent=7、skill=19；后者包含完整 9 个 k-*。[真实原生回执](../r/opencode-owned-server-discovery.json)记录零模型请求、零会话创建、目标未生成 `.kstudio`、用户服务未 reload/restart。I 读取并核对该回执，未另起服务或重复 HTTP 探针。

## 根因分层

| 层 | 已有证据与结论 |
| --- | --- |
| 上游 API 就绪竞态 | 本机二进制的 skill.list handler 直接读已注册 Map，没有等待 Plugin.awaitActivation；ConfigSkillPlugin 本身有扫描、真实路径解析与注册。官方现有 [#63221](https://github.com/anomalyco/opencode/issues/63221)描述相同 CLI 早读问题；[修复 PR #63222](https://github.com/anomalyco/opencode/pull/63222)仍待合入。 |
| 测试上下文 | `--standalone` 每次创建新私有服务，重复此命令仍是重复冷启动。官方 [#57524](https://github.com/anomalyco/opencode/issues/57524)已有同样复现。R 先前无认证的自有 persistent 探针未读到有效目录；不能用它证明普通目录、symlink 或 YAML 不受支持。 |
| 旧服务缓存/目录监听 | 上游 [#52701](https://github.com/anomalyco/opencode/issues/52701)及[#61410](https://github.com/anomalyco/opencode/issues/61410)记录新目录不触发监听的另一类问题。本任务未改动或重载用户旧服务，不把该已知问题认作本机已复现根因。 |

官方[技能文档](https://opencode.ai/docs/skills)支持 `~/.config/opencode/skills`，并支持 `.claude/skills`、`.agents/skills` 兼容源。R 最终返回的 k-* 路径来自原生全局目录；没有改技能正文、权限或换成包装命令才获得成功。

## 上游变更的时间边界

[#62569](https://github.com/anomalyco/opencode/pull/62569)曾让服务端 skill.list 等待插件；随后[#62796](https://github.com/anomalyco/opencode/pull/62796)恢复非阻塞目录，[#63040](https://github.com/anomalyco/opencode/pull/63040)只为受管理策略的入口恢复必要等待。
因此“某个服务端 PR 已合入”不等于本机这个 CLI 的单次冷读已可信；不能据此建议一个未验证的升级版本。

## 最小验证与 reload 边界

最小可靠观测是复用同一自有服务和显式相同 location，给插件注册一个有限等待窗口，再核对返回的技能 ID/来源；连续 `--standalone` 不提供这个条件。
R 的 `agent.list` 在成功列表之前出现，只证明本次时序，不能当成所有版本都等待完整插件激活的 barrier。未调用模型来“碰巧激活”。

本机原生 `opencode reload --help` 存在；二进制协议将它映射到 `POST /api/location/reload`。
该接口重建所有已加载 location，取消待决权限与表单，运行会话在后续步骤使用新服务；它不是无副作用的 skills-only 刷新。
此次无需 reload，未对用户既有服务执行。受控验证已成功，无需放宽权限、修改用户配置、停服务或重复安装。

## 证据与限制

[研究回执](research.json)保存 CLI help、二进制 SHA-256、可复核的 marker 字节位置、一手来源及 R 观测摘要；不保存认证信息。
I 只写本目录证据，未改产品正文、源码、HOME、Tasks 或服务状态。
本结论不声称用户已打开的 TUI/picker 热刷新，也不涉及未安装的 agent。美元 token 成本未知。
