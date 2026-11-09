# KStudio 运行时端到端测试报告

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
| 发现缺陷 | 3 个产品缺陷 + 1 个文档误判，均已修复 |
| 可测性改进 | 3 项（深链、环境变量、回归契约） |

测试驱动发现了三个真实问题：一个 **P0 启动崩溃**（空构建历史）、一个 **UI 文案缺陷**
（Docker 引擎显示「Kbox Docker」）、一个 **命令页与引擎不匹配**（kbox 引擎下却列出大量
`docker` 命令，见 D4）。三者均已修复并重新采集验证。

## 2. 用例结果

| ID | 结果 | 说明 | 证据 |
|---|---|---|---|
| E01 | PASS | `cargo check` 零警告；`check-runtime-parity.py` 77 项；`check-brand-icons.py` 通过（BADGE=824 / K=60.44% / 14 变体） | `00-contract.txt` |
| E02 | PASS | `cargo test --workspace --locked`：385 passed / 4 failed；`runtime::` 22 个全绿、`mcp::tool_schemas` 通过。4 个失败为干净 HEAD 基线可复现的环境用例 | `00-tests.txt` |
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
| E13 | PASS（修复后） | 构建：`0 builds`、空态「暂无构建记录」+ 可复制 `kbox build -t my-app:latest .` + 「载入示例数据」，**无「示例」标识**；修复前应用启动即 panic | `15-builds.png` |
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
  这是把 `build_demo` 默认改为 false（不再用示例数据占位）后暴露的回归。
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
- 建议：把 `runtime:builds` 空态、`KSTUDIO_RUNTIME_BACKEND=docker` 两页加入 CI 的
  截图冒烟；若后续 GPUI 上游提供 AX 接口，再补齐 E21–E23 的交互自动化。
- 本轮新增/修改文件：`docs/e2e-test-plan.md`、`docs/e2e-test-report.md`、
  `docs/runtime-parity.md`、`scripts/check-runtime-parity.py`、`README.md`、
  `src/ui/root.rs`、`src/ui/runtime.rs`、`src/runtime/mod.rs`。代码改动**未提交**。
