# KStudio 运行时端到端测试计划

版本：2026-11-09 · 被测对象：kstudio `main` + 工作区未提交的 L1/L2 对齐改动 ·
执行工具：`agent-desktop` 1.0.2（macOS AX 树 + 窗口截图）

## 1. 目标与范围

验证「对齐 OrbStack 后的运行时容器」在**真实 GUI** 中可呈现、可切换、数据可信，
且与 CLI / MCP 同源。重点是新增的三栏详情、能力表标签、双后端、构建历史持久化、
命令速查页与共享表格组件。

**不在范围**：L3 引擎层（本地 Linux VM / K8s / USB 直通）、对真实机器或 GitHub
的写操作、GPUI 框架级 AX 无障碍树（见 §5）。

## 2. 环境与前置条件

| 项 | 值 |
|---|---|
| 主机 | macOS，agent-desktop 1.0.2；accessibility / screen recording 已授权 |
| 被测二进制 | `target/debug/kstudio`（`cargo build --locked -p kstudio --bin kstudio`） |
| 引擎 | Docker Engine 29.8.2（OrbStack 提供）；`~/.kbox/bin/kbox` 存在但不在 PATH |
| 配置隔离 | `KSTUDIO_HOME` 指向临时目录，避免读写用户真实配置；构建历史单独验证 |
| 只读保证 | 不启动任何创建/删除/启停操作；GUI 仅浏览页面；CLI 仅 `--json` 查询 |
| 深链 | `--view runtime:<page>`，支持 boxes/images/network/volume/builds/activity/events/system、Compose、快照、预热池 |
| 单实例 | 切换页面前先 `kstudio quit`，再以新深链启动；不注入 cmd+r |

**操作红线（沿用项目约定）**
- 绝不调用 `focus-window`，不把应用带到前台；不操作用户其它应用窗口。
- 用 `click`（AXPress）而非 `press`（本环境按键注入被 `ps: EPERM` 阻挡）。
- 只读检查：`list-windows` → `snapshot --window-id` → `screenshot --window-id`。
- 窗口截图抓窗口自身内容，后台/被遮挡都可用；本 host 的 `--screen 0` 不可用，
  因此不做全屏裁剪。
- 启动 GUI 会短暂激活应用，这是打开被测窗口的必要成本；采集阶段不置顶、不发键。

## 3. 分层策略

| 层 | 手段 | 回答的问题 |
|---|---|---|
| L0 静态契约 | `cargo test --workspace --locked`、`scripts/check-runtime-parity.py`、`check-brand-icons.py` | 代码与跨层契约没回归 |
| L1 接口 | `kstudio runtime [--json] [--backend ...]`、`kstudio mcp` 的 4 个工具 | 数据模型与能力表对外一致 |
| L2 GUI 视觉 | agent-desktop 逐页深链截图 + AX 快照 + 视觉断言 | 页面真的渲染出来且布局正确 |
| L3 交叉验证 | GUI 显示的条数/名称 ↔ CLI JSON；重启前后构建历史 | 界面不是假数据、状态能持久化 |

## 4. 用例表

优先级：P0 必须过 · P1 应过 · P2 视环境。判定：PASS / FAIL / BLOCKED / SKIP。

| ID | 层 | 场景 | 步骤 | 断言 | 证据 |
|---|---|---|---|---|---|
| E01 | L0 | 编译与契约 | `cargo check`、`parity.py`、`brand-icons.py` | 零警告；契约全绿 | `00-contract.txt` |
| E02 | L0 | 单元/集成测试 | `cargo test --workspace --locked` | `runtime::`/`mcp::` 全绿；既有 4 个环境失败可复现 | `00-tests.txt` |
| E03 | L1 | CLI 清单 | `kstudio runtime --backend docker --json` | 含 backend/capabilities/build_history/inventory；镜像数=24、卷=19、网络=10 | `01-cli.json` |
| E04 | L1 | kbox 后端 | `kstudio runtime --backend kbox` | 输出 kbox 投影且 errors 可读 | `01-cli-kbox.txt` |
| E05 | L1 | MCP 工具 | `tools/list` 与 4 个 `tools/call` | 100 个工具；4 个 runtime 工具返回结构化结果 | `01-mcp.txt` |
| E06 | L2 | 应用可发现 | 启动 → `list-windows` | 出现 KStudio 窗口，`accessible` 状态如实记录 | `02-window.json` |
| E07 | L2 | AX 基线 | `snapshot --window-id` | 记录 ref_count 与可见节点；GPUI 限制见 §5 | `02-ax-*.json` |
| E08 | L2 | 概览 | `--view runtime:overview` | 指标卡/趋势图/运行时状态可见，无错误卡片或黑屏 | `10-overview.png` |
| E09 | L2 | 容器 | `--view runtime:boxes` | 标题+`N total` 副标题、筛选条、表格完整 | `11-boxes.png` |
| E10 | L2 | 镜像 | `--view runtime:images` | 副标题含镜像数与总容量；镜像表可读 | `12-images.png` |
| E11 | L2 | 卷 | `--view runtime:volume` | 卷表列对齐、分页或「显示其余」可见 | `13-volume.png` |
| E12 | L2 | 网络 | `--view runtime:network` | 网络表含子网列 | `14-network.png` |
| E13 | L2 | 构建 | `--view runtime:builds` | **无示例数据**；空态 + 可复制 `kbox build` 命令 | `15-builds.png` |
| E14 | L2 | 活动监控 | `--view runtime:activity` | 曲线/采样说明可见 | `16-activity.png` |
| E15 | L2 | 事件 | `--view runtime:events` | kind chips + 事件卡可见 | `17-events.png` |
| E16 | L2 | 系统 | `--view runtime:system` | `kbox info` / 磁盘占用 / 引擎名可见 | `18-system.png` |
| E17 | L2 | 命令速查 | 运维 › 命令 | 3 组命令 + 复制按钮；代码块不折成两段 | `19-commands.png` |
| E18 | L2 | 三栏详情 | 深链到某一资源详情 | 侧栏 + 资源列表 + 详情三栏并存；列表不消失 | `20-detail.png` |
| E19 | L2 | 能力表/降级态 | 容器详情 | 5 个标签；不可用的终端/文件带原因；kbox 下不显示假内容 | `21-tabs.png` |
| E20 | L2 | 工具栏 | 任一资源页 | 标题+统计副标题、折叠放大镜、排序/筛选按钮、刷新 | `22-toolbar.png` |
| E21 | L2 | 右键菜单 | 表格行右键 | 出现复制名称/inspect/日志命令（AX 受限时标记 BLOCKED） | `23-menu.png` |
| E22 | L2 | splitter | 拖拽详情分隔条 | 左栏宽度变化（AX 受限时标记 BLOCKED） | `24-splitter.png` |
| E23 | L2 | 卷文件/终端 | 卷详情「浏览文件」、容器终端标签 | 文件列表或明确降级原因（AX 受限时标记 BLOCKED） | `25-files.png` |
| E24 | L3 | 数据一致性 | 对照 E03 JSON 与 E10/E11/E12 截图 | 名称/条数能对上；差异注明引擎视图不同 | `30-crosscheck.md` |
| E25 | L3 | 构建历史持久化 | 构造一条记录 → 重启 → `--view runtime:builds` | 记录仍在；示例数据未混入 | `31-persistence.png` |
| E26 | L2 | 主题/品牌 | 任一页截图 | 浅色 GPUI 主题、品牌图标无回归、无重叠/黑屏 | 各页截图 |

## 5. 已知限制与降级策略

1. **GPUI 自绘窗口的 AX 树只暴露窗口 + 3 个系统按钮**（项目历史结论，且
   `gpui-0.2.2` 源码无 accessibility / a11y / aria 接口）。因此：
   - `snapshot` 无法提供应用内控件 ref，E21–E23 的 ref 级点击不可行；
   - 用**启动深链驱动状态**（`--view`）+ **窗口截图视觉断言** + **CLI/MCP 交叉验证**替代；
   - 若物理坐标点击可用且不抢焦点，仅作为补充，失败即标 BLOCKED，不强行重试。
2. `screenshot --window-id` 对被遮挡窗口可能返回缓存帧；每次切页后重新
   `list-windows` 取新窗口 id，并等待渲染稳定后再截图。
3. `screenshot --screen 0` 在本 host 返回失败，不做全屏裁剪。
4. 单实例：`kstudio` 运行时再次启动只会把窗口带到前台，因此每个深链用例
   必须先 `quit` 再启动，不能靠重复 launch 切页。
5. KStudio 默认后端由 `runtime::detect()` 决定（本机优先 kbox）。Docker 数据
   通过 CLI `--backend docker` 交叉验证；GUI 后端切换若无 AX ref 则标 BLOCKED。

## 6. 判定标准

- **PASS**：截图视觉断言通过且（若适用）与 L1 数据一致。
- **FAIL**：页面崩溃、黑屏、错误卡片、布局重叠、数据明显错误。
- **BLOCKED**：受 §5 限制无法执行；必须写明具体原因与替代验证结果。
- **SKIP**：需要改变真实机器状态或需要付费/账号的场景，明确不执行。

视觉断言清单：窗口内容非空；标题与副标题存在；表格列头与行对齐、无截断成
省略号一片；空态有可执行的下一步；无遮挡/重叠/黑屏；浅色主题一致。

## 7. 证据与报告

- 证据目录：`/tmp/kstudio-e2e/`（截图 `NN-<page>.png`、AX `NN-<page>.ax.json`、
  命令输出 `NN-*.txt/json`）。
- 每页同时保存窗口元数据（id、bounds、focused、accessible）。
- 报告：`/tmp/kstudio-e2e/e2e-report.md`，逐用例列 PASS/FAIL/BLOCKED/SKIP、
  证据路径、失败原因、与基线的 4 个既有环境失败区分。
- 采集完成后停止被测进程，恢复用户桌面原状。

## 7.1 执行记录（2026-11-09 22:44–23:0x）

按本计划实跑，结果见 `docs/e2e-test-report.md`。要点：

- 逐页深链采集 15 张截图（含概览、10 个运行时页、三栏详情、Docker 后端 3 页、构建历史持久化），每页同时保存 AX 快照与窗口元数据。
- `agent-desktop` 实测每页 `ref_count=3`，仅 Close / Full Screen / Minimize，验证了 §5 的 AX 限制；全程 `is_focused=false`，未调用 `focus-window`、未发按键。
- 遇到 `APP_UNRESPONSIVE / CoreGraphics no current display mode` 与窗口缓存帧：用 md5 比对发现 `17-events.png` 与命令页完全相同，改用
  `screencapture -x -l <CGWindowNumber>` 后备重采；`agent-desktop` 的 `w-<num>` 数字即 CGWindowNumber。
- 测试驱动补了三个可测性入口：`runtime:commands` 深链、`KSTUDIO_RUNTIME_BACKEND` 环境变量、
  把空历史溢出修复锁进 `check-runtime-parity.py`。
- 发现并修复 1 个 P0 崩溃（空构建历史 `then_some(len()-1)` 溢出）和 1 个 UI 缺陷（Docker 后端显示「Kbox Docker」）。
- 用户复核命令页证据后追加 D4：命令速查表必须是纯 kbox / KStudio CLI，不随后端切换、不出现其它引擎的命令；已加否定契约检查并重采两张截图（详见报告 §3 D4）。

## 8. 命令速查

```bash
# 编译与契约
cargo check --workspace --locked
python3 scripts/check-runtime-parity.py
cargo test --workspace --locked

# 启动某一页（单实例：先退出）
kstudio quit
target/debug/kstudio --view runtime:builds

# 采集（不置顶、不发键）
agent-desktop list-windows
agent-desktop snapshot --window-id <id> --compact --include-bounds
agent-desktop screenshot --window-id <id> /tmp/kstudio-e2e/15-builds.png
```
