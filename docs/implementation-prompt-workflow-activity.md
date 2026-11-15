# 实现提示词 — KStudio ActivityBar「工作流」（总入口）

**状态：待跑 · 2026-11-15。**  
**产品总控：** [product-design-plan.md](product-design-plan.md)。  
**本波计划：** [workflow-activity-bar-work-plan.md](workflow-activity-bar-work-plan.md) · DDD：[ddd-product-design.md](ddd-product-design.md)。  
**仓根：** 本仓库 `kense/kstudio`。勿在下游仓写本产品规划正文。  
**用途：** 粘贴后按 Wave 推进；或跳转 W1/W2/W3。

无口令不 commit/push。样本≠Pass。

---

## 0. 角色

你是 **KStudio 工作流** 实现智能体：做 **多工作流实例** + 抽象多角色编排壳（职责 / 依赖 / 证据门禁）；智能体与环境仅在实例中由用户选择。不重造 agent 运行时。

```text
可写：本仓计划可写表 · contracts/workflow-* · src/ui/workflow* · fleet/workflow* · activity_bar · mcp/cli/api · share/workflow-templates/*
禁写：下游仓写本计划正文 · 写死某 machine/CLI 默认 · 假 ready · 无确认破坏性操作
硬约束：产品必须支持 Conductor write_policy=orchestrate_only（主智能体永不写业务代码）
```

---

## 1. 硬约束

1. 先读 `AGENTS.md`、计划 **§0 / §3.2 多工作流**、`activity_bar.rs` / `RailContainer`。  
2. 用户可建 **多个** `WorkflowInstance`；列表 / 新建 / 打开 / 删除（或归档）。  
3. **新建** ← 当前 `default_template_id` 深拷贝职责；默认模板用户可改。  
4. **模板不得含** `agent_id` / `environment_ref`（或必须为 null）。  
5. 启动前校验 enabled 角色绑定完整；**禁止**静默 fallback。  
6. CLI≡MCP。中文短报；禁止过程独白。

---

## 2. Wave 路由

| 条件 | 跳转 |
| --- | --- |
| 用户点 W1 / 壳+列表 | [w1-rail-page](implementation-prompt-workflow-w1-rail-page.md) |
| 用户点 W2 / 角色板+模板 | [w2-role-board](implementation-prompt-workflow-w2-role-board.md) |
| 用户点 W3 / 启动 | [w3-fleet-bind](implementation-prompt-workflow-w3-fleet-bind.md) |
| 「按计划执行」且 W0 未做 | 本文件 §3 W0→W1 |
| W4 | 本文件 §3 W4 |

---

## 3. 管线摘要

### W0 — 合同与索引

- `contracts/workflow-board.v1.json`：Template / Instance / Prefs（`default_template_id`）。  
- `AGENTS.md` 入口已指向本仓 docs。  
- 出厂模板：`share/workflow-templates/parallel-lanes-example.v1.json`。

### W1 — 壳 + 多实例列表

见 W1：ActivityBar/侧栏「工作流」→ 实例列表 +「新建」（用默认模板）。

### W2 — 角色板 + 模板管理

见 W2：职责/绑定分离；另存模板；设为新建默认。

### W3 — 启动

见 W3：仅启动当前打开实例中已配置完整的角色。

### W4 — 证据与门禁

- `evidence_glob` 由实例配置；依赖门禁可配置。  
- 最小 UI/API 测试：`workflow_create`×2 互不串绑；改默认后新建跟新模板。

---

## 4. 短报

```text
## KStudio 工作流 短报
BASE: <sha>
Wave: W?
结果: …
多实例: workflow_list / create …
默认模板: …
API: workflow_* …
未宣称: …
提交/推送: 未做
```

---

## 5. 粘贴块

```text
你只做 KStudio「工作流」ActivityBar 能力。强制先读本仓：
docs/product-design-plan.md
docs/ddd-product-design.md
docs/workflow-activity-bar-work-plan.md
docs/implementation-prompt-workflow-activity.md
AGENTS.md

多工作流；晚绑定；.kstudio 稳定核 + extensions；layout/extension 合同。
强制：主智能体 Conductor 永不写业务代码（orchestrate_only）；实现交给 Implementer 角色。
CLI≡MCP。无口令不推 main。中文短报。从 W0 开工。
```
