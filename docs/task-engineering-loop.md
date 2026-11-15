# 有限、可恢复的任务工程循环（/k-loop）

**状态：** accepted  
**日期：** 2026-11-16  
**总控：** [product-design-plan.md](product-design-plan.md) · [技能](conductor-skills.md)（P15）· [验证优先](ai-engineering-review.md)（P20）

`/k-loop` 在 `/k-task` 的当前任务范围内，持续执行、验证和纠错。
它要完成真实工作；交付计划或便签后不得把尚可执行的任务留给用户手动推进。
轮次、总时限和停滞保护由本地工具强制记录，不能只靠提示词承诺不会死循环。
仅在用户明确要求执行或恢复某项任务的持久循环时启动；讨论、创建或修改技能不启动本项目任务。

## 1. 先限定任务，再持续执行

沿用 `/k-task`：只选当前任务需要的角色、写域、机器和具体验收。
不转成 `/k-plan` 全局排兵，不给无关角色安排任务或持守。
用户已有任务、修复及预算授权继续有效，不因每次迭代重复索要许可。
缺少必要平台、凭据、依赖或执行通道时，记录具体阻塞，不盲试。

O 保持只编排；实际产品代码交给相关 Implementer。
验证采用 `/k-review` 的真实命令、完整退出码和版本绑定证据。
人工纠错优先变成共享 API、类型、静态规则或能失败的测试。
循环不会赋予额外的代码写域、机器权限或产品边界。

## 2. 持久状态与工具边界

通用工具：`workflow/loop-kstudio.py`。
任务声明为 `kstudio.loop-spec.v1`，包含任务 ID、目标、相关角色、相对写域、
验收描述及已有 review 配置中的检查 ID；可声明有限的 limits。
状态保存在 `.kstudio/local/loops/<task-id>.json`，审计保存在独立的
`.kstudio/evidence/k-loop/<task-id>-UUID/`。

```bash
python3 .kstudio/workflow/loop-kstudio.py --root <repo> start --spec <task.json> --controller <controller-id>
python3 .kstudio/workflow/loop-kstudio.py --root <repo> status --run <task-id>
python3 .kstudio/workflow/loop-kstudio.py --root <repo> advance --run <task-id> --controller <same-id> --receipt <review-receipt.json>
python3 .kstudio/workflow/loop-kstudio.py --root <repo> feedback --run <task-id> --controller <same-id> --feedback <review-feedback.json>
python3 .kstudio/workflow/loop-kstudio.py --root <repo> stop --run <task-id> --controller <same-id> --reason blocked --detail <cause>
```

工具保存控制者、累计预算、已消费证据与终止原因；同一任务再次 start 是恢复。
声明不能在恢复时被悄悄修改；不能更换 ID 或另开 run 重置预算。
工具用非阻塞文件锁和原子状态更新保护检查点；不允许并行多个 controller 争同一任务。
status 返回已用轮次、累计/剩余时间及 next_action，读取时也核对总时限。
时限在工具控制点强制判定；工具不会常驻监视或硬杀未受控的外部模型会话。
它不启动模型、执行实现代码、发布 Git 或提供常驻调度器。
真正的工作由调用技能的 Agent 通过既有执行通道推进。

## 3. 每一轮必须推进或诚实结束

1. 读 checkpoint、lineage 与实际证据；每次实现、检查或评审动作前读 status，核对剩余预算及授权。
2. 根据当前失败，选一个能推进任务的最小实现动作。
3. 由相关执行席完成该动作；对外部工具使用有限超时，不超过剩余任务时间。
4. 跑适用检查并做源码语义审查；读真实失败，不只看“完成”文字。
5. 将新鲜 review 回执交给 advance，保留有效变化、失败类别及选择理由。
6. running 时继续推进；ready_for_review 时自动做适用的语义和用户流程审查。
7. 审查有真实问题时，将绑定当前来源的反馈交回同一 run，沿用预算继续修；验收或真正终止后保存短报。

检查全绿仍需对照语义目标、用户流程与未验平台。
若发现检查未覆盖的真实错误，尽量先加入已有检查中的拒绝负例；
不能通过放宽门禁或把问题藏进说明来取得绿灯。
无法验证必需性质时，记录 blocked，不把工具绿灯当任务完成。
若外部执行通道没有可用的有限超时/取消能力，也应 blocked；不承诺能中断任意既有会话。
持续工作时，每 60 秒内给用户一条有事实的进展；长工具调用也须分段等待和报告。

## 4. 代码层停止条件

默认上限为 20 轮、7200 秒、连续 5 次无有效进展、同类失败 5 次。
用户可在授权范围内设更长预算，但轮次和时限都必须保持有限正值。
恢复、会话更换或上下文压缩都沿用已消耗预算。

| 情况 | 处理 |
| --- | --- |
| 新鲜且适用的检查均绿 | `ready_for_review` 评审检查点；自动执行适用的语义审查 |
| 评审发现当前来源的真实问题 | 同一 run 接收拒绝反馈，再进入 running；预算、已消费证据和历史不重置 |
| 适用语义和用户流程验收已证实 | 接受反馈后 `task_accepted`，只表示本任务验收，不代表整产品 Pass |
| 环境、凭据、检查或权限条件不满足；退出 77 | `blocked`，说明缺口，不反复盲试 |
| 轮次/总时限耗尽、连续停滞、同类失败或 A/B 振荡 | 工具停止，保留原 run、证据和原因 |
| 用户取消 | stop 写入取消原因，结束当前任务推进 |
| 陈旧回执、同一回执回放、写域/控制者不匹配 | 拒绝伪进展，按工具结果停止或受阻 |

源 hash 改变、日志增加、重新描述旧成果都不算有效进展。
只有可核验的验证改善或已接受的具体子任务证据才有进展含义；
工具按其支持的证据判定，不接受 Agent 自报“有进展”。
`ready_for_review` 不是产品 Pass，也不是替语义审查签收。
它不是终态；已授权范围内的真实评审缺陷继续修复，不能只丢 diff 等用户接管。
反馈必须绑定当前来源，不能回放旧反馈或凭空接受目标。
`kstudio.loop-feedback.v1` 记录 task_id、accept/reject 决策、当前 receipt/source hash、
独立 review 报告路径及 hash、真实评审时间；reject 还记录稳定 finding ID、原验收 check ID 和问题。
两种决策都只在 ready_for_review 接收；receipt hash 取 state.last_receipt_sha256，
source hash 取 state.last_source，报告保存在项目 `.kstudio/evidence/` 中。
拒绝后，必须由关联检查的真实 failed 负例再到修复后的 passed，才能再次进入评审检查点。
接受时 findings 为空；反馈同样消耗累计轮次，修改报告不能制造进展。
终止后不得递归 `/k-loop`、自动改预算或创建另一个 run 来继续空转。

## 5. 宿主、授权与收口

只有宿主实际提供可验证的原生续跑能力时，才能在既有授权和有限预算内使用。
没有该能力时，在本轮持续推进并保存 durable checkpoint，供后续恢复。
不能承诺关闭宿主、断电或停止 CLI 后仍无人值守；不自动建立 cron、无限后台 Agent 或守护进程。
普通工程任务不自动创建某个宿主的原生 goal；用户明确要求该宿主能力时才按其规则使用。

循环本身不自动 commit/merge/push，也不每轮制造提交。
若用户已明确授权当前任务最终发布，语义验收后交 M 按既有授权统一执行，不重复审批。
收口记录实际改动、验收范围、终止原因、剩余限制及可取得的成本。
保存本任务独立回执；Tasks 仍由指定单一写入者登记，历史验收不覆盖。
