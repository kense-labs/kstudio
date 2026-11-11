# KStudio 运行时页面全机制视觉 E2E 报告

- 执行时间：2026-11-11 09:49–10:2x（GMT+8）
- 目标：用 `agent-desktop` 把运行时容器 13 个页面的**所有可预置机制**逐个触发渲染并截图分析
- 证据目录：`/tmp/kstudio-e2e/`（`60-m-*` … `66-m-*.png` + `.meta.json` + `.ax.json`）
- 采集日志：`collect-mechanisms.log`、`probe-log-mechanisms.json`、`visual-audit-mechanisms.json`

## 1. 为什么用状态预置而不是点击

GPUI 0.2.2 自绘窗口没有 AX 树，`agent-desktop` 看不到页面内控件；物理点击/按键注入又会违反无焦点红线。所以本轮新增了一条 `--view runtime-state:<page>:<mechanism>[:<value>]` 通道（`src/ui/runtime_probe.rs` + `src/ui/root.rs`），把每个机制表达为**纯内存字段赋值**：

- 不调用 `load_detail` / `select_image` / `runtime_execute`，不启动 kbox 查询、不执行 docker/kbox 命令、不写盘；
- `RuntimeUi.probe_frozen` 让 `RuntimeUi::apply` 忽略后台轮询 patch，保证注入的表格/图表/事件数据不会被冲掉；
- `seed()` 注入一套确定性数据：3 容器、2 镜像、3 网络、30 卷（可分页）、2 快照、2 Compose、1 预热池、3 磁盘行、6 事件、24 个采样点、1 条操作日志、12 行日志；
- 通知直接赋 `runtime.notice`（不走 `set_notice`），因此不受 6 秒 TTL 限制，三档都能拍到。

采集仍走 `collect.py`：`open -g` + `LSUIElement` + `display:builtin` + `KSTUDIO_HOME` 隔离 + 只按 launcher PID 结束实例；全程未调用 `focus-window`、未注入按键、未做物理点击。

## 2. 机制清单与逐张分析（61 视图）

判定：**PASS** = 机制在截图中清晰可见且无渲染异常；**视口限制** = 机制生效但元素落在滚动区下方，截图看不到；**无可见差异** = 字段已预置但该渲染路径不产生视觉变化。

### 2.1 13 个页面的数据态（`60-m-*`，13 张）

| 截图 | 机制 / 深链 | 视觉观察 | 判定 |
|---|---|---|---|
| `60-m-seed-overview` | `runtime-state:overview:seed` | 4 指标卡（2 运行中容器 / 2 镜像 / 3 网络·30 卷 / 1 需关注）、双曲线资源趋势、运行时状态 6 行、实时事件 6 条 | PASS |
| `60-m-seed-boxes` | `runtime-state:boxes:seed` | 3 行 probe-box 表格（running/exited/running）、Compose 2 行、预热池 1 行、快照 2 行、侧栏计数同步 | PASS |
| `60-m-seed-images` | `runtime-state:images:seed` | 2 行 probe/image、最近构建卡、操作日志；空态 CTA 消失 | PASS |
| `60-m-seed-network` | `runtime-state:network:seed` | 3 行 probe-net（列头：名称/驱动/子网/网关/隔离/端点）+ 行尾 `...` | PASS |
| `60-m-seed-volume` | `runtime-state:volume:seed` | 30 行卷表，视口内 16 行；分页控件在滚动区下方 | PASS（控件视口限制） |
| `60-m-seed-snapshots` | `runtime-state:snapshots:seed` | 2 行 probe-snap + 快照操作按钮 | PASS |
| `60-m-seed-compose` | `runtime-state:compose:seed` | 2 行 probe-stack（running / api,db 服务） | PASS |
| `60-m-seed-pool` | `runtime-state:pool:seed` | running、idle 2、in-use 1、max 4 | PASS |
| `60-m-seed-system` | `runtime-state:system:seed` | 运行时信息 6 行（版本/虚拟化/平台/后端/Home/刷新时间）、磁盘占用 3 行、重新探测按钮 | PASS |
| `60-m-seed-activity` | `runtime-state:activity:seed` | 4 指标卡、进程表、4 条 sparkline（CPU 红 / 内存白 / 网络绿 / 磁盘黄）、「最近 64 次采样」 | PASS |
| `60-m-seed-events` | `runtime-state:events:seed` | 类型 chip（全部/container/image/network）、6 条事件、资源统计、操作日志 | PASS |
| `60-m-seed-builds` | `runtime-state:builds:seed` | 构建历史 1 条 e2e-persisted、右侧详情、三个 Tab（所有步骤 0 / 内部步骤 0 / 原始输出）、「此构建没有可解析的步骤」提示 | PASS |
| `60-m-seed-commands` | `runtime-state:commands:seed` | 命令分组（KStudio CLI / kbox 清单与运行 / 诊断与排查）+ 每行复制按钮 | PASS |

### 2.2 搜索与筛选（`61-m-*`，5 张）

| 截图 | 机制 | 视觉观察 | 判定 |
|---|---|---|---|
| `61-m-search-boxes` | `search:probe-box` | 搜索框展开并填入 `probe-box`，容器 3 行（名字都匹配），Compose 项目被过滤为 0 | PASS |
| `61-m-search-open` | `search-open` | 搜索框展开但为空，出现「收起」「清除」按钮，数据完整 | PASS |
| `61-m-no-match` | `no-match` | 输入 `zzz-no-match`，镜像表显示「没有匹配的镜像」纯文字空态，**无 CTA** | PASS（暴露 U03 缺口） |
| `61-m-box-filter-running` | `box-filter:running` | 「运行中」选中，容器表只剩 2 个 running 行 | PASS |
| `61-m-box-filter-stopped` | `box-filter:stopped` | 「已停止」选中，只剩 1 个 exited 行 | PASS |

### 2.3 表格排序 / 显示全部 / 分页（`62-m-*`，5 张）

| 截图 | 机制 | 视觉观察 | 判定 |
|---|---|---|---|
| `62-m-sort-network` | `sort:network` | 「驱动 ↓」列头箭头出现 | PASS |
| `62-m-sort-volume` | `sort:volume` | 「驱动 ↓」列头箭头 | PASS |
| `62-m-sort-disk` | `sort:disk` | 磁盘占用表「总数 ↓」箭头 | PASS |
| `62-m-show-all` | `show-all:volume` | 表格仍显示前 16 行；「显示全部 / 显示其余 N 条」按钮在滚动区下方 | 视口限制 |
| `62-m-pagination` | `pagination:volume` | 「第 2/2 页 共 30 条」+ 上一页/下一页 + 显示全部 + 25~29 号卷 | PASS |

### 2.4 加载 / 错误 / 空 / 通知 / 事件（`63-m-*`，8 张）

| 截图 | 机制 | 视觉观察 | 判定 |
|---|---|---|---|
| `63-m-loading` | `loading` | 顶部 spinner 卡「正在读取运行时」，指标全 0，实时事件「暂无事件」 | PASS |
| `63-m-error` | `error` | 红色「部分数据读取失败 2」卡，列出 `core:boxes` / `full:images` 两条错误 + 重试按钮 | PASS |
| `63-m-empty` | `empty` | 4 指标全 0、趋势平线、运行时状态空白、暂无事件、操作日志 0 | PASS |
| `63-m-notice-info` | `notice-info` | 灰底信息卡 + info 圆图标 + 「端到端：信息通知（探针）」+ × 关闭 | PASS |
| `63-m-notice-success` | `notice-success` | 绿底成功卡 + 圆勾图标 + 关闭按钮 | PASS |
| `63-m-notice-error` | `notice-error` | 红底错误卡 + 三角警示图标 + 「错误通知常驻」+ 关闭按钮 | PASS |
| `63-m-events-off` | `events-off` | 橙色「事件订阅已暂停，以下为此前收到的事件」提示条，事件列表仍显示 | PASS |
| `63-m-event-kind` | `event-kind:container` | container chip 选中，列表从 6 条过滤为 2 条 container 事件 | PASS |

> 通知卡渲染在可滚动页面末尾。最初用「容器」页时完全看不到，改用内容最少的「预热池」页后三档都清晰可见——这是本轮对采集方案的一处修正。

### 2.5 详情 Tab / 加载 / 宽度（`64-m-*`，14 张）

| 截图 | 机制 | 视觉观察 | 判定 |
|---|---|---|---|
| `64-m-detail-logs` | `detail-logs` | 容器详情「日志」Tab 选中，出现「跟随」「清空」按钮，文本区显示注入的 `detail_content` JSON（不是 `log_lines`） | PASS（内容来源差异） |
| `64-m-detail-stats` | `detail-stats` | 「统计」Tab 选中，复用同一文本区显示 JSON | PASS |
| `64-m-log-follow` | `log-follow` | 日志 Tab + **「停止跟随」**按钮（跟随已开启）+ 12 行 `probe log line` | PASS |
| `64-m-exec-output` | `exec-output` | 容器详情 Overview，显示 `probe exec output: ok`；与 `detail-loading` 帧完全一致 | 无可见差异 |
| `64-m-image-layers` | `image-layers` | 镜像详情「层历史 0」选中，「暂无层历史」空态 | PASS |
| `64-m-image-config` | `image-config` | 「配置」Tab 选中，「暂无数据」空态 | PASS |
| `64-m-image-raw` | `image-raw` | 「原始 JSON」Tab 选中，黑底「无元数据」文本块 | PASS |
| `64-m-build-internal` | `build-internal` | 构建详情路由显示「找不到这条构建记录」，三个 Tab 均无内容 | 机制缺口 |
| `64-m-build-raw` | `build-raw` | 同上（仅像素级细微差异） | 机制缺口 |
| `64-m-build-expanded` | `build-expanded` | 与 `build-internal` 完全相同 | 机制缺口 |
| `64-m-detail-loading` | `detail-loading` | 容器详情 Overview 未出现「读取中」，仍显示 JSON | 无可见差异 |
| `64-m-image-detail-loading` | `image-detail-loading` | 镜像详情出现「读取中…」 | PASS |
| `64-m-resource-detail-loading` | `resource-detail-loading` | 网络详情出现「读取中…」+「原始 Inspect」区 | PASS |
| `64-m-width` | `width:420` | 停在容器列表页，左右分栏宽度变化不可见 | 视口/页面限制 |

### 2.6 弹窗与表单（`65-m-*`，5 张）

| 截图 | 机制 | 视觉观察 | 判定 |
|---|---|---|---|
| `65-m-confirm` | `confirm` | 「确认操作」弹窗：正文 `kbox rm -f probe-box-0`、「即将删除 1 项: probe-box-0」、红字「此操作不可撤销」、按钮「删除 1 项」带警示图标 + 取消 | PASS（U02 具体化生效） |
| `65-m-busy` | `busy` | 「运行容器」弹窗，「运行」按钮置灰并带 loading 图标 | PASS |
| `65-m-run-flags` | `run-flags` | `--rm` 取消、`-d`/`-i` 勾选，高级选项展开，命令预览随之变化 | PASS |
| `65-m-memory-unit` | `memory-unit` | 内存字段单位从 GB 变 MB | PASS |
| `65-m-form-all` | `form-all` | 16 个字段填入（nginx:latest / probe-filled / 512 / 1.5 / bridge …），高级选项 11 项展开，触发 `--rm 与 --restart 互斥` 黄色警告 | PASS |

### 2.7 选中态（`66-m-*`，5 张）

| 截图 | 机制 | 视觉观察 | 判定 |
|---|---|---|---|
| `66-m-checked` | `checked` | 批量条 + 4 个批量按钮 + 取消选择；**首轮截图暴露复选框缺陷（见 §3.1）**，修复后前两行有清晰勾 + 整行淡高亮、第三行有可见边框 | 修复后 PASS |
| `66-m-selected-box` | `selected-box` | probe-box-0 行整行高亮 | PASS |
| `66-m-selected-image` | `selected-image` | probe/image-0 行高亮 | PASS |
| `66-m-selected-build` | `selected-build` | 构建列表 e2e-persisted 选中，右侧详情完整显示 | PASS |
| `66-m-selected-compose` | `selected-compose` | probe-stack-0 行高亮 | PASS |

## 3. 逐个复核后发现的问题

| ID | 发现 | 处理 |
|---|---|---|
| D1 | 首轮 4 组重复帧中 2 组是 agent-desktop 返回的**缓存帧**（`width` 与 `seed-boxes`、`show-all` 与 `seed-volume` 完全相同） | 对 7 张重复视图单独重采，MD5 恢复互异；流程上保留 MD5 去重审计 |
| D2 | **构建详情 Tab 预置未打通**：`RuntimeDetail::Build` 用了硬编码 `probe-build`，fixture 记录 id 是 `build-e2e-1`，三个 Tab 都渲染「找不到这条构建记录」 | 已改为取 `runtime.builds.first().id`；复采后仍显示 fallback，说明 `open_view` 时 `runtime.builds` 为空（BuildHistory 加载时序），如实列为未解决缺口 |
| D3 | `exec_output` 与 `detail_loading` 在容器详情 Overview 路径下不产生可见差异 | 保留两张证据，标注「字段已预置但渲染路径无差异」 |
| D4 | 通知卡、表格「显示全部」等元素在可滚动页面末尾，内容多的页面截不到 | 通知改用预热池页解决；`show-all` 仍受视口限制，未强行改产品渲染顺序 |
| D5 | `61-m-no-match` 的「没有匹配的镜像」是纯文字空态，无下一步 CTA | 印证 U03 剩余约 27 处空态未迁移 |
| D6 | 镜像详情「配置」「原始 JSON」显示空态，因 seed 未注入 `image_inspect` / `image_layers` | 属注入数据限制，不是渲染缺陷 |
| D7 | `detail_loading` 在容器 Overview 不显示「读取中」，但 image/resource 的 loading 生效 | 说明该字段只作用于特定详情分支，列为机制语义差异 |

### 3.1 用户复核追加（10:40）：我上一轮判定过粗

用户贴出 `66-m-checked` 的裁剪图并标注「还明显存在很多 UI 问题」。核对后确认，我上一轮只看到「批量条和复选框出现」就判 PASS，没验证勾选状态是否真的可读。定位到 4 个真实问题并修复：

| 问题 | 根因 | 修复 |
|---|---|---|
| **选中行的复选框看不到勾** | `box_table` 自己手写了复选框，选中时 `.bg(theme.accent)` 白底 + `.child("✓")` 用默认文字色（也是浅色），等于白底白字；未选中时只有 `border_variant` 极暗边框，几乎不可见。于是「已选 2 个」却看不出哪两行 | 抽出共享 `kit::checkbox_box(theme, checked, size)`（复用 `checkbox_row` 的样式：accent 背景 + `icon("check", …, theme.accent_text)` 对比色勾 + 可见 outline），`box_table` 改用 20px 版本；选中行再加 `theme.accent.opacity(0.10)` 整行淡高亮 |
| **状态筛选与批量操作图标撞语义** | 「运行中/已停止」用 `play`/`square`，与批量条「启动/停止」完全一样 | 改为 `circle-check` / `circle-stop` 状态语义图标 |
| **通知卡文字与关闭按钮竖排居中** | `card()` 默认 `flex_col`，通知卡只调了 `.flex()` 没把方向改回 row，导致「文案」和「× 关闭」分成两行居中 | 显式 `.flex_row()`，现在是一行：图标 + 文案（flex_1）+ 右侧关闭按钮 |
| **搜索展开时「收起」「清除」两个 × 按钮** | 两个按钮都用 `icon("x")`，用户分不清 | 「收起」改 `arrow-left`，「清除」保留 `x` |

修复后重新采集 `66-m-checked`、`63-m-notice-{info,success,error}`、`61-m-{no-match,search-open,box-filter-running,box-filter-stopped}` 共 9 张复核：选中勾清晰、未选中边框可见、三档通知横向一行、两个搜索按钮图标可区分。门禁新增 5 条契约 + 2 条禁止项（`✓` 手写实现、状态筛选复用 `play`）防止回退。

**这轮之后剩余**：表格分页控件仍位于可滚动表格底部（30 行时视口外）；构建详情 Tab 预置、`exec_output` / `detail_loading` 无可见差异仍未打通。其余四项已在 §3.2 修复。

### 3.2 继续修复（11:00）：四项剩余 UI 问题

| 问题 | 修复 | 复核截图 |
|---|---|---|
| 搜索无匹配空态「没有匹配的镜像」无下一步；「最近构建 0」只有纯文字 | `empty_cta` 新增 `image_cta_clear`（清空 query + 同步 TextInput）；镜像搜索空态改挂「清除搜索」CTA；「最近构建」空态加居中的「去构建」按钮（跳构建页，用 Ghost 样式避免整行白条） | `61-m-no-match`：副标题「显示 0/2 个镜像 · 84.00 MB」、两个 CTA 均可见且样式一致 |
| 副标题「2 个镜像」与表格「本地镜像 0」并列，全局数与过滤数混淆 | `page_subtitle(Images)` 在 query 非空时用同一个 `matches_query` 重算命中数，输出「显示 N/总数 个镜像」 | 同上 |
| 运行弹窗展开 11 项高级选项后「取消/运行」落在滚动区外 | 把 `runtime-modal` 拆成 `flex_col`：内容进 `runtime-modal-scroll`（`flex_1 + overflow_y_scroll`），footer 作为兄弟节点固定在底部；Run / Confirm 两类 footer 都移出滚动区 | `65-m-memory-unit`、`65-m-form-all`、`65-m-confirm`、`65-m-busy`：底部按钮固定可见 |
| 通知卡位于可滚动页面末尾，长页面拍不到 | `sections.insert(0, …)` 把通知提到最顶部（操作反馈条），不再是最后一张卡片 | `63-m-notice-error`、`63-m-notice-info`、`63-m-notice-success`：通知在标题上方横向一行 |

门禁新增 5 条正向契约 + 2 条禁止项（禁止回退到只显示库存总数的副标题、禁止搜索空态无 CTA），共 **74 contracts / 20 forbidden**。编译中遇到并解决两处：`overflow_y_scroll()` 需要 ElementId（加 `.id("runtime-modal-scroll")`）；「最近构建」卡片由 `&self` 构建，不能调 `&mut self` 的 `empty_cta`，改为内联 Button。

这三项当时记录为未打通，均已在 §3.3 修复。

### 3.3 继续优化（11:50）：按钮 Toast 反馈 + 三个机制缺口

**用户插队需求**：「很多按钮点击后要有 Toast 反馈」，并标注构建页空态的「复制命令」按钮。

排查发现 22 个 `write_to_clipboard` 调用点里，**12 个用户可见按钮点了没有任何反馈**（其余为输入框原生剪切/复制、终端原生复制、剪贴板同步，这些不需要 toast）。难点是其中很多位于纯组件函数（`about.rs::update_card`、`settings.rs::hint_line`、`detail.rs::copyable`、`settings/ipads.rs::pairing_now` 等），只有 `&mut App`，拿不到 `Root` 实体。

- **根本修复**：新增 `src/ui/toast.rs` —— 一个 `Global` 的 `ToastSink`，在 `Root::new` 里用 `cx.entity().downgrade()` 注册弱引用闭包（不会形成循环引用）；任何组件用 `crate::ui::toast::toast(cx, "…")` 即可发出窗口级 toast。补上 11 处静默复制按钮：构建页复制命令、命令页复制、更新页复制、活动页复制输出、设置提示复制、iPad 配对复制链接、工作区复制 Shell 命令 ×2 / 复制路径、详情诊断复制、日志复制。
- **门禁**：新增 `scripts/check-copy-feedback.py`，扫描全部用户可见剪贴板写入并要求同一 handler 内有 `notify_user` / `notify_hint` / `set_notice` / `toast::toast`；已接入 CI「Copy actions must report back」步骤。当前 **19 个动作全部有反馈**。白名单仅原生输入框、终端、剪贴板同步。
- **视觉证据**：新增 `67-m-toast-copy` 视图（`runtime-state:builds:toast`），截图右下角出现「已复制构建命令」提示条（绿色边 + × 关闭）。

**三个机制缺口的真正根因与修复**：

| 缺口 | 根因 | 修复 |
|---|---|---|
| 构建详情三个 Tab 相同（D2） | `BuildStep` 有 `failed` 字段，而 `BUILD_RECORD` fixture 的 steps 没写 → `serde_json` 反序列化整条记录失败 → `BuildHistory::load()` 用 `unwrap_or_default()` **静默变成空列表** → `visible_builds()` 与深链取 id 都拿不到记录 | fixture 补 `"failed": false`；深链改从 `build_history.records()`（而非 session-local `runtime.builds`）取 id；`runtime-state` 的 apply 提前到 `show()` 之前，并新增 `BuildHistory::replace_records()` 内存注入一条带 3 个步骤的记录（不写用户磁盘） |
| `exec_output` / `detail_loading` 无可见差异（D3） | `detail_loading` 只在 `log_block` 的**空文本占位**里生效；注入了 `detail_content` 时占位永远不显示。`exec_output` 字段在容器详情路径根本没被渲染 | `detail-loading` 清空 `detail_content` / `log_lines` 让「读取中」显示；`exec-output` 把 exec 结果放进 `log_lines` 并切到 Logs Tab |
| 卷表格分页控件在视口外 | 控件在 30 行表格底部 | `render_table` 里把分页控件移到列头之前，`60-m-seed-volume` 现在首屏可见「上一页 / 第 1/2 页 · 共 30 条 / 下一页 / 显示全部」 |

复采 7 张验证：三个构建 Tab 的 PNG MD5 互不相同（`64-m-build-internal` 显示真实记录 + 「内部步骤(1)」Tab 与步骤行），`exec-output` / `detail-loading` 互不相同，**56 个机制视图 0 组重复帧、0 issues、0 黑屏**。

### 3.4 按交互计划执行（12:40）：P0 落地 + 端到端

依据 `docs/runtime-interaction-plan.md` 执行 P0：

| 项 | 落地 |
|---|---|
| 空态 CTA（P0-2） | 17 处空态全部有明确处理：**9 处 CTA**（容器/命令页「清除搜索」、预热池「配置预热池」、Compose「新建项目」、构建「返回构建列表」、活动监控「运行容器」，加上此前镜像 2 处），**8 处 `// no-cta:` 显式理由**（通用 `kv_list`、层历史、通用表格、事件流、项目服务、资源列表、选择提示、构建步骤、操作日志）。新增 `scripts/check-empty-cta.py` 门禁并接入 CI |
| 动作契约（P0-1） | `ACTIONS` 登记 10 个运行时动作（47→57）；`runtime.rs::runtime_action_id` 把真实 argv 映射到契约 id，`runtime_start` 用契约 `needs_confirm` 决策、确认按钮用 `confirm_spec` 的具体动词+目标。**wired 15→27**（≥25 目标达成），`MIN_WIRED` 与 Rust 断言同步上调 |
| 键盘（P0-4） | **规划纠错**：此前只扫 `runtime.rs` 判定「键盘全缺失」是错的；`root.rs::bind_keys` 已有 `escape` 分级关闭、⌘⇧F 聚焦运行时搜索、⌥↑/↓ 翻页、`/` 聚焦过滤。本轮改为在 `check-actions.py` 加 4 条契约锁住键位，不重复实现。真正缺口（Tab 焦点链 / VoiceOver）仍归 P2-1 |
| 反馈门禁（P0-3） | `check-copy-feedback.py` 覆盖 19 个复制动作并进 CI；通用静默动作检测因需 AST 级解析、误报率高，留待 P1，未上线一个不可靠的门禁 |

**未在本书面内实施**：P1 六项（通知队列需把 `Option<Notice>` 改成 `Vec` 并牵动 ticker/render/dismiss/测试、批量撤销需 undo 状态机、表格持久化需扩展 `PersistedState`）按计划属下一迭代；P2 四项属长期立项。P0-5 已在最终交付时执行：42 个文件按主题分 5 组提交，git status 干净，未 push。

**端到端结果**：`collect.py --group all --settle 6` → **138/138 截图 PASS**，KStudio 前台 0 / 启动顶替 0 / 窗口聚焦 0（7 组：runtime 32、main 10、entity 12、dialog 16、settings 9、states 3、mechanisms 56）；结构审计 138/138、**0 issues、0 黑屏、AX 快照 138/138 可用**；覆盖率 126/126。仅 1 组重复帧 `60-m-seed-boxes` / `64-m-width`，单视图重采后仍相同，确认为 `width` 停在列表页时详情宽度无处可见的**机制无可见差异**（非缓存帧），如实保留。另补采 `68-m-empty-pool` 1/1 PASS，验证「预热池未启动 → 配置预热池」CTA。

首次全量采集曾被 `stale binary` 拒绝（改过 `action_contract.rs` 后只跑了测试 harness，未重建 GUI bin）；重建后重跑才通过——新鲜度校验生效，没有拿旧二进制做 E2E。

### 3.5 P1 落地（13:19 起）与最终端到端

| 项 | 落地 | 验证视图 |
|---|---|---|
| P1-1 批量反馈 | 「已选 N 个（M 个当前不可见）」按 query + box_filter 精确计算；批量提交后 Toast 回报 | `69-m-batch-hidden`：显示「已选 2 个（1 个当前不可见）」，表格只剩命中行 |
| P1-2 详情真相 | `build_detail_card` 不再在渲染时写 `selected_build`，深链 route 为唯一来源 | 既有 `64-m-build-*` / `66-m-selected-build` 全量回归 |
| P1-4 通知队列 | 单槽 `Option<Notice>` → 最多 3 条 `Vec`，去重、错误常驻、Esc/× 按序关闭、逐条过期 | `69-m-toast-stack`：右下角 3 条纵向堆叠（绿/绿/红），各有 × |
| P1-5 字段级校验 | `validate_run_form()` + `form_field` / `number_field` 内联红字 | `69-m-form-invalid`：镜像「请填写镜像名」、内存「内存格式应为 512m / 2g…」双错误 |
| P1-6 只读页筛选 | 系统信息行 / 预热池 / 活动监控进程表响应共享搜索 | `69-m-search-system`：搜索 `kbox`，运行时信息 6 行 → 4 行 |
| P1-3 表格持久化 | **未实施**：需改 `fleet/engine.rs` 的 `PersistedState` 生命周期，`HashMap<&'static str>` key 无法 serde，属数据结构重构 | 排下一迭代，不用假持久化冒充 |

配套新增 4 个 `runtime-state` 机制与 4 张视图；`check-actions.py` 扩到 **83 contracts / 20 forbidden**，并把通知队列改造后失效的 3 条旧契约按新实现重写（语义未放宽）。全量 Rust 出现 1 次第 4 个失败（`fleet::ssh::commands_run_as_child_processes_would`），单独重跑两次通过、再跑全量回到 **403/3**，判为并行时序偶发。

### 3.6 最终端到端（P1 后）

`collect.py --group all --settle 6` → **143/143 截图 PASS**（runtime 32 / main 10 / entity 12 / dialog 16 / settings 9 / states 3 / mechanisms 61），KStudio 前台 0 / 启动顶替 0 / 窗口聚焦 0；结构审计 **0 issues、0 黑屏、AX 143/143、0 组重复帧**；覆盖率 126/126。全套门禁 10/10（`check-actions` 83 contracts / 20 forbidden / 57 契约 27 wired、`check-empty-cta` 17 处、`check-copy-feedback` 19/19、parity 90、图标、更新连线 23+2、更新 E2E 9/9）；`cargo build` 零警告；全量 Rust **403 passed / 3 个既有环境失败**（1 次出现第 4 个 SSH 子进程失败，单跑两次通过、全量重跑回基线，判为并行时序偶发）。

工作区按 5 个主题提交：`0629826` 动作契约与门禁、`c7e5dfa` 运行时交互与状态预置、`d33d2f4` 跨页面 Toast 接线、`9d26415` E2E 采集脚本、`43d4459` 文档；**仅本地提交，未 push**。

### 3.7 多值表单组件优化（14:02 起）

用户贴出「运行容器」高级选项裁剪图：挂载 / 端口 / 环境变量 / 标签四个字段都只有一个文本框，占位文字完全相同（「输入后回车添加（可逗号分隔）」），看不到已添加的值、删不掉单个、格式错了也没提示。

核查发现项目里**已有 `tag_field` chip 组件**（可删除的多值标签，值仍以逗号分隔存储，`build_run_argv` 无需改动），但空态下 chips 区域为空，只剩一个普通输入框，组件身份完全不可见；而且这四个字段排在 11 项高级选项最后，弹窗有 `max_h + overflow_y_scroll`，用户必须滚动才能看到——截图正是滚动后截的。

| 改进 | 实现 |
|---|---|
| 具体示例占位 | 四个字段分别改为 `例如 /data:/app:ro`、`例如 8080:80/tcp`、`例如 LOG_LEVEL=info`、`例如 team=platform`，不再共用一句占位 |
| 显式添加入口 | 输入框右侧 `+` 按钮（tooltip「添加这一项」）；回车与 `+` 共用 `Root::commit_tag_draft()` 单一提交路径（`root.rs` 的 `InputEvent::Submit` 订阅也改为调用它，消除重复逻辑） |
| 已添加值可见 | chip 带字段图标（hard-drive / network / code / layers）、文本与 `×` 删除；`tag_icon()` 抽成独立函数，避免图标白名单门禁把字段 key 误判成图标名 |
| 格式校验 | `tag_error()` 校验挂载缺冒号、端口非数字、env/label 缺 `=`；不合法 chip 红边红字，字段下方显示具体红字原因 |
| 空态与紧凑度 | 一行提示同时承担「尚未添加 + 格式说明 + 回车或点 + 添加」，避免每个字段占 3~4 行 |
| 首屏可见 | 把挂载/端口/环境变量/标签前置到高级选项最前（它们是使用频率最高的高级项），展开后 4 个字段首屏全部可见 |

**验证**：新增 `70-m-tag-empty`（4 个字段具体占位、`+` 按钮、单行空态提示）、`70-m-tag-invalid`（`data` / `not-a-port` 红边 chip + 「需要 宿主路径:容器路径」等红字），并重采 `65-m-form-all` 看已添加 chip。新增 2 个单测（`tag_validation_catches_bad_shapes`、`tag_commit_and_remove_round_trip`），`tag_input_tests` 6/6 通过。`check-actions.py` 扩到 **86 contracts / 21 forbidden**，含禁止回退到四个相同占位的禁止项。

**一次流程纠错**：首次全量采集启动后又改了源码（图标白名单修复），会让前后半程用不同二进制；已主动停止该次采集，编译后重跑，不拿混合版本的结果充数。

**最终全量回归**：`--group all --settle 6` → **145/145 截图**（7 组，mechanisms 63），结构审计 145/145、**0 issues、0 黑屏、0 组重复帧**、AX 快照 144/145（1 个 unavailable）；覆盖率 126/126；10 套门禁全绿；全量 Rust 两次稳定 **405 passed / 3 个既有环境失败**；编译零警告。

但按 N01 红线，**该轮整体判 FAIL**：`60-entity-machine` 与 `62-m-sort-network` 启动时顶替前台 2 次（3 次重试仍复现），与此前 `19-commands-nomatch` / `24-builds-persisted` 属同类 macOS 偶发激活。断言未放宽；单独重采这两个视图 **2/2 PASS**（前台保持 iTerm2、窗口聚焦 0、鼠标变化 0），判为环境抖动而非本轮组件改造引入的回归。原轮次 FAIL 与复验 PASS 分别留档，不用「重跑通过」掩盖红线结果。

### 3.8 批量操作条改为底部悬浮居中（14:42 起）

用户标注「已选 2 个 / 启动 / 停止 / 重启 / 删除 / 取消选择」这条横栏，希望这类上下文操作按钮统一悬浮居中出现在界面底部。原实现是 `render_runtime_page` 的 `sections.push(self.box_batch_bar(...))`，夹在状态筛选条和容器表格之间，跟着页面内容一起滚动，还把表格往下挤。

| 改动 | 实现 |
|---|---|
| 挂载层级 | 从内容流移到 `Root::render` 的悬浮层（与 `render_notice` / 菜单 / 命令面板同级），`.child(batch_bar)`；`box_batch_bar` 改为 `pub(super)` |
| 定位与样式 | `.absolute().bottom(px(20.)).left/right(0).flex().justify_center()` 包一层，内部 `runtime-batch-bar` 卡片用 `theme.elevated` + 边框 + 圆角 10 + 阴影，内容自适应宽度居中 |
| 显示条件 | 只在 `Route::Runtime(RuntimePage::Boxes)` 且 `checked` 非空时出现（原先靠「只在 Boxes 分支 push」隐式保证） |
| 内容不遮挡 | 批量条可见时页面容器加 `pb(px(96.))`，滚到底时最后一张卡片可完整露出 |
| Toast 避让 | `Root::batch_bar_visible()` 为真时 `render_notice` 的 `bottom` 从 18 抬到 88，右下 Toast 堆叠不会与底部操作条重叠 |

**视觉复核**：`66-m-checked` / `69-m-batch-hidden` 显示操作条悬浮在窗口底部居中、表格直接从筛选条下方开始；`71-m-batch-toast`（新增机制，勾选 2 项 + 2 条常驻 Toast）确认 Toast 位于操作条上方且互不遮挡。

**取舍**：浮动工具条本身会盖住视口中最后一张卡片的一部分（这是悬浮语义的固有行为），已用底部留白保证滚动到底后不被压住；没有改成「把内容整体上推」的静态底栏，因为那会在短页面上留一大块空白。

`check-actions.py` 扩到 **89 contracts / 22 forbidden**，新增 3 条正向契约（悬浮条 id、Toast 避让、底部留白）与 1 条禁止项（禁止回退到 `sections.push(self.box_batch_bar(...))`）。

**最终全量回归**：`--group all --settle 6` → **146/146 截图**（7 组，mechanisms 64）；结构审计 146/146、**0 issues、0 黑屏、AX 146/146**；1 组重复帧 `60-m-seed-boxes` / `64-m-width` 为已知的 `width` 在列表页无可见差异；覆盖率 126/126；10 套门禁全绿；全量 Rust **405 passed / 3 个既有环境失败**；编译零警告。

按 N01 红线**整轮判 FAIL**：`60-m-seed-network`、`60-m-seed-commands`、`61-m-search-boxes`、`62-m-sort-volume` 启动时顶替前台 4 次（3 次重试仍复现，该轮桌面上有飞书/邮箱等应用切换）。断言未放宽；单独重采这 4 张 **4/4 PASS**（前台保持终端、窗口聚焦 0），判为 macOS 偶发激活而非悬浮条改造引入的回归。原 FAIL 与复验 PASS 分别留档。

### 3.9 文件夹选择器按目录选择器模式重做（15:16 起）

用户贴出「新建会话 › 文件夹」区块截图，指出「路径靠手输 + 快捷路径和子目录混成 chip 云 + 只有一个 ↑ + 没有明确选择动作」完全反人类。组件是 `NewSessionDialog::folder_browser` / `folder_chips`（`src/ui/dialogs.rs`）。

对照 Finder / VS Code / NSOpenPanel 的目录选择器，原来缺的是：面包屑、行式列表、分组、明确的最终动作、以及所有状态一致的容器。

| 改进 | 实现 |
|---|---|
| 路径输入降级 | 保留 TextInput 但旁边加「前往」按钮（规范化为目录并刷新），下方一行帮助文字说明「输入路径后回车或点前往；下方浏览目录并进入子文件夹」；不再把路径框当唯一主控件 |
| 当前选择可见 | 新增带绿色对勾的「当前位置：~（用户主目录）」状态行，右侧「使用当前位置」按钮，首屏即可确认选择 |
| 快捷入口分组 | 「最近使用」独立分组标题；原来的 chip 云改成行式列表（时钟图标 + 路径 + 右箭头 + hover） |
| 目录浏览 | chip 云改成行式列表（文件夹图标 + 名称 + 右箭头 + hover + 禁用态）；标题「此目录中的文件夹」 |
| 面包屑导航 | 逐级可点的路径分段（每段回到该级），加「上一级」与「刷新」按钮；新增 `refresh_folders()` 绕过 `folders_asked` 去重 |
| 明确动作 | 浏览器卡片底部「使用当前文件夹」+「会话将在 X 中创建」；首屏状态行也有同一动作，避免必须滚动 |
| 状态一致性 | 新增 `folder_browser_message()`：无 listing / 加载中 / 失败时都返回同一张带标题、说明与动作按钮的卡片，不再整块消失或退化成一行 spinner |

**验证**：复用 `73-dialog-new-session` 深链（`new-session:forge`）重采，确认首屏出现「前往」按钮、帮助文字、「当前位置」状态行与「使用当前位置」按钮、「最近使用」分组标题。`check-actions.py` 扩到 **94 contracts / 23 forbidden**（5 条正向契约 + 禁止回退到「{here} 中的文件夹 + ↑」的旧结构）。

**已知限制（如实）**：该 dialog 把「文件夹」排在机器/智能体之后，弹窗有固定高度与滚动区，面包屑、行式目录列表与卡片底部动作需要滚动才能看到；首屏状态行与动作按钮是为了不滚动也能完成选择而加的。彻底解决需要把文件夹区块上移或改成独立步骤，属于表单信息架构调整，未在本轮改动。

**最终全量回归**：`--group all --settle 6` → **146/146 截图 PASS**（7 组，mechanisms 64），KStudio 前台 0 / 启动顶替 0 / 窗口聚焦 0；结构审计 146/146、**0 issues、0 黑屏、AX 146/146**；覆盖率 126/126；10 套门禁全绿（`check-actions` 94 contracts / 23 forbidden）；全量 Rust **405 passed / 3 个既有环境失败**；编译零警告。

首轮结构审计出现 4 组重复帧（`25/26-run`、`28/29-run`、`60-m-seed-volume`/`64-m-log-follow`、`60-m-seed-builds`/`66-m-selected-build`），其中两组是完全不同的页面，判为 agent-desktop 缓存帧；单独重采 8 张后 MD5 全部互异，确认非机制回归。

## 4. 验证矩阵

| 项 | 结果 |
|---|---|
| `collect.py --group mechanisms --settle 6` | **55/55 截图 PASS**；KStudio 前台 0、启动顶替 0、窗口聚焦 0（2 次偶发激活由 3 次重试挡下）；mouse deltas 6 为用户活动 |
| 结构审计 | 55/55、**0 issues、0 黑屏**、AX 快照 55/55 可用；重采后仅剩 2 组「机制无可见差异」重复帧 |
| 编译 | `cargo build` 零警告 |
| 全量 Rust | **403 passed / 3 failed**（3 个既有环境用例，无新增回归） |
| 门禁 | 动作连线 **74 contracts / 20 forbidden**（含 §3.1 的 5+2 与 §3.2 的 5+2）、清单 47 契约、runtime 清单 126、parity 90、图标 541/541、更新连线 23+2、更新 E2E 9/9 —— 全 PASS |
| 修复后复采 | §3.1 的 9 张 + §3.2 的 8 张 + §3.3 的 8 张受影响视图全部 PASS，前台顶替 0 / 窗口聚焦 0；**56 个机制视图结构审计 0 issues、0 黑屏、0 组重复帧**；全套门禁 8/8（含新增 copy-feedback 门禁 19/19）；全量 Rust **403 passed / 3 个既有环境失败**，无新增回归；`cargo build` 零警告 |
| 一次偶发 | 全量并行测试中 `update::tests::ttl_skips_the_network_and_force_sends_etag` 曾出现 1 次失败（402/4），单独重跑两次均通过、再次全量回到 403/3 —— 本地 mock server 的并行时序抖动，非本轮改动引入 |
| 无焦点红线 | `forbidden_used=[]`；新增机制层禁止项明确禁止 `runtime_execute` / `load_detail` / `select_image` |

## 5. 复现

```bash
cargo build --locked -p kstudio --bin kstudio
python3 scripts/e2e/collect.py --group mechanisms --settle 6
python3 scripts/e2e/check-actions.py
python3 scripts/e2e/check-coverage.py
```

每个视图的 `meta.json` 含 `shot_ok`、`blank_screen`、`pixel_stats`、`ax_refs`、`attempts`、`before/after` 探针；`probe-log-mechanisms.json` 为整轮汇总。

## 6. 工作区

本轮新增 `src/ui/runtime_probe.rs`、`src/ui/toast.rs`、`scripts/check-copy-feedback.py`，修改 `src/ui/root.rs`、`src/ui/runtime.rs`、`src/ui/kit.rs`、`src/ui/mod.rs`、`src/ui/about.rs`、`src/ui/activity.rs`、`src/ui/detail.rs`、`src/ui/logs.rs`、`src/ui/settings.rs`、`src/ui/settings/ipads.rs`、`src/ui/workspaces.rs`、`src/runtime/history.rs`、`scripts/e2e/collect.py`、`scripts/e2e/check-actions.py`、`.github/workflows/ci.yml` 与本报告；连同此前累积的文件共 42 个，已按 5 个主题提交，工作区干净（仅本地提交，未 push）。

**收尾状态**：见 `docs/runtime-interaction-plan.md` §10（10 套门禁 / 405/3 / 146/146 PASS / 工作区干净 / 13 个本地提交未 push）。
