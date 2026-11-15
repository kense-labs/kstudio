# KStudio 产品设计 — DDD 融汇

日期：2026-11-15。  
仓：`kense/kstudio`（产品计划只在本仓）。  
**总控：** [product-design-plan.md](product-design-plan.md)。  
配套：工作流 [workflow-activity-bar-work-plan.md](workflow-activity-bar-work-plan.md)；布局 [../contracts/kstudio-project-layout.v1.json](../contracts/kstudio-project-layout.v1.json)；扩展包 [../contracts/kstudio-extension-pack.v1.json](../contracts/kstudio-extension-pack.v1.json)。

**目标：** 用领域驱动设计把 KStudio 从「工具堆叠」收成 **边界清晰的产品模型**；UI/API/MCP 只是适配器。

---

## 0. 统一语言（Ubiquitous Language）

| 术语 | 含义 | 不是 |
| --- | --- | --- |
| **舰队 Fleet** | 用户可达的机器集合 | 某一固定主机名 |
| **环境 Environment** | 舰队中的执行场所（machine 等） | 「本机」特例类型 |
| **智能体 Agent** | 已注册、可启动的 CLI/运行时身份 | 角色职责本身 |
| **模型 Model** | 智能体可选参数 | 产品硬编码的唯一大脑 |
| **角色槽 RoleSlot** | 工作流内的职责位（duty） | 某台机器 / 某个厂商 CLI |
| **角色 ID RoleID** | 编制席位简语：恰好 1 个大写字母（ARIL） | 呼号、平台名、开跑序号 |
| **绑定 Binding** | RoleSlot × Agent × Model × Environment（运行时；呼号层） | 模板默认值 |
| **工作流模板 Template** | 无绑定的职责蓝图 | 一次具体执行 |
| **工作流实例 Instance** | 用户的一条可运行工作流 | 全局单例板 |
| **证据 Evidence** | 可引用的验收/handoff 产物 | 口头「做过了」 |
| **检查回执 CheckReceipt** | 绑定源码/配置快照、环境、命令、退出码与日志的执行记录 | 产品已验收 |
| **评审 Review** | 对指定范围的源码语义和验证证据所作判断 | 检查全绿或文件数量统计 |
| **波次 Wave** | 工程并行控制面中的一版角色树（`.kstudio/workflow`） | git 产品分支的替代品 |
| **项目知识 Wiki** | 衍进与决策叙事 | Pass 权威 |
| **主智能体 Conductor** | 编排者：计划、绑定、启动角色、读证据、更新编排元数据 | **实现者**；不写业务/产品源码 |
| **实现智能体 Implementer** | 绑定到 RoleSlot、允许改代码的会话 | Conductor |

禁止在核心模型里使用下游项目专名（如某 GPU 机、某仓路径）作为类型。  
**强制：** Conductor 的 `write_policy` 恒为 `orchestrate_only`（见 [product-design-plan.md](product-design-plan.md) P10）。  
**强制：** RoleID 遵守 [agent-role-id-law.md](agent-role-id-law.md)（军事 C2：席位≠呼号≠平台）。

---

## 1. 限界上下文（Bounded Contexts）

```text
┌─────────────────────────────────────────────────────────────┐
│                     KStudio Application                      │
│  UI / CLI / MCP  （适配器 · 同形）                             │
└─────────────┬───────────┬───────────┬───────────┬────────────┘
              │           │           │           │
              ▼           ▼           ▼           ▼
        ┌──────────┐ ┌──────────┐ ┌──────────┐ ┌──────────────┐
        │  Fleet   │ │  Agent   │ │Workspace │ │  Workflow    │
        │ Context  │ │ Catalog  │ │& Session │ │ Orchestration│
        └────┬─────┘ └────┬─────┘ └────┬─────┘ └──────┬───────┘
             │            │            │              │
             └────────────┴────────────┴──────┬───────┘
                                              ▼
                                    ┌──────────────────┐
                                    │ Evidence & Gate  │
                                    └────────┬─────────┘
                                             ▼
                                    ┌──────────────────┐
                                    │ Project Control  │  ← 主要落在 <repo>/.kstudio
                                    │ (.kstudio BC)    │
                                    └──────────────────┘
```

| 上下文 | 核心职责 | 聚合根（草） | 出站 |
| --- | --- | --- | --- |
| **Fleet** | 机器发现、在线、能力探测 | Machine | id → 他处引用 |
| **Agent Catalog** | 已装智能体、能力旗标 | AgentDescriptor | id → Binding |
| **Workspace & Session** | 检出、执行、附着 | Workspace, Session | 运行句柄 |
| **Workflow Orchestration** | 模板/实例/角色/依赖/启动校验 | WorkflowInstance, WorkflowTemplate | 调 Session；写 Evidence 引用 |
| **Evidence & Gate** | handoff/accept 索引、门禁谓词 | EvidenceIndex, GatePolicy | 只读证明 |
| **Project Control** | 仓内 `.kstudio`：波次、wiki、扩展包 | ProjectManifest | 持久化真相 |

### 上下文映射

- **Fleet → Workflow：** 只传 `environment_ref`（防腐：不把 SSH 细节泄漏进角色板）。  
- **Agent Catalog → Workflow：** 只传 `agent_id` + 可选 model 能力提示。  
- **Workflow → Workspace/Session：** 应用层服务「对已绑定角色启动」；失败不回写假 binding。  
- **Workflow → Evidence：** 门禁读 index/handoff，不解析下游测试框架内部。  
- **Review → Evidence：** `/k-review` 记录通用检查回执与语义结论；项目命令留在项目配置，内核不解析下游业务口径。见 [P20](ai-engineering-review.md)。  
- **Project Control：** 各上下文的 **项目级投影** 写入 `.kstudio`；KStudio 内核可无仓运行，但「跟仓编排」以 `.kstudio` 为共享内核（Shared Kernel 的窄子集）。

---

## 2. 工作流上下文内的模型

### 2.1 聚合

**WorkflowTemplate（无绑定）**

- 不变式：roles 不含 `agent_id` / `environment_ref`（或必须 null）  
- 实体：RoleSlot（id, title, duty, prompt_ref, depends_on, escalates_to, write_policy?）  
- `duty` 含 `orchestrate` | `implement` | `implement_remote` | `merge_verify` | `hard_case` | `docs_goals` | `custom`  
- **`duty=orchestrate` ⇒ `write_policy` 必须为 `orchestrate_only`**（主智能体；禁止业务源码写）

**WorkflowInstance**

- 根：Instance(id, title, template_source, repo_root, state)  
- 实体：RoleSlot 副本 + Binding（值对象）  
- 不变式：`enabled ⇒` 启动前 Binding 完整；状态机  
  `draft → configured → running → blocked → verifying → done|archived`

**GatePolicy（可属 Evidence 或 Workflow 领域服务）**

- `depends_on` 角色须 `evidenced`/`ready`  
- C 类 merge 角色须消费上游 `code.head_sha`
- 复用的评审回执须匹配来源、配置和环境；陈旧/未运行/77/SKIP 不通过
- `checks_passed` 仅描述已声明检查；语义审查和用户流程验收分别保留

### 2.2 领域事件（草）

| 事件 | 何时 |
| --- | --- |
| `WorkflowCreated` | 从默认模板深拷贝 |
| `RoleBound` | binding 写入 |
| `RoleStarted` | session 创建 |
| `EvidenceRecorded` | handoff/accept 入 index |
| `GateOpened` / `GateBlocked` | 依赖门禁 |
| `WorkflowArchived` | 归档 |

CLI/MCP/`timeline.jsonl` 均可订阅或投影这些事件，避免 UI 私有状态机。

### 2.3 应用服务（非 UI）

- `CreateWorkflowFromDefaultTemplate`  
- `BindRole` / `SaveAsTemplate` / `SetDefaultTemplate`  
- `StartConfiguredRoles`（跳过未绑定，列出缺失）  
- `RefreshEvidenceGates`

任务派工（`/k-task`）只投影当前任务选中的 RoleSlot，不遍历全编制。
全项目/下一轮的角色评估由 `/k-plan` 完成；此边界不增加模板或角色字段。

`/k-init` 属于 Project Control：从当前项目事实补建工程根，保留已有目标、绑定和历史。
其创建结果不迁移 Workflow 的运行阶段，也不产生验收结论。见 [项目初始化](project-initialization.md)。

`/k-loop` 在同一任务的选定 RoleSlot 内推进执行、验证与纠错，使用 Project Control
的持久检查点和 Evidence 回执；不是另一套全局排兵或常驻执行引擎。
循环 ready_for_review 与 Workflow/产品验收分别判断。见 [任务循环](task-engineering-loop.md)。

---

## 3. 与现有 KStudio 能力的对齐

| 已有机制 | 所属 BC | 注意 |
| --- | --- | --- |
| Machines API | Fleet | 下拉数据源 |
| `AGENTS` 注册表 | Agent Catalog | 下拉数据源 |
| workspaces / sessions | Workspace & Session | 执行面 |
| ActivityBar「工作流」 | 适配器 → Workflow | 不把编排逻辑写进控件 |
| MCP≡CLI | 适配器 | 同一应用服务 |

---

## 4. 战略设计要点

1. **核心域：** Workflow Orchestration + Project Control（跟仓编排）。  
2. **支撑域：** Fleet、Agent Catalog、Workspace/Session。  
3. **通用域：** 证据索引格式、JSON Schema 合同。  
4. **防腐层：** 下游 inkstone/KRun 的 accept 脚本、路径、% 口径 **不得** 进入 KStudio 类型；只通过 Evidence 引用与可选 extension pack 适配。  
5. **产品禁止项（与工作流计划一致）：** 拟合具体机器/智能体；未绑定静默 fallback；单例工作流；**Conductor 写业务代码**。

---

## 5. `.kstudio` 扩展性（产品必须遵守）

项目根 `.kstudio/` 是 **Project Control** 的持久化表面。布局必须 **可演进、可扩展、核心稳定**。

### 5.1 稳定核 vs 扩展带

```text
.kstudio/
  MANIFEST.json              # 声明 schema_version、启用的上下文、扩展包
  README.md / ENGINEERING.md # 人读入口（可选）
  core/                      # 【可选别名】或直接顶层保留下列稳定目录：
  workflow/                  # 稳定核：工程波次 HEAD/waves/lineage
  workflows/                 # 稳定核：产品多工作流实例
  evidence/                  # 稳定核：证据索引
  wiki/                      # 稳定核：衍进与 ADR
  lanes/                     # 稳定核：旁路策略（可空）
  extensions/                # 扩展带：第三方或项目包（见 §5.2）
  contexts/                  # 扩展带：可选 BC 投影/适配器数据
  schema/                    # 扩展带：项目覆盖的 JSON Schema（可选）
  local/                     # 永不提交：本机覆盖（gitignore）
```

**规则：**

| 规则 | 说明 |
| --- | --- |
| **稳定核路径不改语义** | `workflow` / `workflows` / `evidence` / `wiki` 的名字与主职责跨小版本保持 |
| **扩展只加不占核** | 新能力进 `extensions/<id>/` 或 `contexts/<bc>/`，禁止改核目录含义 |
| **MANIFEST 声明** | `extensions[].id` + `contributes`；未知扩展 → 忽略并提示，不崩 |
| **合同版本** | `schema_version`；读方兼容 N 与 N-1 |
| **local/ 隔离** | `*.local.json` / `local/**` 不入库 |

### 5.2 Extension Pack（贡献点）

`extensions/<id>/extension.toml`（草）：

```toml
id = "inkstone.krun-parallel"
version = "1"
api_version = 1

[[contributes.templates]]
path = "templates/parallel-lanes.json"

[[contributes.wiki_namespace]]
path = "wiki"

[[contributes.evidence_roots]]
# 仅声明额外索引根；大文件仍可在仓外路径由 index 引用
path = "evidence"

[[contributes.hooks]]
on = "workflow.gate"
script = "hooks/gate.sh"   # 可选；默认关闭，需用户显式启用
```

KStudio 只识别 **已文档化的贡献点**；未识别键忽略。禁止扩展直接改写他包文件。

### 5.3 上下文目录（可选投影）

`contexts/<name>/` 用于 BC 在项目侧的只读/缓存投影（如 fleet 快照），**不是**第二套工作流引擎。  
跨上下文引用坚持 **ID + 防腐 DTO**。

---

## 6. 实施顺序（产品）

| 序 | 项 | 说明 |
| --- | --- | --- |
| 1 | 合同 | `kstudio.project-manifest` + extension 贡献点 schema |
| 2 | 读路径 | KStudio 打开仓时加载 `.kstudio/MANIFEST` + 稳定核 |
| 3 | Workflow BC | 多实例 + 晚绑定（既有工作流计划 W0–W4） |
| 4 | Extension 加载 | 发现 `extensions/*`，合并模板列表 |
| 5 | Wiki/Evidence 只读视图 | ActivityBar 链到项目知识与门禁 |

---

## 7. 验收（设计层）

- [ ] 术语表与 UI 文案一致（角色≠机器）  
- [ ] 内核类型无下游项目专名  
- [ ] `.kstudio` 稳定核可无扩展包工作  
- [ ] 增加 extension 不需改稳定核路径语义  
- [ ] 未知 extension 安全忽略  

---

## 8. 相关

- [product-design-plan.md](product-design-plan.md)（总控）  
- [ai-engineering-review.md](ai-engineering-review.md)（P20：验证优先、可执行纠错与评审）  
- [workflow-activity-bar-work-plan.md](workflow-activity-bar-work-plan.md)  
- [../share/kstudio-project-skeleton/](../share/kstudio-project-skeleton/)（空仓骨架）  
- 下游示例布局仅作实践参考，**非**产品类型来源  
