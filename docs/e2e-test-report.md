# KStudio 运行时端到端测试报告

> **历史快照说明（请先看这里）**
>
> 本报告记录的是**双后端时代**的一次端到端测试（2026-11-09 ~ 11-10）。**当前版本
> 已改为只支持 kbox 运行时，没有后端切换。** 以下正文保留为历史事实、未作删改，
> 其中所有 `--backend docker` / `--backend kbox`、`KSTUDIO_RUNTIME_BACKEND=docker`、
> GUI 后端切换、Docker 后端截图、D2/D4 复盘，以及后端抽象相关代码引用
> （如 `DockerBackend` / `KboxBackend` / `detect()`）**均已失效，仅作历史存档，
> 不要照做**。
>
> 当前状态以 `python3 scripts/e2e/collect.py --all`（32 视图）与
> `scripts/e2e/check-coverage.py` 的门禁结果为准；跨层契约数以运行
> `python3 scripts/check-runtime-parity.py` 的实时输出为准。

- 执行时间：2026-11-09 22:44–23:0x（GMT+8）
- 执行方式：`docs/e2e-test-plan.md` 的 L0–L3 分层用例，agent-desktop 1.0.2 可视化采集
- 被测版本：kstudio `main` + 工作区 L1/L2 对齐改动（未提交），`target/debug/kstudio`
- 证据目录：`/tmp/kstudio-e2e/`（截图、AX 快照、窗口元数据、命令输出）
- 焦点纪律：全程**未调用 `focus-window`**、未发按键注入；窗口 `is_focused=false`

## 1. 执行摘要

| 指标 | 结果 |
|---|---|
| 用例总数 | 26（E01–E26） |
| PASS | 23 |
| BLOCKED | 3（E21 / E22 / E23，GPUI AX 限制，见 §5） |
| FAIL | 0（修复后复测） |
| 采集截图 | 17 张，全部经视觉复核；5 张用系统截图后备采集/重采 |
| 发现缺陷 | 4 个产品缺陷 + 1 个文档误判，均已修复 |
| 可测性改进 | 3 项（深链、环境变量、回归契约） |

测试与人工复核共发现四个真实问题：一个 **P0 启动崩溃**（空构建历史）、一个 **UI 文案缺陷**
（Docker 引擎显示「Kbox Docker」）、一个 **命令页与引擎不匹配**（kbox 引擎下却列出大量
`docker` 命令，见 D4）、一个 **示例数据残留**（构建空态仍有「载入示例数据」按钮，见 D5）。
四者均已修复并重新采集验证。

## 2. 用例结果

| ID | 结果 | 说明 | 证据 |
|---|---|---|---|
| E01 | PASS | `cargo check` 零警告；`check-runtime-parity.py` 77 项；`check-brand-icons.py` 通过（BADGE=824 / K=60.44% / 14 变体） | `00-contract.txt` |
| E02 | PASS | `cargo test --workspace --locked`：383 passed / 4 failed（D5 删除了 2 个只针对示例数据的单测）；`runtime::` 22 个全绿、`mcp::tool_schemas` 通过。4 个失败为干净 HEAD 基线可复现的环境用例 | `00-tests.txt` |
| E03 | PASS | `runtime --backend docker --json`：24 镜像 / 19 卷 / 10 网络 / 10,818,116,645 B（10.08 GB）、terminal=true | `01-cli-docker.json` |
| E04 | PASS | `runtime --backend kbox`：1 镜像 / 4.00 MB，能力表 terminal=false | `01-cli-kbox.txt` |
| E05 | PASS | MCP `initialize` OK；`tools/list` 100 个工具、含 4 个 runtime 工具；4 次 `tools/call` 全部 `isError=false` | 本报告 §6 |
| E06 | PASS | 每页均能通过 `list-windows` 发现 KStudio 主窗口（1380×880），`visible=true`、`accessible=true` | `*.meta.json` |
| E07 | PASS | 实测每页 `snapshot` 的 `ref_count=3`，节点仅 Close / Full Screen / Minimize；与计划 §5 一致 | `*.ax.json` |
| E08 | PASS | 概览：4 指标卡、资源趋势、运行时状态（Kbox 3.4.3 / Hypervisor.framework / macOS-arm64）、实时事件/操作日志；无错误卡片 | `10-overview.png` |
| E09 | PASS | 容器：标题 + `0 total`、筛选条（全部/运行中/已停止）、空态给出 `kbox run -it --rm -p 80:80 alpine:latest` 与「运行第一个容器」 | `11-boxes.png` |
| E10 | PASS | 镜像：`1 images · 4.00 MB` 副标题、本地镜像行含 digest/大小/时间、最近构建指针 | `12-images.png` |
| E11 | PASS | 卷：`0 volumes`、空态「暂无卷」、排序/筛选与卷操作按钮 | `13-volume.png` |
| E12 | PASS | 网络：`0 networks`、排序/筛选按钮、创建网络入口 | `14-network.png` |
| E13 | PASS（D5 后复测） | 构建：`0 builds`、空态「暂无构建记录」+ 可复制 `kbox build -t my-app:latest .`，**没有「载入示例数据」按钮**、无示例标识；修复前应用启动即 panic | `15-builds.png` |
| E14 | PASS | 活动监控：1 samples、CPU/内存/网络/磁盘 4 卡、进程空态、趋势点、64 次采样说明 | `16-activity.png` |
| E15 | PASS | 事件：`0 events`、kind chip「全部」、实时事件空态、资源统计、操作日志 | `17-events.png` |
| E16 | PASS | 系统：`kbox 3.4.3` 副标题、运行时信息 15 项、磁盘占用 3 项 | `18-system.png` |
| E17 | PASS（D4 修复后复测） | 命令速查：`14 commands · kbox`、3 组（KStudio CLI 3 / kbox 清单与运行 6 / 诊断与排查 5），全部为 `kbox` / `kstudio` 命令；**即使把后端设为 Docker，页面仍无一条 docker 命令** | `19-commands.png`、`19-docker-commands.png` |
| E18 | PASS | 三栏 dock：导航侧栏 + 中间「镜像 1」列表 + 右侧镜像详情（4 标签 + 字段 + 复制导出命令），列表未消失 | `20-detail.png` |
| E19 | PASS | 容器详情 5 标签：概览 / 日志 / 统计 / **终端·不可用** / **文件·不可用**；kbox 下不显示假内容 | `21-tabs.png` |
| E20 | PASS | 工具栏：标题+统计副标题、折叠放大镜、「排序 / 筛选」、刷新、主操作按钮；Docker 页右上角显示「Docker」 | `11-boxes.png`、`21-docker-images.png` |
| E21 | BLOCKED | 右键菜单：AX 仅 3 个系统按钮，无法定位应用内控件；物理坐标点击会落到前台的其它应用窗口，按红线不执行。替代验证：`MenuTarget::RuntimeResource` 代码路径 + 契约检查 | — |
| E22 | BLOCKED | splitter 拖拽：同上。替代验证：`DraggedDetailPane` / `resize_detail_pane` 代码 + 契约检查 | — |
| E23 | BLOCKED | 卷文件浏览 / 终端点击：同上。替代验证：`list_volume_files` 单测 + CLI/MCP 能力表 | — |
| E24 | PASS | 交叉验证：Docker GUI 显示 24 镜像 / 10.08 GB / 19 卷 / 10 网络，与 CLI JSON 完全一致；kbox GUI 1 镜像 4.00 MB 与 CLI 一致 | §6 |
| E25 | PASS | 向 `KSTUDIO_HOME/build-history.json` 预置 1 条记录后重启，`1 builds`、列表 `e2e-persisted`、详情「已完成」+ 命令 + 原始输出入口，无示例标识 | `24-builds-persisted.png` |
| E26 | PASS | 全部页面保持深色 GPUI 主题、品牌图标与控件无回归；无黑屏/重叠/错误卡片 | 全部截图 |

## 3. 发现并修复的缺陷

### D1 · P0：空构建历史导致应用启动崩溃

- 现象：`--view runtime:builds` 在构建历史为空时窗口不出现；`RUST_BACKTRACE=1` 抓到
  `thread 'main' panicked at src/ui/runtime.rs:4929: attempt to subtract with overflow`。
- 根因：`Option::or_else(|| (!builds.is_empty()).then_some(builds.len() - 1))` 中的
  `then_some` 参数**立即求值**，空列表时 `0usize - 1` 在 debug 构建溢出。
  这是移除示例数据、构建页改为直接读持久化历史后暴露的回归。
- 修复：改为 `or_else(|| builds.len().checked_sub(1))`，并将 `checked_sub(1)` 锁进
  `check-runtime-parity.py`。
- 复测：构建页正常渲染空态（`15-builds.png`），有记录时详情正常（`24-builds-persisted.png`）。

### D2 · P2：Docker 引擎状态栏显示「Kbox Docker」

- 现象：`KSTUDIO_RUNTIME_BACKEND=docker` 启动后，镜像/卷/网络页右上角显示
  `Kbox Docker`（修复前 `21-docker-images.png` / `22-docker-volume.png`）。
- 根因：`kbox_status()` 把引擎名硬编码为 `Kbox`，而 Docker 后端的
  `into_runtime_data()` 把 version 设为 `Docker`。
- 修复：状态文案与标题栏 caption 均按 `RuntimeUi::backend` 生成，version 与引擎名相同
  时只显示引擎名。
- 复测：修复后 `21-docker-images.png`、`22-docker-volume.png`、`23-docker-network.png`
  右上角均为 `Docker`。

### D3 · 文档误判：主题颜色

`docs/runtime-parity.md` 曾写「KStudio 保持浅色 GPUI 主题」，15 张截图实测默认主题为
**深色**（与 OrbStack 同为深色三层明度，仅强调色不同）。已修正该行并由 ⚠️ 改 ✅。

### D4 · P1：命令页列出当前引擎无法执行的命令

- 现象：复核 E17 证据图时发现，默认 **kbox** 引擎下命令页 11 条里有 8 条是
  `docker ...`（`docker ps/images/stats/compose/logs/exec/network …`），仅 3 条
  `kstudio runtime` 与 1 条 `kbox build`。这些 docker 命令在 kbox 引擎上根本跑不通。
- 根因：`commands_page` 照搬了 OrbStack Commands 页的 docker 速查表，没有按
  `RuntimeUi::backend` 适配。kbox 有独立 CLI（`ops/kbox.rs` 的 `ALLOWED_ROOTS`：
  `ps / images / volume ls / network ls / stats / logs / build / run / exec / info / events` 等），
  不是 docker 兼容命令行。
- 修复（最终）：命令页**不再按后端切换，固定只列 kbox 与 KStudio CLI**。
  `runtime_command_groups()` 无参数，3 组共 14 条（KStudio CLI 3 / kbox 清单与运行 6 /
  诊断与排查 5）；副标题固定 `14 commands · kbox`；`check-runtime-parity.py` 增加
  否定检查——该函数块内一旦出现其它引擎的 CLI 即判失败。
  中途曾做成「按引擎生成、Docker 页仍列 docker 命令」，用户复核后否决，改为彻底移除。
- 复测：`19-commands.png`（默认 kbox）与 `19-docker-commands.png`
  （`KSTUDIO_RUNTIME_BACKEND=docker`，右上角显示 `Docker`）两页命令完全一致，
  均为 14 条 `kbox` / `kstudio` 命令，没有一条 docker 命令。

### D5 · P1：构建空态仍保留「载入示例数据」按钮

- 现象：用户复核 `15-builds.png` 时发现，构建历史为空时除「复制命令」外还有
  **「载入示例数据」** 按钮；构建页列表还有「示例」pill 与「清除」入口，
  镜像页「最近构建」卡会显示「最近构建 · 示例」。
- 根因：上一轮只把 `build_demo` 默认改为 false，没有删除 opt-in 路径；
  `kbox::demo_builds()`（12 条假记录）与 `DEMO_BUILD_COUNT` 仍留在代码里。
- 修复（最终）：**彻底移除示例数据机制**——
  `RuntimeUi::build_demo`、`showing_build_demo()`、`visible_builds()` 的 demo 分支、
  副标题的示例分支、构建页的「示例」pill /「清除」/「载入示例数据」按钮、
  镜像页的「最近构建 · 示例」标题、`record_build()` 里的 demo 关闭逻辑全部删除；
  `src/ops/kbox.rs` 删除 `demo_builds()` / `DEMO_BUILD_COUNT` / 12 条假数据以及
  2 个只针对假数据的单测（约 10 KB）。契约脚本增加否定检查，源码里一旦再出现
  这些 demo 标识符即判失败。
- 复测：重采 `15-builds.png`，空态只剩「暂无构建记录」+ 说明 + 可复制命令 +
  「复制命令」按钮；`cargo check` 零警告。

## 4. 测试驱动的可测性改进

| 改进 | 作用 |
|---|---|
| `--view runtime:commands` 深链 | 新增命令速查页此前无直达入口，E17 得以执行 |
| `KSTUDIO_RUNTIME_BACKEND=docker\|kbox` | GUI 无 AX 暴露的后端切换，E20/E21/E22/E23 的 Docker 视图得以启动验证 |
| `checked_sub(1)` 契约检查 | 把 D1 的回归固化进 CI 的 74 项跨层契约 |

## 5. 环境限制与降级（BLOCKED 依据）

1. **GPUI AX 树只有 3 个节点**：15 次 snapshot 全部 `ref_count=3`，仅系统按钮；
   `gpui-0.2.2` 源码无 accessibility / a11y / aria 接口。因此应用内控件的 ref 级
   点击不可行。E21–E23 按要求标 BLOCKED，未强行用会误触其它应用的坐标点击。
   替代覆盖：深链直达状态、15 张视觉截图、CLI/MCP 数据、契约与单元测试。
2. **`APP_UNRESPONSIVE / CoreGraphics returned no current display mode`**：
   后段采集（系统页、Docker 网络页）agent-desktop 截图持续失败。后备方案为
   `screencapture -x -l <CGWindowNumber>`；实测 `agent-desktop` 的 `w-<num>` 数字
   就是 CGWindowNumber（用 Swift + CoreGraphics 核实），可直接复用。
3. **窗口截图缓存帧**：md5 比对发现 `17-events.png` 与 `19-commands.png` 完全相同、
   `18-system.png` 曾抓到命令页。改用系统截图后备重采后，三页 breadcrumb 与侧栏
   高亮均正确；`17-events.png` 哈希已与命令页不同。
4. **焦点纪律**：所有窗口元数据 `is_focused=false`；未调用 `focus-window`、未发
   `press`/`cmd+r`；切页靠 `kstudio quit` + 深链重启。

## 6. 交叉验证明细

| 数据源 | 容器 | 镜像 | 卷 | 网络 | 镜像总量 |
|---|---|---|---|---|---|
| CLI `runtime --backend docker --json` | 0 | 24 | 19 | 10 | 10,818,116,645 B |
| GUI Docker 页（21/22/23） | 0（概览/容器页） | 24（`24 images · 10.08 GB`） | 19（`19 volumes`） | 10（`10 networks`） | 10.08 GB |
| MCP `runtime_summary` / `runtime_inventory` | 0（kbox） | 1（kbox） | 0 | 0 | 4.00 MB |
| GUI kbox 页（10/12/13/14） | 0 | 1（`1 images · 4.00 MB`） | 0 | 0 | 4.00 MB |

MCP 实调：`initialize` 返回 kstudio 0.1.0；`tools/list` 100 个工具；
`runtime_capabilities` / `runtime_build_history` / `runtime_summary` / `runtime_inventory`
四次 `tools/call` 全部 `isError=false`，返回结构化 JSON。

## 7. 证据清单

`/tmp/kstudio-e2e/`：

- 截图（17 张）：`10-overview` `11-boxes` `12-images` `13-volume` `14-network`
  `15-builds` `16-activity` `17-events` `18-system` `19-commands`
  `19-docker-commands` `20-detail` `21-tabs` `21-docker-images` `22-docker-volume`
  `23-docker-network` `24-builds-persisted`
- 每页 `*.ax.json`（AX 树）与 `*.meta.json`（窗口 id / bounds / focused / 采集方式）
- `00-contract.txt`、`00-tests.txt`、`01-cli-docker.json`、`01-cli-kbox.txt`
- `window_id.swift`（CoreGraphics 取窗口号的后备脚本）
- `home/`（隔离的 `KSTUDIO_HOME`，不影响用户真实配置）

采集结束后已执行 `kstudio quit` 并确认无 KStudio 主窗口残留。

## 8. 结论

- 计划中可自动/可视化执行的 23 个用例全部通过；3 个交互用例因 GPUI 框架级 AX
  限制标 BLOCKED，并给出替代验证。
- 端到端测试确实抓到了单元测试覆盖不到的 P0 崩溃，证明「去示例数据」这类状态
  变更必须有真实 GUI 启动路径的验证；命令页的引擎错配则是在人工复核证据图时
  发现的，说明视觉证据需要结合「当前状态是否自洽」来读，而不只是看有没有渲染出来。
- 说明（历史建议已失效，不要照做）：上文「把 `KSTUDIO_RUNTIME_BACKEND=docker`
  两页加入 CI 截图冒烟」在当前版本**不再适用**——运行时已只支持 kbox，没有该
  环境变量，也没有 Docker 后端页面可采集；CI 截图冒烟改以 `collect.py --all`
  （32 视图）为准。若后续 GPUI 上游提供 AX 接口，再补齐 E21–E23 的交互自动化。
- 本轮新增/修改文件：`docs/e2e-test-plan.md`、`docs/e2e-test-report.md`、
  `docs/runtime-parity.md`、`scripts/check-runtime-parity.py`、`README.md`、
  `src/ui/root.rs`、`src/ui/runtime.rs`、`src/runtime/mod.rs`。代码改动**未提交**。

## 9. 无焦点 / 无鼠标完整回归（2026-11-10 08:03）

按 `docs/e2e-test-plan.md` §9–§11 执行，**24 个视图全部重采**，每视图同时保存
截图、AX 快照、窗口元数据与「启动前后台/鼠标坐标」探针。

| 指标 | 结果 |
|---|---|
| 视图 / 截图 | 24 / 24 PASS |
| 前台应用 | 全程 `UU远程`，**KStudio 成为前台 0 次** |
| 窗口 `is_focused` | 24/24 为 `false`，**0 次被聚焦** |
| AX 树 | 每页 `ref_count=3`（GPUI 限制，符合预期） |
| 禁用手段 | `focus-window` 0、`press` 0、物理坐标点击 0、按键注入 0 |
| 鼠标 | 工具链无任何指针操作；坐标逐次变化记录在 `probe-log.json`，来自用户活跃会话 |

**最终启动方案**：`open -g` + 自建 `KStudioRunner.app`（`LSUIElement=1`），
launcher 脚本从 `current-view` / `current-backend` 读深链与后端、注入
`KSTUDIO_HOME` 与 `/usr/local/bin` 后 `exec` 二进制；所有深链附加
`,display:builtin`（`WindowOptions.focus=false`）。每轮 `pkill -x kstudio`
+ `pgrep` 确认进程退出，避免残留实例的单实例转发把窗口带到前台。

**已排除的方案**（均有实测证据）：`subprocess.Popen` 裸二进制会让 app 偶发成为
前台（首轮 12/24、进程组清理后 5/24）；`open -g --args --view ...` 虽完全不动
前台/鼠标，但 LaunchServices 不传 `--args`，页面停在默认概览；
`NSWorkspace.openApplication` 对裸二进制返回 PID 却不产生窗口。

**表单专项 F01–F10**：全部 PASS。截图确认 `GB` 单位按钮、CPU `−/+`、网络
`bridge/host/none`、重启 `no/always/...`、平台预设展开；`run:conflict` 显示
黄色互斥提示且重启策略值为 `always`（预览不含 `--restart`，由单测保证）；
`run:filled` 预置 `512 / 1.5 / bridge` 正确回填。构建空态只剩「复制命令」按钮。

**本轮发现并修复的问题**：LaunchServices 启动的 app 继承的是系统 PATH，不含
`/usr/local/bin`，导致 Docker 后端 4 张截图一度显示「部分数据读取失败」与
`docker ps: No such file or directory`。launcher 注入 PATH 后重采，
`21-docker-images.png` 恢复为 `24 images · 10.08 GB`、侧栏 `24/10/19`、无错误卡片。

**交叉验证**：`cargo check --workspace --locked` 零警告、契约 82 项、
`runtime::` 23 测试、全量 384 passed / 4 个既有环境失败、品牌契约 OK；
采集结束后 `list-windows --app KStudio` 与 `pgrep -x kstudio` 均为空。

证据：`/tmp/kstudio-e2e/` 下 24 张 `*.png` + `*.ax.json` + `*.meta.json`、
`probe-log.json`（汇总与逐视图探针）、`probe.swift` / `window_id.swift` /
`KStudioRunner.app`（无焦点启动器）。

## 10. 阶段 1 优化与 26 视图回归（2026-11-10 09:02）

**E2E 框架入库**：`scripts/e2e/collect.py` / `probe.swift` / `window_id.swift`。
脚本自动生成 `LSUIElement` app 包、按 `current-pid` 精确终止自己启动的实例、
逐视图记录前台与鼠标，并以硬断言输出 PASS/FAIL（失败返回非零）。macOS 反复
重启应用时偶发激活 app，脚本会在进程真正退出后重采该视图（最多 3 次），
**断言不放宽**。

**阶段 1 已落地**：
- 命令页接入全局搜索：按关键字过滤命令与说明、显示「找到 N 条命令」、
  无命中显示「没有匹配的命令」空态（此前 `commands_page` 完全不读 query）。
- 容器 / 镜像主表补齐共享表格行为：行右键菜单（复制名称 / inspect / 日志命令）、
  空态区分「无数据」与「搜索无匹配」，后者不再误显示「运行第一个容器 / 拉取镜像」CTA。
- 主操作按钮图标按对象语义区分（`play / layers / network / hard-drive / workflow /
  zap / clock`），不再统一齿轮。
- 新增截图深链 `runtime:commands:search:<keyword>` 与用例 G01 / G02，视图数 24 → 26。

**本轮发现并修复的缺陷**：`commands:search` 深链一度被 `open_view` 的通用
detail 分支当成容器名，截图显示的是「容器详情 search」而非命令页。已排除该
token 进入资源详情路由，重采确认 G01 显示「找到 1 条命令 · 关键字 build」且只剩
`kbox build -t my-app:latest .`，G02 显示「找到 0 条命令」+ 空态。

**最终回归**：`python3 scripts/e2e/collect.py --all` → **PASS**，26/26 截图；
前台全程 `微信`，KStudio 成为前台 **0** 次、启动顶替前台 **0** 次、窗口聚焦 **0** 次、
鼠标坐标变化 **0** 次；每页 AX `ref_count=3`。

**门禁**：`cargo check --workspace --locked` 零警告、契约 93 项、品牌图标 OK、
`runtime::` 23 测试、全量 384 passed / 4 个既有环境失败。曾有一次跑出 383/5，
随后连续 3 次复跑均为 384/4 且失败用例完全是同一组 4 个环境相关测试
（DNS、ssh 超时、本地 runner、键盘模拟），属环境抖动，非本轮代码回归。

**仍未完成**（按 §9 计划顺延）：容器/镜像/构建的**列头排序**（要保住复选框批量
与镜像行内删除，需单独重构）、反馈闭环/弹窗拆分，以及阶段 3–4。中文副标题与
数据新鲜度已在 §11 完成。

## 11. 采集稳定性与界面对齐（2026-11-10 10:21）

**根因修正**：上一轮 OCI 部署暴露「GUI 卡在正在读取运行时」。核对发现
`KboxBackend::inventory()` 内部同样调用 `collect_core() + collect_full()`，
所以「统一新数据层」并不能解决；真正原因是 `spawn_polling` 启动只跑重量级
`collect_full()`，8 条 kbox 命令串行、每条 10 秒超时，任一卡住页面就无限转圈。

**已落地**：
- `collect_core()` / `collect_full()` 改为 `tokio::join!` 并发、单条超时 5 秒；
  失败按命令收集，不再整页空白。
- `spawn_polling` 启动先 apply 轻量 core patch 再 apply full；`RuntimeUi` 新增
  `last_refresh`，spinner 只在「从未收到任何 patch」时出现。
- 全页统计副标题统一中文（`2 个镜像 · 173.50 MB`、`0 个容器`、`14 条命令 · kbox`、
  `1 次构建`…），标题下新增「最后更新 HH:MM:SS」。
- 契约加检查项（现 98 项），含 `tokio::join!` 与 5 秒超时，防止回退成串行采集。

**验收**：`collect.py --all --settle 3`（比默认更严格的冷启动窗口）→ **PASS**，
26/26 截图；KStudio 前台 0、启动顶替 0、窗口聚焦 0。抽查 `12-images.png` 显示
`2 个镜像 · 173.50 MB` + `最后更新 10:30:00` + dsh-acp 行 + 绿点 `Kbox 3.4.3`，
`11-boxes.png` 显示 `0 个容器` + `最后更新 10:30:58`，两页均无 loading 卡片。

**注意**：§2 里 E09/E10/E13/E14/E17/E25 记录的英文副标题是当时的事实快照，
保留不改；本轮起所有页面副标题为中文。

## 12. 操作按钮补图标（2026-11-10 10:36）

用户复核容器详情页截图，指出「执行 / 端口转发 / 更新资源 / 底部 7 个动作」
全是纯文字。右上「刷新」已有图标，保持不变。

- 新增模块级 `action_icon(label)` 集中映射：删除→`trash-2`、强制停止→`zap`、
  暂停→`pause`、恢复→`play`、重启→`rotate-ccw`、停止→`square`、
  启动/运行→`play`、执行→`terminal`、端口转发→`network`、更新→`sliders-horizontal`、
  创建→`plus`、拉取/导出→`arrow-down`、推送→`arrow-up`、构建→`hammer`、
  校验→`circle-check`、断开→`unplug`、连接→`plug`、登录→`user-check`、
  刷新→`refresh-cw`。
- 应用范围：`action_buttons()`（所有操作弹窗，含端口转发/更新资源）、详情页
  动作循环、容器批量条、`exec-run`、`files-refresh`、`log-follow`/`log-clear`、
  `batch-clear`、`detail-remove`。
- 详情页 tabs 也补了语义图标：概览 `info` / 日志 `scroll-text` / 统计 `activity` /
  终端 `terminal` / 文件 `folder`，颜色随选中与「不可用」状态变化。
- 契约加 5 项检查（现 103 项），防止图标回退成纯文字按钮。

**验收**：`21-tabs.png` 截图确认每个按钮都有可区分的图标；26 视图 E2E
`--all --settle 3` → **PASS**，KStudio 前台 0、启动顶替 0、窗口聚焦 0、鼠标变化 0。
门禁：编译零警告、契约 103 项、品牌图标 OK、全量 384 passed / 4 个既有环境失败
（一次 383/5 抖动，连续两次复跑均为 384/4 且失败名单一致）。

## 13. 运行时功能 100% 覆盖（2026-11-10 10:53）

用户要求运行时页面功能端到端测试百分百覆盖。截图只能证明渲染，因此建立
**单一数据源 + 三类证据**的覆盖框架（详见 `docs/e2e-test-plan.md` §11）：

- `scripts/e2e/gen-features.py` 从 `src/ui/runtime.rs` / `src/ops/kbox.rs` 生成
  `runtime-features.json`：**128 项** —— 13 页面 / 10 对话框 / 27 动作模板 /
  16 运行表单字段 / 5 详情 Tab / 5 工具栏 / 52 个引擎动词。
- 把三段核心逻辑抽成可测纯函数：`compose_run_argv`、`expand_action_argv`、
  `filter_command_groups`；`kbox::action` 的校验抽出 `validate_action_argv`。
  UI 方法改为委托，行为不变。
- 新增 `runtime_feature_tests` **9 个参数化 Rust 测试**：读取同一份清单，遍历
  27 个动作模板（占位符展开、registry、白名单、图标）、52 个动词、16 个字段、
  破坏性操作确认矩阵、非法字符拦截、命令搜索过滤、默认镜像与互斥。
- `collect.py` 视图从 26 → **36**（补 3 个独立页 + 7 类操作弹窗），默认
  `settle` 2.2s → 6s；`meta.json` 记录 settle。
- `scripts/e2e/check-coverage.py` 绑定每项功能与证据：Rust 测试必须实际打印
  `... ok`、截图必须 `shot_ok=true` 且 `settle>=5`、契约必须通过；
  输出 `coverage.json`，低于 100% 返回非零。

**结果**：`check-coverage.py` → **PASS 128/128 (100.00%)**；
`collect.py --all` → 36/36 截图，前台/启动顶替/窗口聚焦/鼠标变化全 0。
抽查 `40-dialog-images.png` 与 `45-dialog-compose.png` 确认对话框与按钮图标正确，
`32-page-compose.png` 在 6 秒窗口下无 loading 卡片（绿点 `Kbox 3.4.3`）。

**边界（必须说明）**：GPUI 无 AX 树，脚本无法真实点击按钮。这里的 100% 是
「每个功能的**行为逻辑**有自动化断言 + 每个功能的 **GUI 可达性**有截图证据」，
不等于「每个按钮都被自动按下」。真实交互自动化要等波次 2 的 CLI/MCP 写入入口。
报告中 E21–E23 / E27 的 BLOCKED / SKIP 结论因此保持不变，不用截图冒充功能验证。
