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
| E13 | L2 | 构建 | `--view runtime:builds` | **无示例数据、无载入示例入口**；空态 + 可复制 `kbox build` 命令 | `15-builds.png` |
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
| E25 | L3 | 构建历史持久化 | 构造一条记录 → 重启 → `--view runtime:builds` | 记录仍在；列表只含真实持久化记录 | `31-persistence.png` |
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
- 用户复核构建页截图后追加 D5：构建历史不允许有示例数据或「载入示例数据」入口；已删除整条 demo 机制并重采 `15-builds.png`（详见报告 §3 D5）。

## 8. 命令速查

```bash
# 编译与契约
cargo check --workspace --locked
python3 scripts/check-runtime-parity.py
cargo test --workspace --locked

# 启动某一页（单实例：先退出）
kstudio quit
target/debug/kstudio --view runtime:builds

# 一条命令跑完整轮（自动生成无焦点启动器、编译探针、断言并写 probe-log.json）
python3 scripts/e2e/collect.py --all
# 只跑几页调试
python3 scripts/e2e/collect.py --only 19-commands,30-run-conflict
# 换证据目录
python3 scripts/e2e/collect.py --all --out /tmp/kstudio-e2e

# 底层手段（collect.py 内部使用，均不置顶、不发键、不动鼠标）
agent-desktop list-windows
agent-desktop snapshot --window-id <id> --compact --include-bounds
agent-desktop screenshot --window-id <id> <out>/15-builds.png
screencapture -x -l <CGWindowNumber> <out>/15-builds.png
swiftc scripts/e2e/probe.swift -o <out>/probe && <out>/probe
```

脚本与探针已入库：`scripts/e2e/collect.py`、`probe.swift`、`window_id.swift`。
`collect.py` 会自行创建临时 `KStudioRunner.app`、按 pid 文件精确终止自己启动的实例，
并在结束时断言「KStudio 从未成为前台 / 窗口从未被聚焦 / 截图全部成功」，失败返回非零。

## 9. 运行容器表单专项（F01–F10）

表单交互无法靠 AX ref 完成（见 §5），因此用**截图深链预置状态** +
**窗口截图视觉断言** + **纯逻辑单测**三层覆盖。深链只在 `--view` 下生效，
不改变默认行为。

| ID | 深链 | 视觉/逻辑断言 | 证据 |
|---|---|---|---|
| F01 | `runtime:boxes:run` | 基础配置 3 字段、资源 2 字段、3 个 flag、命令预览齐全 | `27-run.png` |
| F02 | `runtime:boxes:run:advanced` | 内存有 GB 单位按钮与说明、CPU 有 −/+ 与步进说明、网络/重启/平台三行有下拉箭头 | `25-run-advanced.png` |
| F03 | `runtime:boxes:run:presets:network` | 展开 `bridge / host / none` + 当前已有网络，选项带 driver/subnet 副标题 | `26-run-presets.png` |
| F04 | `runtime:boxes:run:presets:restart` | 展开 `no / always / unless-stopped / on-failure` 四个策略 | `28-run-restart.png` |
| F05 | `runtime:boxes:run:presets:platform` | 展开 `linux/arm64 / linux/amd64 / linux/arm64/v8` | `29-run-platform.png` |
| F06 | `runtime:boxes:run:conflict` | 预置 `restart=always` 且 `--rm` 开启 → 黄色互斥提示出现，命令预览**不含** `--restart` | `30-run-conflict.png` |
| F07 | `runtime:boxes:run:filled` | 预置 `memory=512 / cpus=1.5 / network=bridge` → 预览含 `--memory 512g --cpus 1.5 --network bridge` | `31-run-filled.png` |
| F08 | `runtime:boxes:run:advanced` | 挂载/端口/环境变量/标签四行各有不同格式提示（代码契约 + 视觉抽查） | `25-run-advanced.png` |
| F09 | 单测 `run_flag_values_apply_units_and_exclusions` | 单位拼接、空值跳过、`--rm`/`--restart` 互斥 | `cargo test` |
| F10 | 契约 `check-runtime-parity.py` | `enum_field` / `number_field` / `run_flag_value` 存在，防止组件回退成纯输入框 | `00-contract.txt` |
| G01 | `runtime:commands:search:build` | 阶段 1 回归：命令页按关键字过滤，显示「找到 N 条命令」与关键字 | `19-commands-search.png` |
| G02 | `runtime:commands:search:zzz-no-such-cmd` | 阶段 1 回归：无命中时显示「没有匹配的命令」空态，而不是整页 14 条命令 | `19-commands-nomatch.png` |

## 10. 无焦点 / 无鼠标干扰验证（N01–N03）

这是本轮的硬门槛，任何一项不成立即整轮 FAIL。

| ID | 断言 | 采集方式 |
|---|---|---|
| N01 | 每个视图采集前后**前台应用不变** | Swift 读 `NSWorkspace.frontmostApplication?.localizedName` |
| N02 | 每个视图采集前后**鼠标坐标不变** | Swift 读 `CGEvent(source: nil)?.location` |
| N03 | 手段合规 | 只用 `list-windows` / `snapshot` / `screenshot --window-id` / `screencapture -x -l`；**禁止** `focus-window`、`press`、物理坐标点击、`cmd+r` 注入 |

- **启动方式**：`scripts/e2e/collect.py` 自动生成临时 `KStudioRunner.app`
  （`Info.plist` 里 `LSUIElement=1`），用 `open -g` 拉起。其 launcher 脚本从
  `current-view` / `current-backend` 文件读取深链与后端，注入 `KSTUDIO_HOME`
  与 `/usr/local/bin`（OrbStack docker CLI 所在路径）后 `exec` 真实二进制。
  同时给所有深链附加 `,display:builtin`（项目自带的 `WindowOptions.focus=false`）。
- **失败探索（已排除）**：`subprocess.Popen` 直接拉起裸二进制会让 app 偶发成为
  前台；`open -g --args --view ...` 虽然完全不动前台/鼠标，但 LaunchServices
  **不向该裸二进制传递 `--args`**，页面停在默认概览；`NSWorkspace.openApplication`
  对裸二进制返回 PID 却不产生窗口。改用 launcher 脚本后三者同时满足。
- 每轮由 launcher 写 `current-pid`，`collect.py` 只终止这个 PID（不按进程名
  `pkill`，避免误伤用户自己启动的 KStudio），确认窗口消失后再进入下一页；
  切页靠重启而不是注入按键。
- `screencapture -x` 的 `-x` 只关闭快门音，不移动指针、不激活窗口。
- 探针结果逐视图写入 `probe-log.json`；N01 判定为「启动从未顶替前台（含自愈重试）
  + 窗口 `is_focused=false`」，N02 判定为「工具链无任何指针操作」，鼠标坐标的
  逐次变化记录供审阅（用户会话本身在活跃切换应用与移动鼠标）。
- macOS 在应用被快速反复重启时偶发激活 app：`collect.py` 在 `current-pid` 对应进程
  真正退出后重采该视图（最多 3 次），断言不放宽；仍失败则整轮 FAIL 并返回非零。

## 11. 运行时功能 100% 覆盖框架

截图只证明「渲染出来」，不证明「动作可执行」。因此功能覆盖拆成三类证据，
并由**一份从源码生成的功能清单**统一驱动：

| 类别 | 数量 | 证据 | 断言内容 |
|---|---|---|---|
| 动作模板 | 27 | Rust `feature_action_templates_all` | 逐个展开 `@field/@!box`、registry 前缀、白名单校验、图标映射 |
| 引擎动词 | 52 | Rust `feature_action_validation_allowlist` | `ALLOWED_ROOTS` 每个动词都能通过 `validate_action_argv` |
| 运行表单字段 | 16 | Rust `feature_run_form_all_fields` | 全字段 argv、单位、互斥、默认镜像、registry |
| 确认与安全 | — | Rust `feature_action_needs_confirm` / `feature_action_validation_rejects_unsafe` | 危险动作必须确认、非法字符/非白名单被拒 |
| 页面 | 13 | agent-desktop 截图 | 每页独立深链渲染 |
| 对话框 | 10 | 7 张截图 + 契约 | Run/镜像/网络/卷/快照/预热池/Compose/设置；Confirm/None 由契约保证枚举存在 |
| 详情 Tab | 5 | `21-tabs.png` | 概览/日志/统计/终端/文件含不可用态 |
| 工具栏 | 5 | `19-commands.png` | 搜索/排序/刷新/主操作/命令预览 |

```bash
python3 scripts/e2e/gen-features.py      # 从 src/ui/runtime.rs 生成 runtime-features.json
python3 scripts/e2e/collect.py --all     # 36 视图无焦点截图（默认 settle 6s）
python3 scripts/e2e/check-coverage.py   # 绑定每项功能与证据，<100% 返回非零
```

`check-coverage.py` 对截图证据要求 `meta.json` 里 `shot_ok=true` 且 `settle>=5`，
避免把「正在读取运行时」的半加载页面当成通过。清单由源码生成，新增页面、
动作或字段会自动进入清单；若没有对应证据，覆盖率立刻掉下来。

**边界（必须说明）**：GPUI 无 AX 树（每页 3 refs），无法自动点击按钮。
所以「功能覆盖」= 每个动作的**行为逻辑**有 Rust 自动化断言 +
每个功能的**GUI 可达性**有截图证据；不等于「脚本真的按下了每个按钮」。
真实交互仍需人工或后续 CLI/MCP 写入入口（波次 2）。

## 12. 完整视图清单（本轮实跑）

L0：编译、契约、品牌图标、全量测试 · L1：CLI `--json` / kbox CLI / MCP 4 工具 ·
L2/L3：36 个视图各一张截图 + 窗口元数据 ——

`10-overview` `11-boxes` `12-images` `13-volume` `14-network` `15-builds`
`16-activity` `17-events` `18-system` `19-commands` `19-commands-search`
`19-commands-nomatch` `19-docker-commands`
`20-detail` `21-tabs` `21-docker-images` `22-docker-volume` `23-docker-network`
`24-builds-persisted` `25-run-advanced` `26-run-presets` `27-run` `28-run-restart`
`29-run-platform` `30-run-conflict` `31-run-filled` `32-page-compose` `33-page-pool`
`34-page-snapshots` `40-dialog-images` `41-dialog-network` `42-dialog-volume`
`43-dialog-snapshots` `44-dialog-pool` `45-dialog-compose` `46-dialog-settings`

构建历史在两个用例间切换：空态（`15-builds`）删除 `build-history.json`，
持久化（`24-builds-persisted`）写入 1 条真实格式记录后重启。
