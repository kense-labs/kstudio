# KStudio 运行时页面交互优化计划

- 编制：2026-11-11 12:26
- 范围：`src/ui/runtime.rs` 的 13 个 `RuntimePage` 及其详情子页、弹窗、工具栏
- 性质：**规划文档**，不含代码改动；每项给出现状证据、目标、改动位置、验收方式与风险
- 依据：`docs/runtime-mechanisms-report.md`（56 个机制视图逐张分析）、`docs/app-e2e-report.md`、`scripts/e2e/action-contract.json`

## 0. 基线（先说清楚站在哪里）

| 指标 | 当前值 |
|---|---|
| 页面 | 13 个 `RuntimePage`（Overview / Boxes / Compose / Pool / Images / Snapshots / Network / Volume / Builds / Activity / Events / System / Commands） |
| `runtime.rs` | 6942 行；`on_click` 72 处、`Button::new` 48 处、`empty_state` 17 处 |
| 全 `src/ui` | `on_click` 502、`Button` 311、`tooltip` 131、`empty_state` 33（仅 6 处带 CTA） |
| 视觉证据 | 146 个视图（其中 `mechanisms` 64），0 issues / 0 黑屏 / 锁定资产 |
| 动作契约 | 57 个，**27 个接入 UI、30 个仅契约**；`runtime` 页 12/12 已接入 |
| 门禁 | 10 套；`check-actions` 94 contracts / 23 forbidden；`check-copy-feedback` 19/19；`check-empty-cta` 17/17 |
| Rust | 405 passed / 3 个既有环境失败 |
| 工作区 | 干净；改动已按主题分 8 组提交，**仅本地、未 push** |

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

| 页面 | N | S | T | D | A | F | E | K | 当前主要缺口 |
|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|:-:|---|
| Overview 概览 | ✅ | ⚠️ | — | — | ⚠️ | ✅ | ✅ | ⚠️ | 指标卡不可下钻；Tab 焦点链 / VoiceOver |
| Boxes 容器 | ✅ | ✅ | ✅ | ✅ | ⚠️ | ✅ | ✅ | ⚠️ | 批量删除无真 undo；30 个契约未接入 |
| Compose 项目 | ✅ | ⚠️ | ⚠️ | ✅ | ⚠️ | ✅ | ✅ | ⚠️ | 批量操作缺；表格状态未持久化 |
| Pool 预热池 | ✅ | ⚠️ | ⚠️ | — | ⚠️ | ✅ | ✅ | ⚠️ | 已响应共享搜索；排序/持久化缺 |
| Images 镜像 | ✅ | ✅ | ⚠️ | ✅ | ⚠️ | ✅ | ✅ | ⚠️ | 排序状态未持久化 |
| Snapshots 快照 | ✅ | ⚠️ | ⚠️ | — | ⚠️ | ✅ | ✅ | ⚠️ | 恢复动作确认偏弱；排序持久化缺 |
| Network 网络 | ✅ | ✅ | ✅ | ✅ | ⚠️ | ✅ | ✅ | ⚠️ | 空态已覆盖 CTA；排序持久化缺 |
| Volume 卷 | ✅ | ✅ | ✅ | ✅ | ⚠️ | ✅ | ✅ | ⚠️ | 分页已置顶；状态未持久化、无 undo |
| Builds 构建 | ✅ | ✅ | ⚠️ | ✅ | ⚠️ | ✅ | ✅ | ⚠️ | 构建重跑 / 取消缺 |
| Activity 活动监控 | ✅ | ⚠️ | ⚠️ | — | — | ⚠️ | ✅ | ⚠️ | 已响应共享搜索；无时间范围、无反馈动作 |
| Events 事件 | ✅ | ✅ | ⚠️ | — | — | ✅ | ✅ | ⚠️ | 过滤后无「清除筛选」CTA |
| System 系统 | ✅ | ⚠️ | ✅ | — | ⚠️ | ✅ | ✅ | ⚠️ | 已响应共享搜索；重新探测无进度 |
| Commands 命令 | ✅ | ✅ | — | — | — | ✅ | ✅ | ⚠️ | 无命令执行入口 |

*矩阵最后更新：2026-11-11 16:02。图例同前；`—` 表示该页无此维度。*

**逐页结论（16:02）**：13 页在 N / D 已完整；E 因 17 处空态全部有 CTA 或显式理由、F 因 Toast 队列与 19 处复制反馈门禁，绝大多数页升为 ✅。**A 列仍全为 ⚠️**（wired 27/57、30 个契约仅登记、批量删除无真 undo）；**K 列全为 ⚠️**（全局快捷键已在 `root.rs` 实现并锁进门禁，缺 Tab 焦点链 / VoiceOver）；S/T 仍有局部缺口（表格状态未持久化）。主战场已从「补截图」转到 P1-3 数据结构重构与 P2 架构项。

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

## 9. 当前快照（16:02）

| 维度 | 状态 |
|---|---|
| P0 | **5/5 完成**（动作契约 wired 15→27、空态 CTA 17 处、复制反馈门禁、键盘锁定、分组提交） |
| P1 | **5/6 完成**；P1-3 表格状态持久化因需改 `fleet/engine.rs` 生命周期与 `HashMap<&'static str>` key 序列化，保留下一迭代 |
| P2 | 4 项仍为长期立项（AX 树 / VoiceOver、截图缓存帧、30 个仅契约动作、性能基线） |
| 计划外追加 | 多值表单组件（chip + 校验 + 显式添加）、批量条底部悬浮居中、文件夹选择器按目录选择器模式重做 |
| 验证 | `--group all` 146/146 PASS、结构审计 0 issues / 0 黑屏 / AX 146/146、覆盖率 126/126、10 套门禁全绿（`check-actions` 94 contracts / 23 forbidden）、全量 Rust 405/3、编译零警告 |
| 剩余真缺口 | A 列（30 个契约未接入、无真 undo）、K 列（Tab 焦点链 / VoiceOver）、T 列状态持久化、文件夹区块在弹窗中位置偏后 |

## 10. 收尾（16:07）

**一致性复核**：10 套门禁全绿（`gen-actions --check`、`check-actions` 94 contracts / 23 forbidden、`check-empty-cta` 17/17、`check-copy-feedback` 19/19、`gen-features --check` 126 features、parity 90、图标、更新连线 23+2、更新 E2E 9/9、覆盖率 126/126）；`cargo build` 零警告；全量 Rust **405 passed / 3 个既有环境失败**；最后一轮 `--group all` **146/146 PASS**（前台顶替 0 / 窗口聚焦 0）；工作区 `git status` 干净。自最后一次采集后只提交了文档，二进制未变，无需重跑 E2E。

**交付分组**：自 `7d997e9` 起的本地提交（数量以 `git log 7d997e9..HEAD` 为准），按主题归为——
1. `0629826` 动作契约与 CI 门禁；2. `c7e5dfa` 运行时交互与状态预置；3. `d33d2f4` 跨页面 Toast 接线；4. `9d26415` E2E 采集脚本；5. `43d4459` 计划 / 报告初稿；6. `f47843a` 143 视图结果同步；7. `971cc64` 多值表单组件；8. `11ff47d` 组件文档；9. `ff6c846` 底部悬浮操作条；10. `98c0019` 悬浮条文档；11. `40abf7d` 文件夹选择器；12. `2b69889` 选择器文档；13. `3691e5c` 矩阵同步与当前快照。**全部为本地提交，未 push。**

**清理**：`/tmp/kstudio_*.py` 一次性改造脚本已删除；`/tmp/kstudio-e2e/` 采集证据（146 张截图、meta、probe-log、审计 JSON）保留，供复核。`.workbuddy/` 项目数据未改动。

**明确遗留（不在本轮收尾内）**：
- P1-3 表格状态持久化：需改 `fleet/engine.rs` 生命周期 + `HashMap<&'static str>` key 序列化，属数据结构重构。
- P2 四项：AX 树 / VoiceOver、截图缓存帧根治、30 个仅契约动作接入、交互性能基线。
- 批量删除真 undo（删除不可逆，不做假撤销）、文件夹区块在弹窗中位置偏后。
- 环境噪声：本机未装 `lefthook`（commit 时打印 "Can't find lefthook in PATH"，hook 自行放行，未用 `--no-verify`）；全量 Rust 的 3 个失败为既有环境用例；N01 前台偶发激活与 agent-desktop 缓存帧已在各轮留档并单独复验。

**唯一待用户决定**：是否把全部本地提交 push 到 `origin/main`。推送属于外部动作，未获明确授权前不擅自执行。

## 11. 运行时 UI/UX 执行轮（2026-11-14，已完成）

本轮六个阶段均已实现并完成相关回归与原生复查。以开始时的未提交工作区为基线，保留镜像任务拆分、清理分组、图标和其他页面改动；没有提交、推送或部署。初始受影响文件快照保留在 `/tmp/kstudio-runtime-before/`。

| 阶段 | 状态 | 实际实现与验证 |
|---|---|---|
| 1 单任务弹窗 | 完成 | 网络、卷、快照、预热池、Compose 共 18 项任务复用统一弹窗；字段按任务显示，带入上下文对象，仅保留一个主操作。已知对象的删除/停止直接确认；恢复快照单独指定新容器。Compose 显式使用配置文件，不猜工作目录 |
| 2 容器四视图 | 完成 | 容器、Compose、预热池、快照独立切换；主操作和行菜单随运行/停止/暂停/过渡/未知状态变化；批量操作显示适用数量；禁用原因完整换行显示。快照来源要求停止，CPU/内存变更要求停止；当前 kbox 不支持的动态转发入口禁用并说明替代路径 |
| 3 列表与返回 | 完成 | 统一列头、排序、筛选、搜索、行菜单、选中样式与详情返回。每个视图保留查询、分页、选择和滚动句柄；返回测试包含实际 -240px 偏移及各视图隔离。详情异步请求按身份、标签和 generation 防止串数据 |
| 4 任务执行反馈 | 完成 | 任务按 ID 显示执行中、实际耗时、成功/失败、输出、历史和安全重试；切页保持状态，完成不关闭其他弹窗或清掉草稿。exec 的错误正常记为失败。构建记录保存失败独立提示；不显示静态假进度或无效取消按钮 |
| 5 运维页面职责 | 完成 | 概览负责健康摘要，活动监控负责真实 JSON 用量与累计 I/O，事件负责订阅/连接/历史，系统负责诊断/磁盘/清理，命令页提供终端命令参考。加载、空态、首次错误、保留旧数据、刷新状态和分源更新时间均有独立呈现 |
| 6 回归与原生复查 | 完成 | workspace 550/0/14 ignored；无 GUI 308/0/14 ignored；GUI/无 GUI 构建、无 GUI demo CLI、更新 E2E 9/9、静态门禁及原生 151 个最终采集场景通过，功能证据 129/129 |

设计参考：[Kiri 容器页](https://docs.runkiri.com/docker/containers/)、[Kiri 文档](https://docs.runkiri.com/)。借鉴资源组织、上下文操作与任务流程，保留 KStudio 的 GPUI 布局和视觉语言。

### 验证结果与证据

- 最新完整工作区：main **432 passed**、agent **116 passed**、share-server **2 passed**，共 **550 passed / 0 failed / 14 ignored**。日志 `/tmp/kstudio-final-tests.log`。
- 无 GUI 测试：**308 passed / 0 failed / 14 ignored**；另执行真实 `cargo build --locked -p kstudio --bin kstudio --no-default-features`，并以隔离目录运行 `status --json --demo` 验证 CLI。已重新构建并保留 GUI 默认二进制。
- UI 用例 **124/124**，kbox 适配器用例 **19/19**；资源 argv、双输出、失败、超时、安全重试、空池运行状态和池进程就绪均使用本地 mock。
- 静态门禁：parity **90**；动作契约 **57 / 27 wired**；连线 **96 / 23 forbidden**（含 negative self-test）；图标 **565/565** 引用合法、**357** 个注册名；资源操作图标的打包及同组轮廓区分通过；空态 CTA **17**、复制反馈 **21/21**；更新连线 **23/2**；采集 PID 选择测试 **1/1**；更新 E2E **9/9**。
- 原生最终证据 **151/151**：**149 个运行时场景 + 2 个共享菜单场景**，最终逐帧 **0 前台抢占、0 聚焦、0 黑屏**。角色状态、任务结果、完成后其他弹窗、返回列表、确认对象、默认值与禁用理由均已复查。
- 采集过程为“全组 148 → 受末轮修正影响的 82 项 → 菜单及前台待验项 10 → 网络断开确认 1”。每轮原始摘要和被替换帧均留档，最终验收按各场景最新证据执行。中间失败没有改称通过。
- 3 组相同帧有明确原因：单条构建的默认详情与显式选中同一记录等价；概览空态/错误别名使用相同状态深链。非预期重复帧 **0**。
- 像素启发式对 4 个稀疏页面给出偏低的全图 p99 近似对比度。已人工查看，原始数值保留；它不能代替文字前景色测量。运行时空态正文已从默认深色的 `#737373` 改用 `#acacac`，在 `#171717` 上的实际 sRGB 对比度由 **3.78:1** 提高至 **7.90:1**。没有据此宣称完整 WCAG 审计通过。

最终证据目录：`/tmp/kstudio-runtime-final-qa/`：

- `final-native-verification.json`：151 个场景的逐帧验收与范围边界。
- `coverage.json`：运行时功能证据 **129/129**。
- `probe-log-full-first.json`、`probe-log-polish82.json`、`probe-log-menu10.json`、`probe-log.json`：各轮真实采集摘要与尝试记录。
- `pre-polish/`、`pre-menu-check/`：被复采替换的原始证据；`focus-trace.jsonl` 为最后 10 项的只读调用前后前台 PID 记录。
- `native-visual-audit.json` 与 `contact-*.png`：像素辅助检查和总览，保留启发式判定，不冒充控件点击或完整辅助功能覆盖。

### 发现的问题及处理

- 后台窗口重新显示曾无条件 `activate_window`，GPUI 0.2.2 初始化又把 LSUIElement 策略设为 Regular；现遵守 `takes_focus`，仅对 `display:builtin` 恢复 Accessory 策略。采集启动器使用已有 `KSTUDIO_NO_RELAUNCH=1`，避免绕经普通开发缓存 `.app`；窗口、前台与 fallback 均按启动 PID 识别。
- 长轮采集中仍观察到前台/聚焦波动，82 项复采的 3 个待验场景未被算为通过。最后 10 项严格复验无重采、无前台/聚焦变化，调用内也没有观察到前台 PID 变化；未将不可复现的剩余波动归咎为“既有问题”或承诺所有启动期绝无变化。
- 更新夹具曾固定把 0.2.0 当作新版本，与用户当前版本冲突；改为当前 patch+1 后 **9/9**。
- `.invalid` 被本机 DNS 代理解析为 `198.18.1.143`，单测实际走连接重置而非解析错误；用包含 NUL 的无效主机在 DNS 前触发失败，不放宽分类断言，不改生产 SSH。完整回归已通过。
- 并行 GUI/无 GUI 回归会发现彼此同名的 mock runner；进程与源码核查确认探测按 runner 名匹配，夹具改用测试进程 PID 唯一命名，保留原状态断言，未修改生产 runner 行为。
- 池启动曾把“守护进程运行但实例为空”误判未就绪；新增用例先复现超时，再共用实际 pool status 判断，19 项适配器用例通过。池启动失败/超时保留真实日志与进程状态说明。
- 原生复查还修正了空态入口绕过禁用规则、通用 plus 图标、CPU 步进重复符号、预设控件在视口外导致重复帧、禁用原因被菜单截断、Compose SERVICES 列名误称活动/总数等问题。删除与停止池夹具改走真实确认路径；网络断开确认按一条连接计数并明确两端对象。

### 能力边界与未验证项

- 真实 VM、镜像、网络、卷、池和 Compose 的变更均未在用户资源上执行；验证使用 `KBOX_BIN=/usr/bin/true`、状态注入和本地 CLI mock。
- 原生复查在 macOS 完成；Windows/Linux 原生界面未实测。GPUI 0.2.2 的 AX 只有窗口级 chrome，完整控件点击、Tab/VoiceOver 链未覆盖。
- 14 个忽略用例仍需外部 Docker、Windows、配对/中继服务、workspace backend、GitHub API 或单独的模拟延迟条件；未把它们计为通过。
- exec 参数仍按空白拆分（代码有 `shortcut:` 边界说明）；任务和列表状态在当前窗口内跨页面保留。池等待超时不等于取消，启动进程可能仍在运行，界面会说明并要求检查真实状态。
- GUI 构建仍有依赖 future-incompat 提示，无 GUI 构建有未使用代码警告；本轮未引入依赖或擅自升级它们。

## 12. 交接收尾验收（2026-11-14，已完成）

入口：`output/kstudio-runtime-handoff/README.txt` 和 `TASK.txt`。本节仅记录本轮独立执行的结果。证据目录：`../output/kstudio-runtime-handoff/acceptance-20261114T055617Z/`，总览为 `RESULTS.txt`，本轮增量为 `handoff-only.diff`。

### 实际改动

- exec 与 run 共用锁文件中已有的 shlex 2.0.1，仅解析 POSIX 引号/转义。argv 直接传给 kbox，不启动 shell、不求值。支持连续空白、中文、单/双引号、带空格参数、空字符串及转义。
- 空程序名、未闭合引号、末尾反斜线、NUL 明确报错；exec 保留原输入、在字段旁显示原因、不启动残缺命令。输入变化清除旧错误。预览保留参数边界并继续隐藏环境变量值。
- 管理参数保留既有校验；仅 exec/run 的 `--` 后允许容器命令的字面符号，全部 argv 仍拒绝 NUL。
- `runtime.json` 使用已有配置目录函数，遵循 `KSTUDIO_HOME`，避免隔离验收读取/写入用户运行时设置。
- 长 inspect 详情使用自然内容高度，默认视图可以滚到 exec；镜像保留原内部视口。
- 用户截图中的批量操作条原来挂在 Root，以整个窗口居中。现移到右侧内容视口中，随视口居中、独立于页面滚动；窄窗口长文案换行。成功库存刷新移除已删除对象的勾选；过滤隐藏和刷新失败仍保留勾选。
- 原生退出发现 events 子进程遗留：仅 drop GPUI Task 不足以在平台退出前释放其 future。现在保留 events/logs 的受控 Child 句柄，退出时直接停止并等待回收，再取消后台任务。不会用 PID 猜测或终止资源操作命令。
- mock CLI 临时目录使用进程内唯一计数，修复本轮复现的同纳秒并行重名。

### 四类独立验证

- **代码测试通过**：`cargo test --locked --bin kstudio` **438 通过 / 0 失败 / 14 忽略**；`cargo test --locked --no-default-features --bin kstudio` **312 / 0 / 14**；`cargo test --locked --bin kstudio ui::runtime::` **37 / 0 / 0**；`cargo build --locked --bin kstudio` 与 `git diff --check` 通过。计数有重叠，不相加为独立用例总数。
- **mock 验证通过**：23 项适配器用例包含真实子进程逐项回显 argv、空字符串、字面符号、管理参数边界及输出；解析错误不给出部分 argv。原刷新回归覆盖过滤/失败保留选择、实际删除后清除选择；新增测试确认两个只读流只关闭一次且进程退出。补充长操作条截图 30–32 使用 demo + frozen preset + `/usr/bin/true`，仅作布局证据。
- **真实资源验证通过**：首轮由原生 UI 操作真实 kbox；随后发现默认构建池后，使用完整隔离配置补跑 **28 步 CLI 验收**，证据为 `strict-runtime-run.log` 和 `strict-runtime/*.json`。两轮均核对实际库存、inspect、stdout/stderr、退出码和命令记录。严格补跑覆盖拉取→错误目录构建→修正后重试→运行→exec→停止/启动→精确清理；默认池 socket 在 50 ms 采样和每步检查中始终未出现。
- **原生界面交互通过**：独立 bundle、KSTUDIO_HOME、KBOX_BIN；真实资源流程无状态注入、无 frozen，实际点击/输入/滚动/切页。核对字段错误、任务运行中/耗时/结果/重试、跨页状态和其他弹窗不误关。最终修复构建还实测正常退出会关闭真实 events 子进程，无手动信号。

### 真实流程与原生交互证据

- 原生拉取 `docker.io/library/alpine:3.21` 成功（7.2 s）；错误目录构建失败（40 ms），创建本轮目录后点击同任务“重试任务”成功（404 ms）。image-inspect 确认新镜像 Cmd 和 COPY 文件。
- 首轮容器 `ksrt-_pzpuqi0` / `498b381c-cfe3-4183-9810-6f79b3857dd7`；严格补跑容器 `ksrt2-sru4qg8` / `ba219910-b096-4922-9004-e27425135f67`。inspect 确认 microvm、各自独立 box_dir 和专属 UUID socket。run 使用 network none、无端口、无宿主挂载。
- 原生未闭合引号保留文本、显示字段错误，audit 中 exec 调用数 0→0（截图 13）。题目 printf 示例实际 argv 为 `["printf", "%s|%s", "hello world", ""]`，输出 `hello world|`。中文、空参数、转义空格、`$HOME`、`$(id)`、`;|&` 均按字面值执行并逐字断言；guest cat 验证构建文件，uname=Linux。
- guest `ls /acceptance-intentionally-missing` 返回退出码 1 和完整 stderr；原生失败记录 161 ms，没有不安全快捷重试。构建失败提供重试入口并已实际使用。
- 真实 `sleep 4` 执行中切到镜像页并打开构建弹窗，任务 4.1 s 完成后新弹窗和草稿仍在（15–17）。没有虚假百分比或无效取消运行按钮。
- stop 后 `raw_status=stopped`、pid=null；同一 ID start 后 running 且 PID 变化。验收按 raw_status 校验，不把 `stopped (Exit 143)` 显示文案当枚举。
- 详情滚动修复前后见 12/18；真实批量条在 1280 / 960 宽度下与右侧内容区同中心见 24/27。长文案 mock 在 960 换行、1280 单行，取消选择有效（30–32）。attempt-25/26 是没有观察到侧栏变化的尝试，不计为通过证据。
- 最终原生退出前真实 events PID=58733、父 app PID=58668，退出后活动进程为零，无手动信号（`native-quit-before/after.json`、截图 34）。两个流的共用关闭逻辑另有真实子进程回归。

### 隔离复核与清理

- macOS kbox build 默认自动启动 RUN pool，即使只有 COPY。首轮只固定 K_HOME 和 pool status 私有 socket，遗漏了 build 的默认 socket；没有把这一轮当成完整池隔离证据。
- 完整进程复核发现首轮空池 PID=40695 及 events PID=47197。原 `ps comm` 列被截断，漏检并导致私有目录被重新创建，早期“无遗留进程/目录已删除”结论已作废。用完整 argv、K_HOME 和 lsof 证明归属后精确关闭；空池状态为 []，默认 `/tmp/kbox-pool.sock` 恢复初始不存在状态（`late-process-cleanup.json`）。
- 严格补跑根目录 `/private/tmp/ksrt2-vsru4qg8`（0700）分别使用 `studio/`、`kbox/`；显式设置 `K_BOX_BUILD_RUN_POOL_SOCKET=<root>/build.sock`，自动池变更前已登记。lsof 和进程环境确认 daemon 只持有私有 socket、K_HOME 正确。未设置 `K_BOX_UNSAFE_HOST_RUN`，未降低后端隔离。
- 两轮共 **2 个容器、4 个镜像引用、2 个空构建池 daemon** 均精确清理；没有全局 prune。最终 ps=[]、images 空、df=0；网络、卷、快照、Compose、池没有本轮残留。两个 UUID socket 与 box_dir 均不存在。
- 退出修复的首次 Task-drop 方案实测仍遗留子进程，保留在 `attempt1-native-quit-*.json` 并按本轮 PID/K_HOME 清理；直接 Child 关闭方案的最终原生退出验证通过。
- 所有本轮私有根目录（首轮、严格补跑、失败/成功退出测试）均删除，含复制前缀、缓存、上下文、临时 app、配置和 app.sock；只归档普通元数据、build history、命令审计和截图。完整 argv 复核与延迟检查确认目录没有重建、没有本轮活动 app/CLI/shim。最终以 `cleanup-final.json` 为准，早期 `cleanup.json` 已标记初始进程检查作废。
- 登记的 5 个用户状态/配置文件哈希前后一致。没有提交、推送、部署或编辑 kbox 源码。保存并保留两个仓库既有改动；kbox 观察到并发 OCI/HVF 改动，列于 `kbox-concurrent-change.*`，不覆盖、不重置。

### 未覆盖范围与剩余风险

- 真实后端证据限于 macOS arm64、固定的已安装 kbox 3.4.3；不涵盖 kbox 当前工作区并发 OCI/HVF 修改。真实 CLI/shim/guest-init/动态库的哈希已记录。
- Windows/Linux 原生界面、AX/VoiceOver 专项不在本轮范围；14 个外部环境用例保持忽略。依赖仍有原有 future-incompat 提示，未升级已有依赖树中的包。
- 960 宽度下镜像页多操作表头的刷新入口仍显拥挤；本轮按交接范围未扩展表头重设计。批量条自身已居中并支持换行。

## 13. 960 工具栏、详情导航与列表行（2026-11-14，已完成）

入口：`../output/kstudio-runtime-handoff/toolbar-960/TASK.txt`。并入用户的重复返回入口、行垂直对齐和内边距反馈。证据目录：`../output/kstudio-runtime-handoff/toolbar-960/acceptance-20261114T075933Z/`，总览为 `RESULTS.txt`，仅本轮增量为 `toolbar-only.diff`。

### 实际改动

- 共享工具栏分为标题和动作两组，随右侧内容区自然换行；搜索输入/收起、排序为不收缩单元。标题、数量、更新时间和主操作保留原字体与点击尺寸，列表正常下移；没有增加窗口宽度判断或依赖。
- 删除详情标题区重复的返回按钮，统一使用顶部导航。详情即使没有历史也有可用的父页返回；提示按实际来源显示“返回镜像”“返回概览”等。沿用现有返回/前进语义和列表状态存储。
- 镜像和构建详情的直接入口改用已有 navigate，正确切换到运行时侧栏并读取详情。只读 mock 补齐 image-inspect/history 及网络/卷 inspect，未将先前夹具拒绝读详情计为产品后端失败或验收通过。
- 共用详情标题/资源名与刷新、镜像引用/事实标签与复制按钮分别自然换行，详情 tabs 也可换行，解决 960 详情右栏重叠。
- 共享资源行增加垂直居中，复用容器行现有 px6/py7/rounded6；列头同步横向内边距和真实 36px 菜单占位。容器嵌套列头只在外层加内边距，Compose 的尾部操作占位与现有按钮宽度一致。保留截断、完整值提示、排序、筛选、选中、行点击和菜单语义。

### 本轮验证

- 最后源码修改后重新构建 GUI，通过 `cargo build --locked --bin kstudio`。最终二进制 SHA256：`a4beb8e4fd050133eaa3a32ffde4b7981dda22401dad911975ddc9cdbbc94cef`。`source-binary-match.json` 核对本轮源码哈希、src/ 与 Cargo 文件摘要及修改时间，未发现晚于二进制的源码。
- 当前完整测试 **439 通过 / 0 失败 / 14 忽略**；UI 子集 **127 / 0 / 0**，计数有重叠，不相加。运行时图标检查 357 个名称、564 个合法引用、0 非法引用；图标区分、96 项动作连线及负向自检、`git diff --check` 通过。未把忽略项计为通过。
- macOS 原生 1280/960 宽度、深浅主题：搜索收起/空展开/查询与清除、排序真实生效、更多菜单及拉取/构建表单入口均验证；只打开表单，没有提交真实资源操作。1280→960→1280 保留查询和排序。最终构建补核两种宽度的刷新进行/完成/失败，960 错误卡的重试实际恢复成功。
- 共享工具栏阶段回归 13 个运行时视图；最后行布局修改后重新构建，补核实际受影响的 8 类列表：镜像、网络、卷、快照、活动用量、磁盘占用、容器和 Compose。单行及长名称/长镜像的多行容器，各列与菜单按整行中点对齐；深浅选中背景和菜单点击通过。
- 多行 mock 真实滚动到列表中段，打开 item-14，顶部返回后仍为相同滚动位置、item-14 高亮，面包屑为“运行时 › 镜像”；前进重新打开同一详情，返回后查询仍为 fixture。最终证据已移开指针并刷新窗口绑定，排除旧 tooltip/旧帧。
- 镜像及构建直接进入详情可返回对应父页；构建使用私有目录中明确标注的合成历史记录，没有执行构建。其他资源详情共用标题在导航阶段补过原生检查。
- 侧栏显示/隐藏实际点击通过。220/420 宽度使用现有预览参数作原生布局验证；420→256 双击分隔条实际生效。未观察到宽度变化的拖动尝试未计通过。最终 220 侧栏下批量条中心为 618，与右侧内容视口中心一致。
- 旧 after-*、intermediate-before-detail-wrap/ 保留为过程记录；toolbar-nav-phase/ 对应上一阶段 d044fd… 二进制。根目录 final-* 对应最后 a4beb8… 构建，来源和实际截图尺寸见索引，不混用旧二进制作最终源码证明。

### 隔离、清理与边界

- 全程使用独立 bundle、KSTUDIO_HOME、K_HOME 和只读 KBOX_BIN mock，无 frozen 状态。6510 条命令记录中，2 次刻意 pull 拒绝自检均在 mock 执行前被阻止，其余为只读查询；本轮未创建真实 kbox 资源。
- 最后 app PID=24668、events PID=24702 正常退出；完整 argv 复核无本轮活动进程，未发手动信号。私有 `/private/tmp/kstb-bwl5ipq6` 及三个本轮 bundle 自动生成的偏好文件已按归属和创建时间核对后清理。以 `cleanup-final.json` 的延迟复核为准。
- 其他已跟踪文件的 diff 与接手时逐字一致；保留原有未跟踪文件。没有提交、推送、部署或编辑 kbox 源码。
- Windows/Linux 原生界面、AX/VoiceOver、侧栏拖动本身未实测通过；侧栏宽度布局和双击恢复已验证。真实 kbox 与其并发源码验收不在本轮范围。依赖仍有原有 future-incompat 提示，本轮未升级依赖。

## 14. 运行时逐页体验深化（2026-11-14，已完成）

固定入口：`../output/kstudio-runtime-handoff/TASK.txt`。问题和进度统一在根目录 `ISSUES.txt`、`PROGRESS.txt`；最终证据为 `evidence/runtime-pages-20261114-final/RESULTS.md`。此前 `runtime-pages-next/round-20261114T095710Z/` 的复现、阶段验证及失败尝试保持原路径。第11–13节为保留历史，本节为本轮结果。

本轮复查10个侧栏入口及容器四视图，保留13个运行时变体和旧深链。R01–R21已修复并验收；未重做已交付的镜像任务拆分、工具栏、单任务表单、详情返回和跨页任务基线。工作区增量为6个Rust文件及本执行文档，其他已有diff保持不变，无提交、推送或部署，未编辑kbox源码。

- 概览、活动监控：补单位、真实采样数量/时间范围/年龄、独立卷入口；窄区图表与指标换行。空统计不制造零采样；缺字段或非法数值进入错误流程，保留有效旧数据；无当前采样显示“—”且注明历史。
- 容器四视图、网络和卷：状态相关操作、对象带入、确认范围、禁用原因和返回状态复查。容器行复用共享单元格，避免长名称多行撑高；批量条在右侧内容区居中并换行。卷第2页、选中对象及容器筛选/隐藏选择得到保留。Compose关联服务、预热池停止/启动反馈、快照恢复/保留数量清理均完成原生交互验收。
- 镜像与构建：保留单任务入口；菜单与按钮同一操作使用相同SVG。构建筛选无结果不再显示其他详情；窄区面板自然堆叠，步骤和原始输出可用；全窗详情移除重复入口。mock失败重试保留argv，12/40秒任务跨页持续，完成不关闭新同类弹窗或覆盖草稿。
- 事件、系统和命令：事件筛选换行、完整目标提示、200条历史上限、暂停/重连/失败恢复；系统筛选计数及无结果说明准确，长路径可完整查看，维护确认说明全机范围；命令占位符保留引号，说明执行位置，复制有反馈。
- 共享修复：复制回调通过App.defer避免Root重入崩溃；侧栏与详情分栏松手应用最终坐标；窄详情优先显示正文，宽区恢复资源列表。运行表单移除不可见的默认echo hello；Escape、搜索快捷键及打开/关闭焦点一致。收尾追加修复全局设置浮层漏过搜索保护：设置打开时不抢后台搜索，Escape先关闭设置并保留查询。

最后GUI SHA256：`50029165110321038af45555cd4d883353845d0a18bca5065d399d65743ed332`，源码/二进制对应见 `binary-FinalOverlay.json` 和 `source-preservation-final.json`。最后构建原生矩阵覆盖深色1280×860/侧栏256、浅色960×740/侧栏420的全部13个变体；另验证220/420拖拽、双击复位、侧栏隐藏/恢复、查询及往返缩放。全部由明确私有KSTUDIO_HOME、K_HOME和mock CLI驱动，无frozen UI；没有把mock结果当作真实资源验收。

验证：GUI完整测试447通过/0失败/14忽略；无头313通过/0失败/14忽略。构建、图标合法性与轮廓区分（357注册/566合法引用）、动作约束及负向自检（96连线/23禁止项/57契约）、parity90、空态17、复制反馈21、129功能清单及动作清单、差异检查均通过。最后焦点修改后重新跑GUI全量并构建；非GUI源保持无头通过版本。

失败尝试均留档：Tooltip类型、新测试参数次序、概览高度、复制崩溃和旧帧已修复复验。全量SSH测试冲突定位为固定API测试目录累积known_hosts，已按进程隔离，不放宽生产校验；验收设置过长TMPDIR引起SUN_LEN四项失败，改短隔离目录后全通过。未将这些失败未经核实归为既有问题。

已正常退出并清理15个私有app、全部登记的预览/mock/短路径测试目录及可确认的自身bundle文件，注销应用注册，完整argv复核无本轮进程；见cleanup-final及延迟postcheck。保留证据和无法确认归属的既有共享测试目录，无真实kbox资源变更。

边界与风险：Windows/Linux原生、AX/VoiceOver及kbox并发源码未验；14个忽略用例未计通过，future-incompat提示未通过升级依赖处理。早期旧预览被工具重开并读取默认配置，已排除其画面并固定后续环境及PID守卫；默认config/runtime设置与留样一致，但state缓存轮内变化且无轮前原件，未覆盖或回滚。详细限制与实际证据见最终RESULTS。

## 15. 日常偏好、键盘与动态一致性（2026-11-14，已完成）

固定入口仍为 `../output/kstudio-runtime-handoff/TASK.txt`。本轮 N01–N04 按序实施并验收；第11–14节及 R01–R21 保留为已完成历史。证据统一在 `../output/kstudio-runtime-handoff/evidence/daily-20261114T134642Z/`，以 `RESULTS.md`、`source-binary-match-final.json`、`cleanup-final.json` 和 `cleanup-postcheck.json` 为准。

- **N01**：复用固定环境 wrapper 和 PID 守卫，核对首次、正常退出重开、工具自动重开、异常退出后重启。每次实际 argv、可执行文件/wrapper 哈希及 CLI 解析后的私有配置均匹配；显式覆盖参数被拒绝。正常用户默认路径行为未改，回退测试使用私有哨兵目录。
- **N02**：新增 `runtime/preferences.rs`，在实际 Engine 配置目录原子读写 `runtime-ui.json`。仅保存稳定 ID 的最后视图、容器子视图、状态筛选、各表排序及详情宽度；复用已有侧栏保存。实际变更时保存，拖动仅松手保存，不在渲染时写盘。选择、查询/页码/滚动、草稿、确认和任务均不跨重启保存。旧版本、未知字段/列和越界宽度安全回退；损坏、未来版本、不可读文件（含断开的符号链接）保留原件并停用本次自动保存；写失败提示且可重试。截图预设从首次导航起不保存偏好。
- **N03**：复用 GPUI 焦点树和按钮键盘点击，完善 Tab/Shift+Tab、菜单方向键、表单 Enter、首错聚焦与滚动、弹窗/菜单焦点范围、关闭后的可见 Root 回退。同任务和同对象重新打开保留草稿，换对象重新带入。组合态和多行内容不触发表单提交；保留 Escape、搜索和设置保护。
- **N04**：轮询、手动及任务后刷新共用 core/full 独立版本，过期返回不能覆盖较新数据或错误。成功库存修剪消失选择、钳制卷页码；失败保留上下文。详情消失返回原列表并恢复键盘焦点。确认和执行前重核对象、状态和读取错误，列表重排不替换目标；Compose 动词按 argv 位置识别，不把 `stop` 项目名当操作。构建选择按记录 ID 保持；事件/日志交付复核代次、对象及可见状态，历史有界；隐藏窗口只停止只读订阅，资源任务继续，重开恢复订阅，正常退出回收子进程。

本轮最终 GUI 完整测试 **461通过 / 0失败 / 14忽略**，无头 **319 / 0 / 14**；两种构建通过，计数重叠不相加。最后后续修改只涉及 GUI 文件，无头覆盖的源码保持通过版本。10项静态门禁通过：图标566/566合法、区分度、parity90、空态17、复制反馈21、动作连线96/禁止项23/契约57、更新连线23、动作与129功能清单、品牌资源检查。全量测试曾复现 updater mock 在 macOS 继承非阻塞 socket，未收齐 ETag 就回304；仅修测试服务并新增延迟请求回归，修复后全量通过。末次 Compose 同名回归先失败、修复后通过。

原生验证分别记录逻辑、mock 和实际按键：运行/网络表单修错、Tab/Shift+Tab/Enter、确认/取消；N03 三个 mock 动作各一次，无效及取消零提交。N04 失效确认从修复前rm1变为rm0；乱序请求真实重叠202ms，旧成功不清新错误；卷31→1钳制、双击stop仅一次、完成保留其他设置草稿。事件200条、暂停/重连，日志换对象及暂停，隐藏/重开/退出的进程数均核对。最终追加 `stop` 项目日志一次、状态变运行后up零次。

最终 GUI SHA256：`b1afbe988b8dd969b71cc3b347390b86b46243bb7a79dadb560e573d3fc422b0`。同一固定入口实际退出/重开 PID35857→36100，恢复镜像页/排序；详情恢复340px。最后构建补核1280深色、960浅色、搜索01得到1/3、侧栏隐藏及任务反馈；更早阶段的详细动态/配置矩阵保留其各自源码身份，不冒充最后二进制的重跑。

隔离路径 `/private/tmp/ksdaily-_lvzll4u` 已登记并精确清理：20个app、两份私有配置、mock、测试目录及20份本轮原生窗口偏好；应用注册已注销，无本轮进程，延迟复查见证据。没有真实kbox资源变更、全局prune或未知旧目录清理。默认5份留样文件的哈希和时间戳均与轮前一致，默认目录没有新增runtime-ui.json；不回滚任何用户缓存。除9个Rust文件、2个校验脚本及本执行文档外，已有23份无关差异保持原样；不编辑kbox源码，无提交、推送或部署。

边界：OS中文输入法候选窗未完成独立原生验收，组合态/多行保护有逻辑回归；Windows/Linux原生、完整AX/VoiceOver、14个外部忽略用例与真实kbox/并发源码未验。既有依赖future-incompat提示未处理。隐藏任务首次进程采样到达太晚，只证明关闭后自然完成与未误杀结果，不宣称观察到任务中途存活采样。详见本轮RESULTS。


## 16. 偏好恢复与本地签名版本（2026-11-15）

固定交接目录仍为 `../output/kstudio-runtime-handoff/`。本轮按N05–N08执行可独立完成的范围，详细结果及限制见 `evidence/next-local-release-20261114T161650Z/RESULTS.md`。保留第11–15节、R01–R21、N01–N04和全部接手时其他工作区改动。

N06新增偏好读取失败的持续提示与“重新读取偏好”入口。修复私有文件后可在应用内恢复视图、筛选、排序、布局及自动保存；损坏、不可读或未来版本继续保留原文件并停写。重读会清除已从保存文件移除的旧排序，不覆盖任务、查询、勾选和草稿；表单或浮层存在时先要求关闭，复用现有导航和原子写。新增2项存储回归、1项UI状态回归。原生看到错误卡、原件保护及重读后保存，但后续CUA窗口连接失效，完整末版重开及1280/960矩阵未计通过。

N07将当前 `src/ops/kbox.rs` 与 `src/runtime/model.rs` 原文件编译为验收probe，仅桥接私有配置路径并禁止设置写入；对私有复制的已安装kbox3.4.3执行28步真实适配器流程。包括拉取、COPY构建/错误重试、无网络/无宿主挂载容器、带空参数/中文/字面符号exec、真实统计/inspect、停止/启动及精确清理。pool查询显式传私有socket，未用全局prune。短镜像名规范化导致的首次断言失败与清理留档，修正预期后全程复验通过。没有据此宣称当前GUI真实资源交互、事件、隐藏窗口中途任务采样或kbox并发源码通过。

N05确认系统已有简体拼音，但候选窗实际切换和交互没有完成；按键仅得到ASCII文本，未把粘贴或逻辑组合态测试算作系统验收。N08已保存future-incompat报告和依赖树：block0.1.6的不可实例化静态项、proc-macro-error2 2.0.1的私有proc_macro公开导出分别经GPUI平台依赖和stacksafe进入。未找到适合当前依赖链的小范围更新，未屏蔽诊断、全量更新、修改注册表缓存或贸然升级GPUI；警告仍在，后续Rust升级前需独立处理。

GUI全量 **464通过/0失败/14忽略**；无头 **321/0/14**，计数有重叠。10项既有静态门禁、1项采集器回归和diff检查通过，129功能清单无漂移；不等于本轮重跑129原生场景。6平台代理、Release构建、应用与DMG签名、只读挂载和包内CLI版本/隔离runtime读取通过。

版本从0.2.0更新为 **0.2.1**，本地arm64安装包为 `dist/kstudio-0.2.1-macos-arm64.dmg`，39,858,167字节，SHA256 `e43a0884b97ca2ae72b70ee1ed2c903531af5f352db2901d421c0342f14f67ae`。使用现有Developer ID签名及hardened runtime，未做Apple公证或上传。包内包含macOS、Linux、Windows的两种架构代理；仅本机macOS构建/签名与已列出的测试得到验证。

登记的私有根目录、预览副本、4份原生窗口偏好和两轮真实资源已精确清理。CUA错误同样影响原生副本及访达，不能确定为脚本启动问题；工具无法正常退出的预览按精确PID/argv终止，并核对无订阅/子进程遗留。LaunchServices后查无4个本轮bundle ID注册项；默认6份配置留样的存在性、哈希和时间戳未变。源码与二进制身份、工作区保留及清理/延迟复核以本轮证据JSON为准。

未验证系统中文候选窗、完整AX/VoiceOver、Windows/Linux原生界面、各套14个忽略用例和末版完整原生矩阵；依赖future-incompat未消除。本轮没有提交、推送、部署或编辑kbox源码，前轮旧缓存无原件的历史风险说明保持原样。
