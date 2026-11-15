# /k-review 与 /k-clean 落地复盘（S）

记录时间：2026-11-15T15:10:30.616867+00:00。机器：macOS 本机。范围：本任务 AI 工程设计、技能、通用工具及双仓接入。
美元 token 成本未知；没有会话级用量或已验证模型单价，不补造数字。

M 于 15:10:59Z 的[正式回执](../m/acceptance.json)判定本请求切片可接受，没有未修的新工具阻断；[独立评审正文](../m/review.md)保留全部范围与限制。该判定不代表整产品验收或两仓全绿。

## 已交付与已见证

P20 已进入 KStudio 总控、DDD、合规和技能目录；产品权威留在 KStudio，Inkstone 只做项目检查适配。
`/k-review` 先核实际源码和调用者，再跑声明检查、核验来源和日志；`/k-clean` 使用这些证据组织修根因和垃圾清理。
两者保留 O 只编排、B/R/I 改源码、M 组织验收的现有边界。

| 信任层 | 本轮实际实现或验证 |
| --- | --- |
| 代码/API | review 直接执行 argv；整体退出码控制检查结果；本地来源/config/platform/log 参与回执核验；实时 cargo 覆盖分支拒绝部分成功日志 |
| 可执行防错 | 未运行/77/缺工具/错误平台不通过；来源或日志变化拒绝旧回执；清理执行消费精确计划，内容/Git状态/引用变动即拒绝 |
| 删除边界 | 只对能确认的工具生成垃圾自动删除；用户自定义命令、未提交备份、历史证据、跟踪缓存、源码伪造路径及越界符号链接均保留或拒绝 |
| 负例和独立验证 | B 最终 29 项回归通过；M 独立复跑 29 项通过，并单独运行陈旧回执、篡改日志、超时 worker 及清理保护夹具 |
| 技能语义 | M 在隔离 notes 项目按技能执行，声明检查全绿后仍通过源码/真实调用者发现越界读取；模拟漏洞只属于夹具项目 |
| 人工余项 | 检查结果与源码语义审查、真实用户流程验收分别报告；不使用 PR 数或统一评分代替可靠性 |

依据：[B 最终实现回执](../b/final-bea7ff94/handoff.json)、[实时 cargo 退出码修复](../b/check-coverage.py.task-diff)、[M 独立回归](../m/final/regressions.json)、[技能 forward-test](../m/fixture-review.md)、[清理负例](../m/clean-final-results.json)。

## 独立审查带来的实际纠错

- 自定义命令即使保留生成器头，也可能包含用户正文。M 给出带用户附加内容的夹具，B 收紧工具所有权判断；最终只列 flag，apply 后正文仍在。对应回归包含 `test_generated_command_with_user_additions_is_only_flagged`。
- 初版检查超时仅终止父进程。M 原始夹具显示 `worker_wrote_after_timeout=true`；B 修正进程树清理并加入负例，M 最终夹具变为 `false`。原始与修复后证据分别保留：[修复前](../m/receipt-negative-results.json)、[修复后](../m/final/receipt-negative-results.json)。macOS 实测不等于已实测 Windows taskkill。
- 清理精确计划存放在本任务 evidence 中曾导致 apply 被自身计划引用阻挡。B 先留下失败回归，再修复；历史证据仍受保护。[原始红例](../b/clean-evidence-plan-before-fix.log)与[最终回归](../b/final-bea7ff94/regressions.log)分开保留。
- 出厂安装说明曾遗漏 review.py，并保留旧 apply 语法。验收修正复制清单、项目配置及精确计划说明；M [实际执行安装与配置烟测](../m/final/factory-install-check.json)退出 0。

这些纠错已进入代码和可失败的测试；没有仅追加“下次注意”的文字规则。

## 红绿结果的时间边界

| 证据批次 | 结果与解释 |
| --- | --- |
| B 初次 live 验证 | 技能镜像尚未同步，L3、review-run、review-verify 均退出 1；原记录未覆盖 |
| B 后续同步 | 本仓 sync 与 L3 退出 0；Inkstone sync 退出 0，L3 因 `roles/R.md` 缺短报指引退出 1 |
| R 接入回执，14:59Z | Inkstone L3 当次退出 0；6 项声明检查中 5 绿、peer 测试 1 红，整体仍 failed |
| M 独立检查，15:07:40Z | 两仓 sync/config 均退出 0、三方工具/技能/规则同字节；KStudio L3=0，Inkstone L3=1，再次报告相同 roles/R 缺短报 |

依据：[B 原始 live 回执](../b/verification-2fc140b3/verification.json)、[B 同步记录](../b/sync-final.json)、[R 初次 L3](../../../../../../inkstone/.kstudio/evidence/T20261115-k-review/r/integration-initial/results.json)、[R 当次回执](../../../../../../inkstone/.kstudio/evidence/T20261115-k-review/r/verification.json)、[M 独立集成记录](../m/final/integration-checks.json)。

本轮未接管或覆写 Inkstone 并发业务波次的角色文件。中途的绿不取消较晚的红，较晚的红也不反写旧回执；结论必须附来源快照与记录时间。

## Inkstone 保留的真实红项

R 接入前预检及后续 review 都保留 peer 身份回归失败：测试 probe 复用 helper 只比较 bundle ID，遗漏 version/revision；合法 JSON 的非对象形状会报错。
这是验证 helper 的可信度缺口，现有证据不证明真实应用 peer 准入被绕过。本任务未删测试、弱化断言或冒充业务修复。
依据：[R 发现](../../../../../../inkstone/.kstudio/evidence/T20261115-k-review/r/peer-identity-findings.md)、[R 评审范围](../../../../../../inkstone/.kstudio/evidence/T20261115-k-review/r/review.md)。

## 未验范围与证明边界

- 没有真实仓清理 apply、应用全构建、Windows/Linux 运行环境、libkrun/装机桌面 E2E，也没有替用户提交或推送。
- 实际源码清理能力经过隔离夹具的评审与派工方案验证；本任务没有顺带重构两仓业务代码或穷尽审查既有 dirty 改动。
- `check-coverage.py --skip-tests` 的旧缓存入口仍未验证完整退出码和版本；该路径基线已存在。本轮只修实时 cargo 分支，不把修复结论扩大到缓存分支。
- 本地 hashes 检测陈旧和意外改动，不提供抗恶意伪造签名或独立 runner 身份保证；进程组终止不构成脱离进程组 worker 的隔离保证。
- 29 项工具回归、L3、声明检查、源码评审和产品验收各有范围，不能相互替代。
- M 最终 acceptance 接受本请求切片；root 在台账写入后另取最终版本的两仓运行回执，旧 B/R 回执不被当成最终来源通过。

## 成本与已吸收教训

有用投入发生在可复现失败、正负例与独立复跑，实际修正了自定义命令保护和超时 worker 两类实现缺陷。没有数据支持生成/验证 token 比例或美元估算。
初次同步不齐导致额外失败运行；后续把同步、实现冻结和最终来源快照分开，保留每次结果，减少将过期回执误认成当前状态的风险。
同一业务角色文件并发变化导致 Inkstone L3 时红时绿；本轮选择按写域隔离并记录时点，避免以覆盖其他席文件的方式换取全绿。
已有共享工具、标准库、项目测试和同步路径承担实现；没有新增 UI、服务、证明器依赖或清理平台。真实节省金额未知。
