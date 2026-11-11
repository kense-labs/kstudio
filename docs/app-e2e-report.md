# KStudio 全应用可视化端到端测试报告

- 执行时间：2026-11-10 20:29–20:53（GMT+8）
- 被测版本：`main@7d997e9`，`target/debug/kstudio` 本轮重新编译（38s，无新增警告）
- 执行依据：`docs/app-e2e-ux-plan.md` 的 W0 基线 + W2 逐页面可视化
- 证据目录：`/tmp/kstudio-e2e/`
- 关系说明：本报告与 `docs/e2e-test-report.md`（双后端时代历史快照）独立，不改写它

## 1. 结论摘要

| 项 | 结果 |
|---|---|
| 静态契约门禁 | **5/5 PASS** |
| 无头真 E2E（更新链路） | **9/9 PASS** |
| 功能覆盖门禁 | **126/126 (100%) PASS** |
| 可视化采集 | **75/75 截图**，5 组，结构审计 0 问题、**0 组重复帧** |
| 全量轮次 N01/N02/N03 | **FAIL**：`24-builds-persisted` 启动抢前台 1 次（3 次重试均复现） |
| 复验轮次 | runtime **32/32 PASS**，前台/聚焦全 0；单视图重采 **PASS** |
| 视觉复核 | 抽查 13 张：**12 PASS / 1 BLOCKED** |
| E4 真实交互 | **BLOCKED**（GPUI 无 AX 树；另有 22 个 AX 快照工具侧超时） |

**一句话结论**：截图证据完整可信，但按项目红线 N01 是整轮硬门槛，全量轮次因一次 macOS 偶发激活判 **FAIL**，不能宣称整轮全绿。复验轮次与单视图重采证明这不是产品缺陷。本轮完成的是 W0 + W2 的**可视化**部分，W1 深链补齐、W3 组件/E2 写入、W4 UX 改造尚未执行。

## 2. 环境与方法

| 项 | 值 |
|---|---|
| 采集工具 | `agent-desktop` 1.0.2（`list-windows` / `snapshot --window-id` / `screenshot --window-id`） |
| 备用截图 | `screencapture -x -l <CGWindowNumber>`（仅在 agent-desktop 截图失败时） |
| 启动方式 | 临时 `KStudioRunner.app`（`LSUIElement=1`）+ `open -g`，launcher 读 `current-view`，注入 `KSTUDIO_HOME` 临时目录 |
| 隔离 | 全应用 43 个视图带 `--demo`（模拟机器，不读写真实配置、不接触真实机器/GitHub）；运行时 32 个视图保持原状 |
| 窗口选项 | 所有深链附 `display:builtin`（不抢键盘、不加托盘图标、不置顶） |
| 单实例 | 每视图先按 launcher PID 精确终止自己启动的实例，再以新深链启动；从不按进程名 `pkill` |
| settle | 6.0s（所有 75 个视图的 `meta.json` 均 `settle=6`，满足 `check-coverage.py` 的 `>=5` 门槛） |

**红线（全程遵守）**：未调用 `focus-window`、未发按键注入、未做物理坐标点击、未注入 `cmd+r`；`forbidden_used=[]`。前台应用在采集期间由用户自行切换（UU远程 / 夸克 / WorkBuddy / QQ音乐 / iTerm2），工具链不主动改变。

## 3. W0 静态与无头门禁

| 门禁 | 结果 | 证据 |
|---|---|---|
| `gen-features.py --check` | OK，126 features（13 页/10 对话框/27 动作/16 字段/3 Tab/5 工具栏/52 动词） | `00-gates.txt` |
| `check-runtime-parity.py` | OK，13 files / 90 contracts | `00-gates.txt` |
| `check-runtime-icons.py` | OK，350 注册图标名；292 references / 292 legal / **0 illegal** | `00-gates.txt` |
| `check-update-wiring.py` | OK，23 contracts + 2 禁止项，负向自检通过，TTL=poll=43200s | `00-gates.txt` |
| `check-brand-icons.py` | OK，BADGE=824 / K=60.44% / 14 变体 / 10 icns slots | `00-gates.txt` |
| `update_e2e.py` | **9/9 PASS**：混合 release 选版、TTL 零请求、304 复用、503/断网缓存回退、无缓存报错、同版本、仅 kbox release | `update-e2e.txt` |
| `check-coverage.py` | **126/126 (100.00%) PASS** | `coverage.txt` / `coverage.json` |

另验证 CLI：`status --json --demo` 返回 9 台机器、3 条 attention，顶层含 `demo` 标记（`demo-status.json`），与 GUI 概览的机器数一致。

## 4. 可视化采集结果

### 4.1 分组结果（全量轮次，13m58s）

| 组 | 视图 | 截图 | demo | 内容 |
|---|---|---|---|---|
| `runtime` | 32 | 32/32 | 否 | 13 运行时页、表单深链、7 类操作弹窗、构建历史空态/持久化 |
| `main` | 10 | 10/10 | 是 | 概览、Jobs、用量、活动、活动筛选、Boxes、GitHub、批量执行、定时任务、工作区 |
| `entity` | 10 | 10/10 | 是 | 机器、Runner、会话、桌面、日志、服务、工作区详情、仓库、Issue、分屏 |
| `dialog` | 14 | 14/14 | 是 | 添加机器/新建 Box/工作区/会话、云机器、VM、重命名、菜单、命令面板、确认、关于、许可证、快捷键、主题 |
| `settings` | 9 | 9/9 | 是 | 通用/外观/图标/终端/GitHub/云服务/提示词/键盘/编辑提示词 |
| **合计** | **75** | **75/75** | 43 | — |

概览页无 `overview` 深链，本轮用 `--view display:builtin`（只带窗口 token、不带路由 token）令 Route 保持默认值即可采集，无需改产品代码 —— 这也验证了规划里把该缺口列为「可用低成本方式绕过」。

### 4.2 无焦点纪律

| 轮次 | 视图 | 截图 | KStudio 前台 | 启动顶替前台 | 窗口聚焦 | 结论 |
|---|---|---|---|---|---|---|
| 全量 `--group all` | 75 | 75/75 | 1 | **1**（`24-builds-persisted`） | 0 | **FAIL** |
| 单视图重采 `--only 24-builds-persisted` | 1 | 1/1 | 0 | 0 | 0 | **PASS** |
| runtime 复验 `--group runtime` | 32 | 32/32 | 0 | 0 | 0 | **PASS** |
| AX 重采 `--only 50-main-overview,70-dialog-add-machine` | 2 | 2/2 | 0 | 0 | 0 | **PASS** |

- `mouse_delta_count`：全量轮次 34、复验轮次 10，均为**用户会话本身**在切换应用/移动鼠标（前台应用列表含 5 个应用）。N02 的判定是「工具链无任何指针操作」，工具清单里没有 click/press/move，坐标变化仅作记录，不作为失败项。
- 全量轮次里 `20-detail` 也曾 retry 1 次后通过；`24-builds-persisted` 三次重试都顶替前台，第三次被如实记为失败，断言**未放宽**。

### 4.3 结构审计

对全部 75 个视图逐一核对（`visual-audit-all.json`）：

- PNG 存在且 > 10000 字节：`75/75`；`shot_ok=true` 且 `settle>=5`：`75/75`。
- `meta.json` 的 `group` / `demo` 与视图定义一致：`75/75`，无串组、无 demo 状态泄漏。
- 窗口 `focused=false`、`frontmost_to_kstudio=false`：`74/75`（唯一例外即 §4.2 的偶发项）。
- **MD5 重复帧：0 组**。75 张截图内容两两不同，排除了「被遮挡窗口返回缓存帧」这一历史问题，也证明每个深链确实切换到了不同状态。

### 4.4 AX 快照与 E4 边界

| `ax_refs` | 数量 | 说明 |
|---|---|---|
| `3` | 51 | 窗口 + Close / Full Screen / Minimize，无应用内控件 |
| `2` | 2 | `91-settings-appearance`、`92-settings-icons` |
| `unavailable`（原为 null） | 22 | `agent-desktop snapshot` 返回 `TIMEOUT / refstore.lock` 锁超时 |

- 22 个超时**不是应用缺陷**，是采集工具侧限制；重采 `50-main-overview` 与 `70-dialog-add-machine` 仍复现，故判定为工具侧系统性问题。
- 本轮已改 `collect.py`：超时现在写 `ax_refs="unavailable"`、`ax_available=false`、`ax_error="TIMEOUT"`，不再静默存 `null`；截图链路与 snapshot 相互独立，截图证据不受影响。
- 51 个成功快照全部只有 3 个系统按钮 ref，**再次印证 GPUI 0.2.2 无应用内 AX 节点**。因此 E4（真实点击/按键/拖拽）保持 BLOCKED，本报告不把任何截图称作「功能已被点击验证」。

## 5. 视觉复核（抽查 13 张）

| 截图 | 判定 | 观察 |
|---|---|---|
| `50-main-overview` | PASS | 9 台机器卡片、3 条诊断告警、会话状态、右上「新建会话」；无黑屏/重叠 |
| `51-main-jobs` | PASS | 57% Runner 忙碌率、排队 1 / 运行中 4、表格列头与行尾 `...` 按钮 |
| `54-main-boxes` | PASS | 2 张任务卡 + 4 个工作区，行尾有可见「打开/暂停/删除」按钮 |
| `58-main-workspaces` | PASS | 4 张工作区卡、git/PR 状态、右上「新建工作区」、行尾操作按钮 |
| `62-entity-session` | PASS | Claude Code 终端输出完整、工具栏「工作中/操作/交接/结束」；无黑屏 |
| `63-entity-desktop` | **BLOCKED** | 停留「正在连接...」+ 中央 spinner，主体未渲染；demo 不提供真实桌面流。页面骨架与工具栏正常，但按判定标准不能计 PASS |
| `65-entity-services` | PASS | 5 行服务表（api failed / nginx / postgres / runner / redis dead），行内「启动/停止/重启策略」按钮带图标 |
| `70-dialog-add-machine` | PASS | 名称/SSH 主机表单、ssh config 建议列表、4 个底部按钮；浮层居中 |
| `74-dialog-cloud` | PASS | 云厂商 tab、地区、规格价格表、预装环境、底部「创建：$24/月」（仅渲染，未点击） |
| `78-dialog-palette` | PASS | 搜索 `build` 空态写「没有匹配结果，输入 > 使用命令。」—— 空态给了可执行的下一步 |
| `79-dialog-confirm` | PASS | 标题「移除 forge-01?」、正文「将从 GitHub 注销」、按钮「移除 Runner」带图标 |
| `81-dialog-licenses` | PASS | 许可证列表 6 项、关闭按钮；设置浮窗 + 许可证 + 概览三层模态层叠正常 |
| `90-settings-general` | PASS | 9 个 tab 全部可见（通用/外观/终端/GitHub/云服务/iPads/提示词/键盘/关于）、开关与安装按钮 |

**视觉基线**：全部截图为深色 GPUI 主题、无黑屏、无元素重叠、无错误卡片；`settle=6s` 下未见「正在读取运行时」半加载页（桌面页的「正在连接」是 demo 环境限制，见上表）。

## 6. 发现与对规划的修正

| ID | 发现 | 处理 |
|---|---|---|
| D1 | **demo 世界每进程独立**：`src/fleet/engine.rs:107` 每次 `Engine::new` 都 `Arc::new(World::new())`，`PersistedState::default()` 不落盘。GUI 与 CLI 只共享确定性种子数据，写入状态不跨进程同步 | 规划 §0 / §4.4 / R3 已回写修正：原「CLI/MCP 写入 → GUI 联动」E2 路径不成立，改为单进程写入读回 + 深链预置截图同值对照；可序列化共享状态列为 W1 新增工作项 |
| D2 | **通用确认弹窗已符合基线**：`79-dialog-confirm` 的标题、正文、动词按钮都具体 | 规划 U02 收窄到 schedules / services 的**页面内联确认**与 `dialogs.rs:1644` 固定 `trash-2` 图标 |
| D3 | **Boxes / Workspaces 已有行尾可见按钮**：`54-main-boxes`、`58-main-workspaces` 实拍均有 | 规划 U06 收窄到 sessions / github / overview / detail / root 等仍只有右键的列表 |
| D4 | **设置 9 tab 存在但只有 7 个可深链直达**：`90-settings-general` 显示 iPads / 关于两个 tab，`settings:<tab>` 的 match（`root.rs:1590-1600`）无对应分支 | 规划 §2.4 / §2.5 的 W1 缺口得到实拍印证，仍需补深链 |
| D5 | **demo 数据随时间漂移**：`50-main-overview` 显示「0 台在线」，`74-dialog-cloud` 背景显示「8 台在线」（异步机器检查进度不同） | 印证规划 R4：截图不可做像素基线，需 demo 时间冻结开关 + 结构断言 |
| D6 | **主题文档不一致**：实拍 13 张全部深色；`docs/e2e-test-plan.md:98` 视觉断言写「浅色主题一致」，而历史报告 E26 写「深色 GPUI 主题」 | 记录为文档待修正项，不影响本轮判定 |
| D7 | **AX 工具侧超时**：22 个视图 `refstore.lock` TIMEOUT，重采复现 | `collect.py` 已显式标记 `ax_available` / `ax_error`；E4 仍 BLOCKED |
| D8 | **无焦点断言不能被放宽**：全量轮次 1 次偶发激活即整轮 FAIL | 保留原轮次 FAIL 结论，另附复验轮次 PASS，不用「重试后通过」掩盖 |

## 7. 覆盖口径（按规划 §1.3）

| 级别 | 本轮状态 |
|---|---|
| E0 静态契约 | 5 个门禁全绿 + 90 contracts + 23 wiring contracts |
| E1 行为逻辑 | `check-coverage.py` 126/126，Rust 参数化测试实际打印 `... ok` |
| E2 真端到端 | 更新链路 9/9；CLI `--demo --json` 只读验证通过；**写入链路未执行**（见 D1） |
| E3 GUI 可达性 | 75/75 截图，其中 74 项满足全部红线断言；`63-entity-desktop` 标 BLOCKED |
| E4 真实交互 | **BLOCKED**：GPUI 无 AX 树（成功快照仅 2–3 个系统按钮 ref），无法自动点击；替代验证为 E1 行为单测 + E2 链路 + E3 状态预置截图 |

明确声明：本报告的覆盖率是「行为逻辑有自动化断言 + GUI 可达性有截图证据」，**不等于每个按钮都被真实按下**。

## 8. 结论与下一步

本轮实际完成：W0 基线固化、W2 逐页面可视化采集（并额外把采集基建扩展到全应用 43 个视图）、视觉复核、覆盖率回归。**未执行**：W1 补齐 6 个深链与 demo 冻结、W3 组件级单测与 E2 写入链路、W4 UX 改造。

建议下一步（按优先级）：

1. 修 W1 的 D1：决定是给 demo World 加 `KSTUDIO_HOME` 下可序列化共享状态，还是接受「写入 E2 只在单进程内验证」。这决定 W3 能否做 GUI↔后端联动。
2. 补 D4 的 `settings:ipads` / `settings:about` 深链，以及 `overview` / `MonitorPassword` / `Power` / `RuntimeDetail::Image|Build` 直达入口，消除本轮靠 `display:builtin` 绕过的临时做法。
3. 给 demo 加时间冻结开关（D5），再把 75 张截图升级为可复现的结构基线。
4. 若要 E4 不再是 BLOCKED，需单独立项评估 GPUI AX 桥接；在此之前保持 E4 显式披露。

## 9. 证据索引与复现

关键文件（均在 `/tmp/kstudio-e2e/`）：

- `probe-log-all.json`（全量 75 视图）、`probe-log-runtime.json`（复验 32）、`probe-log-retry-24.json`（单视图重采）
- `visual-audit-all.json`、`visual-audit-app.json`、`coverage.json` / `coverage.txt`
- `00-gates.txt`、`update-e2e.txt`、`demo-status.json`
- `collect-all.log`、`collect-runtime.log`、`retry-24.log`、`retry-ax.log`
- 75 组 `NN-*.png` + `NN-*.meta.json` + `NN-*.ax.json`。目录里另有少量双后端时代遗留的旧证据（如 `19-docker-commands`），不属于本轮清单；结构审计按本轮 75 个 tag 白名单逐一核对，未把历史文件计入。

```bash
cargo build --locked -p kstudio --bin kstudio
python3 scripts/e2e/gen-features.py --check
python3 scripts/check-runtime-parity.py
python3 scripts/check-runtime-icons.py
python3 scripts/e2e/check-update-wiring.py
python3 scripts/check-brand-icons.py
python3 scripts/e2e/update_e2e.py
python3 scripts/e2e/collect.py --group all --settle 6
python3 scripts/e2e/check-coverage.py
```

## 10. 本轮工作区改动（未提交）

| 文件 | 改动 |
|---|---|
| `scripts/e2e/collect.py` | 视图按 5 组管理（新增 43 个全应用视图）、`--group` / `--demo` 参数、launcher 按视图写 `current-demo`、`meta.json` 增加 `group`/`demo`/`ax_available`/`ax_error`、AX 超时显式标记、summary 增加 `by_group` |
| `docs/app-e2e-ux-plan.md` | 上一轮规划；本轮回写 D1 / D2 / D3 / D4 相关修正（§0、§4.4、R3、U02、U06） |
| `docs/app-e2e-report.md` | 本报告（新增） |

第一轮产品代码（`src/`）**未改动**；`runtime-features.json` 由 `check-coverage.py` 重新生成，内容一致。第二轮的根本改造改动了 `src/`，详见 §11。

## 11. 根本改造验证结果（21:15–21:5x）

用户要求「根据第一性原理从根本进行优化」。诊断结论：上一轮所有补丁（二进制时间戳、AX 重试、抢前台诊断、三态视图）都在补偿**同一个缺口**——应用内部的动作与状态没有对外可观测的表示，只能从窗口外部截图反推。根本解法是把功能验证移到状态转移层。

### 11.1 落地内容

| 文件 | 作用 |
|---|---|
| `src/ops/action_contract.rs`（新增） | `ACTIONS` 动作值表（11 个跨页面动作）、`plan_action` / `confirm_spec` / `notice_spec` 纯决策函数、6 个 `include_str!` 参数化测试。放在 `src/ops/` 而非 `src/ui/`，因为 `mod ui` 被 `gui` feature 门控 |
| `scripts/e2e/action-contract.json`、`gen-actions.py` | 从 Rust 值表生成清单，`--check` 做只读漂移检测 |
| `scripts/e2e/check-actions.py` | 16 条连线契约 + 4 条禁止项 + 逐条内存负向自检，锁住「每个 handler 都委托动作表」 |
| `src/ui/services.rs` | `act` 改走 `plan_action` 完整决策；`compose_service` 的确认策略改查动作表；删除两处硬编码确认集合 |
| `src/ui/schedules.rs` | 点击传已登记动作 id；成功/失败通知由 `notice_spec` 生成；未登记动作被拒 |
| `src/ui/root.rs` | `Notice` 增加 `sticky`，错误通知常驻且**新增手动关闭按钮**（原来没有，否则会永久遮挡）；新增 `notify_spec` 单一入口，70 处旧调用点保持兼容 |
| `.github/workflows/ci.yml` | 新增清单漂移门禁、连线门禁、无 GUI 动作测试 |
| `scripts/e2e/collect.py` | 增加二进制新鲜度校验（`cargo test` 不会更新 bin，本轮又踩到一次） |

行为不变的部分：服务/定时任务的 engine 调用、确认与二次执行流程、成功文案均保持原样。行为改变的部分：动作失败的通知不再 6 秒消失（修 U01 核心语义），确认文案由具体动词 + 目标名生成（修 U02 的根因，而非逐页补文案）。

### 11.2 验证结果

| 项 | 结果 |
|---|---|
| `cargo build --locked -p kstudio --bin kstudio` | **零警告**（新增的 4 个 dead_code warning 通过让纯函数成为真实生产路径消除，未用 `allow` 掩盖） |
| 动作契约测试（默认构建） | **6/6 PASS** |
| 动作契约测试（`--no-default-features`，无 GUI） | **6/6 PASS** —— 功能验证已不依赖窗口 / AX / demo / 截图 |
| `check-actions.py` | OK，16 contracts / 4 forbidden / 11 actions / 负向自检通过 |
| 全套静态门禁 | `gen-actions --check` OK、16 连线门禁 OK、`gen-features --check` 126 OK、parity 90 OK、图标 292/292 legal、更新连线 23+2 OK、品牌图标 OK |
| `check-coverage.py` | **126/126 (100%)** 无回归 |
| 全量 `cargo test --workspace --locked` | **400 passed / 4 failed**，4 个均为既有环境用例：`fleet::ssh`（DNS 把 invalid host 解析成 connection reset）、`ui::input`（Option-Backspace 词数 11 vs 14）、`ops::engine_tests`（本地 runner offline vs idle）、`fleet::workspaces`（超时子进程被杀）。这些文件本轮均未改动，与历史基线同类 |
| GUI 冒烟（3 个改动过的页面） | **3/3 截图**，前台不变、窗口聚焦 0、鼠标变化 0 |

### 11.3 一个反向印证

冒烟时 `65-entity-services` 连续两次（`settle=6` 与 `settle=12`）都停在「正在查询 Forge…」，而同一视图在 §4 的全量轮次里是有 5 行服务数据的。`git diff` 确认本轮只改了 `act` / `compose_service` 两个点击路径，**加载路径未触碰**，因此不是回归，而是 demo 异步状态不稳定（D5 / R4 的更强证据）。这恰好说明为什么功能结论不能建立在截图上：新范式的 6 个测试完全不受此影响。

### 11.4 对波次的影响

- 截图采集（`collect.py` 的 75 视图）**降级为视觉冒烟**，不再承担功能覆盖率；N01 偶发激活、AX 锁超时、demo 漂移都不再影响功能结论。
- W1 的「给 demo 加可序列化共享状态」不再是 E2 链路的前置条件——纯函数层的闭环不依赖跨进程状态。
- W3 的「动作可测化」已落地首批 11 个动作；继续把 `MenuTarget` / `DialogEvent` / 其它页面的动作登记进 `ACTIONS` 即可线性扩展，每新增一个动作自动变成一个测试用例。
- W4 的 U01（两套通知）与 U02（确认文案）在**根因层面**部分修复：语义与文案生成已统一，但 `runtime.rs` 的私有分级通知、`services.rs` 的 7 处内联确认条、70 处旧 `notify_user` 调用点尚未迁移到新入口。
- E4 仍 BLOCKED：GPUI 无 AX 树的事实没变，但现在「按钮逻辑正确」由进程内测试回答，E4 只剩下「像素级点击」这一层，价值大幅下降。

## 12. 全部优化收尾与最终端到端测试（21:49–22:5x）

§11 只完成了机制层；本节是覆盖层与全量回归。三个独立文件集由并行子代理处理，核心契约与集成在主线程完成，最后统一编译（一次通过、零警告）。

### 12.1 优化完成清单

| 项 | 做法 | 效果 |
|---|---|---|
| U01 通知统一 | `root.rs::notify_user` 改为委托 `notify_spec`；`runtime.rs` 删本地级别枚举，`pub use` 契约的 `NoticeLevel`（加 `Success`） | **1 处改动让 69 处旧调用点全部获得「错误常驻 + 可关闭」语义**；两套严重级别类型合一 |
| U02 确认统一 | 新增 `confirm_icon(label)` 纯函数；`dialogs.rs` 不再固定 `trash-2`；`services.rs::confirm_row` 委托 `kit::confirm_inline`（构造 `ConfirmSpec`）；`schedules.rs` 删除改二次确认（Root 新字段 `schedule_confirm`，tooltip 用 `confirm_spec` 生成具体文案） | 7 处内联确认保留定制文案（pid/会话数）但图标与严重性收归一处；删除动作不再一键执行 |
| U03 空态 CTA | 新增 `kit::empty_state_with_cta`（原 `empty_state` 签名不变，37 处调用点不动）；overview / boxes / workspaces / usage / run 五页各迁移 1 处 | 空态有可执行的下一步 |
| 动作表铺满 | `ACTIONS` 11 → **32**（新增 session / box / runner / machine / workspace / cloud / vm / image 等），清单重新生成 | 每登记一个动作自动变成一个参数化测试用例 |
| U04 键盘等价 | `dismiss()` 开头 `self.notice = None`，Esc 可关闭常驻通知（与鼠标 × 等价） | 部分缓解；框架级 AX 仍受限 |
| U05 搜索 Esc | `logs.rs`、`github.rs` 搜索框订阅 `InputEvent::Cancel` 并清空 | 两个页面与全局搜索行为一致 |
| U07 图标门禁 | `check-runtime-icons.py` 扫描全部 `src/ui/*.rs`；修 `act()` 规则按文件限定（services 的 `act` 第二参数是动作字符串，menu 才是图标）、`sessions.rs` 条件表达式误报 | **541/541 legal、0 illegal**，不再只覆盖 6 个文件 |
| U11 上限统一 | `activity.rs MAX_ENTRIES 300 → 200` | 与运行时事件/操作日志一致 |
| W1 深链 | 新增 `overview`、`settings:ipads`、`settings:about`、`state:empty\|error\|loading` | 概览与两个设置 tab 可直达；三态可预置 |
| 冒烟层四项 | `collect.py`：AX 有限重试、抢前台逐次 `attempts` 记录、states 分组（75→78 视图）、`--frozen`；`demo.rs` 加 `demo_now()` 读 `KSTUDIO_DEMO_FROZEN`（16 处 `Utc::now()` 全替换） | 采集可复现、失败可诊断 |

### 12.2 最终验证矩阵

| 项 | 结果 |
|---|---|
| `cargo build --locked -p kstudio --bin kstudio` | **零警告** |
| 动作契约测试（默认 / `--no-default-features`） | **7/7 PASS**（两种构建；含新增 `confirmation_icons_follow_the_verb`） |
| `check-actions.py` | OK，**39 contracts / 8 forbidden / 32 actions**，逐条负向自检通过 |
| 全套门禁 8 项 | 清单漂移、动作连线、126 项清单、parity 90、图标 541、更新连线 23+2、品牌图标、更新链路 E2E **9/9** —— 全 PASS |
| 全量 `cargo test --workspace --locked` | **401 passed / 4 failed**，4 个失败名单与 §11 完全一致（既有环境用例），无新增失败 |
| 最终 GUI 采集 `--group all --settle 6 --frozen` | **78/78 截图 PASS**，前台顶替 0、窗口聚焦 0、鼠标变化 0（本轮无 §4.2 的偶发激活） |
| 结构审计 | 78/78，**0 issues、0 组重复帧**，全部 `frozen=true`、`settle=6`、`attempts` 已落盘 |
| `check-coverage.py` | **126/126 (100%)** |

### 12.3 复核与两处如实记录

- 视觉复核 4 张：`95-state-error` 显示常驻错误通知「端到端：模拟错误态（常驻，可关闭）」**带 × 关闭按钮**；`57-main-schedules` 四行任务与运行/暂停/删除按钮齐全；`50-main-overview` 九台机器、告警卡、无通知残留。
- `74-dialog-cloud` 本轮停在「正在领取 DigitalOcean 目录与价格…」加载态（§4 全量轮次里是完整价格表）。`--frozen` 冻结的是 demo 世界时间，异步目录拉取仍可能超过 6s settle；这是截图层的固有不稳定性，再次说明功能结论不能建立在截图上。
- **AX 重试的字段判断有误**：最终轮次 25 个视图 `ax_refs=unavailable` 且 `ax_retries=0`，因为 agent-desktop 把 `retryable` / `retry_after_ms` 放在 `error.recovery`，而脚本读的是 `error.disposition`。已修正（两种结构都兼容），并重采 3 个视图验证：2 个重试 1 次后拿到 `ref_count=3`，1 个直接成功。全量 78 视图未因这次元数据修复重跑。

### 12.4 仍未完成 / 框架限制（不掩饰）

- **U12**：轮询周期与各类超时常量仍散落在 `runtime.rs` / `root.rs` / `updates.rs` / `api.rs`，未集中为配置。
- **W1 剩余深链**：`Modal::MonitorPassword` / `Modal::Power` 无直达；`RuntimeDetail::Image|Build` 无直达（现有 `runtime:images:detail:*` 走 `select_image()`，属替代路径）。
- **E4 / 无障碍**：GPUI 0.2.2 无 AX 树，应用内控件对 VoiceOver 不可达、无 Tab 焦点链；本轮只补了 Esc 关闭通知这一条键盘等价路径。E4 保持 BLOCKED。
- **demo 异步加载态**：冻结时间不冻结后台检查，个别页面在 6s 内仍显示加载中；截图只作视觉冒烟。
- 全部改动**未提交**（`git status` 为 6 个已跟踪文件修改 + 若干新文件）。

## 13. 第三轮收尾（23:50–00:30）：常量集中、深链补齐、截图判定

用户「继续优化」。本轮把 §12.4 里可完成的两类受限项做掉，并尝试解决截图加载态问题。

### 13.1 完成项

| 项 | 做法 |
|---|---|
| U12 常量集中 | 新建 `src/ui/limits.rs`（`NOTICE_TTL=6s`、`MAX_LOG_ENTRIES=200`），`root.rs` / `runtime.rs` / `activity.rs` 七处引用改为共享常量，值不变；门禁禁止硬编码回退 |
| 剩余深链 | `power:<machine>`、`monitor-password:<machine>`、`runtime-image-detail`、`runtime-build-detail` 四个直达入口；新增 4 个采集视图（78 → 82） |
| 动作表 | 32 → **47** 个动作（新增 machine/workspace/files/session/github/service/compose 等），清单重新生成，7 个 Rust 测试不变 |
| 黑屏自动判定 | 新增 `scripts/e2e/pixels.swift`（CoreGraphics 采样 32×24 量化网格 + 颜色数/亮度跨度），`shot_ok` 现在要求非黑屏；本轮 **0 个 blank_screen** |
| 门禁 | `check-actions.py` 扩到 **53 contracts / 11 forbidden / 47 actions**，逐条负向自检 |

### 13.2 一个诚实的技术结论：稳定检测在本 host 不适用

按「内容稳定后再截图」的思路加了连续两帧比较，但实测发现：
1. 严格 md5 相等永远不成立（页面有实时脉冲图、时钟、CPU 百分比）；
2. 改成 32×24 量化网格的差异比例后，诊断字段 `stability_diff=None` —— 说明 `screencapture -x -l` 在本 host 抓不到后台窗口的临时帧（最终截图走 agent-desktop 正常）。

因此把行为定为：**抓帧失败立即返回 `stable=None`（未检测）并记录 `stability_rounds`，不空转预算、不伪造 `stable=False`**。最终轮次 82 个视图全部 `stable=None`。黑屏判定不受影响（它分析的是最终 PNG）。结论：加载态问题不能靠这个 host 的外部临时帧解决，截图仍只作视觉冒烟；这比留一个永远报失败但毫无信息量的机制更诚实。

### 13.3 最终验证矩阵

| 项 | 结果 |
|---|---|
| 编译 | `cargo build` 零警告 |
| 动作测试（默认 / `--no-default-features`） | **7/7 PASS**（两种构建） |
| 全套门禁 | **8/8 PASS**；动作连线 53+11、清单 47 项、parity 90、图标 **541/541 legal**、更新连线 23+2、品牌图标、更新 E2E 9/9 |
| 全量 Rust | **401 passed / 4 failed**（4 个既有环境用例，名单不变，无新增） |
| 最终 GUI 采集 `--group all --settle 6 --frozen` | **82/82 截图 PASS**；KStudio 前台 0、启动顶替 0、窗口聚焦 0 |
| 结构审计 | 82/82、**0 issues、0 组重复帧**；全部 `frozen=true`、`settle=6`、`attempts` 落盘 |
| AX 快照 | **82/82 拿到 ref_count**（20 次有限重试生效），§12.3 的 25 个 unavailable 已消除 |
| 黑屏判定 | 0 个 blank_screen；采样器输出 distinct 125–180、亮度跨度 ≈ 0.94–1.0 |
| 覆盖率 | **126/126 (100%)** |

### 13.4 视觉复核与仍受限

- `84-dialog-power`：标题「关机 Forge?」，正文写明 2 个会话结束、2 个任务停止、需 Wake on LAN，按钮「取消 / 关机」带电源图标 —— 确认具体化已生效。
- `99-detail-image`：运行时镜像详情三栏（导航 / 镜像列表 / 详情）、概览·层历史·配置·原始 JSON 四个标签渲染正常。
- **新发现**：镜像详情的空态是纯文字「暂无数据」，没有下一步 CTA —— 属于 U03 未迁移的剩余空态（37 处中只迁了 5 处），如实列为后续工作。
- 仍受限：GPUI 无 AX 树 → VoiceOver 不可达、无 Tab 焦点链，E4 BLOCKED；demo 异步目录拉取不受时间冻结约束，个别页面 6s 内仍是加载态。

### 13.5 工作区

`git status`：21 个已跟踪文件修改 + 8 个新文件（含 `src/ui/limits.rs`、`scripts/e2e/pixels.swift`），**全部未提交**。

## 14. 缺陷修复轮（11-11 08:46 起）

### 14.1 先纠正两处此前的误判

1. **「4 个既有环境失败」不成立**：`ui::input::tests::words_end_at_slashes_and_spaces` 是确定性逻辑失败。`is_word` 只认字母数字与下划线，`/` 与 `-` 不是词字符，所以 `word_start("kense-labs/openrunner", 21)` 实现返回 **11 是正确的**，测试期望 14（及后续 0/13/t.len()）全部过时。单独运行必现，与 ssh DNS / local runner / workspace 超时那三个环境用例性质不同。
2. **「登记 47 个动作」不等于「47 个动作被验证」**：生产代码里真正委托契约的只有 `services.rs::act`（`format!("service.{action}")`）、`compose_service`（`format!("compose.{action}")`）、`schedules.rs`（字面量 + `notice_spec`/`confirm_spec`）。按字面量与 `format!` 前缀精确统计，**15 个接入 UI、32 个仅契约**。此前用 47 描述覆盖成果是口径失真。

### 14.2 修复内容

| 缺陷 | 修复 |
|---|---|
| input 测试期望过时 | 按实际词边界重写：`word_start(21)=11`、`word_start(11)=6`、`word_end(0)=5`、`word_end(5)=10`，新增 `word_end(10)=len` 覆盖斜杠；门禁禁止回退到旧值 |
| `schedule_confirm` 状态残留 | `navigate()` 开头、`schedule_do()` 开头、列表行点击 handler 三处清空；离开页面或执行任何动作都会解除 armed 状态 |
| 错误通知全量 sticky | 新增 `notify_hint(text, cx)`（Error 级别、`sticky=false`），把 7 处提示/校验类错误（无效端口、请先添加机器、请选择机器、无法分屏、请在终端运行 gh、未登记动作、无密码）改为可自动消失；动作失败的 `Err(e)` 仍常驻以保留 stderr |
| 动作清单口径 | `gen-actions.py` 为每行生成 `wired` / `wiring`（字面量 id 或 `format!` 前缀拼接），`counts` 增加 `wired` / `unwired`；新增 Rust 测试 `wired_actions_do_not_regress`（≥15）与门禁 `MIN_WIRED=15`，防止接入静默回退 |
| 稳定检测死逻辑 | 删除 `wait_for_stable` / `_stability_frame` / `_cg_window_number` 与 5 个常量（共约 90 行），`capture_one` 直接写 `stable=None`（明确「未检测」）；`pixels.swift` 删掉不再使用的 grid，只保留黑屏判定所需的 distinct / luminance_spread |
| 深链硬编码 demo 机器 | `power` / `monitor-password` 合并为一个分支：无参数时取 `snapshot.machines.first()`，无机器则 `notify_hint` 并返回；禁止项防止回退到硬编码 `forge` |

### 14.3 静态与单测验证

| 项 | 结果 |
|---|---|
| `cargo build` | 零警告 |
| 全量 `cargo test --workspace --locked` | **403 passed / 3 failed**（3 个均为环境用例：ssh DNS、local runner、workspace 超时）；此前 401/4 中的确定性失败已消除 |
| 动作契约测试（默认 / `--no-default-features`） | **8/8 PASS**（新增 `wired_actions_do_not_regress`） |
| `check-actions.py` | OK，**56 contracts / 13 forbidden / 47 契约（15 接入、32 仅契约）**，逐条负向自检通过 |
| `gen-actions.py --check` | OK，47 契约 / 15 接入 / 21 需确认 |
| 其余 7 项门禁 | 清单 126、parity 90、图标 541/541、更新连线 23+2、品牌图标、更新 E2E 9/9 —— 全 PASS |
| `pixels.swift` | 重新编译，对概览图输出 distinct=180、亮度跨度≈1.0，黑屏判定仍可用 |

### 14.4 仍受限（如实）

- **E4 / 无障碍**：GPUI 0.2.2 无 AX 树，VoiceOver 不可达、无 Tab 焦点链；本轮只补了 Esc 关闭通知这一条键盘等价路径。
- **demo 异步加载态**：`--frozen` 冻结世界时间，不冻结后台目录拉取与相对时间文案，截图仍只作视觉冒烟。
- **U03 剩余空态**：`empty_state` 调用点约 33 处，其中 6 处已带 CTA（含定义），**约 27 处仍是纯文字**。复核发现镜像详情的「暂无数据」来自通用组件 `kv_list`——组件层不该塞 CTA，应在调用页面处理，本轮未强行改动。
- **32 个仅契约动作**：不是 bug，是明确的「已登记待接入」状态；清单与报告现已分开统计，不再把契约数当覆盖成果。
- **工作区**：约 29 个文件长期未提交。

### 14.5 全量采集回归（82 视图）

- `collect.py --group all --settle 6 --frozen` → **82/82 截图**，但按 N01 红线**整轮判 FAIL**：`19-commands-nomatch` 启动时顶替前台 1 次（3 次重试均复现），与 §4.2 的 `24-builds-persisted` 属同类 macOS 偶发激活。断言未放宽。
- 单视图重采 `--only 19-commands-nomatch` → **PASS**（前台保持 iTerm2、窗口聚焦 0、鼠标变化 0），确认是环境抖动而非本轮修复引入的回归。
- 结构审计：82/82、**0 issues、0 组重复帧**、全部 `frozen=true`、`settle=6`、**0 个黑屏**；AX 快照 **81/82**（4 次有限重试，1 个仍 unavailable）；`check-coverage.py` **126/126**。
- 结论：产品代码改动没有引入视觉或结构回归；原轮次 FAIL 如实保留，复验 PASS 单独记录，不用「重跑通过」掩盖红线结果。
