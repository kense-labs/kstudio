# /k-review 与 /k-clean 双仓交付验收

任务：T20261115-k-review。范围是 KStudio 产品设计、出厂技能与通用工具，以及 KStudio/Inkstone 的 AI 工程接线。

## 实际产物

- [P20 产品设计](../../../../docs/ai-engineering-review.md)：将代码/API/类型、静态约束、运行验证和人工判断分层；纠错优先沉淀为可执行约束。
- [k-review](../../../skills/k-review/SKILL.md)：源码与调用链审查、适用检查、版本绑定回执、失败与未验范围。
- [k-clean](../../../skills/k-clean/SKILL.md)：证实的错误代码、重复实现、死代码与垃圾清理；默认 dry-run，已有授权时按已审范围执行，源码改动由执行席承担。
- 通用工具与技能在 factory、KStudio、Inkstone 同字节；两仓各有项目检查配置与八个技能入口。

## 验证证据

- [B 最终交接](../b/final-bea7ff94/handoff.json)：29 项真实临时仓回归通过。
- [D 设计与技能验证](../d/verification-final.json)：技能结构、镜像及文档引用核验。
- [M 正式验收](../m/acceptance.json)与[独立评审](../m/review.md)确认本次请求切片可接受；另保留[独立集成核验](../m/final/integration-checks.json)、[清理行为](../m/clean-final-results.json)、[最终超时 worker 复测](../m/final/receipt-negative-results.json)。
- [出厂安装说明修正](../b/factory-readme-verification.json)：安装清单包含 review.py，清理执行需消费精确 plan。
- [S 复盘](../s/retrospective.md)：保留各次检查红/绿变化及成本边界。
- 最终运行结果写入本目录 verification.json；最终回执位于各仓的 ../final-review/receipt.json。旧回执保留，不能当成后续源版本的证明。

## 限制

Inkstone 既有业务角色文件存在并发改写，L3 曾红、绿、再红；本任务 15:14Z 的最终捕获中两仓 L3 均通过，Inkstone 仅测试探针身份复用回归失败。每次以实际回执为准，本任务没有修改该业务波次角色。不能据测试 helper 的失败推断应用 peer 准入被绕过。

本轮只为实时 cargo 测试分支补完整退出码拒绝逻辑；旧 check-coverage.py --skip-tests 的原始缓存日志入口仍缺完整结果与版本绑定，不属于已验证可信入口。

两仓未执行真实清理 apply、应用构建、安装包/桌面 E2E、Windows 或 libkrun 验收。普通派生 worker 的超时终止在 macOS 临时夹具验证；Windows taskkill 分支未实机验证。摘要仅用于发现漂移，不提供恶意伪造的签名认证。

未取得会话级 token 用量及核实单价，美元代价未知。

## 后续用户补充

原交付冻结后，用户要求 `/k-task` 只面向相关角色，完整编制规划留给 `/k-plan`。该增量单列 T20261115-k-task-scoped，保留本报告与所有原回执；后续源变化不反向改变本次捕获事实，也不能复用本次快照宣称新版本通过。
