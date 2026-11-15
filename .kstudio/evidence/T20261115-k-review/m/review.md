# M 独立验收 · T20261115-k-review

**结论：本次请求切片可接受。** 最终工具没有未修的阻断发现；这不代表整产品验收或两仓全绿。范围为 P20 产品契约、新 `/k-review`、增强 `/k-clean`、通用工具及两仓入口；两仓原有 dirty 应用工作不在本次源码结论内。精确来源见 [最终哈希](final/source-manifest.json)，机器为 macOS arm64。

## 已修并复验的问题

1. **检查超时后 worker 继续执行。** 原 `review.py:150–157` 只杀父进程。M 用真实 subprocess 复现 review 已退出 77，worker 随后仍写文件；B 已在 [review.py](../../../../share/kstudio-workflow-tools/review.py#L151) 以进程组终止修复。相同独立负例由旧红转新绿，新版仍诚实返回 blocked，延迟写入消失。证据：[旧负例](receipt-negative-results.json) / [新负例](final/receipt-negative-results.json)。
2. **自定义证据计划自引用、生成命令所有权与普通引用边界。** B 已修当前 plan 自引用；完整生成正文才可删，附加用户内容只 flag；普通 README 引用会阻止删除。[真实 subprocess 清理探针](clean-final-results.json) 全部断言通过：精确计划可消费且不扩大；内容/引用漂移、伪造源码/历史/已跟踪缓存、仓外符号链接均拒绝；用户备份和历史证据保留。apply 仅在临时项目。
3. **出厂安装入口遗漏。** README copy 清单已补 review.py，明确项目配置与强制精确 plan 语法。[实际复制与 JSON 示例配置检查](final/factory-install-check.json) 退出 0。

## 独立验证

- [29 项回归](final/regressions.json) 实跑退出 0，包括完整失败退出码、77、未运行、缺工具/平台、来源/日志漂移、命令参数非 shell、清理保护及 worker 超时负例。
- [两仓集成核对](final/integration-checks.json)：三通用工具、两技能和路由三方同字节；两仓 sync/check-config 均退出 0，各发现 8 个技能；KStudio L3 退出 0。
- [技能 forward-test](fixture-review.md)：按实际源码、CLI 调用者和正负例，发现模拟 notes 项目的越界读取；声明正例全绿而语义结论仍拒绝。随后给出根因/API 约束与可审代码清理方案，并实跑安全垃圾预览/临时 apply。模拟漏洞不归入 KStudio/Inkstone。
- 已读 D 的 P20/DDD/总控/技能与入口，约束优先级、人工纠错沉淀、先内循环再扩并行、检查/源码/L3/用户验收边界一致；未以关键词出现代替行为验证。

## 明确保留的既有红项与边界

- **Inkstone 当前 L3 退出 1**：现行业务 `roles/R.md` 缺少短报指引。本任务未改角色，也未为绿灯削弱门禁。
- Inkstone 接入前已存在的 peer 身份测试 **10 项中 2 失败、1 报错**，见 [R 的原始发现](/Users/roylin/code/inkstone/.kstudio/evidence/T20261115-k-review/r/peer-identity-findings.md)。M 已读实际 helper/测试；这不足以宣称真实应用 peer 准入被绕过。
- **旧 cached coverage 入口仍有限制。** `scripts/e2e/check-coverage.py:55` 的 `--skip-tests` 分支可从包含另一个 FAILED 的缓存提取 ok 行并打印 100% PASS。M 的[隔离真实 CLI 复现](legacy-coverage-path.json) 返回 0；该分支与 B 改前基线逐字一致。本轮只修实时 cargo 总退出码，不声称全入口可信。
- 最初 M 日志保留了 B 已声明解冻期间的第 26 项红例、尚未 sync 的 KStudio drift 和 Inkstone 业务角色波动；不把中间态当最终缺陷。旧 B/R whole-repo 回执不当成最后版本通过，root 将在台账写入后产生最终回执。
- 首次 `kstudio status --json` 返回 127（未安装命令），没有推断机器状态。没有每会话用量和核定模型单价，生成/验证 token 与美元成本均未知。

**未验：** Windows 进程树终止、Linux 运行环境、真实 App/桌面/VM/硬件与跨机流程；未在真实仓 apply、提交或推送。回执哈希只检测漂移，不提供恶意伪造或脱离进程组进程的隔离保证。Tasks 由 root 统一登记，M 只写本目录证据。
