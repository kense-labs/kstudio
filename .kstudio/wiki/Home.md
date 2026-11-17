# Home — kstudio AI 工程鸟瞰

**仓：** kstudio（产品权威 + L3 自举）  
**HEAD：** 读 [`../workflow/HEAD`](../workflow/HEAD)  
**合规：** [docs/ai-engineering-conformance.md](../../docs/ai-engineering-conformance.md) · MANIFEST `ai_engineering.conformance=L3`

```text
docs/product-design-plan.md        产品总控（唯一权威）
docs/agent-role-id-law.md          ARIL 席位码
docs/conductor-output-profile.md   指挥简报（stc-answer × TTY）
docs/conductor-elevation.md        P10e：要规划者即指挥
docs/environment-prompt.md         P12：需机器则提示用户
docs/agent-report-copy-format.md   人话便签（发给/短报/交给）
docs/ai-engineering-conformance.md L0–L3 清单
.kstudio/workflow               工程波次 HEAD / billets / roles
.kstudio/workflows              产品多工作流实例 prefs
.kstudio/wiki                   本页 · Chronicle · Decisions
.kstudio/extensions             扩展带
```

## 近况（YOLO · 2026-11-17）

- Companion **浏览器** + **KUI**（W93–W109：iframe chrome + 原生 SearchField）；stable `KStudio Browser.app` 嵌套；**双架构 Developer ID DMG**（未公证）。  
- **总体目标仍 unmet**（Gatekeeper 干净默认安装仍需公证意图）。L3 绿 ≠ Pass。证据：`.kstudio/evidence/T20261117-yolo-*`。

## 原则（压缩）

1. 角色 ≠ 机器 ≠ 智能体；绑定在 lineage `binding`。  
2. RoleID = ARIL 单字母席位码（O/B/R/M/I/S/D；H→I）。  
3. O 永不写产品源码；输出默认终端友好简报。  
4. **当面贴「发给执行席」**（P10c）；跟指挥对话时不贴「发给 O」（P10d）。  
5. **要规划者即指挥**（P10e）：向谁要规划，谁升席。  
6. **需机器则提示**（P12）：派工写清 `机器：`；先选机器再开会话。  
7. **I 研究员（疑难）· S 参谋长（复盘）；派工避冲突（P13）**。  
8. 无证据不写 Pass。  
9. Token = 士兵生命；每任务复盘代价（P11）。  
10. 稳定核路径语义冻结；定制进 `extensions/`。

展开：[架构与流程图](Architecture.md) · [知识图谱](Graph.md) · [任务轨迹](Trajectories.md) · [Chronicle](Chronicle.md) · [Decisions](Decisions.md) · [ENGINEERING](../ENGINEERING.md)
