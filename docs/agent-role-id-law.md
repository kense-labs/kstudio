# Agent Role Identifier Law（ARIL）v1

**状态：** accepted（产品规范）  
**日期：** 2026-11-15  
**总控：** [product-design-plan.md](product-design-plan.md)  
**配套：** [role-id-convention.md](role-id-convention.md)（速查）· [ddd-product-design.md](ddd-product-design.md)

本文是 **智能体角色 ID 的命名法则**：要求可跨仓互通、可口令粘贴、可审计迁移，并经得起长期演进。  
灵感深度对齐 **军事作战指挥（C2）的代码命名体系**——不是戏服化「军事风」，而是借用其已经过噪声信道与多单位协同考验的分层法。

规范性用语按 RFC 2119：MUST / MUST NOT / SHOULD / MAY。

---

## 0. 为什么军事 C2 是正确参照

战场与多智能体工程有同构压力：

| 压力 | 军事做法 | 工程同构 |
| --- | --- | --- |
| 信道短、易噪 | 简语 / brevity / 单音节呼号 | 1 字母 paste token、口头点名 |
| 人/平台常换，职责稳定 | **编制席位（billet）≠ 呼号（call sign）≠ 建制番号** | RoleSlot ≠ Binding ≠ Wave/Instance |
| 跨单位协同 | 大陆参谋编码（S1–S9）全球同义 | 跨仓 **同一字母 = 同一职责类** |
| 禁止把工具写进编制 | 席位不写「某型飞机」当职务名 | RoleID **禁止**编码机名/CLI/模型名 |
| 改编制要发令 | MTOE/改番号有命令与对照表 | 改字母语义 = **新波次 + alias 表** |
| 指挥与突击分离 | 任务式指挥：HQ 定意图，分队执行 | Conductor `orchestrate_only`，不写业务代码 |

**法则目标：** 让 RoleID 达到参谋席位码的地位——听到一个字母，任何编制都知道在问哪个 **职责类**；至于谁坐席、用哪台机、哪次会话，一律在别层。

---

## 1. 四层标识（MUST 分离）

军事对照与工程映射：

```text
┌──────────────────┬─────────────────────────┬──────────────────────────┐
│ 军事层            │ 含义                    │ KStudio / .kstudio       │
├──────────────────┼─────────────────────────┼──────────────────────────┤
│ 编制席位 Billet  │ 组织里的职责坑           │ RoleSlot + RoleID        │
│ 电台呼号 Callsign│ 本期通信身份（可轮换）   │ Binding.session / agent  │
│ 建制 Unit/UIC    │ 哪支部队/哪次任务编组    │ Wave / WorkflowInstance  │
│ 平台 Hull/Tail   │ 具体装备                 │ Environment（机/沙箱）   │
│ 人员/乘组 Crew   │ 谁在操作                 │ Agent × Model            │
└──────────────────┴─────────────────────────┴──────────────────────────┘
```

### 硬规则

1. **RoleID MUST 只标识编制席位（职责类）。**  
2. **RoleID MUST NOT 编码** Agent、Model、Environment、主机名、GPU、CLI 名、人名。  
3. **呼号级身份 MUST 只出现在 `binding`（或等价 SOI 表）。** 提示词模板 MUST NOT 预填具体呼号当默认席位。  
4. **UI MUST 主显示席位职称（Title）；RoleID 作徽章/电台简语。**  
5. **口令 / 粘贴路径 MUST 使用 RoleID**（例如 `roles/M.md`），不得用型号名当文件权威名。

一句话：**席位码稳定；呼号可轮换；平台可替换；人员可换班。**

---

## 2. 规范形式：单字母简语（Proword Form）

### 2.1 句法

- 权威 **RoleID MUST** 匹配：`^[A-Z]$`（恰好 1 个拉丁大写字母）。  
- RoleID **MUST** 大小写敏感地存为大写；展示层不得靠小写区分语义。  
- **禁止** 把多字母串（`conductor`、`merge`）当作权威 ID；多字母只可作 Title / duty 英文名 / 文档别名。

### 2.2 为何锁定 1 字母

| 军事理由 | 工程理由 |
| --- | --- |
| 简语在嘈杂网短、可复诵、冲突面小 | 粘贴块短；分支口令短；键盘/徽章一格 |
| 席位码与呼号长度分层，避免「长名当短码」 | 全名可读性交给 Title，不挤占 ID |
| 参谋字母/数字席位跨单位可点名 | 跨仓、跨波次口头：「问一下 M」= 合并席 |

### 2.3 发音

口头通信 SHOULD 使用 NATO 拼音字母读 RoleID（O→Oscar，B→Bravo…），避免 B/D/E/G 在噪声中混淆。  
文档与 UI 仍写单字母；拼音只用于人读。

---

## 3. 受控职责词表（CDV）与选字算法

### 3.1 原则

- 字母 **MUST** 来自 **受控职责词表（Controlled Duty Vocabulary, CDV）** 的助记首字母（或稳定次选助记），**MUST NOT** 按「第 N 个角色 → 字母表第 N 个」分配。  
- 顺序字母表（A、B、C 当「一号、二号、三号工兵」）是 **反模式**：等同给士兵发 1/2/3 号而不给军职规格。

### 3.2 选字算法（MUST）

1. 将席位职责归一到 CDV 词条（英文关键词，稳定、可翻译）。  
2. 取词条 **主助记字母**（通常是首字母）。  
3. 若该字母在 **本项目席位注册表** 已占用且语义冲突：  
   - 使用词条公布的 **次选助记**；或  
   - 另立 CDV 词条（须进注册表 + ADR），**禁止**静默抢占通用保留席。  
4. 写入 `lineage` / 模板 / `roles/<ID>.md` 文件名，三者 MUST 一致。  
5. 公布 `Title` 与 `duty`；ID 单独不承载长定义。

### 3.3 通用保留席（Universal Billets）

下列字母在 **默认作战编制** 中保留；产品出厂模板与跨仓协同 SHOULD 同义。  
未使用的保留席 MAY 在实例中省略，但 **MUST NOT** 挪用其字母去表示别的职责类。

| ID | CDV 关键词 | 席位职称（Title） | 军事类比（说明用） | `write_policy` |
| --- | --- | --- | --- | --- |
| **O** | **O**rchestrator / c**O**mmand | Conductor / 编排 | 指挥所 / 任务式指挥节点：定意图与同步，不代替突击分队挖战壕；**谁被用户叫来做规划，谁的会话呼号就坐上本坑**（P10e，见 [conductor-elevation.md](conductor-elevation.md)）；对外输出见 [conductor-output-profile.md](conductor-output-profile.md)；兵力（token）节约见 [token-cost-after-action.md](token-cost-after-action.md) | `orchestrate_only` |
| **B** | **B**uilder | Builder / 主实现 | 主攻分队（main effort） | `code_ok` |
| **R** | **R**emote / flank | Remote / 并行或异地实现 | 邻接/detached 分队，同目标不同轴 | `code_ok` |
| **M** | **M**erge / i**M**tegrate | Merge / 合并验收 | 巩固与会合点（link-up）/ 收拢 CP：吃齐可核查报告再宣告战役结果 | 胶水可写 |
| **I** | **I**nvestigate / **I**ntel | Investigator / **研究员** | 情报/研判分队：专攻**疑难杂症**；默认不上线，遇硬障碍按升级链召唤；旧码 **H** 为其别名 | `code_ok` |
| **S** | **S**taff / chief of **S**taff | Chief of Staff / **参谋长** | 参谋长：切片/波次**复盘总结**（态势、冲突教训、代价汇总）；不代替 O 派工，不代替 M 合流 | `docs_ok`（复盘区） |
| **D** | **D**ocs / recor**D** | Docs / 文档与目标 | 计划与战史记录（近 S5/史政）：改写入口与叙述，不冒充火力结果 | docs only |

口诀：**O 指挥 · B 主攻 · R 侧翼 · M 会合 · I 研究 · S 参谋 · D 史政。**

**战史别名：** **H**（Hard-case）→ 现行 **I**（研究员）。归档波次可保留 H；现行 HEAD MUST 用 I。

### 3.4 扩展席（Project Billets）

其余字母 MAY 由项目注册为扩展席，MUST 满足：

- 登记在项目 `.kstudio` 席位表（或扩展包贡献点）含：`id`、`cdv`、`title`、`duty`、`write_policy`、`aliases[]`  
- **MUST NOT** 覆盖 §3.3 通用保留席的语义  
- 推荐预留探索（非强制占用）：**V** Verify、**T** Test、**P** Protect/Policy、**X** eXperimental（仅本地，不得进出厂通用模板）  
- **H** 不再作新波次主码；仅作 I 的 alias

### 3.5 参谋编码的关系（非照搬数字）

大陆参谋制（S1–S9 / G/J/C）证明：**跨单位稳定的短码 + 语义职称** 可成为事实标准。  
ARIL 采用 **1 字母** 而非 `S3` 式数字，是为了：

- 粘贴与文件名更短；  
- 与「呼号/会话」层更清晰分离；  
- 避免与「阶段 1/2/3」序号混淆。

产品文档 MAY 在附录维护「CDV ↔ 参谋职能」对照，但 **权威协同码仍是单字母 RoleID**。

---

## 4. 稳定性、改号与别名（像改编制发令）

1. **波次内语义冻结：** 同一 `wave_id` 内，已公布 RoleID 的 CDV 语义 MUST NOT 偷偷更换。  
2. **改职责字母 = 改编制：** MUST 新开波次（或 bump 布局/合同主版本），并发布 **alias 对照表**（旧→新）。  
3. **归档波次** 可保留历史字母（如 `wave1-abcde` 的 A–E）作为战史；现行 HEAD MUST 用现行 CDV。  
4. **口头与文档** 在迁移窗口 MUST 写清「新 D = Docs，不是旧 Hard-case」。  
5. **升级链** `escalates_to` MUST 指向现行疑难席（默认 **I** 研究员；战史可写 H），MUST NOT 指向 Docs 席 **D**，MUST NOT 指向参谋席 **S**。

### 现行迁移表（ABCDE → 助记编制 → I/S）

| 旧席（战史） | 新席（ARIL） |
| --- | --- |
| O | O |
| A | **B** |
| B | **R** |
| C | **M** |
| D（旧疑难） | **H** → 再迁 **I**（研究员） |
| E | **D**（史政） |
| H（特遣） | **I**（研究员） |
| （新） | **S**（参谋长 · 复盘） |

口头提醒：新 **D** = Docs；**I** = 疑难杂症；**S** = 复盘总结；勿把 S 当合流、勿把 I 当史政。

---

## 5. 与 Binding / Lineage 的接合（SOI）

信号作业指令（SOI）启发：

| 字段 | 谁写 | 何时 |
| --- | --- | --- |
| `roles/<ID>.md` | 开波 / Docs | `prompted` 前 |
| `binding.{agent_id,model,environment_ref,session_id,bound_at}` | 编排者或启动器 | 进入 `bound` |
| `code` / `evidence` / `docs` | 各席按 write_policy | 阶段跃迁时 |
| `depends_on` / `escalates_to` | 编制设计 | 开波时冻结 |

**缺 binding 不得超过 `prompted`；** 不得把「默认 4090 / 默认某 CLI」写进席位文件冒充 SOI。

---

## 6. 一致性校验（可机器执行）

实现与门禁 SHOULD 校验：

1. `roles/*.md` 文件名字母 ∈ 本波 `lineage.roles[].role_id`  
2. 每个 RoleID 匹配 `^[A-Z]$`  
3. 通用保留席若出现，duty/write_policy 与 §3.3 相容（尤其 **O → orchestrate_only**）  
4. `escalates_to` 若非 null，目标席存在且宜为 **I**（研究员；战史 H 仅作 alias）  
5. `depends_on` 无环；Merge 席 **M** 的依赖应指向实现席（通常 B/R），不得依赖尚未 evidenced 的空头  
6. 提示词正文 MUST NOT 把 Environment/Agent 专名写成席位同义词

---

## 7. 合规级别

| 级别 | 要求 |
| --- | --- |
| **L0** | 单字母 RoleID + Title；席位≠绑定 |
| **L1** | L0 + 使用 §3.3 通用保留席语义 + lineage binding 分离 |
| **L2** | L1 + 项目席位注册表 + alias 迁移 + 机器校验（§6） |
| **L3** | L2 + 出厂模板/跨仓合同共用同一 CDV；扩展仅经扩展包贡献 |

KStudio 产品与 inkstone 实践目标：**L2 起算，向 L3 收敛。**

---

## 8. 反模式（MUST NOT）

- 用 A/B/C/D/E **仅表示开跑顺序**  
- RoleID = `W`（Windows）、`C`（Codex）、`G`（某 GPU 机）等平台/工具名  
- 权威 ID 用多词 slug，却在口头另发明冲突的单字母  
- 指挥席 **O** 直接改业务源码（破坏任务式指挥）  
- 合并席 **M** 用脏工作树冒充会合（无 `merge_sha` / 无证据）  
- Docs 席 **D** 与疑难席 **I**（旧 H）字母混用（迁移期尤甚）  
- 把 **S**（参谋长·复盘）当成合流 **M** 或指挥 **O**  
- 同一项目两波并行 HEAD 对同一字母赋予不同 CDV 却不发 alias 令  
- 明知写域冲突仍并行开 B/R/I（破坏 P13）

---

## 9. 业界标准取向（设计诚实性）

能成为事实标准的条件，本法则刻意满足：

1. **分层**（席位 / 呼号 / 建制 / 平台）——比单一「agent name」更可组合  
2. **短码可互操作**——对齐参谋码与航空/海军短标识传统  
3. **开放扩展 + 保留核**——像频率分配：保留段 + 地方段  
4. **迁移有令**——避免静默语义漂移  
5. **可机器校验**——标准必须能进 schema / CI  

本文件是 KStudio **产品权威**；下游仓只外链，不分叉改义。修订须改本页版本记录并同步合同描述。

---

## 10. 修订记录

| 日期 | 变更 |
| --- | --- |
| 2026-11-15 | v1：军事 C2 四层模型 + 单字母简语 + CDV + 通用保留席 O/B/R/M/H/D |
| 2026-11-15 | v1.1：通用保留席改为 O/B/R/M/I/S/D；H→I；新增参谋长 S（复盘） |
