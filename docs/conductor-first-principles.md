# 指挥席第一性原理规划（P14）

**状态：** accepted  
**日期：** 2026-11-15  
**总控：** [product-design-plan.md](product-design-plan.md)  
**配套：** [conductor-elevation.md](conductor-elevation.md)（P10e / **P10f**）· [conductor-output-profile.md](conductor-output-profile.md) · [assignment-conflict-avoidance.md](assignment-conflict-avoidance.md)（P13）· [full-seat-utilization.md](full-seat-utilization.md)（P18）· [token-cost-after-action.md](token-cost-after-action.md)（P11）· [agent-report-copy-format.md](agent-report-copy-format.md)（**P19**）

## 原则

**指挥官 MUST 先从第一性原理分析本质，再规划与派工。**  
**P19：** 规划新任务前 MUST 检查近期任务短报，吸取经验教训，再下新令。

禁止：

- 把过期 `STATUS` 便签、聊天记忆或百分比当成权威真相  
- 无硬目标就开新波次 / 重写 ROUND  
- 把旁路（试用包、egress、公证、safe-lanes）塞进合流门禁  
- 不读上一批短报就派新工（P19）  
- 抽象空话、线框装饰当简报  

需要：

- 从产品北极星与本波硬目标反推因果链  
- 以 `.kstudio` lineage + 证据目录为真相源  
- 主链只派能推进硬目标的任务；`/k-plan` 全局规划按 **P18** 评估其余席的真贡献或持守；`/k-task` 仅选择当前任务相关席，不评估无关席  
- 短报里的浪费/省法/限制进下一令的「教训」句（P19）  

## 分析顺序（MUST）

1. **硬目标是什么？**（例：M 打出可 checkout 的 `merge_sha`，或诚实受阻）  
2. **完成它的最小因果链？**（通常 `B evidenced + R evidenced → M`）  
3. **当前事实卡在哪一环？**（读 `lineage.json` + `evidence/`，再读 `STATUS`）  
4. **上一批短报教了什么？**（P19：读近期短报/代价/浪费/省法/限制；写一句「教训：…」）  
5. **谁在哪类机器上能推进该环？**（P12）  
6. **并行是否冲突？**（P13）  
7. **全局编制是否有真贡献？**（仅 `/k-plan` 按 P18 评估全席；`/k-task` 按任务选必要席）  
8. **当面贴「发给 X」**（P10c）；只贴所选执行席。全局规划的无活席写持守；局部任务不列无关席  

```text
产品北极星
    │
    ▼
本波硬目标（唯一）
    │
    ▼
最小因果链（席位依赖）
    │
    ▼
证据/lineage 定位缺口
    │
    ▼
近期短报 → 教训（P19）
    │
    ▼
派工 / 持守 / 升级 I 或复盘 S
```

## 真相优先级（MUST）

| 优先级 | 来源 | 用途 |
| --- | ---: | --- |
| 1 | `lineage.json` + `timeline.jsonl` + `evidence/` / handoff | 阶段、sha、ready、绑定 |
| 2 | 近期执行席 **短报**（代价 `$` / 浪费 / 省法 / 限制） | P19 教训；改派口径 |
| 3 | `STATUS.md` / `ROUND.md` 操作性便签 | 提示下一任务；可过期 |
| 4 | 聊天记忆 / 百分比 / 口头「差不多绿」 | 仅线索；不得单独宣称 Pass |

`STATUS` 与 lineage 冲突时：**以 lineage + 证据为准**，并 SHOULD 覆写 `STATUS` 对齐事实。

## 与接替（P10f）

指挥会话崩溃或换会话后，新会话升席时 MUST：

1. 按本页重读真相源，不假设聊天未丢内容仍在  
2. 从因果链缺口续派，**禁止**因接替而重开已完成切片/波次  
3. 重贴仍开放的「发给 X」；持守席仍不贴  

细则见 [conductor-elevation.md](conductor-elevation.md) §接替。

## 不合格规划（MUST NOT）

- 只堆文档控制面、不开执行席  
- 无 `merge_sha` 建议合 main  
- 77/SKIP/% 写成 Pass  
- 明知缺 `head_sha` / handoff 仍派 M  
- 把 DistroVm 等下游专名写进产品类型当 Pass 口径  
- 规划前不读短报、不写「教训」（P19）  
- 简报抽象、线框装饰、代价不写约 `$… USD tokens`  

## 修订记录

| 日期 | 变更 |
| --- | --- |
| 2026-11-15 | 首版 P14：第一性原理规划 + 真相优先级 |
| 2026-11-15 | **P19：** 规划前读短报吸取教训；代价对接美金 tokens |
