# 实现提示词 — 工作流 W1：壳 + 多实例列表

计划：[workflow-activity-bar-work-plan.md](workflow-activity-bar-work-plan.md) §3.2 / §5 W1。  
总入口：[implementation-prompt-workflow-activity.md](implementation-prompt-workflow-activity.md)。

## 目标

用户能进入「工作流」，看到 **实例列表**，并可 **新建**（从当前默认模板拷贝职责）。不破坏「开发 / 运行时」切换。

**优先：** `RailContainer::Workflow`（ActivityBar 第三图标）。  
**MVP 可：** `MainNav::Workflow` + `WorkflowPage` 枚举便于升格。

## 可写

```write-paths
src/ui/activity_bar.rs
src/ui/runtime.rs
src/ui/root.rs
src/ui/workflow*.rs
src/fleet/workflow*.rs       # list/create 最小存储可放这里
src/config.rs                # prefs.default_template_id 若落配置
src/mcp.rs
src/cli.rs
src/api.rs
contracts/workflow-board.v1.json
share/workflow-templates/*
docs/implementation-prompt-workflow-w1-rail-page.md
docs/workflow-activity-bar-work-plan.md   # 仅进度一行
```

## 步骤

1. 读 `activity_bar.rs`、`RailContainer`、`Route`。  
2. 加「工作流」入口；`labels::WORKFLOW = "工作流"`。  
3. 首屏：**实例列表**（空态文案）+「新建工作流」按钮。  
4. `workflow_create`：读 `default_template_id`（缺省 `parallel-lanes-example`）→ 新 instance；打开后可进占位总览。  
5. API：`workflow_list` / `workflow_create`；CLI≡MCP。  
6. 手工：开发↔运行时↔工作流；新建两条不冲突；短报。

## 禁做

完整角色板编辑（W2）；真启动 session（W3）；在下游仓写计划。

## 粘贴块

```text
按 docs/implementation-prompt-workflow-w1-rail-page.md 执行 W1。
做出可进入的「工作流」壳 + 多实例列表；新建用默认模板。无口令不推 main。短报。
```
