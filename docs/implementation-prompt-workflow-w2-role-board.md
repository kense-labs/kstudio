# 实现提示词 — 工作流 W2：角色板 + 模板（默认可自定义）

计划：[workflow-activity-bar-work-plan.md](workflow-activity-bar-work-plan.md) §3.2–§3.3 / §5 W2。  
依赖：W1 列表+新建可进。总入口：[implementation-prompt-workflow-activity.md](implementation-prompt-workflow-activity.md)。

## 目标

打开某一实例后：

1. **职责（模板侧）：** title / duty / prompt_path / depends_on / escalates_to — **不含**智能体与环境。  
2. **绑定（实例侧）：** `agent_id`、`model`、`environment_ref` — 从当前用户目录选择；默认空；未填「待配置」。  
3. **模板管理：** 另存为用户模板（剥离绑定）；**设为新建默认**（`default_template_id`）。

## 可写

```write-paths
src/ui/workflow*.rs
src/fleet/workflow*.rs
src/config.rs
contracts/workflow-board.v1.json
share/workflow-templates/parallel-lanes-example.v1.json
share/workflow-templates/*.json
src/mcp.rs
src/cli.rs
src/api.rs
docs/implementation-prompt-workflow-w2-role-board.md
```

## 步骤

1. 合同：Template 无绑定；Instance 可空绑定；Prefs 含 `default_template_id`。  
2. UI：职责编辑 + 绑定区；环境←machines，智能体←注册表。  
3. 禁止默认选中第一台机器或某一个 agent。  
4. API：`workflow_set_role`、`workflow_save_as_template`、`workflow_set_default_template`、`workflow_list_templates`。CLI≡MCP。  
5. 单测：另存剥离绑定；改默认后 `workflow_create` 用新模板；模板含 agent_id 则拒收或忽略。

## 禁做

启动 session（W3）；扫描 handoff（W4）。

## 粘贴块

```text
按 docs/implementation-prompt-workflow-w2-role-board.md 执行 W2。
角色板：职责与绑定分离；支持另存模板并设为新建默认。CLI≡MCP。无口令不推 main。短报。
```
