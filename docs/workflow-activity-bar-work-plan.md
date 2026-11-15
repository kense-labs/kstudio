# KStudio「工作流」ActivityBar — 产品与开发计划

日期：2026-11-15（修订：隶属产品设计总控；多工作流；DDD；`.kstudio` 扩展带）。  
**本计划仅存本仓**；下游仓只允许外链。  
**总控：** [product-design-plan.md](product-design-plan.md)（阶段 B = 本文件 W0–W4）。  
**DDD：** [ddd-product-design.md](ddd-product-design.md)。  
**合同：** [layout](../contracts/kstudio-project-layout.v1.json) · [extension-pack](../contracts/kstudio-extension-pack.v1.json)。  
提示词：[implementation-prompt-workflow-activity.md](implementation-prompt-workflow-activity.md)。

**%≠Pass。无口令不 commit/push。**

---

## 0. 原则：抽象编排，不拟合库存

| 要抽象的 | 产品怎么表达 | 禁止 |
| --- | --- | --- |
| **角色** | 职责槽：实现 / 异地实现 / 合并验收 / 疑难 / 文档…（可增删改名） | 写死某主机名/GPU 为角色身份 |
| **智能体** | 运行时从用户 **agent 注册表** 绑定；模板默认未指定 | 模板指定某 CLI 为唯一默认 |
| **模型** | 可选字符串；未设则用该智能体自身默认 | 产品逻辑依赖某一 model id |
| **环境** | `environment_ref` → 用户舰队中的 machine；模板默认未绑定 | 模板写死某 machine_id |
| **提示词** | 相对 `repo_root` 或用户粘贴源 | 把某一仓库路径写进内核 |
| **工作流** | 用户可建 **多个** 独立实例；彼此绑定/运行态隔离 | 全局只允许一个板 |
| **主智能体** | Conductor：只编排；`write_policy=orchestrate_only` | Conductor 自己改业务源码 |

---

## 1. 可产品化的机制

1. **多工作流**：列表 → 新建 / 打开 / 复制 / 归档 / 删除  
2. **多角色并行** + 写域/依赖/升级边  
3. **提示词合同** 可版本化  
4. **handoff/证据** 驱动门禁  
5. **启动时** 才绑定：智能体 × 模型 × 环境  

KStudio 提供壳：环境列表、已装智能体、workspace/session——均为 **运行时目录**，由用户点选填入角色槽。

---

## 2. 与既有能力结合

| 机制 | 用法 |
| --- | --- |
| ActivityBar | 容器或侧栏页「工作流」 |
| Machines API | 「环境」下拉 |
| `AGENTS` 注册表 | 「智能体」下拉 |
| Workspaces / sessions | 执行面 |
| MCP≡CLI | `workflow_*` 同形 |
| 内置/用户模板 | `share/workflow-templates/*` + 用户默认模板 |

---

## 3. 产品定义

### 3.1 IA

```text
ActivityBar → [工作流]
  列表（多实例）
    → 打开某一工作流
      总览 | 角色板 | 运行 | 证据
  模板（管理默认模板 / 导入 / 另存）
```

### 3.2 多工作流与默认模板

| 概念 | 含义 |
| --- | --- |
| **WorkflowInstance** | 用户的一条工作流：标题、repo_root、角色职责副本、绑定、运行态 |
| **WorkflowTemplate** | 无绑定的职责蓝图（内置或用户另存） |
| **默认模板** | 用户偏好：`default_template_id`（出厂指向 `parallel-lanes-example`；可改为任意用户模板） |

**新建工作流：**

1. 用户点「新建」→ 从 **当前默认模板** 深拷贝职责（无 agent/environment）。  
2. 生成新 `instance_id`、默认标题（可改）、状态 `draft`。  
3. 可选：新建时改选「从某模板」覆盖默认。  
4. **自定义默认模板：** 设置页 / 模板页「设为新建默认」；另存当前实例职责为用户模板后亦可设为默认。

实例之间互不影响；可同时存在多个 `running`（资源允许时）。

### 3.3 角色槽（合同字段）

**模板角色（无绑定）：**

| 字段 | 含义 |
| --- | --- |
| `id` / `title` | 槽位标识与显示名 |
| `duty` | `orchestrate` / `implement` / `implement_remote` / `merge_verify` / `hard_case` / `docs_goals` / `custom` |
| `write_policy` | `orchestrate_only`（禁业务源码）/ `code_ok`；**`orchestrate` ⇒ 必须 `orchestrate_only`** |
| `prompt_path` 或 `prompt_uri` | 可空，启动前必填 |
| `depends_on[]` | 依赖其它角色 id |
| `escalates_to` | 可选升级边 |
| `evidence_glob` | 可选 |
| `branch_hint` | 可选分支提示（非环境） |

**实例绑定（用户填写）：**

| 字段 | 含义 |
| --- | --- |
| `agent_id` | 智能体；`null`=未指定 |
| `model` | 可选 |
| `environment_ref` | machine 等；`null`=未指定 |
| `workspace_policy` | worktree / reuse / cwd |
| `enabled` | 是否参与本轮 |

启动校验：enabled 角色须具备 `agent_id` + `environment_ref` + 可解析提示词；缺则「待配置」，不静默 fallback。

### 3.4 主路径

1. （可选）在「模板」设/改 **默认模板**。  
2. **新建** 工作流 ← 默认模板职责副本。  
3. 绑定仓库根；为各角色选智能体、模型、环境。  
4. 启动 → workspace/session。  
5. 证据/依赖门禁；可返回列表开另一条工作流。

---

## 4. 数据合同（草头）

```text
UserPrefs.default_template_id → 内置或用户模板 id

WorkflowTemplate.roles[]: 无 agent_id / environment_ref

WorkflowInstance[]:          # 多实例
  id, title, template_id_source, repo_root,
  roles[]（职责副本）, bindings[], state, created_at, updated_at

持久化（项目优先 · 稳定核）：
  <repo>/.kstudio/MANIFEST.json            # schema_version + extensions[]
  <repo>/.kstudio/workflows/…              # 产品多工作流实例
  <repo>/.kstudio/workflow/…               # 工程波次 HEAD/waves/lineage
  <repo>/.kstudio/evidence/ · wiki/ · lanes/
扩展带：
  <repo>/.kstudio/extensions/<id>/         # 模板/wiki/hooks 贡献；不改核语义
  <repo>/.kstudio/contexts/<bc>/           # 可选 BC 投影
  <repo>/.kstudio/local/                   # 本机覆盖（不入库）
用户全局（可选）：~/.kstudio/workflows/prefs.toml
详见 [ddd-product-design.md §5](ddd-product-design.md)。
```


状态机（每实例独立）：`draft → configured → running → blocked → verifying → done`（可再 `archived`）。

API 草头（CLI≡MCP）：

| API | 作用 |
| --- | --- |
| `workflow_list` | 列实例 |
| `workflow_create` | 从默认模板（或 `template_id`）新建 |
| `workflow_get` / `workflow_update` | 读写实例 |
| `workflow_delete` / `workflow_archive` | 删除/归档 |
| `workflow_list_templates` | 内置+用户模板 |
| `workflow_set_default_template` | 设新建默认 |
| `workflow_save_as_template` | 实例职责 → 用户模板（剥离绑定） |
| `workflow_set_role` / `workflow_start` | 绑定与启动 |

---

## 5. 开发波次

| Wave | 目标 | 提示词 |
| --- | --- | --- |
| W0 | 合同（多实例 + 默认模板 + 模板无绑定）+ MANIFEST/layout 对齐 + 本仓索引 | 主提示词 · [product-design-plan](product-design-plan.md) 阶段 A/B |
| W1 | 「工作流」壳 + **实例列表** + 新建入口 | [w1](implementation-prompt-workflow-w1-rail-page.md) |
| W2 | 角色板 + 模板管理（设默认 / 另存） | [w2](implementation-prompt-workflow-w2-role-board.md) |
| W3 | 仅对已配置角色启动 | [w3](implementation-prompt-workflow-w3-fleet-bind.md) |
| W4 | 证据 glob + depends_on 门禁 | 主提示词 §W4 |

### 可写 / 不可写

可写：本仓 `contracts/workflow-*` · `src/ui/workflow*` · `src/fleet/workflow*` · ActivityBar · mcp/cli/api · `share/workflow-templates/*` · 本目录提示词。  
禁止：写死示例机器/agent 为强制默认；在下游仓写 KStudio 产品计划正文；假 ready。

---

## 6. 出厂模板（仅职责）

`share/workflow-templates/parallel-lanes-example.v1.json`：出厂 **默认模板** 候选（ARIL 席位 O/B/R/M/I/S/D，prompt 空；H→I）。  
用户可改默认指向任意用户模板；历史 `krun-abcde` 仅为可选导入/战史示例，非强制出厂默认。RoleID 法则见 [agent-role-id-law.md](agent-role-id-law.md)。

---

## 7. 明确不做

- 产品默认选中某一 CLI 或某一 host  
- 把具体项目/主机/某 CLI 写进类型或校验逻辑  
- 未配置完整时静默 fallback  
- 全局单例工作流（必须支持多实例）  
- 在本仓修下游项目实现题  
- **主智能体（Conductor）编写/提交业务或产品实现代码**（永远禁止；实现只交给 Implementer 角色会话）  

---

## 8. 验收

- [ ] 计划与提示词 **只在本仓**；总控链到 [product-design-plan.md](product-design-plan.md)  
- [ ] 可创建 ≥2 个工作流实例且互不串绑定  
- [ ] 「新建」使用当前默认模板；改默认后新建跟新默认  
- [ ] 可将当前职责另存为模板并设为默认  
- [ ] 新实例角色无 agent/environment 预填  
- [ ] 绑定 UI 只列当前用户可用目录；缺绑定不能启动该角色  
- [ ] 无 `.kstudio` 时工作流空态可用；有 MANIFEST 时读稳定核  
- [ ] 未知 extension 忽略不崩  
- [ ] CLI≡MCP；无口令不推 main  
