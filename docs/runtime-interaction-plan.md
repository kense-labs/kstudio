# KStudio 运行时页面交互优化计划

- 编制：2026-11-11 12:26
- 范围：`src/ui/runtime.rs` 的 13 个 `RuntimePage` 及其详情子页、弹窗、工具栏
- 性质：**规划文档**，不含代码改动；每项给出现状证据、目标、改动位置、验收方式与风险
- 依据：`docs/runtime-mechanisms-report.md`（56 个机制视图逐张分析）、`docs/app-e2e-report.md`、`scripts/e2e/action-contract.json`

## 0. 基线（先说清楚站在哪里）

| 指标 | 当前值 |
|---|---|
| 页面 | 13 个 `RuntimePage`（Overview / Boxes / Compose / Pool / Images / Snapshots / Network / Volume / Builds / Activity / Events / System / Commands） |
| `runtime.rs` | 6586 行；`on_click` 70 处、`Button::new` 48 处、`empty_state` 17 处 |
| 全 `src/ui` | `on_click` 502、`Button` 311、`tooltip` 131、`empty_state` 33（仅 6 处带 CTA） |
| 视觉证据 | 56 个 `mechanisms` 视图，0 issues / 0 黑屏 / 0 组重复帧 |
| 动作契约 | 47 个，**15 个接入 UI、32 个仅契约**；按页：`services` 13/13、`schedules` 2/3、**`runtime` 0/2**，其余 10 页 0 |
| 门禁 | 8 套；`check-actions` 74 contracts / 20 forbidden；`check-copy-feedback` 19/19 |
| Rust | 403 passed / 3 个既有环境失败 |
| 工作区 | **40 个文件未提交**（27 改 + 13 新），是当前最大的工程风险 |

**已完成、不要重复规划**：通知分级与常驻语义、危险动作确认具体化、空态 CTA（镜像/最近构建 2 处）、共享常量、深链直达、AX 快照重试、黑屏判定、状态预置层、Toast 全局通道与 11 处复制反馈、构建详情三个 Tab、`exec_output`/`detail_loading` 可见性、分页控件置顶、弹窗 footer 固定、通知卡横向布局与置顶、复选框共享组件。

## 1. 交互维度定义

| 代号 | 维度 | 具体交互 |
|---|---|---|
| **N** | 导航与选中 | 侧栏切页、行选中、详情路由、`RuntimeDetail` 六种类型、返回 |
| **S** | 搜索与筛选 | query、搜索框渐进展开、box_filter、event_kind、清除/收起 |
| **T** | 表格 | 排序、分页、显示全部、行菜单、批量勾选、列宽 |
| **D** | 详情与 Tab | Box 三 Tab、Image 四 Tab、Build 三 Tab、Compose 服务、Network/Volume inspect、详情宽度 |
| **A** | 动作与确认 | 7 类 ActionDialog、Run 表单 16 字段、Confirm 卡、批量动作、busy |
| **F** | 反馈 | 窗口 Toast、运行时通知卡、操作日志、错误卡、成功/失败文案 |
| **E** | 状态 | 空态、加载、错误、订阅暂停、日志跟随、读取中 |
| **K** | 键盘与无障碍 | Esc、Tab 焦点链、⌘F/⌘C、VoiceOver、快捷键提示 |

## 2. 13 页交互矩阵

图例：✅ 已截图验证且行为完整 ｜ ⚠️ 部分可用但有缺口 ｜ ❌ 缺失或未接入

| 页面 | N | S | T | D | A | F | E | K | 主要缺口 |
|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|:-:|---|
| Overview 概览 | ✅ | ⚠️ | — | — | ⚠️ | ✅ | ✅ | ❌ | 指标卡不可下钻；无 Tab 焦点链 / VoiceOver |
| Boxes 容器 | ✅ | ✅ | ✅ | ✅ | ⚠️ | ✅ | ✅ | ❌ | 批量删除无撤销；动作未走确认契约 |
| Compose 项目 | ✅ | ⚠️ | ⚠️ | ✅ | ⚠️ | ⚠️ | ⚠️ | ❌ | 服务列表空态无 CTA；批量操作缺 |
| Pool 预热池 | ✅ | ❌ | ⚠️ | — | ⚠️ | ✅ | ✅ | ❌ | 无搜索/排序；池操作只弹窗无确认 |
| Images 镜像 | ✅ | ✅ | ⚠️ | ✅ | ⚠️ | ✅ | ✅ | ❌ | 详情空态无 CTA；拉取/清理未走契约 |
| Snapshots 快照 | ✅ | ⚠️ | ⚠️ | — | ⚠️ | ⚠️ | ⚠️ | ❌ | 恢复动作破坏性但确认偏弱 |
| Network 网络 | ✅ | ✅ | ✅ | ✅ | ⚠️ | ⚠️ | ⚠️ | ❌ | `inspect` 空态纯文字 |
| Volume 卷 | ✅ | ✅ | ✅ | ✅ | ⚠️ | ⚠️ | ⚠️ | ❌ | 分页已置顶但未持久化；批量删除无撤销 |
| Builds 构建 | ✅ | ✅ | ⚠️ | ✅ | ⚠️ | ✅ | ✅ | ❌ | 步骤 Tab 已修；构建重跑/取消缺 |
| Activity 活动监控 | ✅ | ❌ | ⚠️ | — | — | ⚠️ | ⚠️ | ❌ | 纯只读页，无筛选/时间范围 |
| Events 事件 | ✅ | ✅ | ⚠️ | — | — | ✅ | ✅ | ❌ | 过滤后无「清除筛选」CTA |
| System 系统 | ✅ | ❌ | ✅ | — | ⚠️ | ✅ | ✅ | ❌ | 重新探测无反馈、无进度 |
| Commands 命令 | ✅ | ✅ | — | — | — | ✅ | ✅ | ❌ | 复制反馈已修；无命令执行入口 |

**逐页结论**：13 页在「数据态 / 状态态 / 反馈」上已被 56 张截图覆盖；**A 列全为 ⚠️**、多数页 **S/T 不完整**。**K 列 2026-11-11 修正为 ⚠️**：全局快捷键已在 `root.rs` 实现（原判定只扫了 `runtime.rs`，漏掉了全局键位层），真正缺的是 Tab 焦点链与 VoiceOver。主战场是 A/S/T，不是补做截图，也不是重复实现键盘。

## 3. 缺口清单（按严重度，带证据）

| ID | 缺口 | 证据 |
|---|---|---|
| **G1** | **运行时动作未接入确认契约**：47 契约里 `runtime` 页 2 个 wired=0，Boxes/Images/Volume/Network/Snapshots/Pool 的破坏性动作（删除/清理/恢复）仍走各自硬编码确认 | `action-contract.json` counts；`check-actions.py` 只保证 15 个 wired 不回退 |
| **G2** | **空态 15/17 无 CTA**：`runtime.rs` 17 处 `empty_state`，仅镜像搜索与最近构建 2 处有下一步按钮；全应用 33 处仅 6 处带 CTA | 逐行清单：`kv_list` 892、层历史 932、命令 2964、事件 3154、预热池 3228、Compose 3280/3340、资源列表 4345、构建 5272/5482/5599/5736、活动 5974、操作 6338 |
| **G3** | **【已修正】缺的是焦点链与无障碍，不是快捷键**：`root.rs::bind_keys` 已注册 `escape`（分级关闭通知→搜索→弹窗→详情→面板）、`secondary-shift-f`（聚焦运行时搜索）、`alt-↑/↓`（运行时翻页）、`/`（聚焦过滤）；`dismiss()` 与 `on_action(FocusRuntimeSearch)` 均已实现。真正缺口：**Tab 焦点链、快捷键提示、VoiceOver**（GPUI 0.2.2 无 AX 树，E4 BLOCKED） | `src/ui/root.rs:106-128, 3540-3572, 5882-5890`；报告 §14.4 |
| **G4** | **静默动作未系统审计**：复制类已由 `check-copy-feedback.py` 覆盖 19 处，但切换、清空、刷新、排序、Tab 切换等大量点击仍无可见反馈 | 全 `src/ui` 502 个 `on_click`，门禁只覆盖剪贴板写入 |
| **G5** | **批量操作无撤销、无跨页**：`checked` 是 `HashSet<String>`，翻页/筛选后勾选不可见；批量删除直接执行 | `box_batch_bar` 无 undo、无「已选 N 个（含不可见）」提示 |
| **G6** | **详情选中与导航状态不一致**：`selected_box/image/build` 与 `Route::RuntimeDetail` 双份真相；`navigate` 已清 `schedule_confirm`，但详情选中未清 | `root.rs` 字段与 `build_detail_card` 每次渲染写 `selected_build` |
| **G7** | **时序与截图稳定性**：agent-desktop 偶发返回缓存帧（曾出现 2 组重复帧）；`--frozen` 冻结世界时间但不冻结后台目录拉取与相对时间文案 | 报告 §13.2 / §4.2 |
| **G8** | **表格交互深度**：排序/分页/显示全部状态不持久化，无多列排序、无列宽调整、无「跳到第 N 页」 | `table_sort/show_all/page` 均为会话内 `HashMap` |
| **G9** | **通知分级与堆叠**：全局 `Notice` 单槽位，新通知直接覆盖旧通知；运行时通知卡与窗口 Toast 双通道，可能同时出现两条 | `root.rs::notify_spec` 单 `Option<Notice>` |
| **G10** | **表单校验与错误定位**：Run 表单 16 字段只在提交时校验镜像名，错误以 Toast 呈现，不定位到字段 | `runtime-modal-run` 的 `form_value("image").trim().is_empty()` |

## 4. 分阶段计划

### P0 · 阻断与一致性（本迭代，优先于新功能）

| 任务 | 目标 | 改动位置 | 验收 | 风险 |
|---|---|---|---|---|
| **P0-1** 运行时动作接入确认契约 | 把 Boxes/Images/Volume/Network/Snapshots/Pool/Compose 的破坏性动作改为 `ActionSpec` + `confirm_spec`/`plan_action`，让 `wired` 从 15 提升到 ≥25 | `src/ui/runtime.rs`、`src/ops/action_contract.rs`、`gen-actions.py` 的 wired 检测 | `wired>=25` 且 `check-actions.py MIN_WIRED` 同步上调；`65-m-confirm` 截图仍显示具体动词+目标 | 确认文案语义要逐动作核对，不能批量套模板 |
| **P0-2** 空态 CTA 全覆盖 | 17 处空态按语义给下一步：加载类→重试、筛选类→清除筛选、创建类→打开对应 ActionDialog、只读类→说明文字 + 刷新 | `src/ui/runtime.rs`，复用 `empty_cta` / `toast` | 新增门禁 `scripts/check-empty-cta.py`：**运行时页 `empty_state` 必须成对出现 CTA 或显式 `// no-cta: 理由`**；56 视图重采无空态裸文字 | 组件层 `kv_list` 不应塞 CTA，须在调用页处理 |
| **P0-3** 静默动作反馈扩面 | 把 `check-copy-feedback.py` 泛化为 `check-action-feedback.py`：覆盖 `on_click` 中「无导航、无 dialog、无状态变更、无反馈」的静默 handler | 新门禁 + 约 20 处 handler | 门禁列出静默点数量并逐项消除；CI 接入 | 误报率高，需白名单与人工确认 |
| **P0-4** 键盘闭环【已存在，改为锁定】 | 不重复实现 Esc/⌘F；为已存在的键位加门禁契约防回退，补 Tab 焦点链与快捷键提示（P2-1 前的最小可交付） | `src/ui/root.rs` 键位表、`check-actions.py` | 门禁断言 `KeyBinding::new("escape"` / `secondary-shift-f` / `alt-down` 存在；不注入按键 | GPUI 无 AX 树，焦点链需自建，工作量最大 |
| **P0-5** 提交工作区 | 把 40 个文件按主题分 5~6 组提交，避免继续堆积 | git | 每个提交独立通过门禁；不 amend、不 force push | 无 |

### P1 · 体验深化（下一迭代）

| 任务 | 目标 | 验收 |
|---|---|---|
| **P1-1** 批量操作可撤销（G5） | 批量删除/停止后 Toast 带「撤销」，5~10 秒窗口；勾选跨页保留并显示「已选 N（含不可见 M）」 | 新增机制视图 `68-m-batch-undo`；撤销后数据恢复 |
| **P1-2** 详情真相单一化（G6） | `Route::RuntimeDetail` 为唯一选中来源，移除 `selected_*` 双写；`navigate` 统一清理 | `build_detail_card` 不再写 `selected_build`；详情返回行为一致 |
| **P1-3** 表格状态持久化（G8） | `table_sort/show_all/page` 按页持久化到 `PersistedState`；支持多列排序与跳页 | 重启后状态恢复；新增 `62-m-sort-multi` 视图 |
| **P1-4** 通知队列（G9） | 单槽位改最多 3 条队列，错误仍常驻；运行时卡与 Toast 去重 | `63-m-notice-*` 扩展为堆叠态 |
| **P1-5** 表单字段级校验（G10） | 16 字段按类型校验，错误内联定位 + 焦点跳转；命令预览实时更新 | `65-m-form-all` 增加校验错误态视图 |
| **P1-6** 只读页补齐筛选（Activity/System/Pool/Commands） | 时间范围、最小搜索、排序 | 4 张新机制视图 |

### P2 · 架构与长期（需要单独立项）

| 任务 | 目标 | 说明 |
|---|---|---|
| **P2-1** 无障碍 AX 树 | VoiceOver 可达、完整 Tab 焦点链 | GPUI 0.2.2 无 AX 树，需升级 GPUI 或自建可访问性层；当前 E4 保持 BLOCKED，不靠截图假装通过 |
| **P2-2** 截图稳定性 | 消除 agent-desktop 缓存帧；`--frozen` 同时冻结相对时间文案与后台拉取 | 需要采集侧去重 + demo 注入时钟；当前 2 组重复帧靠重采解决 |
| **P2-3** 32 个仅契约动作全部接入 | `wired` 从 15 → 47 | 涉及 sessions/boxes/runners/machines/workspaces 等 10 页，超出运行时范围，需整体排期 |
| **P2-4** 交互性能基线 | 轮询间隔、大表（200 条事件 / 60 行卷）渲染耗时 | 需引入帧耗时采集，当前无数据 |

## 5. 验收与回归机制（沿用现有资产，不另起炉灶）

- **视觉**：`collect.py --group mechanisms --settle 6`，当前 56 视图；新增机制按 `6x-m-*` 编号，保持 `demo=False` 与 `display:builtin`。
- **结构**：MD5 去重审计、0 issues / 0 黑屏 / 0 组重复帧、`frozen` 与 `attempts` 落盘。
- **门禁**：`check-actions.py`（wired 防回退）、`check-copy-feedback.py`（可泛化）、`gen-actions.py --check`、`check-runtime-parity.py`、`check-runtime-icons.py`、`check-update-wiring.py`、`check-coverage.py`。
- **红线**：不调用 `focus-window`、不注入按键、不做物理点击；所有交互状态通过 `--view runtime-state` 预置；`open -g` + `LSUIElement` + 只按 launcher PID 结束实例。
- **测试**：两种构建（`--no-default-features`）动作测试；全量 Rust 允许 3 个既有环境失败，出现第 4 个必须单独复验并记录偶发性。
- **门禁现状**：`check-empty-cta.py`（P0-2 已交付）、`check-copy-feedback.py`（P0-3 的剪贴板部分已交付）、键盘键位已并入 `check-actions.py` 契约（P0-4）；`check-action-feedback.py` 的通用静默动作检测留待 P1（正则误报率高，需要 AST 级解析）。

## 6. 明确不做

- 不重写 GPUI、不为截图引入点击/按键自动化（无焦点红线）。
- 不把「契约数 47」当覆盖成果；`wired` 与 `unwired` 分开统计并写进报告。
- 不在组件层通用函数（`kv_list`、`empty_state`）里硬塞页面级 CTA。
- 不因「截图看不到」就放宽 N01/N02/N03 断言或伪造 `stable=True`。
- 不在未提交状态下继续堆功能：P0-5 与 P0-1 同优先级。

## 7. 建议执行顺序

```
P0-5（已完成） → P0-1 / P0-2（同一批动作与空态，可共用截图）
→ P0-3（门禁泛化） → P0-4（键位已存在，仅锁定与补提示）
→ P1-1…P1-6 → P2 立项
```

每批完成都跑一次 §5 全套验收并更新 `docs/runtime-mechanisms-report.md` 的机制清单；计划本身随 `wired` 数与空态 CTA 覆盖率变化更新。

**追加（14:02）多值表单组件**：用户指出挂载/端口/环境变量/标签四个「输入后回车添加」输入框体验弱。已在既有 `tag_field` chip 组件上补齐具体示例占位、显式 `+` 按钮、格式错误标红、空态提示、常用项前置与紧凑布局；详情见报告 §3.7。P1-5 的字段级校验因此从「普通文本框」扩展到了多值字段。

**追加（14:42）上下文操作条统一悬浮**：批量操作条从页面内容流提到 `Root::render` 悬浮层，底部居中、随窗口而不随滚动；Toast 自动上移避让、页面底部留白。这类「选中后出现的操作栏」目前只有批量选择一处，弹窗 footer 此前已固定，两处行为现在一致。详情见报告 §3.8。

**追加（15:16）文件夹选择器**：`NewSessionDialog` 的目录选择按 Finder/VS Code 模式重做——面包屑、行式列表、分组标题、当前位置状态与明确的「使用当前位置」动作、所有状态统一卡片外壳。详情见报告 §3.9。剩余信息架构问题（文件夹区块排在弹窗最后、需滚动）单列，未改动表单整体顺序。

## 8. 执行状态（2026-11-11 12:40 起）

| 计划项 | 状态 | 实际结果 |
|---|---|---|
| **P0-5 提交工作区** | ✅ 完成 | 42 个文件按 5 组提交：`0629826` 契约与门禁、`c7e5dfa` 运行时交互、`d33d2f4` 跨页面 Toast、`9d26415` E2E 脚本、`43d4459` 文档；每组提交后跑对应门禁；仅本地 commit，**未 push** |
| **P0-1 运行时动作接入确认契约** | ✅ 完成 | 登记 10 个运行时动作（契约 47→57），`runtime.rs` 新增 `runtime_action_id(argv)` 生产映射；`runtime_start` 用契约 `needs_confirm` 决策，确认按钮用 `confirm_spec(...).confirm_label`（具体动词+目标）。**wired 15→27，达到 ≥25 目标**；`MIN_WIRED` 与 Rust 断言同步上调到 25 |
| **P0-2 空态 CTA 全覆盖** | ✅ 完成 | 17 处空态：**9 处有 CTA、8 处显式 `// no-cta:` 理由**。新增「清除搜索」（容器/命令页）、「配置预热池」、「新建项目」、「返回构建列表」、「运行容器」等；新增 `scripts/check-empty-cta.py` 门禁并接入 CI |
| **P0-3 静默动作反馈门禁** | ⚠️ 部分 | `check-copy-feedback.py` 已覆盖 19 个复制动作并进 CI；通用 `check-action-feedback.py` 需要 AST 级解析（正则误报率高），留待 P1，未强行上线一个会误报的门禁 |
| **P0-4 键盘最小闭环** | ✅ 已存在，改为锁定 | **规划修正**：只扫 `runtime.rs` 时误判 K 列全 ❌；实际 `root.rs::bind_keys` 已有 `escape` 分级关闭、`secondary-shift-f` 聚焦运行时搜索、`alt-↑/↓` 翻页、`/` 聚焦过滤，`dismiss()` 与 `on_action` 完整。本轮不重复实现，改为在 `check-actions.py` 加 4 条契约（79 contracts）防回退；真正缺口 Tab 焦点链 / VoiceOver 仍归 P2-1 |
| **P1-1 批量操作反馈** | ✅ 完成 | 批量条显示「已选 N 个（M 个当前不可见）」——按 query + box_filter 精确算出被筛选/翻页藏起的勾选项；批量按钮提交后发「已提交 N 个 X 操作」Toast。**真 undo 未做**：删除类动作不可逆，凭 Toast 假装可撤销比不做更危险 |
| **P1-2 详情真相单一化** | ✅ 完成 | `build_detail_card` 不再在渲染时写 `selected_build`；`Route::RuntimeDetail(Build(id))` 为深链唯一来源，Builds 页自身列表才用行索引 |
| **P1-3 表格状态持久化** | ⏸ 技术理由保留 | 需改 `fleet/engine.rs` 的 `PersistedState` 生命周期，且 `table_sort/show_all/page` 的 `HashMap<&'static str, _>` key 无法直接 serde；属数据结构重构，排下一迭代，不用进程内假持久化冒充 |
| **P1-4 通知队列** | ✅ 完成 | `Option<Notice>` → `Vec<Notice>`（最多 3 条、同文案去重、错误 sticky、ESC 与 × 按序关闭、ticker 按条过期）；`render_notice` 改为右下角纵向堆叠 |
| **P1-5 表单字段级校验** | ✅ 完成 | `validate_run_form()` 校验镜像必填 / 内存格式 / CPU 数值 / 子网掩码；`form_field` 与 `number_field` 都显示内联红字，提交时把第一条错误同步到 Toast |
| **P1-6 只读页补筛选** | ✅ 完成 | 系统页信息行、预热池实例、活动监控进程表都响应工具栏共享搜索；事件/命令页原本已支持 |
| **P2（4 项）** | ⏸ 长期立项 | AX 树 / VoiceOver、截图缓存帧、32 个仅契约动作、性能基线；需单独立项，不以截图假装通过 |

**门禁与测试**：11 套门禁全绿（`check-actions` 79 contracts / 20 forbidden / **57 契约、27 wired**、`check-empty-cta` 17 处全处理、`check-copy-feedback` 19/19、parity 90、图标 541/541、更新 E2E 9/9、覆盖率 126/126）；`cargo build` 零警告；全量 Rust **403 passed / 3 个既有环境失败**；无头构建动作测试 8/8。

**全量 GUI 端到端（P1 后重跑）**：`--group all --settle 6` → **143/143 截图 PASS**（mechanisms 61），前台顶替 0 / 窗口聚焦 0；结构审计 0 issues、0 黑屏、AX 143/143、**0 组重复帧**；覆盖率 126/126。新增 5 张视图（`68-m-empty-pool`、`69-m-*`）全部纳入。全量 Rust 403/3（1 次第 4 个 SSH 失败经单跑与全量重跑确认偶发）。详见报告 §3.6。

**执行中一次真实拦截**：首次全量采集被 `stale binary` 拒绝——调整门禁阈值时改过 `src/ops/action_contract.rs`，但只跑了测试 harness（不会重建 GUI bin）。先 `cargo build --locked -p kstudio --bin kstudio` 再采集，说明新鲜度校验确实生效，没有拿旧二进制做 E2E。
