# 实现提示词 — 工作流 W3：Fleet 绑定（workspace · session · 提示词）

计划：[workflow-activity-bar-work-plan.md](workflow-activity-bar-work-plan.md) §2.3 / §4 W3。  
依赖：W2 角色板。总入口：[implementation-prompt-workflow-activity.md](implementation-prompt-workflow-activity.md)。

## 目标

对每个 **enabled 且已配置完整** 的角色（`agent_id` + `environment_ref` + 可解析提示词）：

1. 在用户选定的环境上创建或复用 workspace。  
2. 用用户选定的智能体（+ 可选 model）启动或复用 session。  
3. 注入提示词；「运行」页可 Attach。  

未配置完整 → 跳过并列出缺失项，**不要**改绑到其它机器/智能体。破坏性操作须确认。

## 可写

```write-paths
src/fleet/workflow*.rs
src/fleet/sessions/**
src/fleet/workspaces/**      # 仅调用/薄封装，不改无关语义
src/ui/workflow*.rs
src/mcp.rs
src/cli.rs
src/api.rs
docs/implementation-prompt-workflow-w3-fleet-bind.md
```

## 步骤

1. 默认 session+workspace；不按 OS 写死策略。  
2. `workflow_start`：只启动已配置角色；幂等。  
3. 模型旗标按所选智能体能力映射；未知则 hint，不换 agent。  
4. 冒烟用用户已有的两套绑定，不假设特定主机。  

## 禁做

静默默认环境/智能体；假 handoff；拟合某台机器。  
在 Conductor 会话里直接改业务源码（违反 P10）。

## 粘贴块

```text
按 docs/implementation-prompt-workflow-w3-fleet-bind.md 执行 W3。
仅启动已绑定完整的角色；禁止 fallback 默认机/默认 CLI。CLI≡MCP。无口令不推 main。短报。
```
