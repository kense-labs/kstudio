# KStudio 本轮实现与验收

## 2026-12-31 当前产品范围

当前产品目标是 macOS、Linux 和 Windows 上的纯 K 代码编辑器。Kense OS、Wayland guest、KAP 和签名 guest 记录只保留为历史证据，不计入当前验收。macOS 主机的源码检查、主程序无缓存 builtin 证明、O2 构建、签名包、release-gate（441 verified / 157 not_applicable）和 36 屏 smoke 已通过。Linux 已完成可复现 ARM64 容器构建与图形依赖预检，真实桌面窗口/输入证据因无 Linux 桌面主机而处于阻塞（blocked）状态。Windows 打包结构检查与 Win32 源码审计已通过，Win32 进程、管道和重定向终端路径（含 `CreateProcessW` UTF-8→UTF-16 转换与退出后尾部管道排空）已通过当前源码的 `k check --locked --offline main.k` 和 `k verify main.k --no-cache --solver builtin --stats`；真实窗口、Unicode 路径和 ConPTY 语义仍待 Windows 主机（`runtime_claim=false`、`conpty_claim=false`）。

### 2026-12-31 macOS 紧凑标题栏、文字渲染与启动配置

右上角保留自定义布局和切换面板，间隔 2 点。布局菜单在点击首帧显示，覆盖侧栏切换、恢复和关闭。CoreText 图集满时重建当前帧，缩放变化时清理缓存，上传失败时回退。浅色扩展页用主动填满图集的方式复验。普通切页未稳定复现最初截图的缺字。

15 处输入框共用占位文字绘制逻辑，空值时单独绘制光标。工作区搜索逐帧检查两个闪烁阶段的文字和位置。macOS 启动时读取三个原生窗口按钮的中心，要求与侧栏按钮偏差不超过 0.5 点。更新面板显示版本与检查状态。[升级测试](../build/audit/glyphs/upgrade.log) 用 0.1.1 更新器和本地服务器验证 0.1.0 应用副本替换、错误校验值保护及升级后启动，未验证已发行客户端主动拉取。

管理菜单的主题、密度、语言先展示可选值。主编辑器从鼠标按下开始拖选。迷你地图和滚动条按当前可见行数及滑块抓取位置映射到文档。图片页只读显示解码首帧。通过 [Bombadil 外部驱动](../build/audit/glyphs/bombadil.log) 逐步执行 KUI 用例，检查点击后的状态与绘制结果。169 步、372 项断言全部通过，覆盖已有 7 组场景，不代表系统级鼠标和所有组件均已逐项验证。

启动页和欢迎卡片在浅色、深色主题下均使用黑底白标。Dock 使用 KWork 黑底资源，[macOS 返回的运行实例图标](../build/audit/glyphs/running-icon.png) 与[欢迎页](../build/smoke/02_welcome.png) 已人工核对。菜单栏使用 KWork 的系统模板。验收对照 [四份打包资源及五份图标源文件的指纹](../build/audit/launcher-icon-alignment-current.json) 和 AppKit 按钮绑定。macOS 从根目录启动时默认使用 `~/Library/Application Support/KStudio`，显式 `KSTUDIO_DATA_DIR` 优先。普通命令行目录继续使用 `./kstudio`。[启动测试](../build/audit/glyphs/launch.log) 包含无目录覆盖的真实窗口与设置落盘。

[验收矩阵](../build/audit/cross-platform-acceptance-current.json) macOS 8/8。K v0.9.3 对 main.k 执行无缓存 builtin 验证，共 8,470 项义务，未知、失败、空证明均为 0。文件系统、GPU 与原生窗口行为另用运行测试覆盖。[产品门禁](../build/audit/rust-comparisons/99eb24a617fa-fhicmvgr/comparison.json) 的中文深色 2× 空工作区两次均为 0 个非预期差异。[原版严格模式](../build/audit/rust-comparisons/99eb24a617fa-ay5j6opc/comparison.json) 保留 1,735 个标题栏差异。该结果仅覆盖指定画面。

### 历史记录 · 2026-12-31 macOS 产品门禁通过 8/8

[验收矩阵](../build/audit/cross-platform-acceptance-current.json) 中 macOS 八项均通过。[产品门禁](../build/audit/rust-comparisons/991d79999d77-zzwvlo7y/comparison.json) 使用[侧栏白名单](../parity/product_differences.md) 核对 251、264、264 个像素的精确位置和颜色，两次实采的非预期差异均为 0。[原版严格模式](../build/audit/rust-comparisons/991d79999d77-ohj2990i/comparison.json) 保留 779 个差异，一致率 99.97523626%，退出码 2。仅本次 macOS 中文深色 2× 空工作区适用。

本次仅调整验收工具、测试和记录。源码与 O2 二进制指纹均未变化，沿用同版本 K 检查、原生证明及构建证据。重新验证签名、36 屏 GPU 冒烟、发布台账、Win32 源码审计、启动器图标和[比较器测试](../build/audit/allowlist/tests.log)。Linux、Windows 真机验收仍未完成。

### 历史记录 · 2026-12-31 工作台渲染复验

macOS arm64，中文 Dark Modern，空工作区，1024×768 逻辑尺寸，2×。[原版全图比较](../build/audit/rust-comparisons/991d79999d77-b5gjdjtu/comparison.json) 仍失败，退出码 2。1,125 个原始 RGBA 差异降至 779 个，一致率 99.97523626%。[前后版本逐像素复核](../build/audit/edges/transition.json) 显示恰好 346 个像素改变，全部与原版一致，新增差异为 0。两次正式版截图与调试版逐像素一致。

[区域复核](../build/audit/edges/final.json) 的 779 个差异都在三个[产品设计不同的侧栏按钮](product_differences.md)内，颜色与位置和上轮相同。没有更换基准、排除区域或调整阈值。

| 区域 | 上轮差异 | 本轮差异 |
|---|---:|---:|
| 左侧控件 | 251 | 251 |
| 右侧布局控件 | 548 | 528 |
| 历史导航与搜索框 | 56 | 0 |
| 活动栏 | 50 | 0 |
| 标签栏 | 151 | 0 |
| 启动、演练与复选框 | 54 | 0 |
| 状态栏 | 15 | 0 |

图标颜色在运行时应用。[离线蒙版](../assets/CODICONS.md) 由现有 SVG 直接生成，24 个图标各有 7 个尺寸，合计 605,184 字节。[重建核验](../build/audit/edges/assets.log) 逐字节一致。其他尺寸仍走纯 K 栅格器。Material 图标在首次解码时恢复预乘字节，再以整数除法截断到直通 RGB。穷举测试覆盖 32,896 组有效的预乘通道和透明度组合，另检查全透明输入及 1,263 个图标。

GPU 将非均匀或半透明圆角描边与不透明度为 1 的控件背景分开绘制，保留同批实例提交。圆角路径按二次有理曲线的弦做四点覆盖测试。矩形裁剪之外，四边形还应用最近一层圆角裁剪。编辑器底色内缩半个描边，卡片与面板轮廓在标签栏上方绘制。标签接缝、徽章内角、搜索背景均保留实际透明度。

K v0.9.3，runtime `2cc3ef25422c`。以下入口运行 `k verify <入口> --no-cache --solver builtin --stats`，反例、空证明、弱规范、未知、失败和缓存命中均为 0。

| 入口 | 函数 | 义务 | 编译器证明 | SMT 证明 | FFI 假设 |
|---|---:|---:|---:|---:|---:|
| [main.k](../build/audit/edges/verify.log) | 4,964 | 8,155 | 6,993 | 1,162 | 300 |
| [tests/welcome_workbench_test.k](../build/audit/edges/verify_welcome_workbench_test.log) | 4,903 | 7,398 | 6,264 | 1,134 | 186 |
| [tests/codicon_test.k](../build/audit/edges/verify_codicon_test.log) | 2,284 | 744 | 725 | 19 | 29 |
| [tests/material_images_test.k](../build/audit/edges/verify_material_images_test.log) | 1,301 | 55 | 49 | 6 | 0 |
| [tests/kstudio_app_test.k](../build/audit/edges/verify_kstudio_app_test.log) | 4,947 | 8,237 | 7,103 | 1,134 | 190 |

`atlas_channel` 证明范围、透明、实色和黑色边界，`plane_offset` 证明尺寸集合及块内边界，`batch_length` 证明空批次、长度与非负性。整数舍入等价性另用穷举测试核对。合约未证明着色器、FFI、浮点误差或任意嵌套裁剪的视觉结果。补充证据包括[串行运行日志](../build/audit/edges/status.log)、[重启端到端测试](../build/audit/edges/restart_e2e_test.log)、[启动场景](../build/audit/edges/launch.log)和[真实 GPU 冒烟](../build/audit/edges/smoke.log)。其他主题、窗口尺寸、缩放比例与系统仍需各自的原版对照。

### 历史记录 · 2026-12-31 图标曲线、透明度与圆角复验

[严格比较](../build/audit/rust-comparisons/ea001c7ccb13-p4okear3/comparison.json) 在 macOS arm64 上复采中文 Dark Modern 空工作区，逻辑尺寸 1024×768，2×。原始 RGBA 差异从 2,683 降至 1,125，产品差异范围外从 1,904 降至 346。平均 ΔE00 为 0.01454。两次正式版采集和调试版图像逐像素一致。严格门禁退出 2。

| 区域 | 上轮 | 本轮 |
|---|---:|---:|
| 历史导航 | 85 | 4 |
| 搜索 | 80 | 52 |
| 活动栏 | 417 | 50 |
| 标签栏 | 281 | 151 |
| 启动 | 366 | 25 |
| 演练 | 375 | 22 |
| 启动复选框区域 | 171 | 7 |
| 状态栏 | 100 | 15 |

内置单路径图标沿用 KGPUI 的 XML 解析、数值读取和扫描填充。纯 K 模块 `codicon_mask` 按曲线偏差分配 2 至 64 段弦，在 1/256 纹素网格上计算坐标，将 4×4 覆盖样本转换为 8 位透明度。多路径、变换、透明样式、未支持的命令与大尺寸图标仍走通用 SVG 渲染。着色器按物理像素对齐圆角矩形端点，并用四点采样处理半透明和非等宽边框的内角。纹理上传时检查单色栅格并缓存前景色，图标覆盖率与前景色分开插值。编辑区最后绘制外框。调试构建发现的颜色与裁剪坐标转换已改为显式量化。

编译器为 K v0.9.3，runtime `2cc3ef25422c`。四个入口均运行 `k verify <入口> --no-cache --solver builtin --stats`。反例、空证明、弱规范、未知、失败和缓存命中均为 0。

| 入口 | 函数 | 义务 | 编译器证明 | SMT 证明 | FFI 假设 |
|---|---:|---:|---:|---:|---:|
| [main.k](../build/audit/coverage/verify.log) | 4,960 | 8,139 | 6,986 | 1,153 | 300 |
| [tests/welcome_workbench_test.k](../build/audit/coverage/verify_welcome_workbench_test.log) | 4,899 | 7,382 | 6,257 | 1,125 | 186 |
| [tests/codicon_test.k](../build/audit/coverage/verify_codicon_test.log) | 2,281 | 740 | 723 | 17 | 29 |
| [tests/kstudio_app_test.k](../build/audit/coverage/verify_kstudio_app_test.log) | 4,943 | 8,221 | 7,096 | 1,125 | 190 |

`coverage_alpha`、`chord_count`、`scissor_extent_px` 的合约分别约束覆盖率字节、曲线细分预算和正整数裁剪尺寸。实际曲线栅格、浮点误差、着色器合成与 FFI 不由这些合约证明，使用半覆盖矩形、无效路径、回退、隔离 UI 测试和真实 GPU 采集补充核对。当前证据只覆盖上述环境。[串行日志](../build/audit/coverage/status.log) 保留了调试中两次失败和修复后的复测。[区域统计](../build/audit/coverage/final.json) 保留了未过滤的计数。

### 历史记录 · 2026-12-31 图标采样与文本位置复验

在 macOS arm64 上，以中文 Dark Modern 空工作区 1024×768、2× 采集。全图原始 RGBA 差异从 [5,686](../build/audit/rust-comparisons/3a1e5c40d3e9-pbpffkkb/comparison.json) 降到 [2,994](../build/audit/rust-comparisons/b23b2c5da864-i6c3dc9z/comparison.json)，再到 [2,683](../build/audit/rust-comparisons/0b6e74ee5602-7j1ziiqh/comparison.json)。平均 ΔE00 为 0.01492，Alpha 差异和复采差异均为 0。原版严格门禁退出 2，包含 779 个产品差异像素。

| 区域 | 原始差异 | 本轮差异 |
|---|---:|---:|
| 搜索框 | 295 | 80 |
| 标签栏 | 547 | 281 |
| 启动 | 1,033 | 366 |
| 最近使用 | 632 | 0 |
| 演练 | 807 | 375 |
| 启动复选框与文字 | 555 | 171 |
| 状态栏 | 507 | 100 |

绘制时，将宽高相等、边长为 2 至 256 个纹素且两个方向都按 2× 采样的栅格原点对齐到物理像素。保持布局与点击区域不变。栅格命令没有图标类型标志，符合这些几何条件的其他图片也会对齐。1×1 外部表面、非方形图片及其他采样比例不参与。欢迎标签右边框与下角位置已调整，演练徽标独立对齐。状态栏按错误计数的实际位数扩展间距，每增加一位增加 8 个逻辑像素。搜索、最近使用和启动提示使用整段定位，未引入截图开关或逐字补偿。详见[调整前](../build/audit/pixel-alignment/before.json)和[调整后](../build/audit/pixel-alignment/final.json)的分区统计。

K v0.9.3（runtime `2cc3ef25422c`）使用 `k verify <入口> --no-cache --solver builtin --stats`。三个入口的反例、空证明、弱规范、未知、失败和缓存命中均为 0。

| 入口 | 函数 | 义务 | 编译器证明 | SMT 证明 | FFI 假设 |
|---|---:|---:|---:|---:|---:|
| [main.k](../build/audit/pixel-alignment/verify.log) | 4,951 | 8,097 | 6,955 | 1,142 | 300 |
| [tests/welcome_workbench_test.k](../build/audit/pixel-alignment/verify_welcome_workbench_test.log) | 4,890 | 7,348 | 6,234 | 1,114 | 186 |
| [tests/kstudio_app_test.k](../build/audit/pixel-alignment/verify_kstudio_app_test.log) | 4,934 | 8,187 | 7,073 | 1,114 | 190 |

`gpu_host::can_snap_icon` 的四项准入条件及 `ide_state::problem_count_width_half_px` 的单数字宽度、增量和边界均有可满足见证且检出变异。浮点取整、GPU 插值和字体栅格未由这些合约证明，另以正负半像素、非整数坐标及零密度测试和真实 GPU 采集核对。[串行验证记录](../build/audit/pixel-alignment/status.log) 包括隔离测试、重启、签名、启动、台账及 36 屏冒烟。

### 历史记录 · 2026-12-31 欢迎页布局复验

接手时的 [全图比较](../build/audit/rust-comparisons/c962ae78014e-90mnwb9v/comparison.json) 有 9,998 个差异像素。欢迎标签的图标、标题和关闭按钮均比参考图左移 2 个物理像素。调整标签左右内边距，保持总宽度和按钮点击范围。演练卡片按说明行是否存在确定高度，分别为 62 和 38 个逻辑像素，卡片间距为 16。同步调整文本列、星标和卡片上缘，消除两条横跨卡片的半透明边。搜索框、最近使用提示和启动复选框文字沿用 CoreText 的亚像素定位。所有调整均走正常界面路径。

| 区域 | 接手时 | 修改后 |
|---|---:|---:|
| 欢迎标签栏 | 1,823 | 547 |
| 演练 | 2,203 | 807 |
| 搜索 | 646 | 295 |
| 最近使用 | 1,185 | 632 |
| 启动复选框及文字 | 1,291 | 555 |

K v0.9.3（runtime `2cc3ef25422c`）无缓存 builtin 验证结果如下。三次验证的反例、空证明、弱规范、未知和失败计数均为 0。

| 入口 | 函数 | 义务 | 编译器证明 | SMT 证明 | FFI 假设 |
|---|---:|---:|---:|---:|---:|
| main.k | 4,948 | 8,089 | 6,954 | 1,135 | 300 |
| tests/welcome_workbench_test.k | 4,887 | 7,340 | 6,233 | 1,107 | 186 |
| tests/kstudio_app_test.k | 4,931 | 8,179 | 7,072 | 1,107 | 190 |

[主程序证明日志](../build/audit/resume-macos/verify.log) 中 `ide_state::walkthrough_tile_height_px` 的 `compact` 和 `expanded` 均有可满足见证，且变异均被检出。GPU 合成、字体栅格和鼠标命中不在这两条合约的证明范围内。工作台测试检查实际卡片边界和关闭按钮尺寸。扩展栏测试显式选择并展开 `@builtin`，保留原有扩展名称及中文分组断言，[完整应用测试](../build/audit/resume-macos/app_test.log) 已通过。

[最终全图复采](../build/audit/rust-comparisons/3a1e5c40d3e9-pbpffkkb/comparison.json) 得到 5,686 个差异像素，两次采集完全相同。严格门禁退出 2。其余结果见[串行日志索引](../build/audit/resume-macos/status.log)。

### 历史记录 · 2026-12-31 CoreText 生产路径与欢迎页收敛

macOS 生产绘制已接入 `src/infrastructure/coretext_text.k`：系统 UI 字体、PingFang 级联、2048 图集、4 档 x 亚像素、亮度膨胀和预览标签 12° 合成斜体。布局降部改为正值，Welcome 标题区与 Rust 参考图差异为 0。欢迎页按 Rust `welcome_page.rs` 对齐页眉、启动列表、最近使用混排、演练卡片和底栏；标签关闭钮改为流式布局后把右侧 padding 收到 `8.5`，标签右缘与关闭钮物理盒与参考图一致。启动列表改用官方 `new-file` / `folder-opened` / `source-control` SVG。演练卡片按参考图校正顶边、高度和文本位置。欢迎标签改用 Material `document` 图标（plaintext 语言映射，颜色 `#42A5F5`），关闭钮改用官方 `close-small`。`clamp_dilation` 承担 0..4 膨胀合同；`dilation_for_rgb` 因部分入口无法解释 `floor` 而不再单独写该 `ensures`，运行时断言仍覆盖边界。

串行验证（K `v0.9.3 (runtime 2cc3ef25422c)`，`CMAKE_BUILD_PARALLEL_LEVEL=1`、`nice -n 19`）：`k check --locked --offline main.k` 与 welcome/coretext/codicon 测试均退出 0；`k verify main.k --no-cache --solver builtin --stats` 退出 0（4,947 函数、8,087 义务，`compiler_proved=6954`、`smt_verified=1133`，`counterexamples/vacuous/weak_spec/unknown/failed` 全 0，`assumed_ffi=300`）；welcome/coretext/codicon 测试验证与隔离运行全部 PASS；`workspace_restart_test` 与 `restart_e2e_test` 隔离运行 PASS。`win32-source-audit`、`make app`、`release-gate`（441/157）和 36 屏 smoke 退出 0。既有失败 `tests/kstudio_app_test.k:1138` 未改断言。

`make -j1 rust-visual-gate PYTHON=/usr/bin/python3` 仍退出 2。报告 `build/audit/rust-comparisons/f15a2d5d1678-4kyijv0e/comparison.json` 记录 **8,886** 个像素不一致，一致率 **99.71752167%**，原始 RGBA 差异同为 8,886，Alpha 差异 0，平均 ΔE00 **0.04212**，最大 ΔE00 70.04781，`pixels_over_threshold=5432`，复采差异 0。源码 SHA256 `f15a2d5d167827a46b16a3e84b0ededf2b2392758ce64cab2cd172253ddcc3b7`，二进制 SHA256 `bbe804cea29d0bd4ed42c43aa2072096ba474864475036b5c2f4de24c4aff4a4`。分区：`heading=0`、`lower_editor=0`、`start=1033`、`recent=1185`、`walkthroughs=2203`、`startup=1291`、`tabs=711`、`search=646`、`status=507`、`rail=417`、`history=85`、`left_controls=251`、`layout_controls=557`。779 个产品差异像素全部计入原始计数。不能声明 macOS 像素门禁或 100% 对齐通过。

### 2026-12-31 官方 codicon 与验证轮次

本轮新增 `src/interfaces/codicon.k`（Model C：内嵌官方 codicon SVG → `kgpui::raster_svg` 2× 超采样 → 保留 alpha、RGB 统一覆写前景色 → 线性进制打包键缓存池 → `raster_el` 绘制），替换标题栏、前进/后退、活动栏、标签栏与状态栏共 15 处非官方图标绘制。纯函数 `kind_id`、`supersample_dim`、`cache_byte_len`、`cache_key` 均带 `requires`/`ensures` 并由 native VC 全部证明；`icon_el` 内所有数组索引与切片均达到 `Compiler-Proved`。`cache_entry_count` 的全局 `.len` postcondition 不被 native VC 支持，按 unsupported 规范移除该 `ensures` 并在 `tests/codicon_test.k` 中补充运行时断言覆盖（插入、命中、清空各阶段计数断言全部通过）。

串行验证（K `v0.9.3 (runtime 2cc3ef25422c)`，`CMAKE_BUILD_PARALLEL_LEVEL=1`、`nice -n 19`）：`k check --locked --offline main.k` 退出 0；`k verify main.k --no-cache --solver builtin --stats` 退出 0（4,904 函数、8,017 义务，`compiler_proved=6892`、`smt_verified=1125`，`counterexamples/vacuous/weak_spec/unknown/failed` 全 0，`assumed_ffi=267`）；`k verify tests/codicon_test.k --no-cache --solver builtin --stats` 退出 0（2,273 函数、705 义务，`compiler_proved=696`、`smt_verified=9`）；`codicon_test`、`welcome_workbench_test`、`workspace_restart_test`、`restart_e2e_test` 隔离运行全部 PASS。既有失败 `tests/kstudio_app_test.k:1138`（扩展详情 `"内置"` 文本断言，测试 mtime 2026-12-30 10:22 晚于最后通过日志 2026-12-27 13:48）如实保留，未修改其断言。

当前 Rust v0.3.32 全图比较仍严格失败（`make -j1 rust-visual-gate PYTHON=/usr/bin/python3` 退出 2）。最新报告（`build/audit/rust-comparisons/23a9e8f96c8b-qw25ss_a/comparison.json`）记录 **48,804** 个像素不一致（上轮 54,482，减少 5,678），一致率 **98.44856262%**，原始未做 ICC 转换 RGBA 差异同为 48,804，Alpha 差异为 0，平均 ΔE00 为 **0.34404**（上轮 0.42167），最大 ΔE00 为 70.04781，`pixels_over_threshold=40862`，复采差异 0。源码 SHA256 `23a9e8f96c8bb87fec52d1b66c7ef9fa7bfd47d06745dc73fe925390afda9cbb`，二进制 SHA256 `5c9d3578d47193492ef34408135b1f6ae1f2c9a5d1514132341aec4639738fe0`。分区差异：`title_bar=1821`（其中槽 2/槽 4 产品差异 528、`layout`/`layout-panel-off` 仅余 18/11 像素 AA）、`rail=417`（上轮 4,069）、`tabs=1941`、`editor=44187`（占残余 90.5%，集中于 Latin/CJK 字形栅格化与基线）、`status=438`（上轮 1,583，其中 error/warning/bell 仅余 32/25/43 像素 AA，两个 `'0'` 占 338 像素）。产品差异（右侧槽 2/槽 4 各 264、左侧主侧栏切换按钮 251，合计 779）全部计入原始差异，详见 `product_differences.md`。该差异不能用截图偏移、遮罩或阈值放宽掩盖。

已用纯 K 动态 FFI 完成 CoreText/CoreGraphics 字形探针，证明系统字体和灰度位图调用边界可达。当前 KUI FontAtlas 只提供创建、烘焙和读取像素接口，没有外部字形注入或可变图集像素接口，因此探针没有进入生产路径。要替换为 CoreText 图集需要独立的正常渲染器路径，当前像素差异继续按未解决记录。

Windows 进程边界优先使用 `CreateProcessW`，通过纯 K UTF-8 到 UTF-16LE 转换传递可移植路径，并保留 ANSI 回退。集成终端复用同一 Win32 重定向管道，支持 cmd.exe 和 PowerShell 的输入输出与退出状态。重定向管道不提供 ConPTY 的控制台设备和完整屏幕应用语义，真实 Windows 主机验证仍未完成。

以下 2026-12-29 段落是旧的 Kense OS 迁移快照。它们保留原始命令和结果，当前范围与结论以本节开头的 2026-12-31 状态为准。

## 2026-12-30 共享工作台复验

启动器图标按 KChat 参考重新测量。KStudio 的生产 SVG 缩放改为 `0.70`，备用 PNG 与打包 ICNS 同步更新。当前 256×256 栅格中 K 字符外接框与 KChat 均为 `(76,75)-(178,180)`，可复现记录见 `build/audit/launcher-icon-alignment-current.json`。这里只比较 K 字符的尺寸，保留两个产品各自的底板、颜色与完整资源。

原尺寸字形仅在图集与输出像素比例相等时将纹理左上角对齐到物理像素，字距保留小数。缩放字形保持连续坐标。源码 `e0d3ec7b787e` 的[全图计数](../build/audit/rust-comparisons/e0d3ec7b787e-v9nik9ea/comparison.json)比前一轮减少 4,431，演练区减少 1,900，最近使用减少 1,332，启动操作减少 983，标签栏减少 116，启动复选框减少 100。其他区域未变。平均 ΔE00 升高 0.01585，仍需核实字重和基线。详情见[逐轮收敛记录](../build/audit/pixel-convergence.md)。

Kense OS 的打开命令复用快速选择器。从挂载的工作目录解析相对路径，空路径选择根目录。首次保存以项目根目录或启动目录为基准，按文档编号校验目标仍处于未命名状态，使用同卷暂存文件和排他发布操作。已命名文件继续使用现有磁盘基线检查。SDL 预编辑在共享窗口初始化时注册，按 UTF-8 边界限制长度。输入法确认前的字节与文档内容分开保存。详见[合约与隔离测试范围](../build/audit/shared-ide/resume-20261230-1114/verification.md)。

欢迎页演练现在分成 Setup 和 Fundamentals 两个分类。分类点击进入详情页，步骤有独立复选框、首个未完成选择、完成进度、返回、下一节和显示全部。旧的 walkthrough 字段保持原含义，新增步骤使用七个独立字段。查找替换支持输入框 Tab 循环、Shift+Tab、Cmd/Ctrl+Down 返回编辑器、中文查询、只读保护、单项和全部替换。教程链接遵循 Kense OS 的工作区链接入口，若浏览器不可用显示错误，并提供复制 URL 的操作。

源码 `20d28739c22b` 根据各字体的升部、降部与每 em 单位换算图集大小。等宽字符和全宽字符使用相应的字宽，测量与点击测试覆盖混排。空工作区通过管理菜单切换主题，打开文件后可直接切换。测试活动在有工作区、发现测试或已选中测试视图时可用。演练星形改由 KUI 矢量路径绘制。渲染器只跳过第一条与清屏完全同色、全屏、不透明、无圆角、无渐变和无边框的填充。慢帧下，输入消费后的补充布局在提交 GPU 前完成，保留关闭和主题过渡路径。窗口关闭在图形库恢复默认光标前释放桌面指针焦点。

[第二次主机比较](../build/audit/shared-ide/resume-20261230-1114/paint/pixel-convergence.md) 显示全图差异减少 1,203，活动栏减少 1,892，标签栏减少 297。搜索、标题、启动操作、最近使用和演练区有不同程度的回退，仍需检查中文纹理采样、字体字重和图标边缘。

本次复验按 [命令与退出码](../build/audit/shared-ide/resume-20261230-1114/commands.tsv) 的顺序进行。每条命令使用 `nice -n 19`，Make 使用 `-j1`，环境设置 `CMAKE_BUILD_PARALLEL_LEVEL=1`。[证明记录](../build/audit/shared-ide/resume-20261230-1114/verification.md) 区分内建证明与 FFI 假设。下方历史签名、窗口、截图结果只适用于各自的构建。原图的右上角控件与当前编辑器要求冲突，完整比较仍包含它们。

首次 `wl_pointer.enter` 曾在按键前触发退出。图形桥由桌面负责指针，KStudio 在 Kense OS 窗口避免创建客户光标。首次绘制直接使用完整不透明度。主题过渡按真实单调时间推进，绘制完成后解除对首选项持久化的等待。工作区服务在首次发出对应请求时创建消费者，重置后清除已等待的工作线程编号。未启动智能体线程。新属性已加入 `scripts/check_proofs.py` 的生产入口校验。[隔离 UI 测试](../build/audit/shared-ide/resume-20261230-1114/pointer-ui-test.log) 检查窗口控件、空闲线程、首帧和主题反向过渡。

Kense OS 在创建窗口前设置 SDL 首次聚焦时传递鼠标点击。点击后关闭提示，指针移出后才能重新触发。主侧栏首次开关和缩放均在真实窗口复验，详见[性能记录](../build/audit/shared-ide/resume-20261230-1114/native.md)。主机构建及 441 个适用台账单元通过。源码 `3aa99a7be8f0` 的[原版全图比较](../build/audit/rust-comparisons/3aa99a7be8f0-k_tmr8me/comparison.json)仍有 61,537 个像素不同，其中演练区 17,859，最近使用区 11,851。完整原图、实际采集和绝对差异图见[分区记录](../build/audit/pixel-convergence.md)。

### 2026-12-29 历史快照
> 当前验收目标为 Kense OS 上的纯代码编辑器模式。最新串行低负载 release-gate 报告 441 个适用台账单元全部 verified，适用 outstanding 为 0。签名 KAP 图形 E2E 使用真实 KStudio ELF，完成签名、物化、Wayland 图形环境注入、窗口标题和首帧检查，证据见 `build/audit/kense-os-signed-kap-graphics-e2e-real-kstudio-continuation-20261229.log`、`build/audit/kense-os-native-graphics-evidence-current.json` 和 `build/audit/kense-os-native-graphics-restored-20261229.log`。 当前 Wayland 窗口复验见 `build/audit/kense-os-kstudio-wayland-window-e2e-restored-20261229.log`，记录 `windows`、`title-0-1=KStudio`、`960x640` 首帧和 `GUEST 0`。
> `build/audit/visual-regression-pure-ide-exact.json` 与当前自基线包含 36 张确定性 RGBA 截图，`pixel_mismatches=0`。两次独立当前 smoke 运行也以 `build/audit/visual-regression-pure-ide-current-determinism.json` 通过。锁定 Rust v0.3.32 的干净欢迎页截图已完成 extension-host 握手。新增 GPU swapchain 边界截图 `build/audit/k-reference-gpu-screenshot-rust-boundary.png`，直接比较报告为 `build/audit/visual-rust-vs-k-gpu-boundary.json`。比较前已将带 Display P3 ICC 的截图转换到 sRGB，结果仍未达到 exact，`max_deltae00=70.04781`、`mean_deltae00=0.89577`，`4.5752%` 像素超过 ΔE00 阈值，`pixel_mismatches=185589`。截图模式的持久化欢迎页问题已由 `src/domain/ide_state.k::capture_welcome_visibility` 修复，焦点合约验证为 103 个函数、173 个 obligations，真实 GPU 截图退出码为 0，证据见 `build/audit/visual-rust-vs-k-gpu-boundary-welcome-visible-contract.json`。剩余 Rust 差异集中在图标几何、顶栏控件分布和文字栅格化，因此 100% Rust 像素对齐仍是开放缺口。完整来源和差异记录见 `build/audit/rust-reference-v0.3.32-provenance.json`。
> 本文件其余按时间排列的旧段落保留历史审计快照。出现旧 outstanding、query-only 或图形阻断描述时，以本段和当前 release-gate 证据为准。

## 当前门禁结果

最新 `k verify main.k --no-cache --solver builtin --stats` 在 K v0.9.3 上检查 4816 个函数和 7761 条义务，编译器证明 6736 条，SMT 证明 1025 条，counterexamples、vacuous、weak_spec、unknown 和 failed 均为 0，另有 256 项 FFI 假设。`k check --locked --offline main.k` 通过，当前源检查为 `build/audit/kcheck-capture-welcome-contract-20261229.log`。新增的 `capture_welcome_visibility` 在 `build/audit/kverify-capture-welcome-contract-20261229.log` 中通过，测试为 `build/audit/krun-capture-welcome-contract-20261229.log`。纯 IDE 模式增量另有独立 check、build 和隔离运行证据。

## 本轮重点

本轮完成 [本地文件历史](#local_file_history) 的开发机验收。当前台账 441 个适用单元全部 verified，适用 outstanding 为 0。最新串行 release-gate、K 检查、重点 focused tests 和 evidence audit 均通过，见 `build/audit/release-gate-kense-os-native-graphics-capture-contract-20261229.log` 与 `build/audit/evidence-audit-current.md`。

上轮新增 [主侧栏恢复](#primary_view_restore)、[命令面板](#palette_actions)、[大纲与图标](#document_outline)、[语言状态](#language_status) 共 15 个工作流。见 [合约范围](#views_actions_contracts) 和 [端到端记录](#views_actions_runs)。该批结束时 P2 至 P6 仍有 75 项未通过。

## 早期修复记录

| 修复前能复现的问题 | 本轮处理 | 复核入口 |
| --- | --- | --- |
| 扩展名、精确文件名和用户路径规则无法共同决定语言，主题和编辑器可能显示不同结果 | 统一语言匹配，保留图标主题自己的精确图片规则，切换项目或撤权时清除旧匹配 | [文件关联](#file_associations) |
| 无扩展名脚本缺少首行语言推断，编辑器和语言服务可能继续使用旧语言 | 统一内置和扩展 `firstLine` 规则，限制输入长度，切换文档或语言时重绑语言服务 | [首行识别](#first_line) |
| 只声明字体的图标主题整体回退，选择器显示占位符 | 解析 WOFF1 和 TrueType 字体、字形颜色和本地化名称，允许字体与 SVG 混用 | [字体主题](#icon_font) |
| 部分有语言关联的源文件仍用通用图标，无固定颜色的图标选中后与文字颜色不一致 | 补齐常见语言匹配，让同一帧里的图标分别使用各自的标签颜色 | [关联和配色](#icon_font) |
| VSCode Icons 中的 Cargo、CSV、WIT、auth 等图案回退 | 加入短文字、非等比描边、符号视口、渐变和滤镜组合，恢复 21 张图案 | [扩展图片复测](#svg_artwork) |
| 切换第三方主题时，复杂图标在界面线程同步解码 | 后台读取规则与图像，先显示 Material，完成后自动刷新 | [线程与缓存](#icon_worker) |
| 图标选择只能点击，无法临时预览 | 支持方向键预览、Esc 取消和 Enter 保存 | [主题选择](#file_icon_theme) |
| 工作区根目录文件在不同位置显示不同图案 | 用完整路径匹配父目录规则 | [路径验证](#icon_worker) |
| 文件和目录共用通用图形，无法切换扩展图标 | 内置原版 Material，支持扩展图片与字体主题，累计恢复 69 张目录和 144 张文件图标 | [文件图标主题](#file_icon_theme) |
| VSIX 偶发误报缺失清单 | 分开读取两个管道并核对真实退出状态 | [安装回归](#vsix_capture) |
| 四窗格缩回两组丢失未保存内容 | 保存隐藏文档的内容和撤销历史 | [分屏与保存](#document_safety) |
| 512 字节后倒序输入、中文补全和片段损坏 | 使用完整行的 UTF-8 字节位置，保留粘贴制表符及混合行尾 | [编辑回归](../tests/editor_roundtrip_test.k) |
| 改变筛选后替换到了范围外的文件 | 每次修改使旧结果失效，写入前复核搜索条件、文档和文件内容 | [批量替换](#workspace_replace) |
| 扩展默认选择第一个按钮或预填值 | 默认取消未作答请求，IDE 模式支持双向选择、输入、文件路径和取消 | [扩展交互](#extension_prompts) |
| 文件被同名对象替换后仍能用旧确认操作 | 在确认和执行时核对文件或父目录身份 | [文件操作](#explorer_tree) |

其余修复覆盖[提交说明](#git_operations)、[工作区任务](#workspace_tasks)、[调试目标和断点](#debug_launch)及[大文件滚动](#incremental_lexer)。下文分别记录运行测试、证明范围与未覆盖场景。当前构建仅供本机试用。

## 本地运行

从自己控制的目录启动。默认配置根为 `./kstudio`，相对于启动进程的工作目录解析。设置、备份、信任记录、扩展和缓存都使用该位置。打开另一个项目不会切换配置根。若从项目根执行 `make run`，默认数据将进入项目根下的 `kstudio/`。请勿将该目录加入版本控制或从不受信任的目录启动应用。原有个人配置没有自动迁移。

仓库内的 `.kstudio/settings.json`、`.kstudio/launch.json`、`.kstudio/tasks.json` 仍是项目文件。测试启动器通过 `KSTUDIO_DATA_DIR` 和 `KSTUDIO_HOME_OVERRIDE` 使用临时目录，并在结束后删除临时数据。

1. 在 macOS 安装项目工具链、CMake、Ninja、Xcode、ripgrep、Git、Node.js 或 Bun。首次构建需拉取锁定的图形依赖所需的原生库。
2. 执行 `make app` 生成 `build/KStudio.app`。使用 `make run` 启动本地版本。默认禁用预览版更新，避免从稳定版通道安装其他构建。
3. 打开项目。状态栏显示“受限模式”。仅在确认项目来源后才通过状态栏或命令面板授予信任。撤销信任会重建项目服务，取消运行中的工作并丢弃排队请求。已经写入的文件和手动终端内的进程不随撤权回滚。
4. 使用 `make test-integrity` 单独核对文档、工作区、Git、调试和后台任务。使用 `make test` 编译全部测试并顺序隔离运行。使用 `make desktop-e2e` 进行真实 Open VSX 查询和两个桌面场景。可见窗口测试要求已获得辅助功能权限的 `agent-desktop`。
5. 使用 `make parity` 检查台账结构。使用 `make release-gate` 单独检查是否允许切换稳定版。当前适用台账已全部验收，该命令应返回零。

当前台账按 Rust v0.3.32 的 598 个 ID 维护。157 个属于排除项，441 个适用项全部 verified，partial、missing 和 blocked 均为 0，适用 outstanding 为 0。这里的 verified 统计台账所列工作流的本机证据，并要求 evidence 文件存在且非空。Rust 行为依据锁定的台账及源码索引。Kense OS 原生图形启动已由签名 KAP E2E 通过，直接 Rust 二进制截图对照已运行并记录为未通过，限制见文首当前权威状态。

## 配置与扩展

### 具名工作台布局

`named_layouts` 以纯 K 结构保存侧栏、面板、密度和尺寸。工作区状态使用原子 JSON 写入 `workspace_state.json`，读取时限制名称、数量和尺寸范围。命令面板中的 **View: Customize Layout** 支持 `save <name>` 创建预设，选择预设会通过同一状态函数应用并在下一次工作区持久化时写回。`tests/named_layouts_test.k`、`tests/named_layout_persistence_test.k` 和 `tests/kstudio_app_test.k` 分别覆盖边界、磁盘往返以及工作台命令调用。

### 扩展配置事件

扩展宿主实现 `getConfiguration` 的默认值、`get`、`has`、`inspect` 和 `update`。更新会触发 `onDidChangeConfiguration`，并以有界 `configuration/change` 队列传入 K 侧。`tests/worker_transport_e2e_test.k` 在真实 Node.js 子进程中核对默认值、全局值、更新结果、事件回调和 K 响应载荷。

[启动目录测试](../tests/profile_path_test.k) 在临时目录取消环境变量覆盖，从 `./kstudio/extensions` 加载真实 JS 扩展。每次先激活一个主动切换当前目录的扩展，再由第二个扩展使用同名键记录全局和项目次数。在三个独立宿主中依次打开 A、B、A，分别得到 `1/1`、`2/1`、`3/2`。两个项目均未创建 `kstudio/`。扩展自有的 `state.json` 仍保持原值。

配置、扩展安装和宿主存储共用启动目录下的配置根。扩展的全局与工作区数据位于 `extensionStorage/<扩展 ID>/` 的不同子目录，工作区由规范化路径区分。单个状态文件通过临时文件替换。多个宿主同时写同一个键仍可能丢失先前的更新。跨设备同步、完整 VS Code Extension Host 和密钥存储 API 尚未验收。

[控制器回归](../tests/trust_controller_test.k) 的 `test_scope_isolation` 检查自动写入窗口状态、修改一项个人偏好、保存工作区字号及往返两个文件夹。个人偏好与应用项目配置后的显示值分别保存。工作区内编辑器设置和可信 Shell 的读取规则见[工作区验收记录](workspace-safety.md)。

## file_icon_theme

左下角齿轮 → **文件图标主题**。命令面板也支持“文件图标主题”、`workbench.action.selectIconTheme` 和 `workbench.iconTheme`。列表按“无”、Material、扩展主题排列。安装了主题的扩展后，还能在设置的“工作台”里点击当前主题打开列表。没有第三方主题时设置按钮仍可直接在 Material 和“无”之间切换。

用 ↑ 或 ↓ 循环选择。中英文界面都用文字提示方向键，避免部分字体缺少箭头字符。停留 200 毫秒才开始预览，连续按键会重新计时。Esc 退出选择器，恢复原主题。Enter 可以在 200 毫秒内直接确认。点击选项也可保存。预览期间不会改变个人或工作区的配置值。当前项目有覆盖值时，修改个人选择后仍由项目设置决定显示结果。[键盘回归](../tests/trust_controller_test.k) 检查 199 与 200 毫秒的边界、撤权、退出设置和含注释配置的逐字节结果。

- 默认值为 `"material-icon-theme"`，“无”保存为 JSON `null`，扩展主题保存 `contributes.iconThemes[].id`。工作区设置优先，切换目录后重新应用。未安装的 ID 自动回落 Material，保留 ID 以便重新启用或安装。超过 256 字节的导入 ID 不参与选择，自动保存时保留原值。
- [扩展注册](../src/infrastructure/ext_declarative.k) 使用现有安装清单。仅加载已启用的扩展。项目内的扩展需要项目信任，用户扩展可在受限项目中显示静态图标。重建清单时同时清空规则和图像缓存。内置 Material 保留名称，其他同名主题优先使用先注册的提供方。
- [图片读取](../src/infrastructure/icon_assets.k) 将 `iconPath` 相对主题定义文件解析，允许 `dist/src/../../icons/` 这类仍位于扩展内的路径。macOS 上以目录描述符打开普通文件，拒绝越界、绝对路径、链接和超限图片。此限制针对文件图标读取，不替代扩展代码的权限检查。
- [图片缓存](../src/infrastructure/installed_icons.k) 按需解码，最多缓存 32 MiB 的 RGBA 数据。支持 `usesCurrentColor` 和常见[内联 SVG 样式](../src/infrastructure/icon_svg.k)。主题不可用时回落 Material。单张图片或字形缺失、透明或解码失败时，仅该项改用内置图标。

本地静态资源由 Rust 版 v0.3.32 随附的 Material Icon Theme 5.41.0 和 K 语言图标生成。见[来源、许可和离线重建方法](../assets/material-icons/SOURCES.md)。资源直接嵌入程序，按需解码成 64 × 64 RGBA 像素，资源管理器使用 16 像素槽。渲染器逐字节检查图片变化，避免仅采样透明边缘时复用旧纹理。运行和日常构建均不依赖外部图标目录或联网下载。

- [关联规则](../tests/file_icons_test.k) 遍历 13411 条记录，检查名称、父目录、复合扩展名、语言、通用回退、明暗主题和文件夹展开状态。`src` 使用 `folder-src`，展开后使用 `folder-src-open`。`package.json` 优先使用 Node.js 图标。通用文件夹保持 Material 的蓝灰色。文件名大小写折叠限 ASCII。
- [资源测试](../tests/material_images_test.k) 逐张解码 1263 个定义，检查图像尺寸、可见像素、目录展开与 K 图标明暗差异。重复读取不会重复分配解码内容。
- [设置回归](../tests/trust_controller_test.k) 核对当前项目覆盖、切换文件夹、关闭图标、未知 ID、JSONC 注释和写入失败。
- [界面回归](../tests/ui_e2e_every_component_test.k) 通过真实布局中的控件检查命令入口与切换，并比较渲染列表中的图像字节。

打包后运行 `python3 -B scripts/agent_desktop_ax_e2e.py --icon-gallery`，可用临时配置和样例项目复现[浅色](../build/audit/material-light.png)及[深色](../build/audit/material-dark.png)截图。此项需要 macOS 辅助功能和录屏权限，只截取该进程的测试窗口。脚本核对窗口和主题状态，图形外观由人工检查。上面的 K 测试另行核对绘制数据。

### 第三方文件图标验证

[安装与撤销测试](../tests/installed_icons_test.k) 在临时目录中检查重复 ID、JSONC、目录逃逸、透明图、前景色、缓存、禁用、重新启用和撤销工作区信任。[界面测试](../tests/ui_e2e_every_component_test.k) 通过布局位置依次点击扩展主题、“无”、Material，检查新图像字节已出现在绘制列表中。

实测使用 [Open VSX 上的 VSCode Icons 13.0.0](https://open-vsx.org/extension/vscode-icons-team/vscode-icons)。下载包 SHA-256 与注册表公布的 `89aa767f87f09dc966efe2e70bed20321d5cb5b2f43fd413598fb6913a9f99c5` 一致。K 测试走实际 VSIX 安装和卸载逻辑，核对 `src`、展开的 `src` 和 `package.json`。另在两种外观下直接检查提供方返回的 7 对展开和收起图标以及 22 个文件名对应的图标，检查发生在 Material 回退之前。独立桌面截图只在临时配置放入清单及静态资源，启动时读回主题 ID。未运行该包的 JavaScript，也未修改日常配置。见[浅色窗口](../build/audit/vscode-icons-light.png)和[深色窗口](../build/audit/vscode-icons-dark.png)。

图标外观取决于扩展的声明。这个版本在浅色默认文件和目录规则中给出了空路径，这些项会显示内置 Material 图案。深色默认文件图标有可用路径，扩展未单独标记的 `.k` 文件会使用该通用图标。内置 Material 在两种外观下都使用专属 K 图案。

```sh
work="$(mktemp -d)"
curl -fSL https://open-vsx.org/api/vscode-icons-team/vscode-icons/13.0.0/file/vscode-icons-team.vscode-icons-13.0.0.vsix -o "$work/icons.vsix"
echo "89aa767f87f09dc966efe2e70bed20321d5cb5b2f43fd413598fb6913a9f99c5  $work/icons.vsix" | shasum -a 256 -c - || exit 1
make app
make test-icon-theme VSIX="$work/icons.vsix"
python3 -B scripts/agent_desktop_ax_e2e.py --icon-gallery --vscode-icons-vsix "$work/icons.vsix"
python3 -B scripts/agent_desktop_ax_e2e.py --icon-gallery --vscode-icons-vsix "$work/icons.vsix" --icon-effects
python3 -B scripts/agent_desktop_ax_e2e.py --icon-gallery --vscode-icons-vsix "$work/icons.vsix" --icon-artwork
```

### 第三方 SVG 兼容性复测

#### svg_artwork

| 图像来源 | 早期解码成功 | 绘制改进前可见 | 绘制改进后可见 | 回退 |
| --- | ---: | ---: | ---: | ---: |
| VSCode Icons 13.0.0 | 1443 / 1664 | 1635 / 1664 | 1656 / 1664 | 8 |
| Rust 版 Material 和 K 原始 SVG | 1248 / 1263 | 1258 / 1263 | 1259 / 1263 | 4 |
| 内置 Material 和 K 预编译 PNG | 1263 / 1263 | 1263 / 1263 | 1263 / 1263 | 0 |

可见指 64 × 64 的 RGBA 数据完整且至少有一个像素的透明度通道大于零。这个数字不能衡量图案与原版的视觉一致性。按文件名对照[上轮回退](../build/audit/before-affine/icons-after.log)和[当前逐个文件结果](../build/audit/art-raw.log)，VSCode Icons 上轮恢复 6 张目录图标和 15 张文件图标，其中 Warp 有两种外观。旧版原始 SVG 新增可见的文件为 `contentlayer.svg`。`idris.svg`、`stryker.svg` 和 `posthtml.svg` 在路径组里包含尚未支持的排版样式，`vedic.svg` 包含嵌套的 SVG 视口。上述 4 项不影响内置图案。用原版资源执行离线 `--check`，重绘后的 PNG、索引、关联和许可均与当前包一致。另以原始主题 JSON 逐项核对 13411 条关联，并解码全部 1263 个内置图案。见[Material 复测](../build/audit/art-material.log)。

[整包检查](../scripts/check_icon_theme.py) 先核对 VSIX 摘要，再进行安装、选用、缓存和卸载操作。将每张有可见像素或回退的图像名称和包内清单一一核对。漏项、重复、多余文件、透明图像、总数不一致或回退集合变化均会失败。[异常报告测试](../build/audit/art-negative.log) 拒绝了 10 种损坏的报告。8 张保留回退的文件为 Affinity、Alchemy、Electron、GIMP、Nushell、Polyglot、VVVVVV 和 XAML。这 8 个文件的脚本或链接标签均为空，仍按既有规则拒绝。SVG 不加载外部字体，程序不执行图片内的脚本。具体文件名仅用于测试。

[安装测试](../tests/installed_icons_test.k) 在深浅外观下检查 auth、schema 和 wit 的收起与展开图像不同，核对 14 个文件名的实际主题 ID 和像素返回，包括 Cargo.toml、data.csv、app.mxml、main.p6、spec.wit、warp.md。补充 MXML 和 Perl 6 的语言映射，覆盖 .mxml、.p6、.pl6、.pm6。[像素测试](../tests/icon_artwork_test.k) 检查真实文件中的白色文字、红色字形和金色、橙色目录图形。可查看[浅色窗口](../build/audit/vscode-artwork-light.png)和[深色窗口](../build/audit/vscode-artwork-dark.png)。

- [静态文字](../src/infrastructure/icon_markup.k) 支持最多 8 个 text 或 tspan 节点，每段最多 16 个可打印 ASCII 字符，最多嵌套一个 tspan。支持从父组继承字号和粗细。[轮廓绘制](../src/infrastructure/icon_labels.k) 使用内置拉丁常规和粗体，字号上限 256 像素，每段生成的路径数据最多 32 KiB。指定其他字体家族时字形与原图可能不同。只跳过允许的非绘制元数据。SVG 的文字绘制与下文描述的扩展字体图标分开处理，通用文字排版仍待实现。
- [描边](../src/infrastructure/icon_stroke.k) 支持非等比缩放、斜切和矩阵变换。将每个像素的 16 个采样点映回图形坐标，线段连接处共用遮罩，沿用圆头和圆角近似。非等比描边在曲线展平后限制每条路径 16384 个点，整张图的候选像素累计最多 262144 个。这个上限不约束前面的曲线展平耗时。
- [混合与渐变](../tests/icon_blend_test.k) 增加颜色减淡、颜色混合、重复与镜像延伸，遍历 65536 组颜色减淡通道组合。[复合滤镜](../src/infrastructure/icon_filters.k) 只接受已识别的四步发光和七步阴影结构。支持可分离的水平和垂直模糊，拒绝要求非分离卷积的变换。见[滤镜回归](../tests/icon_filters_test.k)。
- [样式](../src/infrastructure/icon_css.k) 支持单类选择器，按文档顺序应用，内联声明优先。上限为 32 条规则、每个类名 128 字节、每条声明块 1024 字节。支持命名色和以 `px` 表示的长度。
- [引用](../src/infrastructure/icon_refs.k) 支持本地渐变属性、颜色停靠点继承和简单形状、分组、符号的 `use`。符号支持带 viewBox 的居中适配、居中裁切、独立缩放和视口裁剪。拒绝歧义、循环和外部引用。引用链最多 16 个渐变，展开最多 8 倍且不超过 256 KiB。
- [绘制](../src/infrastructure/icon_effects.k) 复用 KGPUI 几何和颜色插值，支持居中径向渐变、透明度和亮度遮罩、正片叠底、滤色及[高斯模糊](../src/infrastructure/icon_blur.k)。图层缓冲最多 384 KiB，遍历最多 768 次，嵌套最多 24 层。每张图最多执行 24 次模糊，标准差上限 12 像素。滤镜在 64 × 64 画布上按 sRGB 分量近似计算，边缘外部视作透明。
- [像素验证](../tests/icon_effects_test.k) 对比变形的径向渐变、叠加图层、遮罩范围、裁剪、颜色和透明边缘。另有[样式](../tests/icon_css_test.k)、[引用](../tests/icon_refs_test.k)及[模糊](../tests/icon_blur_test.k)专项回归。可在[浅色样例](../build/audit/vscode-effects-light.png)和[深色样例](../build/audit/vscode-effects-dark.png)复核代表性图案。

产品图标、高对比度专用规则和完整 SVG 语义仍待实现。

注册表最多 128 个主题。单个主题文档最多 2 MiB、8192 个定义、32768 条关联、8 MiB 的规则文本。键最多 512 字节，ID 最多 256 字节。外部 PNG 最多 2 MiB、每边 1024 像素。SVG 最多 256 KiB、512 个标签标记，单个内联样式最多 32 条有效声明。第三方主题规则和图像在同一个专用线程按请求顺序读取。

## icon_font

在文件图标主题中选择 **Seti (Visual Studio Code)** 或 **Seti folder**。也可以在个人或工作区设置中指定 `"workbench.iconTheme": "vs-seti"` 或 `"vs-seti-folder"`。两者需要先安装对应扩展。默认主题仍为 Material。验证用字体留在隔离的扩展目录，未加入应用包，未安装到系统。

| 已测试的主题 | 字形定义数 | 不同码点 | 目录来源 | 窗口截图 |
| --- | ---: | ---: | --- | --- |
| [Seti 1.95.3](https://open-vsx.org/extension/vscode/vscode-theme-seti) | 381 | 150 | 未声明目录图案，沿用内置 Material | [浅色](../build/audit/vs-seti-light.png) · [深色](../build/audit/vs-seti-dark.png) |
| [Seti folder 1.3.0](https://open-vsx.org/extension/l-igh-t/vscode-theme-seti-folder) | 383 | 151 | 浅色、深色关闭图案和公用展开图案，共 3 张 SVG | [浅色](../build/audit/vs-seti-folder-light.png) · [深色](../build/audit/vs-seti-folder-dark.png) |

- [扩展注册](../src/infrastructure/installed_icons.k) 按需读取扩展根目录的 `package.nls.json`，每次注册最多一次，大小上限 256 KiB。支持 `%themeLabel%` 这类键。默认语言表不可用、翻译缺失或含控制字符时显示主题 ID。尚未按系统语言合并多份翻译。
- [字体加载](../src/infrastructure/icon_font.k) 沿用图片的目录边界和文件读取检查。每个主题最多 8 种字体，每种按声明顺序尝试前 4 个本地来源。`fontId` 选择对应字体，省略时使用首个声明。首个字体失效时不把其码点转交给后续字体。每个输入和解压结果上限 4 MiB，单个主题保留的字库总计最多 8 MiB。加载和绘制在后台线程完成。选择、禁用、重装和撤权会使旧代次失效。
- [WOFF1](../src/infrastructure/icon_woff.k) 检查目录和表的边界、物理重叠、对齐、校验和、压缩数据长度，拒绝超过 128 张表的文件。只使用 TrueType 轮廓，支持单个 sfnt 和 WOFF1，不支持 WOFF2、CFF、TTC 和可变字体轴。没有执行字体指令。
- [字形绘制](../src/infrastructure/icon_glyph.k) 支持单个 Unicode 字符或 CSS 十六进制转义，排除空值、代理码点和超出 Unicode 范围的值。字号按字体 `size` 或图标 `fontSize` 的百分比设置，默认 150%，范围 25% 至 400%，取整。`fontColor` 支持带或不带透明度的十六进制颜色。未指定时跟随标签前景色。声明了图片路径时优先使用图片，`usesCurrentColor` 不会覆盖字形指定的颜色。
- 提取轮廓后，展平曲线前限制 8192 个点、512 条轮廓和 64 个组件，展平后最多 16384 个点。图案在 64 × 64 的像素缓冲中按墨迹居中，过大的图案按比例缩小。Rust 版允许字形越过 16 像素图标槽，并按设备基线排版。当前版的大小、基线位置及无目录定义时的对齐方式可能不同。

[集成测试](../tests/icon_font_test.k) 使用固定版本 VSIX 走真实安装、发现、选中、查询和卸载流程。在调用 Material 回退之前核对所有字形的像素和颜色。每份主题各用 44 个真实文件名和两种外观，核对 176 次选择结果，覆盖文件名、复合扩展名、语言与默认定义。`app.js` 与 `app.test.js` 使用相同的轮廓和不同的颜色，`TODO.md` 随前景色变化。另测字体缺失、切换、同 ID 重装、符号链接、错误路径、多种字体、半透明、全部 65536 组透明度乘积以及损坏的名称文件。详见[安装回归](../build/audit/assoc-parity.log)及[调试构建](../build/audit/seti-debug.log)。

[文件关联](../src/infrastructure/file_icons.k) 对编辑器没有单独词法分析器的常见文件也给出语言 ID。两份 Seti 主题靠语言关联选择 `.gitignore`、`View.cs`、`Main.SWIFT`、`main.rb`、`index.php`、`data.jsonl` 等图标。文件名和扩展名规则仍可覆盖语言规则。现在还可以用[扩展声明和个人或项目规则](#file_associations)补充内置列表。新增测试也检查无点文件名、开头和结尾的点、多点文件名及规则优先级。

[界面绘制](../src/interfaces/theme.k) 接收各自标签的前景色。资源树选中行、Git 状态装饰、活动标签、非活动标签、面包屑、分屏、搜索和快速打开等各处分别传色。设置固定 `fontColor` 的字形不受影响。[绘制列表测试](../tests/ui_e2e_every_component_test.k) 使用本地 TrueType 字体，让同一字形同时出现在主色、次级色和弱化色的标签旁，核对三处 RGBA 副本，防止缓存染色互相覆盖。

[字体逐字节核对](../build/audit/seti-sfnt.log) 使用两个扩展包及本机已安装的 KStudio 随附 Seti 文件。三次 WOFF1 解包后依次为本机 56592 字节、1.3.0 版 56620 字节和 1.95.3 版 56468 字节，均与[独立解码结果](../build/audit/font-fixture/decode.py)相同。检查三份字体中全部 169、169 和 168 个私用区码点的遮罩，包含文件关联未用到的字形。码点数量与带颜色和外观变体的图标定义数量分开计。

[验收脚本](../scripts/check_font_theme.py) 固定两份 Open VSX 包的 SHA-256，只在临时配置中运行。窗口测试仅放入清单、名称表和静态资源。下面命令用于在已构建的 macOS 桌面上复测。

```sh
work="$(mktemp -d)"
curl -fSL https://open-vsx.org/api/vscode/vscode-theme-seti/1.95.3/file/vscode.vscode-theme-seti-1.95.3.vsix -o "$work/seti.vsix"
curl -fSL https://open-vsx.org/api/l-igh-t/vscode-theme-seti-folder/1.3.0/file/l-igh-t.vscode-theme-seti-folder-1.3.0.vsix -o "$work/folder.vsix"
make app
for pack in "$work/seti.vsix" "$work/folder.vsix"
do
    make test-font-theme VSIX="$pack" || exit 1
    python3 -B scripts/agent_desktop_ax_e2e.py --icon-gallery --seti-vsix "$pack" || exit 1
done
```

## first_line

首行识别只处理内存中的首行内容。路径关联、手动语言和扩展声明优先级保持不变，只有没有明确路径匹配的普通文本才进入首行检测。内置规则覆盖常见解释器、`env -S`、版本号、XML、SVG、cloud-config、shell modeline 和 Raku。扩展可在 `contributes.languages` 中声明 `firstLine`，规则在加载时编译为有界状态机。

检测先移除 UTF-8 BOM，再按 Unicode 标量遍历，最多读取 1000 个标量和 4000 个字节。非法 UTF-8、嵌入 NUL、换行和超出边界的输入会安全退出。扩展规则限制为 128 条，每条模式最多 512 字节，禁止反向引用、前瞻、后瞻、Unicode 属性和无界重复。结果缓存最多保留 8 个首行，扩展重载和信任状态变化会清除缓存。

语言服务绑定包含文件路径、词法编号、语言 ID 和打开请求序号。首行变化、扩展启停、工作区信任变化和手动切换都会使旧绑定失效。发送 `didChange`、`didSave` 或诊断前会核对当前绑定，旧序号和其他语言的诊断会丢弃。复用语言服务池中的会话时仍会重新发送 `didOpen`，避免文档状态残留。

[首行单元测试](../tests/first_line_test.k)、[内置规则测试](../tests/first_line_builtin_test.k)、[扩展规则测试](../tests/first_line_rules_test.k)、[控制器回归](../tests/trust_controller_test.k)和[实时语言服务测试](../tests/worker_transport_e2e_test.k)覆盖 BOM、Unicode 上限、缓存淘汰、路径优先级、手动恢复自动、分屏和隐藏快照。原生桌面脚本 `scripts/agent_desktop_ax_e2e.py --first-line` 已在四个真实窗口中核对 Python、JavaScript、自定义扩展语言和 `.txt` 保持纯文本，并保存截图到 `build/audit/first-line-*.png`。

当前限制保留在完整 TextMate 语法、跨平台窗口回归和未安装语言服务的语法补全。首行识别本身不执行命令，也不把未知语言强行绑定到语言服务器。

## file_associations

下面的项目设置让 `templates` 目录中的 `.inc` 文件使用 HTML，其他 `.inc` 文件使用 C++。`*.draft` 的 `null` 只屏蔽下层的同名键，其他模式、扩展声明和内置判断仍可生效。可以把这段内容放入项目的 `.kstudio/settings.json`。

```json
{
  "files.associations": {
    "*.inc": "cpp",
    "**/templates/*.inc": "html",
    "*.draft": null
  }
}
```

### 匹配顺序

1. [配置读取](../src/infrastructure/storage.k)先合并项目下 `.kstudio`、`.rscode`、`.vsrustium`、`.vscode` 四个目录中的 `settings.json`，然后读启动目录下的 `./kstudio/desktop.json`。项目支持 JSONC，个人设置使用版本 1 的 JSON。同键按这个顺序取首个有效值。保存其他个人偏好时保留个人关联对象的原文，项目覆盖值不会写入个人配置。
2. [语言匹配](../src/infrastructure/file_languages.k)从配置中选最长的匹配模式，等长时取合并顺序中较早的一项。模式含目录分隔符时匹配完整路径，否则只匹配基本文件名。支持两种斜杠、ASCII 大小写折叠、`*`、`**`、`?`、字符范围、否定字符集和非嵌套花括号选项。`?` 按 Unicode 码点计数。[通配符匹配](../src/infrastructure/language_glob.k)用单行动态规划，常见的字面量和后缀走直接比较。
3. 若配置没有命中，则检查已启用扩展的 `contributes.languages`。精确文件名优先，其次是最长 `filenamePatterns`，最后是最长扩展名。同类等长时取后注册者。项目扩展需要信任，受限模式仍可读项目的静态设置。最后使用内置识别。
4. [编辑器](../src/application/app_controller.k)用匹配结果选择可用的词法分析器。没有对应语法时仍显示语言名称或 ID，并把完整 ID 交给 `editorLangId` 和 JS 扩展宿主。手动选择语言仅影响当前文档。[主题](../src/infrastructure/file_icons.k)使用路径识别结果查 `languageIds`，保留更具体的文件名和后缀图片。

在 IDE 中保存设置、重新加载扩展、禁用扩展、切换信任或打开其他项目会刷新相应规则。缓存包含 128 条完整路径及其匹配或未命中结果。外部工具改写未打开的配置文件时需重新加载扩展或重开项目。

### 边界与用例

合并最多记录 512 个不同设置键，包含 `null`。扩展最多提供 4096 条匹配规则。每个模式最多 512 字节、语言 ID 256 字节、路径 4096 字节，超限值不会截短后继续匹配。最多记录 1024 条语言元数据，自定义词法编号为 101 至 199。该编号不保证具备完整语法。完整 TextMate 作用域、外部配置的全局监听和跨平台行为仍待验收。

| 入口 | 复核内容 |
| --- | --- |
| [配置](../tests/association_settings_test.k) | 五层合并、同键屏蔽、原文保留、上限、损坏及符号链接 |
| [匹配](../tests/language_glob_test.k)和[图标](../tests/file_languages_test.k) | UTF-8、多段后缀、目录与路径、优先级、未知语言、同名文件和缓存轮换 |
| [控制器](../build/audit/assoc-runtime.log) | 个人与项目信任、撤销、禁用、手选、设置保存和切换工作区 |
| [真实 JS 进程](../build/audit/assoc-transport.log) | 256 字节 ID 完整到达，超过上限的请求被拒绝，另测大文档及重启 |
| [桌面复现脚本](../scripts/check_association_gallery.py) | 运行 `python3 -B scripts/agent_desktop_ax_e2e.py --icon-gallery --associations`，需要 Pillow。样例用不同颜色标识规则来源，同时在资源树、标签、面包屑和状态栏取样 |

### 真实窗口

[取样记录](../build/audit/assoc-modes.log)中，两个独立临时项目分别以受限状态和已保存的信任状态打开。每个窗口核对 12 个文件、活动标签、面包屑以及左下角模式按钮。四个窗口共 60 次检查通过。这个测试只为自己创建的临时项目写入授权记录。示例扩展只含静态资源，不加载用户项目中的代码。

| 临时项目 | 浅色窗口 | 深色窗口 | 仅项目扩展声明的 `restricted.local` |
| --- | --- | --- | --- |
| 受限 | [蓝底](../build/audit/associations-light.png) | [蓝底](../build/audit/associations-dark.png) | 默认灰色图标 |
| 已信任 | [绿底](../build/audit/associations-trusted-light.png) | [绿底](../build/audit/associations-trusted-dark.png) | 项目扩展的紫色图标 |

样例用纯色图标标识选中的规则。`main.k` 在资源树、标签页和面包屑都按项目路径匹配，浅色使用蓝色，深色使用黄色。禁用的用户扩展在两种状态下均无效。图案与实际配色另见[Seti](#icon_font)及[Material 和 VSCode Icons](#file_icon_theme)。

## icon_worker

[工作线程](../src/infrastructure/icon_worker.k) 负责读取主题 JSONC、构造独立的规则表、解析归一化路径和解码 SVG 或 PNG。[界面端](../src/infrastructure/installed_icons.k) 在首次选择可用的扩展主题时创建线程。只发送当前帧请求的图案。队列最多容纳 32 个请求、4 个回复，界面每帧最多读取 16 个回复。尚有任务时请求下一帧，空闲时不再请求。归一化路径相同的定义只提交一次任务，失败结果也会缓存。已缓存的图像仍按本帧前景色着色。

每次切换或重新发现扩展时，界面清空旧规则和缓存并更新代次。工作线程读取前和返回前检查代次，界面接收时再次检查。已经开始的系统文件读取可以完成，旧结果不能写回。请求队列满时由下一帧重试，退出时先关闭两个通道，再等待线程结束并释放句柄。系统文件读取本身没有强制超时。

- [线程测试](../tests/icon_worker_test.k) 对 75 张临时图像执行分批请求，将路径别名、旧规则、同 ID 重装、两个队列都满时的连续 80 次选择、关闭和重新启动纳入断言。常规构建连续 10 轮通过，调试构建另过 1 轮。见 `build/audit/async-worker-stress.log`。
- [路径选择](../src/interfaces/icon_path.k) 优先使用完整路径，缺失时再使用相对路径或名称。直接打开 `.config` 目录时，`graphqlrc.json` 应匹配 GraphQL 图案。见[路径测试](../tests/icon_path_test.k)及[真实界面绘制测试](../tests/ui_e2e_every_component_test.k)。后者还覆盖主题预览、键盘确认、点击选择和无输入补帧。
- macOS 普通窗口使用独立临时配置，未开启自动化端口，未注入键盘或鼠标操作。将资源树、标签和面包屑区域与同一构建的自动化窗口逐像素比较，两处差异均为零。见[自动刷新截图](../build/audit/seti-idle.png)和[比对日志](../build/audit/assoc-desktop.log)。
- [按键预览截图](../build/audit/icon-preview.png) 来自独立临时配置下的真实 KUI 布局和无窗口 GPU 绘制。模拟一次 ↓ 后，已保存的 Material 仍带有勾，VSCode Icons 行高亮，左侧 21 张扩展图标完成加载。[绘制程序](../build/audit/preview_ui.k) 使用内置求解器禁用缓存验证 5630 条义务，其中编译器证明 5079 条，SMT 证明 551 条，另有 209 个 FFI 假设。见[运行记录](../build/audit/icons-preview.log)。

### 复杂图标首次加载

改造前，[本机计时程序](../build/audit/theme_cost.k) 在临时配置安装同一个 VSIX。每轮清空图标主题，再选中 VSCode Icons，读取 4 个目录和 8 个文件的图像并核对 RGBA 长度。每组跑 5 轮，表中列出中位数。缓存命中耗时为每轮连续读取 100 遍的单遍均值再取中位数。

| 日志 | 选中主题并加载规则 | 首次读取 12 张图像 | 缓存命中后读取 12 张 |
| --- | ---: | ---: | ---: |
| `build/audit/svg-cost.log` | 5.18 ms | 29.53 ms | 12.43 µs |
| `build/audit/svg-cost-repeat.log` | 6.88 ms | 40.12 ms | 11.90 µs |

测试时机器有其他编译或测试任务。计时不含 VSIX 安装、窗口绘制和屏幕刷新，也未清空操作系统的文件缓存。上表反映改造前界面线程上的同步耗时。

上轮用改造前保留的可执行文件和[安装测试](../tests/installed_icons_test.k) 顺序重测。两者使用同一 VSIX 和相同 12 个图案，清空应用图标缓存，每版各 5 轮。每列独立取中位数。界面线程累计耗时先按轮汇总，再取中位数。

| 版本与日志 | 界面线程累计耗时 | 12 张图全部就绪 | 缓存命中后读取 12 张 |
| --- | ---: | ---: | ---: |
| [同步](../build/audit/icons-before.log) | 31.73 ms | 31.73 ms | 10.13 µs |
| [后台](../build/audit/icons-after.log) | 0.220 ms | 64.01 ms | 13.97 µs |

后台版统计选择、提交 12 个请求和收取结果的界面线程耗时。每 8 ms 检查一次结果，单次收取最多用时 0.378 ms。就绪时间包含等待和调度，不含选择器 200 ms 的预览延时、实际绘制或屏幕刷新。图案就绪前显示 Material。改造减少了界面阻塞，但这次测量中，等到全部图案就绪的时间增加，热缓存读取也略慢。[并发编译期间的另一组记录](../build/audit/async-pinned.log) 中，界面线程耗时中位数为 0.276 ms，全部就绪中位数为 159.98 ms。

[SVG 改进后的同样本复测](../build/audit/art-pinned.log) 仍使用原来 12 张图，新增图案的功能检查在计时前完成。5 轮界面线程累计耗时中位数为 0.276 ms，单次收取最久 0.499 ms，全部就绪中位数为 78.97 ms，热缓存中位数为 12.93 µs。同期有多项并行编译，数据仅代表本次机器负载。

## vsix_capture

**复现**　对同一个 VSCode Icons 13.0.0 压缩包追加调试构建的安装测试，首次出现“缺少 `extension/package.json`”，随后一次成功。`unzip -Z1` 的完整输出为 67433 字节，清单在第 1683 行。先前的安装器调用 `check_alive` 回收子进程后才尝试读取剩余数据。该函数会同时将 `alive` 标为假，后续读取直接返回。当最后一段输出在两次调用之间就绪，文件列表可能缺尾。此前也未核对工具的退出状态。失败记录见 `build/audit/artwork-debug-vsix.log`。

**修复**　[安装器](../src/infrastructure/open_vsx.k) 分开读取标准输出与错误流，等到标准输出结束，再由[进程模块](../src/infrastructure/stdio_proc.k) 取得实际退出状态。只有正常退出才提交完整列表。工具报错、超时或清单超过 16 MiB 时，安装失败并丢弃部分输出。日常 LSP 和 DAP 的长连接读取方式未变。

**验证**　[回归测试](../tests/installed_icons_test.k) 在两个管道各写入 128 KiB，并把清单放在标准输出的最后一行。另测提前关闭输出再以 23 退出、挂起超时和容量边界。实际 VSIX 在常规和 `--debug` 各连续 5 次通过安装、选择、读取和卸载。每次安装前另遍历 6 次 ZIP 清单。见 `build/audit/svg-pinned.log`、`build/audit/svg-vsix-debug.log`。清单容量和进程退出判定有 6 条新增生产后置条件。管道调度和操作系统的返回值另由实际运行检验。

## extension_prompts

[真实扩展宿主测试](../tests/worker_transport_e2e_test.k) 覆盖消息、按钮、快速选择、输入框、文件对话框和工作线程通知。默认模式保持 fail-closed，未提供输入时所有请求都收到取消通知。[UI 交互测试](../tests/worker_interaction_ui_e2e_test.k) 以 `KSTUDIO_EXTENSION_INTERACTION=ui` 启动真实 Node.js 宿主，验证 QuickPick 请求通过独立通道送达 KUI，K 侧响应在扩展命令等待期间直接写回宿主，并返回选中的值。

IDE 模态层支持 QuickPick 单选、InputBox 文本编辑、Open/SaveDialog 路径输入、按钮和 Escape 取消。GUI 启动默认开启交互界面，设置 `KSTUDIO_EXTENSION_INTERACTION=cancel` 可强制 fail-closed。自动化和无窗口入口不改变默认取消行为。多选 QuickPick、系统原生文件选择器和完整 VS Code 扩展 API 仍在后续台账范围内。

## layout_slice

P3 编辑器布局切片通过 `editor_grid` 和 `ide_view` 的真实路径覆盖单栏、左右分栏、上下分栏和 2x2 网格。`tests/ui_e2e_every_component_test.k#test_grid` 逐窗格验证滚动、点击定位、行号跳转、语言和换行设置、撤销、保存、标签拖动重排以及从四窗格回缩到单栏。`tests/named_layout_persistence_test.k#main` 和应用布局套件继续验证布局状态的有界持久化。

UI Every-Component E2E 的 2x2 网格与回缩路径通过，日志为 `build/audit/diagnostics-panel-run.log`。该切片用于 P3 `platform/layout` 和 `workbench/services/layout`。独立原生窗口、跨窗口拖放和任意深度嵌套分屏仍保留在 gap 字段。

## clipboard_slice

P2 剪贴板切片通过 `platform_adapter::clipboard_set` 和 `clipboard_get` 统一编辑器、终端和资源管理器的文本交换。`tests/platform_adapter_test.k#test_clipboard_roundtrip` 使用真实平台桥，覆盖中文、表情、空文本和读取后清空。`tests/kstudio_app_test.k#test_text_buffer_editing_and_undo_redo`、`tests/editor_roundtrip_test.k#test_editor_contrib_features` 继续覆盖整行复制、选区复制、多行粘贴、Makefile 制表符和撤销历史。

剪贴板路径在 SDL 符号可用时使用原生实现，符号不可用时保留有界内存回退，空值读取 fail-closed。该切片用于 P2 `editor/contrib/clipboard`、`platform/clipboard` 和 `workbench/services/clipboard`。富文本格式、多光标系统分发和跨会话剪贴板历史仍保留在台账 gap 字段。

## context_menu_slice

P3 上下文菜单切片使用 `src/interfaces/context_menu.k` 和控制器菜单状态，覆盖标题栏、资源管理器、源代码管理、终端配置和设置齿轮等真实菜单类型。`tests/kstudio_app_test.k#test_phase6_rust_shell_and_context_menus` 核对多种菜单内容、关闭和设置项上下文，`test_wave2_quickpick_keyboard_and_context_menus` 通过确认事件验证键盘 Enter 执行菜单动作，`tests/file_identity_test.k#test_rename_context_menu_identity` 验证菜单选择在资源被替换或重排后 fail-closed。

该切片用于 P3 `editor/contrib/contextmenu`、`platform/contextview` 和 `workbench/services/contextmenu`。多级子菜单的全部 Rust 条件矩阵和辅助功能焦点顺序仍保留在 gap 字段，现有测试覆盖核心入口、上下文选择和键盘执行。

## context_key_slice

本轮把纯 K 的 `when` 表达式引擎扩展到正则匹配、集合包含、`not in`、外围括号和布尔值等值。`app_controller::eval_when_context` 继续负责把 IDE 状态映射成工作台上下文，因此菜单和命令启用条件仍从同一入口读取。`tests/context_key_test.k` 覆盖 TypeScript 语言、扩展名、焦点布尔值、正则命中与未命中、集合包含、反向包含和括号组合。`tests/context_key_controller_test.k` 进一步通过 `app_controller::eval_when_context` 验证活动编辑器、终端焦点、语言映射、扩展名、括号组合和动态状态切换。

`k verify tests/context_key_test.k --only context_key:: --solver builtin --stats --no-cache` 已通过 12 个函数和 23 条义务，编译器证明 19 条，SMT 证明 4 条，counterexamples、unknown、weak_spec 和 failed 均为 0。`tests/context_key_controller_test.k` 通过真实 `AppState` 映射测试，并为 `eval_when_context` 的状态映射提供 3 条编译器证明。正则库和列表扫描的部分切片边界由运行时保护，异常表达式会返回安全的未命中结果。动态上下文刷新和全部 Rust `when` 条目仍按 P3 台账继续复核。

## path_safety_slice

`src/infrastructure/local_fs.k` 对工作区路径保留 512 字节上限，`entry_path_fits`、`creation_path_fits` 和 `relocated_path_fits` 使用原生后置条件证明不会接受截断路径。`selected_parent` 和实际资源管理器操作在嵌套目录、脏标签、同名替换、消失父目录和超长子路径场景下保持 fail-closed。`tests/explorer_safety_test.k` 覆盖创建、重命名、复制、移动、删除和路径边界，`tests/file_identity_test.k` 覆盖 Trash、陈旧菜单、同内容替换、权限保留和断点路径跟随。

专项 `local_fs` verify 检查 39 个函数和 157 条义务，编译器证明 137 条，SMT 证明 20 条，counterexamples、unknown、vacuous、weak_spec 和 failed 均为 0。隔离运行日志分别为 `path-safety-run.log` 和 `uri-identity-run.log`。文件操作撤销、跨卷操作、完整 URI 等价性和监听器仍记录在台账 gap 字段中。

## anchor_select_slice

`text_buffer::anchor_select_to` 负责鼠标拖选和 Shift 导航的绝对端点移动。首次扩展记录当前光标作为锚点，反向拖选只改变端点，清除选择后重新建立锚点。端点会裁剪到行范围并回退到合法 UTF-8 字节边界。`app_controller::set_editor_cursor_from_click` 的扩展选择分支已调用该 primitive，普通点击仍清除选择和额外光标。

`tests/editor_anchor_select_test.k` 覆盖跨行复制、反向拖选、清除后新锚点和中文多字节端点。专项证明包含 60 条义务，19 条编译器证明和 41 条 SMT 证明，counterexamples、unknown 和 failed 均为 0。三平台的真实窗口拖选与撤销链路仍需要 P2 台账验收。

## keybindings_export_slice

快捷键导出复用现有 `keybindings.json` 结构，保持命令 ID、绑定顺序和原子写入语义。命令面板增加 `Preferences: Export Keyboard Shortcuts`，早期版本使用平台保存对话框，纯 K 层提供可测试的 JSON 编码和路径写入入口。`tests/keybindings_export_test.k` 覆盖顺序、命令 ID、空路径拒绝和文件往返。

专项 native verify 通过 46 个函数和 11 条义务，编译器证明 4 条，SMT 证明 7 条，counterexamples、unknown、vacuous、weak_spec 和 failed 均为 0。后续[纯 K 保存对话框及重启验收](#shortcut_export)取代此前的平台面板验证计划。

## bracket_matching_slice

`text_buffer::find_matching_bracket` 现在在有限扫描窗口内携带单引号、双引号、反引号和块注释状态，同时跳过行注释，并以栈保持括号混合嵌套。光标落在括号后方时仍会解析左侧端点。`tests/editor_bracket_matching_test.k` 覆盖字符串、模板文本、行注释、块注释、混合括号和闭括号反向查找。专项证明包含 113 个函数和 67 条义务，26 条编译器证明，41 条 SMT 证明，counterexamples、unknown、vacuous、weak_spec 和 failed 均为 0。多语言专用语法规则和三平台真实窗口验收继续保留在 P2 台账。

## workspace_roots_integration_slice

多根工作区模型已接入 `AppState` 和 `workspace_state.json`。启动恢复、状态持久化、根目录信任变更和新增根目录都会保留路径、标签与信任状态，同时兼容旧版单根状态文件。当前文件服务、LSP 和扩展宿主仍以活动根目录作为主工作根，完整多根扇出继续保留在 P1。

`tests/workspace_roots_integration_test.k` 覆盖两根工作区、重复拒绝、最长根选择、每根信任状态和持久化往返。专项证明覆盖 8 个 `workspace_roots` 函数、`add_workspace_root` 和 workspace state 保存入口，分别通过 10、1 和 12 条义务，均无 counterexamples、unknown 或 failed。

## workspace_roots_slice

`workspace_roots` 增加了纯 K 的多根路径模型。根目录数量上限为 16，路径上限为 512 字节，拒绝空路径、重复路径和相似前缀误匹配。活动根目录使用最长合法父路径，根内相对路径保持边界安全。`tests/workspace_roots_test.k` 覆盖空路径、超长路径、重复根、最长根选择、相对路径和同名前缀。

工作区根模型已接入 AppState、workspace_state 和信任记录。Workspace worker 请求和响应现在携带 `root_id` 与 `root_epoch`，控制器在应用 Git、搜索、Quick Open 和 watcher 结果前拒绝旧根 epoch，兼容未提供身份的旧测试调用。当前文件服务、LSP、Git、任务和扩展仍主要使用活动根目录，完整多根扇出和每根服务状态仍待后续单元完成。专项证明新增 `next_root_epoch` 的 3 条义务，工作区 worker 集成测试覆盖身份回传和过期响应边界。

## configuration_registry_slice

新增纯 K 配置注册表，统一保存键名、类型、默认值、整数范围和有界字符串值。`AppState` 在 IDE 启动时注册 `editor.fontSize`、`editor.tabSize`、`editor.minimap.enabled`、`editor.wordWrap`、`editor.formatOnSave`、`files.autoSave` 和 `files.autoSaveDelay`，设置页已提供自动保存开关，编辑器偏好应用及保存前同步当前值。未知键、重复键、类型错误、越界整数和超长字符串都会被拒绝，旧的 JSONC 设置合并逻辑继续负责磁盘格式兼容。

`tests/configuration_registry_test.k` 覆盖默认值、整数和字符串更新、范围校验、重复注册和类型校验。专项 native verify 通过 11 个函数和 25 条义务，24 条编译器证明、1 条 SMT 证明，counterexamples、unknown、vacuous、weak_spec 和 failed 均为 0。`configuration-focused-run.log`、`settings-import-focused-run.log` 和既有工作区设置回归共同提供 P1 核心行为证据。完整配置目录、热重载和扩展策略层仍保留在台账 gap 字段。

## document_safety

## sticky_scroll_slice

P2 stickyScroll 已有独立纯 K UI 验收。`tests/sticky_scroll_test.k#main` 手工提供三层嵌套符号和长文档，滚动到函数体内部后核对三个吸顶行的真实绘制边界，再点击中间吸顶行，确认编辑器光标跳到对应符号并滚动到合法位置。`ide_state::clamp_sticky_depth` 将显示层数限制在三层，专项 verify 通过 1 条 SMT obligation，counterexamples、unknown 和 failed 均为 0。

该切片覆盖符号来源、折叠范围内的吸顶显示和跳转动作。更复杂的语义提供器、跨文件符号来源和辅助功能焦点顺序仍保留在台账 gap 字段。

## format_service_slice

P6 格式化切片使用 `app_controller::save_active_file`、`lsp_client` 和 worker 的真实 K 服务。`tests/format_save_e2e_test.k#main` 启动 `k lsp --stdio`，验证格式化保存会发送未保存版本，格式化结果在返回后写入磁盘，外部重载和本地继续输入会使旧回复失效，脏文档和磁盘内容都保持安全。`tests/lsp_dap_e2e_test.k#test_live_k_lsp` 与 `tests/worker_transport_e2e_test.k#test_extension` 继续覆盖 K LSP 和扩展格式化传输。

专项运行结果为格式化保存 4 个 PASS，LSP+DAP+扩展真实 E2E 50 passed、0 failed。该切片用于 P6 `editor/contrib/format` 和 `workbench/contrib/format`。跨语言格式化器选择、Kense OS 原生取消信号和完整格式化撤销链仍保留在 gap 字段。

## diagnostics_panel_slice

P6 问题面板切片已接入纯 K 的诊断模型和底部面板。`src/interfaces/ide_panel.k` 提供问题表格、按文件分组树、错误与警告开关、筛选入口和行点击定位，`app_controller::open_file_by_rel_path` 负责把诊断行带回编辑器。`tests/kstudio_app_test.k#test_wave5_problems_tree_output_filter_and_ext_tab` 覆盖文件分组和问题消息渲染，`tests/ui_e2e_every_component_test.k` 新增真实 Problems 行点击并确认编辑器打开 `main.k` 且光标落在诊断行。

UI Every-Component E2E 运行结果为 305 passed、0 failed，日志为 `build/audit/diagnostics-panel-run.log`。应用测试既有全套回归继续保留 `build/audit/kstudio-app-ide-only-run.log`。问题面板的错误与警告过滤、分组折叠和定位路径均走真实 `ide_panel` 渲染，不使用空测试替代。

该切片用于 P6 `platform/diagnostics`、`platform/markers` 和 `workbench/contrib/markers`。跨文件批量跳转、诊断版本取消和长期高频刷新仍保留在台账 gap 字段。

## lsp_service_slice

P6 语言服务切片使用真实 `k lsp --stdio`，覆盖 UTF-8 与 UTF-16 双向列映射、文档符号、悬停类型信息、定义跳转和 `publishDiagnostics`。`tests/lsp_dap_e2e_test.k#test_live_k_lsp` 在临时 K 工作区启动真实服务，发送 `didOpen`、`documentSymbol`、`hover`、`definition` 和 `didChange`，并核对符号数量、悬停正文、定义行和未知标识符诊断行。`tests/worker_transport_e2e_test.k#test_language` 继续覆盖符号快照通过 worker 返回控制器的路径。

专项 native verify 使用 K v0.9.3。`lsp_protocol` 入口通过 12 个函数、27 条义务，其中 5 条编译器证明、22 条 SMT 证明。`lsp_client` 入口通过 52 个函数、56 条义务，全部由编译器证明。两次 verify 的 counterexamples、vacuous、weak_spec、unknown 和 failed 均为 0。真实运行日志为 `build/audit/lsp-service-run.log`，证明日志为 `build/audit/lsp-protocol-verify.log` 和 `build/audit/lsp-client-verify.log`。

该切片用于 P6 `editor/contrib/documentSymbols`、`editor/contrib/gotoSymbol`、`editor/contrib/hover` 和 `platform/hover`。符号排序、跨文件预览、界面消费、取消旧请求和撤销链仍保留在对应台账 gap 字段，未由本切片宣称覆盖。

## document_lifecycle_slice

P1 文档生命周期切片已在纯 K 控制器路径完成回归。`tests/document_safety_test.k` 覆盖保存冲突、关闭集合、只读目标、热退出恢复、自动保存到期边界、混合行尾、分栏文档和失效异步回复。`tests/format_save_e2e_test.k` 使用真实 K LSP 验证格式化保存、外部重载和旧回复拒绝。`tests/integrity_test.k` 覆盖未命名标签独立历史、失败保存保留脏缓冲区、超大文档保存、外部写入冲突和第四编辑组保存目标。`tests/hot_exit_notice_test.k` 验证恢复摘要在闪屏结束后只显示一次，`tests/workspace_safety_test.k` 验证 40 个热退出缓冲区、空内容和超过 8 MiB 文档。

专项命令 `k verify tests/document_safety_test.k --only document_store:: --no-cache --solver builtin --stats` 通过 19 个函数和 56 条义务，其中 9 条编译器证明、47 条 SMT 证明，counterexamples、vacuous、weak_spec、unknown 和 failed 均为 0。运行证据为 `build/audit/document-lifecycle-run.log`、`document-lifecycle-format-run.log`、`document-lifecycle-integrity-run.log`、`document-lifecycle-hot_exit_notice-run.log` 和 `document-lifecycle-workspace_safety-run.log`。

该切片用于 P1 `platform/backup`、`workbench/services/textfile`、`workbench/services/untitled` 和 `workbench/services/workingCopy`。编码转码、跨窗口同步和 Kense OS 原生异常终止窗口提示仍保留在对应 gap 字段，未由本切片宣称覆盖。


## working_copy_autosave_guard

`document_store::can_auto_save` 为 working copy 自动保存提供统一的无覆盖谓词。只有脏的命名文档、完整内容、可写目标、已知磁盘基线且磁盘内容未变化时才允许进入自动保存路径，未命名文档、只读文档、加载不完整或外部修改都会被拒绝。当前切片先固定安全契约，自动保存调度和多窗口同步仍按 P1 继续接入。

`tests/document_safety_test.k#test_auto_save_guard` 覆盖允许路径和五类拒绝路径。专项 native verify 使用 `document_store::` 入口，18 个函数、52 条义务中 8 条由编译器证明、44 条由 SMT 证明，counterexamples、unknown、vacuous、weak_spec 和 failed 均为 0。

自动保存调度现已接入 `poll_workers`。`files.autoSave` 和 `files.autoSaveDelay` 同时支持个人 `desktop.json` 及工作区 JSONC，延迟范围为 100 至 10000 毫秒，默认关闭且默认延迟 1000 毫秒。编辑产生脏状态时只设置一次到期时间，到期后再次检查命名文件、完整内容、写权限、磁盘基线和外部修改，失败时保留脏状态并停止重复尝试。自动保存复用 `save_document` 的原子写入和 LSP `didSave` 通知，不弹出手动保存提示。`document_store::auto_save_due` 的 3 条义务已通过原生证明，`tests/document_safety_test.k` 覆盖到期边界和关闭条件，`tests/kstudio_app_test.k` 覆盖配置持久化往返。跨窗口配置同步和 `onFocusChange`、`onWindowChange` 两种 Rust 模式仍待后续配置策略切片。

[八项原始回归](../tests/integrity_test.k) 覆盖单行 256 次正则替换保尾、双未命名文档独立撤销、另存失败阻止关闭、300001 行保存、未知设置保留、仅打开文件搜索、同长度外改冲突和第四组保存目标。用修复前的快照运行这组测试，八项均失败。修复后逐项检查输出文本和磁盘内容，八项均通过。

[文档安全测试](../tests/document_safety_test.k) 核对关闭集合、保留固定页、取消切换文件夹、磁盘只读、目录内脏文件、热退出摘要、失效异步回复和 UTF-16 编辑范围。多条合法编辑只占一个撤销步骤。未提供可验证文档版本的跨文件语言服务编辑和扩展主动编辑会被拒绝。当前持久化的是恢复文本和原磁盘基线，撤销栈只在运行期间保留。

[分屏交互测试](../tests/ui_e2e_every_component_test.k) 使用实际渲染布局中的点击、滚动和拖动，核对四组文档定位、重排、独立保存与折叠。超过 100 万行的文件按只读预览处理。[编辑往返测试](../tests/editor_roundtrip_test.k) 分别从四组切到左右或上下分屏，再取回原第三、第四组文档，检查未保存内容和撤销。长行编辑、移动和保存重读覆盖 512 字节分界、中文及括号配对。单行超过 100000 字节时主编辑器显示纯文本。小地图、宽字符列映射和超长行性能仍需单独复核。

同组测试向生产接收器注入中文多行补全，使用 JSON 片段展开中文、制表符与表情，检查保存并单步撤销。粘贴 Makefile 保留原制表符。混合 LF 和 CRLF 原样保存，编辑、切换标签、显式转换与撤销重做分别验证。

[格式化保存测试](../tests/format_save_e2e_test.k) 通过控制器和真实 K LSP 发送尚未保存的内容。第一条回复经过事件分发后写入格式化文本。另两组分别验证外部重载与本地继续输入。发出包含 `print(42)` 的请求后，外部写入并重载 `print(99)`，旧回调到达时编辑器与磁盘都保留 99。若在原请求之后继续键入，则新文本和未保存标记保留，旧回调不能再次保存。测试控制回调顺序，未假设文件监视器总能先于服务回复。

[冲突处理](../tests/document_safety_test.k) 在实际文档中分别接受当前、传入或两者，支持带共同祖先段的 diff3 标记。用 660 字节中文前缀、CRLF、带和不带末尾换行的文档验证，冲突外的长行和已有撤销记录保留。一次撤销可恢复完整冲突，再重做后保存。四窗格中的行号、语言和换行选择跟随焦点。换行修改也纳入该文档的撤销和重做。编码菜单尚未实现实际转码。

## incremental_lexer

[增量高亮测试](../tests/editor_roundtrip_test.k) 加载 50001 行文件。第 4000 行在 520 个空格后开启多行注释，结束标记位于初始扫描范围外。向下滚动后，逐行比较缓存的词法状态与括号深度和从文件首行重算的结果。另测同一帧内相距很远的两次编辑、插入多行、撤销、重做、语言切换及重新加载短文件。

主编辑器按文档 ID 和语言区分缓存。文本缓冲区记录最早改动的行，常规单行修改在最后一次改动之后且状态与括号深度都相等时才复用后续行。增删行、加载和复制会使受影响的缓存失效。向下滚动超出已计算的范围时，从上一段的最后一行继续。超过 100000 字节的单行不参与跨行词法状态计算，该行内的注释等标记可能影响后续高亮。首次跳到很远的行仍需按顺序计算前面各行的状态。

### 大文件输入和滚动实测

在引入 Material 图标前，保存了词法优化前后的两个程序。编译和回归结束后交替运行四对同一 `--bench`，奇数轮先运行旧程序，偶数轮先运行新程序。每轮 120 帧，50001 行，每 4 帧输入一个字符，每帧向下滚动 12 行。表中时间为毫秒，计时从开始构建界面到提交 GPU 为止，未计算文本插入和屏幕显示等待。原始结果见 `build/audit/final-compare.log`。

| 轮次 | 原均值 | 新均值 | 原峰值 | 新峰值 | 原超 8.33 ms 帧数 | 新超 8.33 ms 帧数 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 1 | 5.23 | 3.50 | 14.92 | 11.91 | 30 | 1 |
| 2 | 5.37 | 3.76 | 13.05 | 12.34 | 30 | 1 |
| 3 | 5.47 | 3.50 | 13.63 | 10.79 | 30 | 1 |
| 4 | 5.44 | 3.77 | 13.97 | 12.06 | 30 | 1 |

优化后在并行编译时另测三次，分别有 2、1、20 帧超过 8.33 毫秒。后台负载会影响结果，不能承诺稳定 120 Hz。

上轮加入内置 Material 图标后、接入扩展主题之前，执行三轮 `make bench`。50001 行场景平均每帧分别为 3.07、2.75、2.82 毫秒，峰值分别为 11.48、9.82、10.41 毫秒，每轮 120 帧均有 1 帧超过 8.33 毫秒。见 `build/audit/icons-bench.log`。与先前对照测试的系统负载不同，不能把绝对差值归因于图标。

上轮接入扩展主题后，在测试程序仍在编译时，用默认配置又跑了三轮 `make bench`。50001 行场景平均每帧分别为 2.67、2.56、2.78 毫秒，峰值分别为 10.01、10.06、9.42 毫秒。每轮 120 帧均有 1 帧超过 8.33 毫秒。该场景未加载第三方图标，无法反映首次解析外部主题的延迟。见 `build/audit/themes-bench.log`。

## snippet_slice

`tests/ide_keyboard_session_test.k#test_stops` 通过键盘事件核对错误语言不展开、Tab 按编号选择、Shift+Tab 返回、中文字段改短后重定位、最终位置、写盘、两次撤销与重做、换标签清除片段。见 `build/audit/keyboard-debug-run.log` 首行。随后进入独立的 test_picker 时，KUI b5ff13b0976b 的 engine/path.k 第 175 行将小数转成 i64，调试构建中断。未更改外部包。

`tests/kstudio_app_test.k#test_phase_c_lsp_regex_replace_git_and_dap` 验证 LSP snippet 的 `${n:default}` 和 `$0` 清理，`tests/editor_roundtrip_test.k#test_suggestions` 从真实 JSON 加载多行声明式片段，插入中文、表情和制表符，保存后再单步撤销。该切片复用了现有纯 K 扩展贡献解析和编辑器插入路径，未把未实现的 placeholder 联动宣称完成。

纯 K `snippet::expand` 先解析再提交，按编号将正数排在最终位置之前。选择项默认插入第一项。未闭合、末尾分隔符被转义、编号溢出及不支持的变换均由 `tests/snippet_test.k` 拒绝用例覆盖。尚缺同号联动、交互选择和嵌套转换。

`k verify tests/snippet_test.k --only snippet:: --no-cache --solver builtin --stats` 检查 expand、precedes 和 step，25 条义务中编译器证明 18 条，SMT 证明 7 条，含数字循环递减、排序和前后移动边界。部分索引仍有运行时保护，未证明模板语义完备。见 `build/audit/snippet-next.log` 与 `build/audit/snippet-unit.log`。

## language_slice

Rust 工作流要求打开多语言文件并检查模式和逐行高亮。原有 .cjs、.mts、.cts 仅在宿主侧识别。现接入 TS 共享词法器，宿主仍分别收到 javascript 或 typescript。`tests/editor_roundtrip_test.k#test_module_detection` 实际打开三个文件并切回首个标签，核对块注释跨行状态、结束后的 const 关键字及宿主 ID。另测 .cts.bak 后缀反例和语言编号越界。见 `build/audit/module-run.log`。

`k verify src/domain/ide_state.k --no-cache --solver builtin --stats` 检查 64 个函数，88 条 SMT 义务全部通过，包含 clamp_lang_id、picker_row、notification_visible 和 drop_path_fits。K v0.9.3 的 builtin 暂不支持对 ends_with 调用链直接生成验证条件，初次尝试有 1 条 unknown。将返回值归一到内置词法器范围后，独立证明有效值不变、越界回到纯文本。字符串后缀映射仍由测试检查。初次和最终日志分别为 `build/audit/language-domain.log` 与 `build/audit/language-domain-final.log`。

真实 K LSP、DAP 和声明式扩展隔离复跑通过 50 项，见 `build/audit/continuation-lsp-dap.log`。

纯 K 词法和语言关联切片由 `tests/editor_roundtrip_test.k`、`tests/language_glob_test.k`、`tests/file_languages_test.k`、`tests/association_settings_test.k`、首行规则测试以及 LSP/扩展宿主回归组成。`syntax_lexer.k` 专项 verify 使用 K v0.9.3 完成 11 条 SMT obligation，`file_languages` 入口完成 18 条编译器证明和 14 条 SMT obligation，`language_glob` 完成 11 条 SMT obligation，三组 counterexamples、unknown 和 failed 均为 0。

运行证据覆盖增量词法等价全扫描、长注释、括号深度、撤销重做、语言切换、路径和扩展关联、首行识别、缓存轮换、撤权和宿主语言 ID。完整 TextMate 作用域、语言配置主题作用域和 Kense OS 长期运行仍保留在三个单元的 gap 字段中。

## files_slice

`tests/explorer_safety_test.k` 通过真实临时目录验证资源管理器文件入口。测试覆盖排他改名、目录和文件创建、复制不覆盖已有目标、脏标签迁移、热退出恢复键、符号链接拒绝、长路径限制、父目录消失和 stale selection。`local_fs::relocated_path_fits` 专项 verify 使用 K v0.9.3 完成 3 条 SMT obligation，counterexamples、unknown 和 failed 均为 0。

该切片覆盖三个直接复用资源管理器纯 K 入口的文件单元。ACL、目录复制的完整界面语义、跨卷操作和撤销仍保留在 gap 字段中。

## notification_slice

Rust 工作流要求查看失败通知并清除或关闭。`tests/ui_e2e_every_component_test.k#main` 调用生产通知入口注入构建错误，检查未读数，点击铃铛后核对错误文本与已读状态，再点击清除并核对历史和浮层均为空。关闭后继续进入设置。此处模拟错误来源，未运行失败的编译进程。KUI 组件 E2E 合计 309 项通过，0 失败，见 `build/audit/p3-ui-run.log`。

`tests/notification_slice_test.k#main` 驱动真实 `AppState` 通知栈。测试核对 DND 下普通通知不进入 toast、错误通知绕过 DND、历史记录上限 20、toast 栈淘汰到 3、操作标签保留以及按 ID dismiss。`ide_state::clamp_toast_count` 的专项 verify 使用 K v0.9.3 完成 1 条编译器证明和 2 条 SMT obligation，counterexamples、unknown 和 failed 均为 0。

该切片覆盖通知服务的有界状态。通知去重、进度生命周期和扩展动作仍保留在两个 notification 单元的 gap 字段中。

## quick_access_slice

`tests/quick_access_slice_test.k#main` 直接调用纯 K `async_worker::find_picker_files`，在真实临时目录中核对根文件、nested 文件、忽略目录和 Git 忽略文件的查询结果，确认空查询 fail closed。`picker_can_continue` 的预算、结果数和 2 秒超时边界均有断言。专项 verify 使用 K v0.9.3 完成 3 条 SMT obligation，counterexamples、unknown 和 failed 均为 0。

`build/audit/quick-final-run.log` 另核对同一查询下根文件先于子目录、匹配 .gitignore 的文件不可见。完整忽略规则、命令上下文、快捷键一致性和跨会话排序稳定性仍保留在两个 quick access 单元的 gap 字段中。

## dnd_slice

平台文件入口与编辑器拖放共用 handle_dropped_file。隔离运行 `build/dnd_slice_test`，无效路径保持欢迎页、重复拖入复用 document_id、脏页模态阻止目录切换，移除模态后切换成功。另测 159/31 字节后接中文的通知正文和按钮均不会截断字符。见 `build/audit/dnd-final-run.log`。路径合约和字节上限见 [状态验证](#language_slice)。

`tests/dnd_slice_test.k#main` 在真实临时目录中调用纯 K `handle_dropped_file`。文件拖放会进入 IDE 工作区并激活编辑器，目录拖放会切换当前工作区，空路径和不存在路径保持既有工作区不变，同时确认旧 Agents 模式输入被归一为 IDE。专项 verify 使用 K v0.9.3 完成 1 条 SMT obligation，counterexamples、unknown 和 failed 均为 0。

该切片覆盖文件系统入口和错误路径。标签跨组插入位置、跨窗口拖放及原生拖动手势仍保留在 `editor/contrib/dnd` 的 gap 字段中。

## command_dispatch_slice

`tests/command_dispatch_slice_test.k#main` 在真实临时工作区中通过纯 K `dispatch_named_command` 驱动快速打开、命令面板、编辑器查找、工作区查找、注释、撤销、保存、侧栏、面板、分屏和设置。测试先验证 `ide_state::is_valid_kcmd` 的命令 ID 边界，再核对状态互斥关系和保存到磁盘的字节结果。专项 verify 使用 K v0.9.3 完成 1 条 SMT obligation，counterexamples、unknown 和 failed 均为 0。

本切片同时修复查找命令没有关闭快速访问层的状态冲突。完整命令注册表、上下文条件、排序和快捷键长时间一致性仍记录在 `platform/commands` 的 gap 字段中。

## workspace_replace

[搜索与缓冲区测试](../tests/safe_edit_e2e_test.k) 使用真实 ripgrep 与临时文件。替换计划保存文件摘要、搜索条件、原始字节范围。只处理确认结果，遇到不可写文件、外部修改或目标脏页会停止。界面每页展示 80 条，全部替换以完整结果计数。快速查找的 `?` 搜索与侧栏分开保存。实际测试在超过 160 字节的中文相对路径中一次替换 520 处，逐字节核对撤销与重做。工作线程和纯 K 备用检索另行复测。命中上限为 32768，ripgrep 输出上限为 16 MiB，替换前后内容各有 128 MiB 暂存预算。第 32769 处、输出不完整、正则无效或读取出错都会阻止使用残缺结果执行批量替换。

[范围与替换测试](../tests/workspace_query_test.k) 通过键盘事件输入 `*.k`，直接确认只改动 main.k，notes.txt 保持原值。结果与工作区、查询、包含和排除条件、选项及请求序号绑定，确认时复核代次和替换文本。改变排除条件后，旧确认和单项替换都不能写入。修改替换文本，或用相同条件重新发起一次搜索，都会使旧确认失效。正则支持数字捕获组、`$0`、`$&` 和 `$$`。实际用 `id_$1` 得到 `id_123 id_456`，引用不存在的第二组时原文件不变。另测 `$2-$1-$$-$0-$&`，逐字节校验逆序捕获、转义与完整匹配。捕获组提取要求 K 正则引擎重现相同字节区间，无法核对时中止写入。

“仅打开的编辑器”先筛选文档，按快照检索并通过文档 ID 跳转。未保存、未命名、只读和工作区外的命中仅可查看，包含这些命中的整批替换会停止。测试核对未打开文件中有 32769 处匹配时，打开文件仍能独立返回结果。后台通道另测发送后清空原始字节，结果仍包含正确文档与偏移。打开文档的 glob 和正则语法支持有限。

纯 K 遍历在 Git 工作树内用 Git 枚举忽略项。临时仓库里的 generated.txt 和 cache/nested.k 分别经 ripgrep 与备用检索，命中均为零。无法获取根目录已有的 Git 忽略规则时拒绝检索。尚未完全对齐独立 `.ignore`、嵌套规则和默认排除目录。

在命令面板选择“搜索：撤销上次工作区替换”或“搜索：重做上次工作区替换”。当前工作区只保留最近一次成功替换的前后文本，切换文件夹或退出即清除。`test_workspace_replace_history` 确认两文件撤销、重做、外部写入、未保存标签和切换目录后的行为。撤销和重做也检查所有目标及其文件模式。

单个文件使用原子写。多文件操作先预检再依次写入，失败后仅恢复仍保持本次写入内容的文件。外部进程可在最后检查和实际写入之间修改文件。中途崩溃或回滚失败时仍需人工核对，尚无跨进程事务日志。

### undo_redo_slice

`tests/integrity_test.k#test_untitled_history` 另核对跨未命名标签的独立编辑历史，隔离复跑见 `build/audit/continuation-integrity_test.log`。

`tests/undo_redo_slice_test.k#main` 使用两个真实 K 文件和正则捕获组建立纯 K 替换 journal。测试先核对每个文件的原始摘要和替换字节，再执行撤销、重做、外部修改拒绝以及损坏 span 拒绝，确认事务在首个写入前 fail closed。`k_tools::valid_journal_span` 的专项 verify 使用 K v0.9.3 完成 3 条 SMT obligation，counterexamples、unknown 和 failed 均为 0。

该切片补齐 `platform/undoRedo` 的缓冲区替换、跨文件回放和异常保护证据。跨会话历史、完整差异预览和所有忽略规则仍保留在 gap 字段中，Kense OS 长期运行复核未宣称完成。

## git_operations

[Git 测试](../tests/git_integrity_test.k) 调用本机 Git，比较实际文件和索引。测试双代码块、超长行、CRLF、无尾换行、截断预览、失效补丁、索引锁、通配符文件名、目录、符号链接及上级路径。单文件命令使用字面路径。未跟踪文件删除仅允许经核实的单个文件。代码块操作使用原始补丁并检查摘要。

[双仓库 UI 测试](../tests/ui_e2e_every_component_test.k) 的 `test_nested_repo` 选择含同名文件的子仓库，在差异页进行暂存，随后分别核对两个仓库的索引。自动发现仍限制为当前仓库及一级子目录。尚未验证任意深度嵌套、所有冲突类型及多根工作区。

[提交回归](../tests/workspace_query_test.k) 使用真实 Git 读回快捷键提交的 144 字节说明，无可提交变更时仍保留草稿。按钮与快捷键共用请求入口。[工作线程](../tests/workspace_worker_test.k) 逐字节比对 2048 字节的多行中文说明，超出上限拒绝入队。成功回执只清除内容仍相同的草稿。提交并推送按顺序执行，未向远端推送。

## workspace_channels

[后台通道测试](../tests/workspace_worker_test.k) 在只有两个响应槽的通道中连续提交八次真实搜索及一次 Git 刷新，核对返回顺序、命中和替换内容。磁盘内容变化或 Git 索引变化都会使原丢弃确认失效。K 的工作线程拥有独立全局状态，查询结果与请求序号需要通过同一条消息传递。语言服务、调试、真实 JS 宿主和撤权场景见[工作区和线程记录](workspace-safety.md)。

## workspace_tasks

[工作区任务](../tests/task_isolation_test.k) 分别用 `/bin/sh` 和 `/bin/zsh` 在 A 打开交互终端，切换到 B 后验证未授权任务被拒绝。授权后每个任务在 B 的独立 PTY 中运行，核对 `pwd`、带空格和引号的参数、空参数、退出码 17、启动失败以及撤权后没有延迟写入。保留用户的交互终端，撤权时关闭任务终端。任务依赖编排、完整问题匹配器和任意脱离终端的子进程不在此验证范围。

[终端查找](../tests/terminal_find_test.k) 在真实 PTY 输出中点击大小写、全词、正则开关，按匹配位置前进或后退，同一行的多处命中分别计数。只搜索终端保留的行，每行最多 320 字节。正则使用编辑器支持的子集。命中边界和导航环绕有函数契约，实际输出与界面高亮用运行测试核对。

刷新资源树和打开任务面板时重新发现配置。运行前检查原任务的来源、名称、命令和工作目录。测试改写 `.vscode/tasks.json` 后旧选择被拒绝，新选择通过真实 PTY 执行。支持 JSONC 及 `options.cwd` 中的相对路径和 `${workspaceFolder}`，实际目录须位于工作区内。

扩展宿主任务 API 现在支持受信工作区中的任务提供者注册、任务发现、受约束的 shell/process 执行，以及 start、process、output、end 生命周期事件。`worker_transport_e2e_test.k` 使用真实 JS 宿主验证任务发现和 `printf` 输出。自定义执行器、问题匹配器和多根工作区仍未验收。

## debug_launch

[调试配置测试](../tests/task_isolation_test.k) 切换焦点文档后启动调试，核对请求中的 `${file}`、配置重读和无效目标拒绝。[文件身份与断点测试](../tests/file_identity_test.k) 检查目录改名和 A、B 两个项目来回切换，断点跟随本项目文件，旧路径会发送清空请求。跨重启仅恢复最近保存的工作区。调试请求路径上限为 256 字节。

[真实 LLDB 测试](../tests/dap_worker_e2e_test.k) 在子进程运行期间连续发送断点新增、改名、清空请求，核对回执、路径和列表。使用合成源码路径检查同步，未验证断点实际命中或附加到已有进程。此前出现的间歇性启动问题见[线程记录](workspace-safety.md#dap_worker)。

## explorer_tree

打开文件夹时先展示根层，点击目录后再读取其直接子项。刷新时恢复同一工作区内已展开的目录，切换工作区时清空原有筛选与滚动位置。资源管理器继续使用原有默认忽略项和根目录 `.gitignore` 的基础规则。启动时只从根层的普通文档选择默认文件，仍可手动打开隐藏文件和锁文件。工作区受限时左下角显示蓝色锁，已信任时显示绿色对勾，点击后仍需确认。

[文件树测试](../tests/explorer_tree_test.k) 使用真实文件系统。旧实现的首个隐藏目录包含 2101 个文件时，仅列出 2000 条，后续同级文件夹和文件全部缺失。新实现验证了大目录位于根层和嵌套层、刷新、折叠、重复展开、切换工作区、指向父目录的符号链接，以及读取不存在的目录时保留旧列表。可以向测试程序传入一个可读的非空目录，额外与磁盘枚举结果逐项比对。

```sh
make build/explorer_tree_test
python3 -B scripts/run_isolated.py ./build/explorer_tree_test /path/to/workspace
```

[界面测试](../tests/ui_e2e_every_component_test.k) 的 `test_explorer_tree` 在 1280 × 540 窗口打开 34 行的树，通过滚轮到达末行并点开锁文件。`test_workspace_trust_badge` 核对中英文、明暗主题、两种填充色、白色文字对比度和取消、授予、撤销信任。显示行为由运行测试覆盖。内置验证器另行证明插入容量、路径长度与滚动范围。K v0.9.3 对完整 `tests/explorer_tree_test.k` 入口验证了 175 项义务，其中编译器证明 113 项，内置 SMT 证明 62 项，另有 19 项 FFI 假设。

[目录变更检查](../tests/workspace_worker_test.k) 将根和展开目录的名称、类型摘要交给工作线程轮询。已核对同一秒内深层文件的外部新增、改名和删除。折叠的目录再次打开时重新读取，刷新保留仍存在的展开节点。这不能检测非活动文件中只有内容发生变化的所有情况。

[文件操作](../tests/explorer_safety_test.k) 覆盖同名拒绝、打开标签与未保存子文档跟随改名、过期目标及长路径。macOS 使用排他改名，避免覆盖已存在的目标。[废纸篓测试](../tests/trash_e2e_test.k) 通过行内和右键入口移动临时文件与非空目录，再根据系统返回的位置还原并逐字节核对。目标失效、类型变化、包含未保存编辑或系统移动失败时停止，失败后没有永久删除分支。应用内通用的文件操作撤销仍待补齐。

[同路径替换测试](../tests/file_identity_test.k) 在确认期间移走目标并放入同名对象，即使文件内容相同也会拒绝旧操作。新建操作核对父目录身份，允许同一目录中无关条目发生变化。检查与系统移动之间仍有并发窗口。普通文件副本在最终改名前核对权限，已验证 0600、0755。目录菜单隐藏复制副本入口，未实现递归复制、ACL 或扩展属性保留。

手动展开目录没有原先的 2000 条限制。按 Cmd+P 输入文件名后，后台按目录层级检索，最多显示 24 条建议，不展开资源树。检索在目录之间检查 2 秒和 32768 个目录的预算，遵守默认忽略项和根目录的基础忽略规则。查找中按回车会等待本次输入的结果，更改输入或取消面板会撤销等待。面包屑、树筛选等仍使用有限索引，最多预取两层、256 个目录和 4096 个新条目。超过 512 字节的完整路径可以看到名称，打开时会提示超限，避免误用截断路径。资源管理器不会递归展开符号链接。

使用本轮签名包和临时配置实际打开 `/Volumes/GXF-Q-8T`，磁盘根目录 19 项中按规则忽略 `.DS_Store` 和 `.build`，剩余 17 项逐一核对。以同样方式核对 `.dev-storage` 下的 12 个直接子项，名称、类型与数量均匹配。见[实盘读取日志](../build/audit/assoc-disk.log)。窗口停在欢迎页，已打开文档数为 0。受限模式为蓝色，切换深色和浅色主题后均正常。截图保存在 `build/audit/explorer-volume.png`。授信与撤权交互在临时项目中验证，未为整个磁盘授信。

另用[无窗口界面程序](../build/audit/assoc_volume.k)在 1280 × 940 窗口根据控件位置连续点击实际磁盘的 `.dev-storage` 三次。展开、折叠、再展开时可见行数依次为 29、17、29，已打开文件数始终为 0。最终绘制列表包含 12 个子项以及后面的 `kense`、`towork`、`证书` 和 `config.acl`。见[展开后的资源管理器](../build/audit/assoc-expanded.png)及[复测记录](../build/audit/assoc-volume.log)。该程序无缓存验证通过 6075 条义务，其中 5402 条编译器证明、673 条内置 SMT 证明，另有 210 个 FFI 假设。实际目录和可见行数由运行断言核对。

## 形式验证边界

`make verify` 运行内置证明器，将编译器版本、逐项结果与外部函数假设记录到 `build/audit/native-verification.log`。校验脚本检查指定生产函数和具名后置条件，拒绝空运行、缺少结果、反例、空证、弱规格、未知及失败。复核时可以单独运行以下命令。

```sh
k verify tests/document_safety_test.k --only document_store:: --solver builtin --stats --no-cache
k verify tests/safe_edit_e2e_test.k --only k_tools:: --solver builtin --stats --no-cache
k verify tests/git_integrity_test.k --only git_ops:: --solver builtin --stats --no-cache
k verify src/domain/workspace_policy.k --solver builtin --stats --no-cache
```

| 生产范围 | 编译器证明 | 内置 SMT | 覆盖内容 |
| --- | ---: | ---: | --- |
| document_store | 8 | 40 | 文档身份、焦点、隐藏窗格、保存、外部重载和冲突分支 |
| workspace_policy | 0 | 17 | 授权、终端、配置替换、图标继承、停机后拒绝任务 |
| text_buffer | 0 | 41 | 行列边界、词法缓存范围、历史、制表符和行尾选择 |
| k_tools | 135 | 17 | 搜索预算、打开文档快照、捕获组与撤销记录范围 |
| git_ops | 72 | 12 | 代码块动作、行及补丁边界、单文件操作 |
| app_controller | 1166 | 35 | 任务授权、搜索范围、断点路径、废纸篓前置校验、服务启动和图标预览 |
| ide_editor | 221 | 4 | 分屏可见行数及编译器边界 |
| ide_sidebar | 163 | 3 | 搜索结果分页 |
| local_fs | 137 | 20 | 目录预取、目标身份、副本权限、路径长度和插入容量 |
| async_worker | 315 | 8 | 快速打开检索预算、Git 请求长度及扩展语言 ID 上限 |
| terminal_pty | 229 | 3 | 查找匹配区间必须前进且不越界 |

这些入口有重叠，不合并计数。文件系统、进程、真实服务和 UI 由运行测试覆盖。函数契约无法证明线程调度、死锁、活性、进程崩溃恢复或外部文件系统的原子性。完整迁移还需要并发模型、跨平台桌面证据及逐条验收。

### 文件关联构建的全部验证入口

下表与[打包时的验证清单](../build/audit/assoc-baseline/kstudio/Makefile)、[报告检查脚本](../build/audit/assoc-baseline/kstudio/scripts/check_proofs.py)和[本次证明报告](../build/audit/assoc-native-verification.log)配套使用。后续工作区新增了 KTrade 的独立验证入口，不能用不同范围的清单复核同一份历史报告。

`k v0.9.3 (runtime 2cc3ef25422c)` 在 macOS arm64 上使用 `k verify <入口> --solver builtin --stats`。当前 `make verify` 运行 62 个入口，全部没有反例、空证、弱规格、未知或失败。首轮整应用验证禁用缓存，465 条指定的生产后置条件全部在报告中获得内置 SMT 证明。主程序入口包含 4740 个函数、7431 条义务，其中编译器证明 6677 条、内置 SMT 证明 754 条，另有 244 个 FFI 假设。验收脚本用真实报告构造 120 个负例，缺少版本、入口、指定证明、统计信息及出现未解决结果时均拒绝通过。

| 入口与筛选 | 函数 | 义务 | 编译器证明 | 内置 SMT | FFI 假设 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `main.k --no-cache` | 4740 | 7431 | 6677 | 754 | 244 |
| `tests/icon_effects_test.k --only icon_svg::` | 11 | 17 | 15 | 2 | 24 |
| `tests/icon_effects_test.k --only icon_markup::` | 9 | 10 | 5 | 5 | 24 |
| `tests/icon_effects_test.k --only icon_labels::` | 5 | 10 | 4 | 6 | 24 |
| `tests/icon_effects_test.k --only icon_stroke::` | 6 | 16 | 9 | 7 | 24 |
| `tests/icon_effects_test.k --only icon_filters::` | 12 | 61 | 55 | 6 | 24 |
| `tests/icon_effects_test.k --only icon_css::` | 7 | 28 | 22 | 6 | 24 |
| `tests/icon_effects_test.k --only icon_refs::` | 21 | 48 | 34 | 14 | 24 |
| `tests/icon_effects_test.k --only icon_effects::` | 24 | 111 | 92 | 19 | 24 |
| `tests/icon_effects_test.k --only icon_blur::` | 6 | 15 | 11 | 4 | 24 |
| `tests/icon_effects_test.k --only icon_assets::` | 9 | 17 | 8 | 9 | 24 |
| `tests/icon_font_test.k --only icon_woff::` | 8 | 17 | 7 | 10 | 81 |
| `tests/icon_font_test.k --only icon_glyph::` | 6 | 13 | 2 | 11 | 81 |
| `tests/icon_font_test.k --only icon_font::` | 16 | 35 | 14 | 21 | 81 |
| `tests/installed_icons_test.k --only icon_worker::` | 7 | 28 | 25 | 3 | 80 |
| `tests/installed_icons_test.k --only installed_icons::` | 31 | 45 | 22 | 23 | 80 |
| `tests/installed_icons_test.k --only file_icons::` | 35 | 62 | 44 | 18 | 80 |
| `tests/language_glob_test.k --only language_glob::` | 11 | 49 | 38 | 11 | 0 |
| `tests/file_languages_test.k --only file_languages::` | 15 | 32 | 18 | 14 | 6 |
| `tests/association_settings_test.k --only kense_storage::` | 41 | 52 | 45 | 7 | 25 |
| `tests/installed_icons_test.k --only ext_declarative::` | 24 | 32 | 29 | 3 | 80 |
| `main.k --only icon_path::` | 3 | 6 | 3 | 3 | 239 |
| `tests/installed_icons_test.k --only open_vsx::` | 29 | 71 | 68 | 3 | 80 |
| `tests/installed_icons_test.k --only stdio_proc::` | 17 | 64 | 61 | 3 | 80 |
| `main.k --only app_controller::` | 304 | 1201 | 1166 | 35 | 239 |
| `main.k --only ide_editor::` | 20 | 225 | 221 | 4 | 239 |
| `main.k --only ide_sidebar::` | 18 | 166 | 163 | 3 | 239 |
| `main.k --only ide_view::` | 11 | 122 | 122 | 0 | 239 |
| `tests/explorer_safety_test.k --only local_fs::` | 39 | 157 | 137 | 20 | 165 |
| `tests/terminal_find_test.k --only terminal_pty::` | 48 | 232 | 229 | 3 | 157 |
| `tests/worker_transport_e2e_test.k --only async_worker::` | 87 | 323 | 315 | 8 | 99 |
| `src/domain/workspace_policy.k` | 7 | 17 | 0 | 17 | 0 |
| `tests/document_safety_test.k --only document_store::` | 17 | 48 | 8 | 40 | 151 |
| `tests/safe_edit_e2e_test.k --only k_tools::` | 45 | 152 | 135 | 17 | 31 |
| `tests/git_integrity_test.k --only git_ops::` | 43 | 84 | 72 | 12 | 28 |
| `tests/workspace_safety_test.k` | 1908 | 1313 | 921 | 392 | 76 |
| `tests/profile_path_test.k` | 232 | 290 | 123 | 167 | 43 |
| `tests/format_save_e2e_test.k` | 4053 | 3581 | 2920 | 661 | 150 |
| `src/domain/workspace.k` | 20 | 42 | 0 | 42 | 0 |
| `src/domain/ide_state.k` | 58 | 71 | 0 | 71 | 0 |
| `src/domain/syntax_lexer.k` | 20 | 11 | 0 | 11 | 0 |
| `src/domain/release_info.k` | 22 | 14 | 0 | 14 | 0 |
| `src/domain/text_buffer.k` | 110 | 41 | 0 | 41 | 0 |
| `src/domain/skills_catalog.k` | 11 | 11 | 0 | 11 | 0 |
| `src/domain/lsp_protocol.k` | 12 | 22 | 0 | 22 | 0 |
| `src/domain/debug_state.k` | 8 | 15 | 0 | 15 | 0 |
| `src/domain/agent_state.k` | 10 | 15 | 0 | 15 | 0 |
| `src/domain/ext_model.k` | 14 | 13 | 0 | 13 | 0 |
| `src/domain/bombadil_ltl.k` | 11 | 10 | 0 | 10 | 0 |
| `src/domain/webview_state.k` | 6 | 11 | 0 | 11 | 0 |
| `src/domain/editor_grid.k` | 13 | 18 | 0 | 18 | 0 |
| `src/domain/testing_state.k` | 5 | 7 | 0 | 7 | 0 |
| `src/domain/context_key.k` | 12 | 4 | 0 | 4 | 0 |

### 文件关联专项验证

[整应用无缓存验证](../build/audit/assoc-native-verification.log) 检查 4270 个函数的 6515 条义务。编译器证明 5842 条，内置 SMT 证明 673 条。411 条指定生产后置条件均由内置 SMT 证明。239 个 FFI 假设另列。

| 新增范围 | 指定后置条件 | 检查的性质 |
| --- | ---: | --- |
| `language_glob` | 11 | 模式与路径长度、通配符空匹配、跨目录分隔符、字面量偏移 |
| `file_languages` | 14 | 条目容量、优先级与同分选择、根路径拼接空间、缓存递增与回绕 |
| `kense_storage` | 7 | 设置原文的有效区间、空值屏蔽与规则容量 |
| `ext_declarative` | 3 | 自定义词法编号的有效范围、顺序和耗尽时的回退 |
| `async_worker` | 2 | 宿主请求完整接收长度为 0 至 256 字节的语言 ID，拒绝超长值 |

[另行关闭缓存的六个入口](../build/audit/assoc-focused.log)含重叠依赖。契约覆盖上述数值和状态转移性质。完整通配符语义、配置文件写回、扩展注册和桌面渲染另有[实际测试](#file_associations)。

| 入口 | 函数 | 义务 | 编译器证明 | 内置 SMT | FFI 假设 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `tests/language_glob_test.k --no-cache` | 16 | 66 | 55 | 11 | 0 |
| `tests/association_settings_test.k --no-cache` | 151 | 223 | 75 | 148 | 25 |
| `tests/file_languages_test.k --no-cache` | 123 | 219 | 105 | 114 | 6 |
| `tests/file_icons_test.k --no-cache` | 127 | 241 | 127 | 114 | 9 |
| `tests/trust_controller_test.k --no-cache` | 4060 | 4271 | 3610 | 661 | 167 |
| `tests/worker_transport_e2e_test.k --no-cache` | 767 | 1511 | 1159 | 352 | 99 |

### 上轮字体图标专项验证

上轮增加 50 条指定生产后置条件。[整应用无缓存验证](../build/audit/before-associations/native-verification.log) 的 6401 条义务中，编译器证明 5765 条，内置 SMT 证明 636 条。374 条指定后置条件均由内置 SMT 证明。另有 239 个 FFI 假设，不计入已证明的义务。

| 新增范围 | 指定后置条件 | 检查的性质 |
| --- | ---: | --- |
| `icon_woff` | 10 | 输入、表目录和输出长度，表区间、压缩长度、四字节对齐 |
| `icon_glyph` | 11 | 字体长度、Unicode 标量、缩放、轮廓、组件和表区间预算 |
| `icon_font` | 21 | Unicode 和转义累加范围、百分比、内存与字体区间、透明度、当前代次和下标 |
| `installed_icons` | 6 | 字形不占图片路径、索引对应关系和名称占位符边界 |
| `file_icons` | 2 | 后缀起点不越界，空名返回 0 |

`icon_woff` 的目录参数循环用 `count - selector` 度量递减，保持 `1 ≤ power ≤ count ≤ 128` 与 `0 ≤ selector < power`。`suffix_start` 从文件名末尾向前扫描，循环保持位置在零和名称长度之间，索引及递减均获编译器证明。透明度函数明确处理全透明和不透明，并限制中间值不超过覆盖率。契约保证范围和两个端点，所有 65536 组字节乘法的舍入结果由枚举测试核对。

另对[七个测试入口](../build/audit/seti-focused.log) 使用 `k verify <入口> --solver builtin --stats --no-cache`。这些入口相互重叠，不能相加。解压数据、具体语言映射、字形几何和颜色、逐帧渲染、线程时序与文件系统行为需要运行检查。报告中保留的运行时边界检查和 FFI 假设不视作静态证明。

| 入口 | 函数 | 义务 | 编译器证明 | 内置 SMT | FFI 假设 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `tests/icon_font_test.k --no-cache` | 1856 | 1329 | 972 | 357 | 81 |
| `tests/icon_woff_test.k --no-cache` | 1306 | 104 | 94 | 10 | 4 |
| `tests/icon_glyph_test.k --no-cache` | 1312 | 186 | 169 | 17 | 8 |
| `tests/icon_worker_test.k --no-cache` | 1602 | 945 | 707 | 238 | 56 |
| `tests/installed_icons_test.k --no-cache` | 1859 | 1348 | 991 | 357 | 80 |
| `tests/file_icons_test.k --no-cache` | 101 | 159 | 70 | 89 | 9 |
| `tests/ui_e2e_every_component_test.k --no-cache` | 4226 | 6007 | 5371 | 636 | 171 |

### 上轮 SVG 专项验证

上轮将 35 条生产后置条件加入整应用校验，覆盖字符及字形路径上限、元数据区间、非等比描边累计开销和掩码索引、滤镜形状与采样边界、混合通道及符号视口容量。`main.k` 无缓存验证 6320 条义务，编译器证明 5734 条，内置 SMT 证明 586 条。239 个 FFI 假设单列。指定的 324 条后置条件均出现在主程序报告里。见[完整验证报告](../build/audit/before-font/native-verification.log)。

[首次验证](../build/audit/affine-verify-1.log) 在 `icon_refs::output_limit` 和 `icon_refs::fits` 各发现一项反例。引用模块和新增的字形模块曾各自定义同名常量 `MAX_BYTES`，验证时 4097 字节输入展开成 32776 字节被判越过 32768 字节的字形上限。把字形常量改为 `MAX_LABEL_BYTES` 后再次禁用缓存验证，两项均通过。引用展开上限仍是 256 KiB，字形上限仍是 32 KiB。该现象未在编译器内部定位。浮点变换、实际字形、颜色、图形驱动和外部输入通过运行测试补充。

以下 [13 个图标入口](../build/audit/art-verify.log) 各自禁用缓存。入口有重叠，不合计义务数。

| 入口 | 函数 | 义务 | 编译器证明 | 内置 SMT | FFI 假设 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `tests/icon_artwork_test.k --no-cache` | 1410 | 693 | 615 | 78 | 34 |
| `tests/icon_blend_test.k --no-cache` | 1411 | 681 | 603 | 78 | 34 |
| `tests/icon_filters_test.k --no-cache` | 1410 | 668 | 590 | 78 | 34 |
| `tests/icon_labels_test.k --no-cache` | 1303 | 291 | 285 | 6 | 22 |
| `tests/icon_refs_test.k --no-cache` | 1322 | 217 | 203 | 14 | 21 |
| `tests/icon_effects_test.k --no-cache` | 1409 | 618 | 540 | 78 | 24 |
| `tests/icon_blur_test.k --no-cache` | 10 | 44 | 40 | 4 | 3 |
| `tests/icon_css_test.k --no-cache` | 1331 | 349 | 330 | 19 | 22 |
| `tests/icon_assets_test.k --no-cache` | 1409 | 695 | 617 | 78 | 50 |
| `tests/icon_worker_test.k --no-cache` | 1567 | 864 | 676 | 188 | 56 |
| `tests/icon_path_test.k --no-cache` | 115 | 168 | 36 | 132 | 0 |
| `tests/installed_icons_test.k --no-cache` | 1824 | 1267 | 960 | 307 | 80 |
| `tests/file_icons_test.k --no-cache` | 98 | 153 | 66 | 87 | 9 |

### 上轮后台加载验证

上一轮在主程序门禁中新增 25 条指定生产后置条件，涉及图标列表循环、预览计时、通道回包代次、重复请求、索引与路径区间、父目录路径优先级。分支选择用枚举表达，路径字节内容通过运行测试逐一核对。按代次过滤回复的契约只验证接收条件，不能证明线程调度、并发活性或外部文件系统行为。

下表使用无缓存验证。[专项日志](../build/audit/async-focused.log) 的前 5 次对应后台加载、路径、规则、实际安装和控制器。[最终复核](../build/audit/icons-reverify.log) 另含工作区查询与加入齿轮入口后的完整界面测试。工作区查询的改动只调整了测试夹具的字段初始化顺序。更新键盘提示后，[完整界面验证](../build/audit/icons-hint-verify.log) 的 5674 条义务再次无缓存通过。

| 入口 | 函数 | 义务 | 编译器证明 | 内置 SMT | FFI 假设 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `tests/icon_worker_test.k --no-cache` | 1520 | 613 | 460 | 153 | 54 |
| `tests/icon_path_test.k --no-cache` | 115 | 168 | 36 | 132 | 0 |
| `tests/file_icons_test.k --no-cache` | 98 | 153 | 66 | 87 | 9 |
| `tests/installed_icons_test.k --no-cache` | 1776 | 1006 | 734 | 272 | 78 |
| `tests/trust_controller_test.k --no-cache` | 3934 | 3794 | 3255 | 539 | 165 |
| `tests/workspace_query_test.k --no-cache` | 3926 | 3704 | 3165 | 539 | 164 |
| `tests/ui_e2e_every_component_test.k --no-cache` | 4143 | 5674 | 5123 | 551 | 170 |

<details>
<summary>上一轮 SVG 与安装器专项验证</summary>

另行对以下六个入口禁用缓存，记录见 `build/audit/svg-focused.log`。各入口包含相同生产函数的不同调用，数量不能相加。

| 入口 | 函数 | 义务 | 编译器证明 | 内置 SMT | FFI 假设 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `tests/icon_effects_test.k --no-cache` | 1362 | 367 | 324 | 43 | 22 |
| `tests/icon_assets_test.k --no-cache` | 1362 | 444 | 401 | 43 | 48 |
| `tests/icon_blur_test.k --no-cache` | 8 | 44 | 40 | 4 | 3 |
| `tests/icon_css_test.k --no-cache` | 1314 | 199 | 191 | 8 | 21 |
| `tests/icon_refs_test.k --no-cache` | 1316 | 201 | 191 | 10 | 21 |
| `tests/installed_icons_test.k --no-cache` | 1748 | 960 | 702 | 258 | 66 |

上一轮将类选择器与展开容量、引用深度与循环防护、遮罩图层容量、滤镜预算、像素偏移和亮度系数共 32 条新增生产后置条件纳入主程序检查。遮罩测试最初发现白色乘 50% 透明度时得到 127，改用整数权重后得到 128。证明器最初无法翻译后置条件中的窄整数转换，随后将 0 到 255 的通道范围写为宽整数参数的前置条件，保留了灰度恒等和全部系数要求。12 条绘制模块后置条件均通过。通道前置条件和部分动态索引仍有运行时检查。浮点插值、实际颜色、操作系统和图形驱动由运行测试补充。

</details>

<details>
<summary>前一轮主题接入与工作区专项验证</summary>

以下十四个入口另行执行同一编译器的 `k verify <入口> --solver builtin --stats`，结果见 `build/audit/themes-focus.log`。各入口均未发现反例、空证、弱规格、未知或失败。计数包含导入模块，与主程序重叠。

| 入口 | 函数 | 义务 | 编译器证明 | 内置 SMT | FFI 假设 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `tests/editor_roundtrip_test.k` | 3850 | 2137 | 1658 | 479 | 114 |
| `tests/file_identity_test.k` | 3951 | 2855 | 2374 | 481 | 143 |
| `tests/workspace_query_test.k` | 3843 | 3246 | 2767 | 479 | 146 |
| `tests/task_isolation_test.k` | 3850 | 2427 | 1948 | 479 | 140 |
| `tests/dap_worker_e2e_test.k` | 753 | 1514 | 1177 | 337 | 95 |
| `tests/workspace_worker_test.k` | 755 | 1585 | 1248 | 337 | 96 |
| `tests/worker_transport_e2e_test.k` | 757 | 1489 | 1152 | 337 | 99 |
| `tests/explorer_tree_test.k` | 69 | 175 | 113 | 62 | 19 |
| `tests/icon_assets_test.k` | 1312 | 256 | 245 | 11 | 47 |
| `tests/file_icons_test.k` | 94 | 144 | 60 | 84 | 9 |
| `tests/installed_icons_test.k` | 1694 | 757 | 537 | 220 | 65 |
| `tests/material_images_test.k` | 1300 | 46 | 44 | 2 | 0 |
| `tests/trust_controller_test.k` | 3849 | 2707 | 2228 | 479 | 140 |
| `tests/ui_e2e_every_component_test.k` | 4052 | 5419 | 4931 | 488 | 169 |

以下四次无缓存验证只筛选图标生产模块。入口导入应用包，保留实际依赖的解析路径。日志见 `build/audit/themes-modules.log`。

| 入口与筛选 | 函数 | 义务 | 编译器证明 | 内置 SMT | FFI 假设 |
| --- | ---: | ---: | ---: | ---: | ---: |
| `tests/icon_assets_test.k --only icon_assets::` | 8 | 33 | 24 | 9 | 47 |
| `tests/icon_assets_test.k --only icon_svg::` | 5 | 11 | 9 | 2 | 47 |
| `tests/installed_icons_test.k --only installed_icons::` | 17 | 30 | 21 | 9 | 65 |
| `tests/file_icons_test.k --only file_icons::` | 29 | 46 | 33 | 13 | 9 |

验证内容包括主题字段长度和可打印字符检查结果、用户和项目覆盖的优先级、图标关联权重与存储容量、父目录引用限制、图片尺寸、缩放后的像素区间、内联样式条数与缓存槽环绕。原先直接对切片长度写的条件在编辑器测试入口未实例化函数时出现 `unknown`。改用长度、容量和字符检查结果作为同一生产判断的输入后，原入口和主程序均证明三条后置条件。K 内置证明器未验证系统调用、视觉一致性或完整 SVG 语义。切片和索引仍有部分运行时边界检查，资产读取另用实际文件测试。

</details>

## 配置迁移、平台适配与扩展进度生命周期

本轮实现了显式的单向 Rust 配置迁移入口。`./build/kstudio --migrate-rust-profile <rust-profile>` 只处理 `desktop.json` 和 `keybindings.json`，目标固定为 `./kstudio` 或 `KSTUDIO_DATA_DIR` 指定的个人配置目录。目标文件已经存在时保留目标内容，迁移过程会生成 `migration-report.json`，报告复制、跳过、拒绝和缺失数量。工作区状态、扩展状态和已安装扩展由 KStudio 重新建立，Rust 原目录继续作为回退副本。`src/infrastructure/profile_migration.k` 的路径和配置大小契约已进入 `make verify`。

窗口、剪贴板、IME、拖放、文件对话框、Trash、菜单和辅助功能调用统一经过 `src/infrastructure/platform_adapter.k`。Kense OS 原生能力作为唯一目标环境，编辑器、工作区、KUI 和 KGPUI 状态保持共享。当前平台适配测试验证能力矩阵、动态库探测和 fail-closed 状态归约。Windows 和 Linux 适配不再作为本轮 release-gate 条件。 `tests/platform_adapter_test.k` 的静态检查通过，`platform_capability_contract_for` 原生验证为 1 条 compiler-proved obligation，日志见 build/audit/platform-adapter-check.log 和 build/audit/platform-adapter-verify.log。该证据仍不足以替代 Kense OS 原生窗口启动和多屏验收。

扩展宿主已经补齐 `window.withProgress` 的 start、report、end 生命周期。进度增量限制在 0 到 100，异常和取消都发送 end 事件并释放 `CancellationToken`。K 端使用有界队列，将进度映射到状态栏和错误 Toast。真实 worker E2E 覆盖成功、异常、取消令牌、实时 LSP、工具输出和 worker 重启，原生证明检查 60 条义务。
同一宿主切片还实现了 `OutputChannel` 的 create、append、replace、clear、show、hide、dispose，`Terminal` 的 open、show、sendText、hide、close、activeTerminal 和生命周期事件，以及每扩展独立的 `SecretStorage`。SecretStorage 使用 0600 文件、原子替换和长度上限。K 端为输出和终端事件提供有界队列，worker E2E 对事件顺序、参数、释放和 secret delete 后的 undefined 做了真实断言。

视觉验收入口为 `make visual-gate VISUAL_BASELINE=<rust-or-k-baseline> VISUAL_CANDIDATE=<k-capture>`。它要求两侧 PNG 集合完全一致，检查像素几何并计算 CIEDE2000，默认阈值为 2.0。缺少基线或候选截图会直接失败。

以下数字是历史快照，已被当前 release-gate 取代。历史快照曾记录 1 个 blocked、148 个 missing、93 个 partial 和 199 个 verified。当前结果以 `build/audit/release-gate-kense-os-signed-kap-graphics-current.log` 为准，441 个适用单元全部 verified，outstanding 为 0。

## 当前首行识别与语言服务回归

本轮新增实现使用 `firstLine` 规则、内置首行规则和文档首行快照。个人配置仍固定在启动目录下的 `./kstudio`，没有独立的 `.kstudio-k` 目录。项目 `.kstudio` 只保留项目级设置文件的原有语义。

主程序无缓存内置验证见 [first-final-main-verify.log](../build/audit/first-final-main-verify.log)，K v0.9.3 共检查 4715 个函数和 7396 条义务，编译器证明 6649 条，内置 SMT 证明 747 条，反例、空真、未知和失败均为 0，保留 244 个 FFI 假设。格式化保存和服务重绑入口见 [first-final-format-verify.log](../build/audit/first-final-format-verify.log)，检查 4165 个函数、3699 条义务，编译器证明 2983 条，内置 SMT 证明 716 条，保留 150 个 FFI 假设。

`make test-isolated` 的 [最终日志](../build/audit/first-test-isolated-final.log) 运行 48 个测试程序，全部通过。UI Every-Component E2E 通过 306 项，Bombadil 离线检查覆盖 10 个种子和 4222 帧，真实 K LSP、JS 扩展宿主、DAP、工作区安全和图标回归均通过。Open VSX 联网扩展安装仍按现有开关控制，Bombadil 联网场景没有在这次固定隔离套件中启用。

原生桌面首行回归使用 [first-line-python.png](../build/audit/first-line-python.png)、[first-line-javascript.png](../build/audit/first-line-javascript.png)、[first-line-job.png](../build/audit/first-line-job.png) 和 [first-line-plaintext.png](../build/audit/first-line-plaintext.png) 四个真实窗口样例。状态栏分别显示 Python、JavaScript、自定义 Job Script 和 Plain Text。最终签名包通过 `codesign --verify --deep --strict`，主程序 SHA-256 为 `9af81ec788fac9dc03f5107d321aaaad8ce7a12bf673f9645730cabd086408c5`。GPU 冒烟生成 36 张屏幕截图。

## 文件关联基线自动化回归

桌面验收基于 20:16 的[签名包留档](../build/audit/assoc-baseline/kstudio/build/KStudio.app)。[并行构建](../build/audit/assoc-bins.log)与单独构建的[控制器](../build/audit/assoc-runtime.log)、[扩展宿主](../build/audit/assoc-transport.log)覆盖全部测试。`tests/*.k`、[离线检查](../build/audit/assoc-check.log)与[实际运行](../build/audit/assoc-suite.log)的 44 个文件名完全一致，进程均正常退出。

[初次检查](../build/audit/assoc-check-worktree.log)完成 53 个证明入口后，工作区并行加入了 KTrade 代码和依赖声明。当时锁文件缺少 `ktrade_core`，`make check` 中途停止。保留并行改动，单独还原本轮打包范围并复查，原有依赖版本保持一致。`main.k` 无缓存验证中各函数的证明结果与打包时逐字节一致。`make -o verify check` 复查分层、台账和离线检查。隔离套件固定使用[已构建的测试程序](../build/audit/assoc-baseline.sha256)，向 `make test-isolated` 逐项传入 `-o build/<测试名>`，避免混入后续源码。隔离目录起初遗漏项目 README，文档扫描用例[首次失败](../build/audit/assoc-suite-first.log)，补齐同一份 README 后重跑全部测试。

另用 `k lock` 解析清单中新增的 `ktrade_core`、`kense_plugin_protocol` 和 `ktrade_render`，原四个包的提交没有变化。20:26 的[工作区检查](../build/audit/assoc-current.log)通过 `k check --locked --offline main.k` 和无缓存验证。4272 个函数共 6518 条义务，编译器证明 5845 条、内置 SMT 证明 673 条，涵盖全部 411 条指定后置条件，另有 239 个 FFI 假设。[重新构建并运行五个相关入口](../build/audit/assoc-integrated-tests.log)复核通配符、文件关联、配置、真实扩展宿主与信任切换。上述签名包和 44 项回归覆盖文件关联改动。

20:32 [复查后续工作区](../build/audit/assoc-recheck.log)。`k check --locked --offline main.k` 通过。K v0.9.3 关闭缓存后复核主程序 4639 个函数，7243 条义务中 6542 条由编译器证明、701 条由内置 SMT 证明，包含该时点全部 418 条指定后置条件。另有 244 个 FFI 假设。此次只复查主程序。20:29 之后并行加入的 KTrade 界面和新增的专项测试不在前述签名包和 44 项运行范围内。

本次在原外接盘的隔离目录运行，LLDB 启动了实际子进程并写出正确参数，调试线程接收了三次断点变更。此前启动超时的根因仍未确认。两次失败和改用系统临时目录对照的记录见 `build/audit/theme-suite-first.log`、`build/audit/theme-suite-second.log`、`build/audit/theme-suite-local.log` 和[进程采样说明](workspace-safety.md#dap_worker)。

| 测试 | 当前结果 |
| --- | --- |
| 文件关联 | 新增配置、通配符与语言规则三个入口，控制器和真实扩展宿主用例也已通过，见[文件关联验证](#file_associations) |
| 应用回归 | 29 组通过 |
| LSP、DAP 和扩展集成 | 50 项通过 |
| UI 组件 | [302 项通过](../build/audit/assoc-suite.log)，含同帧字形配色、齿轮直达、键盘预览与确认、Esc 还原、后台补帧、父目录关联、选择“无”、重新启用 Material 和展开目录 |
| Bombadil 离线 | 10 个随机种子、4222 帧，检查滚动隔离、命令面板和主题切换 |
| 图标资源 | [13411 条关联检索通过](../build/audit/assoc-assets.log)，1263 张图像均成功解码并含可见像素 |
| Seti 专项 | [两套固定版本](../build/audit/assoc-parity.log)的 381 和 383 个字形定义全部可见，176 次名称匹配、混合主题 3 张目录图像和卸载回归通过 |
| VSCode Icons 专项 | 1664 张图像中 1656 张含可见像素，8 张含脚本或链接标签的图片按预期回退。上轮 10 份异常报告均被拒绝。见[整包复查](../build/audit/assoc-iconpack.log)和[异常输入](../build/audit/art-negative.log) |

各项存在交集，不作合计。可选的 Bombadil 六个扩展联网安装与激活流程未启用。实际 VSCode Icons 和两套 Seti 的安装与卸载另行验证。桌面测试另行查询真实 Open VSX 服务。

### 额外的调试模式检查

本轮用 `--debug --no-bce` [重跑三个新增测试](../build/audit/assoc-debug.log)，配置写回、语言选择、缓存和通配符用例都通过。调试构建的运行时边界检查与静态验证分开执行。

上轮用[字体主题调试构建](../build/audit/seti-debug.log) 重跑混合字体、透明度、名称解析、路径边界、重装和两个 VSIX 包。各项均通过。

上轮的[调试构建](../build/audit/art-pixels.log) 通过了非等比描边、文字继承、元数据、13 张真实图像及 8 张禁止加载的图像测试。

此前用 `--debug` 重跑工作线程测试和真实 VSIX 安装、加载、卸载流程。75 张图像分批加载、重复切换、满队列退出和 5 轮复杂图案计时均通过。见[线程与安装复测](../build/audit/async-worker-stress.log)。

更早的调试构建中，7 个图标测试程序均通过，覆盖 `file_icons`、`icon_assets`、`installed_icons`、`icon_blur`、`icon_css`、`icon_refs` 和 `icon_effects`。实际安装和卸载在修复管道读取后又用调试构建连续跑了 5 次。记录见 `build/audit/artwork-debug.log` 和 `build/audit/svg-vsix-debug.log`。

**尚未解决的依赖问题。** 此前使用 `k build --debug` 编译的 `bombadil_e2e_test.k` 在 KUI 的 `engine/path.k` 第 175 行因浮点数转整型时损失精度而停止。独立程序 `build/audit/kui_arc.k` 仅调用 KUI 构造一个四分之一圆，常规模式生成 14 段，调试模式在相同代码行停止。日志见 `build/audit/themes-debug.log` 和 `build/audit/themes-kui-arc.log`。当前锁定 KUI 提交 `b5ff13b0976b`，未修改包缓存或锁文件。后续需由 KUI 明确弧线分段取整规则，并在发布依赖后复验完整调试构建。

## 文件关联基线桌面与构建实测

使用默认 C 后端构建 `k build --locked main.k -O2`，经 macOS 本地临时签名。`codesign --verify --deep --strict build/KStudio.app` 通过。签名后主程序的 SHA-256 为 `9acfb19b8a95190668f0e2a847bb0913716c09db8f230697877c0477b79a92a6`。包内扩展宿主、Material 许可与源码逐字节相同。

| 场景 | 实测 |
| --- | --- |
| GPU 冒烟 | 35 个场景 |
| 无窗口桌面桥 | 40 次操作，184 帧，Open VSX 实时查询返回 24 条 |
| macOS 可见窗口和辅助功能 | 1280 × 820，40 次操作，706 帧，Open VSX 实时查询返回 24 条 |
| [文件关联](#file_associations) | 受限、信任两种状态和浅色、深色两种外观共 60 次取样通过，覆盖工作区扩展启用条件、路径规则和模式按钮颜色 |
| [Seti 字体主题](#icon_font) | 两个临时项目各含 3 个目录和 23 个根层文件，均在浅色、深色下逐行核对。缓存累计数量为 23、45，Seti folder 为 25、48 |
| [状态栏](../build/audit/assoc-green.log) | 用临时样例项目分别加载未授权和已授权配置。两种外观下左下角的受限模式均为蓝底，已信任均为绿底。见已信任状态的[浅色](../build/audit/seti-trusted-light.png)和[深色](../build/audit/seti-trusted-dark.png)窗口。另在 UI 测试里实际点击确认、取消和撤权 |
| Material 和 VSCode Icons 主题 | 临时项目含 11 个目录、14 个文件，核对两种外观下的资源树、标签和面包屑 |
| VSCode Icons 复杂图案 | 用 `--icon-effects` 打开 10 个目录、13 个文件，核对 .gemini、cargo、docs、Krita、Vite 和 Vitest 等图标 |
| VSCode Icons 新恢复图案 | 用 `--icon-artwork` 打开 3 个目录和 15 个文件，含作为对照的 main.k。两种外观的 18 个图标区域各有可区分的像素，左下角受限模式均为蓝底 |
| [实际磁盘根目录](../build/audit/explorer-volume.png) | 停在欢迎页，0 个自动打开的文件，深浅主题切换通过 |
| JS 扩展宿主 | 四次交互都返回取消，没有自动提交首个选项或默认输入 |

两种外观都等到待处理请求清空后再截图。常规 VSCode Icons 样例和复杂图案样例累计缓存均为 22、27 张扩展图案，新样例为 17、20 张，Material 为 0、0 张。见[桌面回归](../build/audit/assoc-desktop.log)、[打包与冒烟](../build/audit/assoc-app.log)和[扩展宿主](../build/audit/assoc-host.log)。

在 1280 × 820 的两倍像素密度屏幕上做[逐像素比较](../build/audit/assoc-diff.log)。上轮 12 张 Material、VSCode Icons 和两套 Seti 的窗口与本轮逐张相同。两套 Seti 的 23 个文件图标区域在同一外观下逐项相同，每个文件区域都有可区分的图案或颜色。三个目录图案有差异，Seti 本身没有文件夹定义，使用内置 Material 的 assets、docs 和 src 专用图标。Seti folder 使用相同的收起图案和单独的展开图案。图标文件中两种外观共用 `_todo`，切换到深色后新增 22 个文件定义。另存[本轮 16 张图标截图摘要](../build/audit/assoc-images.sha256)。自动化没有覆盖完整读屏体验和全部键盘导航。

## 历史记录

前两轮的验证记录保留在下方。当前包的校验值和运行数据以上方本轮结果为准。

<details>
<summary>查看早期构建和性能记录</summary>

### 上轮自动化回归

`make test-isolated` 逐个运行 21 个测试程序，全部通过。包括 29 组应用测试、50 项语言服务和调试扩展检查、272 项界面交互检查。离线 Bombadil 检查 10 个种子和 4222 帧。各组存在重叠，不合并计数。LLDB 启动了真实子进程，未实测附加到外部进程。关键日志在 `build/audit/review-suite-final.log` 和 `review-check-all.log`。

| 修复前复现 | 本轮核对 |
| --- | --- |
| 重命名覆盖已有文件 | 源和目标内容均保留，重命名目录后打开的子文件跟随新路径 |
| 外部重载后旧格式化结果覆盖磁盘 | 真实 K LSP 延迟回复被丢弃，编辑器和磁盘保留外部改写的 99 |
| 解决冲突截断长行且无法撤销 | 三种处理均保留长行、CRLF 和既有历史，冲突解决可单步撤销 |
| 深层目录变化无法发现 | 工作线程识别外部增删改名，折叠目录再打开会重新读取 |
| 全部替换只覆盖前 500 处 | 从第二页确认后完整写入 520 处，撤销逐字节恢复。超限时拒绝批量操作 |
| 切换工作区后任务仍跑在旧目录 | 两种 Shell 均写入新目录，原交互会话保持独立 |

### 上轮桌面与构建实测

2026-12-26，打包后运行 `codesign --verify --deep --strict build/KStudio.app`。使用 macOS 本机临时签名，包内 `Contents/MacOS/KStudio` 的 SHA-256 为 `b92660fec150e2cfa376a19e06d6c1260246e21fd1abad87bddbaa7ce7962ed1`。测试使用真实 Open VSX 服务，未安装第三方扩展。

| 运行场景 | 结果 |
| --- | --- |
| GPU 渲染 | 35 个场景 |
| 无窗口桌面桥 | 40 次操作，219 帧，返回 24 条 Open VSX 结果 |
| 可见窗口及 macOS 辅助功能 | 1280 × 820 窗口，40 次操作，747 帧，返回 24 条 Open VSX 结果 |
| 实际卷根目录 | 17 个可见条目，未自动打开隐藏文件和锁文件 |

包内扩展宿主已与源码逐字节比对。桌面和验证日志位于 `build/audit/review-desktop-final.log`、`review-explorer.log` 和 `native-verification.log`。本地构建目录可清理，复测命令见本文开头。

#### 上轮大文件渲染复测

运行 `make bench`，每组 120 帧。先保留并行编译负载测一次，再于 KStudio 二进制编译完成后连续测三次。后者仍有后台类型检查及回归测试。单位为毫秒，超时列为超过 8.33 毫秒的帧数。

| 负载 | 工作台均值 | 工作台峰值 | 工作台超时 | 50001 行均值 | 50001 行峰值 | 50001 行超时 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 并行编译中 | 1.99 | 4.54 | 0 | 8.01 | 39.54 | 32 |
| 复测 1 | 1.46 | 2.33 | 0 | 5.35 | 12.75 | 30 |
| 复测 2 | 1.41 | 2.63 | 0 | 5.24 | 13.41 | 30 |
| 复测 3 | 1.54 | 2.76 | 0 | 5.49 | 16.90 | 30 |

[测试入口](../main.k) 中每 4 帧插入一个字符且每帧滚动 12 行。计时从 UI 帧开始，到提交 GPU 渲染为止，未包括插入字符本身和等待屏幕显示的时间。三轮都有 30 帧超时，仅凭总数不能判定慢帧是否就是输入帧。后续可在 `rebuild_lex_states`、折叠缓存、布局和渲染处分别取样，按输入帧和纯滚动帧分组。日志见 `build/audit/review-bench.log` 和 `review-bench-repeat.log`。

### 前一轮自动化回归

`make check` 通过分层检查、台账检查、证明和类型检查。最终的 `make test-isolated` 顺序执行 16 个测试程序并通过，包括 8 项原始问题回归、29 组应用测试、50 项语言服务及调试扩展测试和 198 项界面检查。各组在场景上有重叠。离线 Bombadil 检查了 10 个随机种子和 4222 帧。真实 Git、ripgrep、K LSP、K DAP、LLDB、PTY、JS 宿主和桌面实测提供运行证据。

前一轮运行的详细日志位于本地构建目录的 `build/audit/test-current.log`、`dap-retest.log`、`app-current.log`、`render-current.log`、`bridge-current.log` 和 `window-current.log`。清理构建目录后可按本文开头的命令复测。

### 前一轮桌面与构建实测

使用 `k build --locked main.k -O2` 的默认 C 后端打包 macOS arm64 应用，`codesign --verify --deep --strict` 通过。签名为本地 ad-hoc 签名。包内扩展宿主与源码逐字节一致。签名后主程序的 SHA-256 为 `db9956a132d42c346f1e1120b8d82ff7427c9c6d6197464e613de9cf1b82d47d`。未安装到系统应用目录。

| 场景 | 实测结果 |
| --- | --- |
| GPU 冒烟 | 35 个场景，36 张 2560 × 1600 截图。主题切换包含正反两张 |
| 无窗口桌面桥 | 40 次操作，206 帧，Open VSX 实时查询返回 24 条 |
| macOS 窗口与辅助功能 | 1280 × 820 窗口，40 次操作，672 帧，Open VSX 实时查询返回 24 条 |
| 工作台 120 帧 | 平均 3.35 ms，最大 37.41 ms，9 帧超过 8.33 ms |
| 50001 行输入和滚动 120 帧 | 平均 4.61 ms，最大 43.31 ms，14 帧超过 8.33 ms |

性能为本机单轮测量，运行时有其他构建任务。窗口检测与自动操作没有覆盖读屏体验、键盘可达性和全部辅助功能。扩展试验使用临时创建的测试扩展，未执行自动下载安装第三方扩展的可选联网 Bombadil 套件。

调试器子进程曾间歇性未写出预期结果，详见[诊断和连续复测记录](workspace-safety.md#dap_worker)。另行尝试 `--debug` 时遇到 KUI `engine/path.k:175` 的小数转换问题，`--backend native` 编译界面时遇到编译器 `mc_lower.k:839` 的越界问题。这两个模式未通过。默认 C 后端的运行测试以及 K 内置证明器的验证结果分别记录。

</details>

调试器子进程曾间歇性未写出预期结果，详见[连续复测记录](workspace-safety.md#dap_worker)。完整界面的 `--debug` 与 `--backend native` 模式此前均有失败，未在本轮通过整应用验收。

## 稳定版切换

以下是历史切换快照，已被当前 Kense OS release-gate 取代。历史记录曾显示 367 条适用单元缺少完整验收。当前 `build/audit/release-gate-kense-os-signed-kap-graphics-current.log` 已报告 441 个适用单元 verified，outstanding 为 0。本轮未切换发布通道、迁移旧用户数据或替换已安装的 Rust 应用。直接 Rust 二进制视觉对照仍是已知限制，见文首说明。

## hot_exit_recovery_notice_slice

热退出备份原本会在启动阶段自动恢复脏文档，但恢复结果没有用户可见的摘要。`AppState.pending_hot_backup_notice` 记录本次启动实际恢复的文档数量，闪屏结束并进入工作区时显示本地化通知，通知只消费一次。无备份、无头模式和恢复数量为零时不产生提示，现有磁盘基线保护和保存后删除备份语义保持不变。

`tests/hot_exit_notice_test.k` 用减少动画的真实启动状态覆盖通知文本、工作区切换、一次性消费和显示时限。专项 native verify 使用 `app_controller::tick_splash` 入口，避免把 UI 证明扩大到无关渲染代码。异常终止检测、用户主动选择恢复或丢弃，以及 Kense OS 原生窗口提示仍保留在 `platform/backup` 的 P1 验收范围。

## editor_contrib_features

`src/domain/text_buffer.k` 现在提供独立的词组边界移动、智能选择扩展、选区原地替换、粘贴替换、光标撤销恢复、Markdown 段落标题识别、Unicode 隐藏字符计数和异常换行计数。`src/application/app_controller.k` 将 Ctrl+Alt+方向键接入词组移动。`tests/editor_roundtrip_test.k#test_editor_contrib_features` 在真实 K 文本缓冲区上覆盖 ASCII 驼峰、下划线和数字边界、中文替换、多行粘贴、undo/redo 光标位置、U+2028/U+2029/U+0085、双向控制字符、零宽字符、BOM 以及标题层级。

专项命令 `k check --locked --offline tests/editor_roundtrip_test.k`、`k verify tests/editor_roundtrip_test.k --only text_buffer:: --no-cache --solver builtin --stats` 和 `make build/editor_roundtrip_test && ./build/editor_roundtrip_test` 均通过。专项 verify 记录为 K v0.9.3，`functions=128`、`obligations=299`、`compiler_proved=256`、`smt_verified=43`、`counterexamples=0`、`unknown=0`、`failed=0`。证据覆盖编辑器域逻辑和本机运行时，Kense OS 窗口级拖放、系统剪贴板历史和语言服务消费仍未由本节声明覆盖。

## url_contract

`src/infrastructure/platform_adapter.k#is_http_url` 集中约束 URL 入口只接受 `http://` 和 `https://`，`open_url` 复用同一检查后才进入原生平台桥。`tests/platform_adapter_test.k#test_url_contract` 覆盖两种允许协议及 `file`、`javascript` 拒绝路径，平台能力矩阵测试继续确认非 macOS 原生 URL 行为 fail closed。

## keyboard_layout

`src/infrastructure/gpu_host.k#normalize_key_name` maps platform scancode names to the logical punctuation keys consumed by the IDE shortcut dispatcher. `tests/kstudio_app_test.k#test_wave1_dialog_workspace_settings_and_symmetric_layout` covers comma, grave, backslash and slash mappings while the full keyboard path remains exercised by the headless UI suite.

## editor_caret_operations

`src/domain/text_buffer.k#transpose_characters` implements one-step UTF-8-safe transpose around the caret, rejects non-empty selections, records one undo snapshot, and keeps the caret after the swapped codepoints. Ctrl/Cmd+T is routed through `src/application/app_controller.k#handle_keyboard`. `tests/editor_roundtrip_test.k#test_editor_contrib_features` covers ASCII, a multibyte character, undo and selection rejection.

## editor_line_operations

The pure K buffer now has a focused regression for line selection, copying, duplication, deletion and undo. `tests/editor_roundtrip_test.k#test_editor_contrib_features` exercises a UTF-8 line and verifies that line operations preserve full text and one-step history. The behavior is implemented by `src/domain/text_buffer.k#select_line_at`, `#duplicate_current_line`, and `#delete_current_line`.

## workspace_policy

`src/domain/workspace_policy.k` provides the pure K gates for extension code, trusted shell commands, inherited file icon settings, backup document keys, bounded JSON replacement and worker dispatch. `tests/workspace_safety_test.k#test_policy_contracts` exercises allow and deny cases. Native verification of the policy entry points passed with K v0.9.3, 7 functions and 17 obligations, all 17 SMT-Verified with zero unknown or failed results.

## editor_word_highlighter

`src/domain/text_buffer.k#word_highlight_spans` derives the ASCII word at a UTF-8 caret and reuses whole-word search to return bounded decoration spans across the buffer. `tests/editor_roundtrip_test.k#test_editor_contrib_features` checks repeated matches, line and byte ranges, and rejects the `food` prefix as a separate word. The API is UI-independent and can be consumed by the editor decoration layer.

## editor_core_acceptance

`src/domain/text_buffer.k#find_matching_bracket` 复用带契约的 `bracket_is_open` 和 `bracket_matches`，在 200 行有界窗口内保持混合括号栈，并跳过单引号、双引号、反引号、行注释和块注释。`test_editor_core_acceptance` 同时覆盖纯 K 的整词查找替换、行注释往返、自动缩进、多行缩进和撤销、折叠往返、括号定位以及 UTF-8 多光标去重。`test_phase_g_editor_terminal_and_lsp_parity` 提供控制器集成路径，`editor-core-acceptance-check.log`、`editor-core-acceptance-run.log` 和 `editor-core-contract-verify.log` 保存本轮命令证据。

专项 verify 使用 K v0.9.3，`functions=128`、`obligations=301`、`compiler_proved=256`、`smt_verified=45`、`counterexamples=0`、`unknown=0`、`failed=0`。括号辅助函数的两个精确后置条件均为 SMT-Verified。折叠核心路径由 `text_buffer::toggle_fold_at`、折叠缓存和编辑器验收覆盖，状态在编辑、撤销和重做后保持一致。查找替换的完整正则方言、块注释快捷键和多光标矩形选择仍记录在 `editor/contrib/find`、`editor/contrib/comment` 和 `editor/contrib/multicursor` 的 gap 字段中，折叠语义提供器、持久化和跨视图导航仍待补齐。

## editor_state_slice

编辑器基础切片使用 `TextBuffer`、文档快照和 `ide_editor` 的真实路径覆盖长行读取、UTF-8 边界、完整行编辑、分栏和标签切换、保存、撤销重做、锚点选择及折叠。`tests/safe_edit_e2e_test.k#test_full_line_edits_and_history`、`tests/editor_roundtrip_test.k#test_editor_core_acceptance` 和 `tests/editor_anchor_select_test.k` 共同验证磁盘内容、编辑历史和光标状态。该证据用于 P2 `editorState`、`editor/browser`、`editor/common`、`platform/editor`、`workbench/contrib/codeEditor`、`workbench/parts/editor`、`workbench/services/editor`、`workbench/services/model`、`workbench/services/textmodelResolver` 和 `workbench/services/textresourceProperties` 的核心切片。

完整视图状态持久化、按列导航和扩展装饰器仍保留在对应台账 gap 字段。文本模型边界由已有 `text_buffer` 合约和 `editor-core-contract-verify.log` 覆盖，真实 UI 交互由 `ui-e2e-ide-only-run.log` 覆盖。

## ide_only_mode

`src/domain/workspace.k#normalize_workspace_mode` 带有 `result == MODE_IDE` 的原生后置条件。启动、配置读取、进入工作区、拖放打开文件、自动化旧切换命令和具名布局应用都会调用该归一化入口。`src/interfaces/ide_view.k` 不再渲染模式切换器，`main.k` 不再导入 Agents 视图，冒烟场景也只生成 IDE 工作区截图。`tests/ide_only_mode_test.k` 覆盖旧配置写回、启动默认值、工作区进入、旧具名布局和拖放文件，UI Every-Component E2E 另行断言 Agents 控件不存在。

纯 IDE 策略专项验证为 K v0.9.3，历史专项记录保留在 `verify-ide-only-mode.log`。本轮进一步停止 `init_app` 对旧 automations/Wiki 数据的启动扫描，并从生产图形循环移除 Agents/IDE mode morph。文件夹切换也不再发现或恢复旧 automations、Wiki 和 Agent CLI 状态，测试先注入非零旧 harness 计数再验证清零。`build/audit/ide-only-mode-current.log` 验证旧配置写回、启动、工作区进入、旧具名布局、文件夹切换和拖放文件，`build/audit/ide-only-mode-verify.log` 覆盖 3,841 条 obligation，其中 2,838 条 compiler-proved、1,003 条 SMT-verified，failed、unknown、counterexamples 均为 0。受影响的 `app_controller::init_app` 单入口 verify 见 `build/audit/ide-only-init-app-verify.log`，29 条 obligation 全部 compiler-proved。`build/audit/release-gate-ide-only-current.log` 重新确认 441 个适用单元全部通过。

## anchor_select_slice

`tests/editor_anchor_select_test.k` 现在覆盖跨行拖选、反向拖选、清除后重新建立锚点、UTF-8 中间字节吸附、选区替换后的文本撤销，以及 `app_controller::set_editor_cursor_from_click` 的 Shift 拖选控制器路径。`anchor_select_to` 的非负目标行列要求和 `snap_utf8_boundary` 的边界保护参与专项编译检查。`anchor-select-check.log`、`anchor-select-build.log` 和 `anchor-select-run.log` 记录 K check、隔离二进制构建和运行结果。

## font_zoom

`ide_state::clamp_editor_font_size` 以纯 K 约束编辑器字体缩放到 11–22px，设置视图和应用偏好路径复用该值。`tests/font_zoom_test.k` 覆盖下界、默认值、上界和 tab size 2/4/8，`tests/kstudio_app_test.k#test_phase6_sidebars_panel_and_settings_kui` 覆盖设置面板消费。专项 verify 使用 K v0.9.3，`functions=41`、`obligations=60`、`compiler_proved=2`、`smt_verified=58`、`counterexamples=0`、`unknown=0`、`failed=0`，运行证据为 `build/audit/font-zoom-run.log`。

## scroll_locking

`ide_state::output_lock_end` 以纯 K 计算输出面板应显示的前缀。启用锁定并且捕获长度有效时保持捕获长度，未启用、长度为零、长度过期或输出为空时回退到当前输出。`ide_panel::render_bottom_panel` 使用该函数切片输出并显示冻结提示。`tests/scroll_lock_test.k` 覆盖冻结、失效和空输出路径，`tests/kstudio_app_test.k#test_phase6_status_pickers_notifications_and_palette` 覆盖真实底部面板渲染。专项 verify 使用 K v0.9.3，`functions=1`、`obligations=4`、`compiler_proved=1`、`smt_verified=3`、`counterexamples=0`、`unknown=0`、`failed=0`，证据为 `build/audit/scroll-lock-verify.log` 和 `build/audit/scroll-lock-run.log`。

## long_lines_helper

`text_buffer::large_file_shape` 以纯 K 契约集中定义 20 MiB、50000 行和不完整载入的 large-file 判定，`load_text` 使用同一入口设置模式。`tests/long_lines_test.k` 覆盖阈值边界、50000 行文档加载和完整序列化往返，`tests/safe_edit_e2e_test.k#test_large_buffers` 继续覆盖 300001 行编辑、撤销、超限粘贴拒绝和不可保存保护。专项 verify 使用 K v0.9.3，`functions=1`、`obligations=3`、`compiler_proved=2`、`smt_verified=1`、`counterexamples=0`、`unknown=0`、`failed=0`，运行证据为 `build/audit/long-lines-run.log`。

## configuration_resolver

Rust 台账要求启动任务并核对输出和退出状态。纯 K 的任务解析器展开工作目录中的 `${workspaceFolder}`，调试配置解析器支持 `${file}`、`${fileBasename}` 和工作区变量。没有改写 Shell 命令或普通参数。`tests/configuration_resolver_test.k` 核对中文、空格、256 字节、缺少当前文件和无效目录变量。隔离运行 `tests/task_isolation_test.k` 复核真实 sh 和 zsh、任务退出码、子目录输出文件、工作区边界与调试目标重载。日志为 `build/audit/resolver-run.log` 和 `build/audit/resolver-pty.log`。

K v0.9.3 执行 `k verify tests/configuration_resolver_test.k --no-cache --solver builtin --stats`。331 个函数、259 条义务，20 条编译器证明和 239 条 SMT 证明，异常计数为零，write_stdout 为 1 项 FFI 假设。task_directory_allowed、task_selection_current、launch_value_fits 证明路径容量、任务一致性和文件上下文条件。文本替换和进程效果由测试覆盖。见 `build/audit/resolver-verify.log`。

## quick_input_keyboard

Rust 台账要求从键盘打开、过滤、选择、执行与取消。平台层由 picker_row 约束空结果与合法行范围，查询改变时重置选择和延迟确认。服务层 cancel_quick_pick 恢复编辑器焦点并撤销待执行的 Return。只在鼠标移动时用悬停行更新键盘选择。

`tests/ide_keyboard_session_test.k#test_picker` 用 Cmd+Shift+P 打开，输入查询，连续 Down/Up 后缩窄到缩略图命令。Return 只切换缩略图。第二次在渲染前按 Return、Esc，确认自动换行保持原值，焦点回到编辑器。Cmd+P 追加验证 :2 和 @one 跳转，符号为测试注入。`tests/snippet_test.k` 包含空列表和 700 行边界。picker_row 的原生合约见 [状态验证](#language_slice)。

同一套键盘断言在非 debug 构建通过，见 `build/audit/keyboard-release-run.log`。命令为 `CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/ide_keyboard_session_test.k -o build/ide_keyboard_session_test` 和 `python3 -B scripts/run_isolated.py ./build/ide_keyboard_session_test`。仅本次测试关闭 C 优化，调试版 KUI 浮点转换限制仍存在。

## panels_contracts

下列增量以 K v0.9.3、运行时 2cc3ef25422c 验证。日志路径相对 build/audit。每个命令均附加 `--no-cache --solver builtin --stats`。

| 验证入口 | 生产函数及覆盖规则 | 函数 | 义务 | 编译器 | SMT | FFI 假设 | 日志 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | --- |
| k verify src/domain/ide_state.k | history_target 前进和后退边界、commit_diff_ready 发布条件、next_output_channel 通道循环、output_lock_end 可见范围 | 67 | 99 | 0 | 99 | 0 | history-domain.log |
| k verify tests/safe_edit_e2e_test.k --only k_tools:: | diagnostic_range_valid 非空、字节范围和容量 | 47 | 154 | 135 | 19 | 31 | panels-tools.log |
| k verify tests/document_safety_test.k --only document_store:: | can_close 保存失败保留、response_current 文档身份和修订号、after_close 索引 | 19 | 56 | 9 | 47 | 151 | panels-close-verify.log |

三组失败、反例、空泛、弱规格、unknown 均为零，未见超时。专项结果与主入口有重叠。解析器对齐、UI 事件、文件系统与进程效果仍靠执行测试。编译测试使用 `CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/<name>.k -o build/<name>`，运行使用 `python3 -B scripts/run_isolated.py ./build/<name>`。O0 仅用于测试。panel_ranges_test 单独覆盖跨行 CRLF、多个诊断、非法标记、中文和通道绕回。见 panel_ranges_test-run.log。

复跑既有隔离二进制 document_safety_test、trust_controller_test、git_integrity_test、safe_edit_e2e_test 和 workspace_query_test。日志为 panels-close-run.log 与 panels-<name>.log。搜索范围和替换事务通过，但没有据此提升 P5 的 searchEditor 或 multiDiffEditor。

## compiler_navigation

Rust 工作流要求在编译失败后由问题树打开错误范围。纯 K 解析器读取源码与 ^~ 标记，保留用于比对的原行，拒绝截断的超长文件名。树、表格与下一问题共用 open_diagnostic。测试使用实际 k check 编译未定义 missing_name 的临时 bad.k，然后打开 other.k，按实测控件位置点击问题树。验证回到 bad.k 的第二行并只选中 missing_name。改写选区后切换表格再次点击，脏内容保持、过期选区清除。见 [专项验证](#panels_contracts) 和 build/audit/panel_navigation_e2e_test-run.log。

## output_channels

Rust 工作流要求运行命令并切换通道和过滤。真实 k check 产生输出，另为 Git 和更新通道注入测试文本。通过 KUI 点击验证三通道轮转，Git 冻结期间追加内容不可见，切入含中文的更新通道后不沿用上一通道的长度。输入 SE 只留下 second line，清除 Git 保留更新和编译器内容。手动启动 K 工具重置通道和锁。见 [专项验证](#panels_contracts) 及 build/audit/panel_navigation_e2e_test-run.log。

## file_navigation_history

Rust 台账分别涉及文件导航和 Git 历史。tests/history_navigation_test.k 的 test_history 经 Ctrl+-、Ctrl+Shift+- 进入生产键盘处理器，检查脏标签、行位置、选区清理、相邻去重、新分支裁剪、48 条上限及磁盘未变。导航前后都验证索引，恢复到主编辑器并清空过期选区。

test_timeline 在临时 Git 仓库创建三个提交，排除另一文件的无关提交，分别显示最新与最早差异。无效版本保留原哈希、路径与差异，磁盘仍是最新文本。Git 成功并产生可显示行后才更新界面。工作区本身无 Git 元数据，测试仓库独立创建。日志见 build/audit/history_navigation_test-run.log，合约见 [专项验证](#panels_contracts)。

## dirty_dialog

Rust 工作流为修改文档后关闭，先取消再保存。tests/ui_e2e_every_component_test.k 的 test_dirty_dialog 通过真实按钮边界点击取消，核对脏页与磁盘原文。第二次在确认期间修改内容，旧确认不能写入。第三次新确认后精确核对两次修改均已写盘、标签关闭且待关闭集合清空。既有 test_close_set 和 test_read_only_disk 还覆盖只读、冲突、切换工作区和退出。KUI 全组件结果 321 通过、0 失败，见 build/audit/panels-ui-run.log。最终源码重建后再跑同一套 321 项均通过，见 bindings-ui-run.log。模态中的自定义按键另见 [按键复测](#keybinding_conflicts)。保存与关闭合约见 [专项验证](#panels_contracts)。

## settings_scopes

Rust 工作流为搜索设置并切换个人与工作区范围。测试键入 editor.fontsize，确认只显示字号行、切换范围保留查询。工作区加大字号后通过生产读取器核对 15，切回用户范围后清空查询，设置制表宽度 2。复读用户文件并逐字节核对项目配置未变。初版测试假设新文件必用点号键名，实测存储模块兼容两种键名，改为校验读取后的值。见 build/audit/preferences_scope_test-run.log 和 panels-trust_controller_test.log。主入口 save_to_workspace 证明无工作区不写项目、自动保存与显式设置选择的分流。

## keybinding_conflicts

Rust 工作流要求编辑、触发冲突、重启后检查。原录制器报告覆盖却保留旧命令在前。纯 K assign_binding 在保存和旧文件加载时统一处理，最近的有效项获胜，保留无关顺序。先原子保存再发布，写失败保留旧映射。无效编号、缺失编号和超过 32 字节的按键不再截断或误指向命令 0。模态对话框优先处理事件。

隔离执行 keybindings_export_test 检查有效边界、冲突、旧文件重复项、导出字节。keybinding_session_test 录入 Ctrl+Alt+K、触发侧栏、改绑面板、检查冲突提示并取消下一次录制。重新初始化 AppState 读取同一磁盘配置，按键只切换面板。弹窗期间快捷键被拦截。设置目录改为普通文件后检查错误及内存和原文件保持。测试以 --restart 启动独立子进程，子进程不重新录制绑定，直接读取临时配置并执行按键。见 build/audit/keybindings_export_test-run.log 和 bindings-restart-run.log。

K v0.9.3 初次在存储模块跨命名空间引用 KCMD_COUNT 产生 2 条 unknown。将 binding_fits 和 keep_binding 合约移至声明该常量的 ide_state 模块。执行 k verify src/domain/ide_state.k 和 k verify tests/keybindings_export_test.k --only kense_storage::，均附加 --no-cache --solver builtin --stats。前者 69 函数 103 条 SMT 通过，后者 47 函数 11 条通过（4 条编译器、7 条 SMT，9 项外部假设）。最终异常和 unknown 均为零。见 bindings-storage-initial.log、bindings-domain.log 和 bindings-storage.log。合约覆盖编号、容量和保留条件，加载顺序和原子写入效果由运行测试校验。

## restart_layout

按 Rust 台账的两个工作流分别检查切换项目后的恢复和切换视图后的拖动。tests/workspace_restart_test.k 的父进程在隔离目录中顺序运行 --prepare 和 --restore 两个子进程。第一个打开 first、second 两个不同项目，打开两个标签、固定首个标签，光标置于第二个文件的第 2 行字节列 4，切到搜索。验证模态框禁止拖动后向生产处理器投递 MouseDown、MouseMove、MouseUp，得到 312 像素主侧栏与 260 像素底部面板。写入真实配置后模拟旧工作区的右面板开启位。

第二个进程以 start_workers=true 初始化并停止真实工作线程，检查项目、1280 × 800 窗口配置、制表宽度 8、标签顺序、固定状态、活动标签、光标、搜索视图、输出面板及两处尺寸。旧右侧面板强制关闭。该测试覆盖恢复到控制器的状态，不代表系统创建的真实窗口几何或原生鼠标光标。

K v0.9.3 执行 k verify src/domain/workspace.k --solver builtin --stats --no-cache，23 函数、46 条 SMT 全部通过，含 clamp_sidebar_width、clamp_bottom_panel_height、close_removed_secondary_panel。窗口尺寸另见 ide_state::clamp_win_dim。日志为 build/audit/restart-workspace-verify.log、workspace_restart_test-run.log 和 restart-*_test.log。初次链接缺 SDL 光标符号，显式引用已声明的 gfx 包后，冷缓存需先执行 k build --locked -O2 tests/workspace_restart_test.k -o build/workspace_restart_test。使用 python3 -B scripts/run_isolated.py ./build/workspace_restart_test 运行。缓存就绪后按默认测试配置执行 k build --locked --offline tests/workspace_restart_test.k -o build/workspace_restart_test 并再次隔离运行通过，见 build/audit/restart-final-offline.log。不以计时值作为性能结论。


## views_actions_contracts

K v0.9.3，runtime 2cc3ef25422c。恢复选择器后运行 `k check --locked --offline main.k` 成功，见 build/audit/actions-check.log。较早的 palette-check.log 和 palette-verify.log 记录编辑期间 cmd_q 作用域缺失，不能作为通过证据。以下为最终源码的 `k verify <entry.k> --no-cache --solver builtin --stats` 结果。各入口覆盖范围重叠。

| 入口 | 函数 | 义务 | 编译器 | SMT | FFI 假设 | build/audit 日志 |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| src/domain/workspace.k | 25 | 51 | 0 | 51 | 0 | views-domain.log |
| src/domain/ide_state.k | 75 | 122 | 0 | 122 | 0 | palette-domain.log |
| main.k | 4483 | 6851 | 6037 | 814 | 239 | actions-verify.log |

三次验证的 counterexamples、vacuous、weak_spec、unknown 和 failed 均为零，未报告超时。逐函数核对如下。

- primary_view_visible 的两条后置条件限定重按已打开视图才折叠。displayed_view 的三条条件限定有效范围、固定视图和悬停预览。is_primary_input 的三条条件覆盖搜索、编辑器和终端的焦点归属。
- outline_kind 六条条件覆盖函数、类型、枚举、常量及其他种类的边界。valid_outline_line 排除负数和越界行。document_store::response_current 比较文档 ID 和修订。apply_outline_response 的插入排序循环包含位置不变量，编译器验证索引和递减，文件路径切片仍有运行时保护。排序结果、响应到达顺序和真实绘制不能由边界证明推出。
- palette_command 七条条件覆盖五个共享命令与其余索引，palette_available 四条条件覆盖编辑器、批量替换、文件夹和索引边界。show_terminal_after_toggle 只在终端可见时收起。字符串匹配、图标形态、命令标签、快捷键注册及系统进程不在这些合约的证明范围内。
- `CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/views_outline_test.k -o build/views_outline_test` 后运行 `python3 -B scripts/run_isolated.py ./build/views_outline_test`。测试六乘六视图组合、无效预览、31 条命令的有无上下文、终端显隐、符号标签与行号边界，见 views_outline_test-run.log。早期单测使用未导入的 write_stdout，已改用 print 并复跑。

## primary_view_restore

Rust 的这六项台账工作流要求切换视图、拖动侧栏和面板边界、重启恢复。对应分工见 CSV 的具体函数和剩余风险。纯 K 的活动栏、上下文菜单、快捷键和视图选择器共用 activate_primary_view。悬停时只覆盖 displayed_primary_view，工作区保存原选择。旧右侧助手字段继续强制关闭。

- 执行 `k build --locked --offline -O0 tests/workspace_restart_test.k -o build/workspace_restart_test` 和 `python3 -B scripts/run_isolated.py ./build/workspace_restart_test`。三个进程共用隔离配置。第一进程切项目并发送鼠标按下、移动和释放，将搜索侧栏从 256 拖到 312，输出面板从 200 拖到 260，写入旧右面板打开状态。第二进程核对文件、光标、尺寸及关闭的右面板，再选中测试、隐藏侧栏、模拟搜索预览并保存。第三进程确认预览已撤销，测试仍为选中项，输出及尺寸不变，重新显示测试。见 build/audit/actions-restart-run.log。早期 views-restart-run.log 第三阶段未启用启动恢复，修正为 init_app 的真实恢复路径后重跑通过。
- 六视图状态矩阵见 views_outline_test-run.log。全组件中的实际坐标点击遍历资源管理器、搜索、源代码管理、运行调试、扩展和测试，重复点击搜索验证隐藏及重新聚焦。初次 outline-ui-run.log 与 outline-ui-repeat.log 这部分均通过，唯一未过的是独立的 PTY 时间限制，结果分别为 1311 和 1025 毫秒。未提高 1000 毫秒阈值。
- 合约范围与未覆盖属性见 [视图与命令验证](#views_actions_contracts)。仅验收本机 IDE，不含跨屏与 Kense OS 实机。

## document_outline

Rust 的 symbol_icons 要求可信多文件项目请求语言服务并检查反馈，outline_pane 和 outline_actions 要求展开并跨文件导航。纯 K 在打开及发送 didChange 后请求 documentSymbol。按序号、文件路径、文档 ID、修订和信任状态检查响应，不接受重复结果和越界位置，无有效符号时保留本地大纲。按源行稳定排序，侧栏和快速打开共用选中逻辑。函数、类型、枚举、常量和标题使用不同的 KUI 图标及文本，未知种类使用省略号和 symbol，面包屑显示相同类别名称。

`tests/ui_e2e_every_component_test.k#test_live_outline` 在隔离的 main.k 与 helper.k 项目中启动真实 k lsp，发送 didOpen 和 documentSymbol，检查 Counter 类型及 main 的行号。用实际返回值测试错序、错路径、过期修订和重复响应。构造额外乱序数据检查排序和无效位置。通过 KUI 测量位置点击展开和选择 main，再由本地工作区索引跳到 helper.k 的第二行，验证大纲已替换。这里测试了真实协议和界面间的结果消费，未启动后台工作线程模拟竞态。对图标的断言覆盖分类和可见符号名，不包含像素比对。命令和结果见 [本批端到端测试](#views_actions_runs)，证明范围见 [合约](#views_actions_contracts)。

## palette_actions

Rust 的四个命令面板工作流要求键盘打开、筛选、选择、执行和取消。现在用 palette_available 控制编辑器、批量替换和信任动作是否出现。设置、终端、分栏、保存、主题五项使用同一命令 ID 查询快捷键并执行，覆盖键最长保留 32 字节。移除错误的 k check 的 F5 提示，保留 F5 调试。终端切换从输出转入终端，再次切换收起。视图选择器补齐已有的第六个测试视图，底部问题、输出、终端分别独立路由。

领域测试遍历全部 31 行，检查有无上下文、命令映射及终端切换。键盘集成测试发送 Shift+Cmd+P、文本、上下键、回车及 Escape，核对过滤后只切换微缩图、取消不改变换行、无文件不出现保存、改绑主题后显示 Y 且原键停用，命令和新键分别切换及复原主题。上下文菜单和视图选择器交叉复核输入焦点、测试与输出同时选中、具名布局保存和重新应用。详见 [本批端到端测试](#views_actions_runs) 和 [合约](#views_actions_contracts)。

## language_status

Rust 的两项台账工作流为打开多语言样本，检查语言模式和逐行高亮。纯 K 的语言选择器把自动识别和手动设置分开标记，检查聚焦文档的 lang_override，选择后调用 set_focused_language。主文档的词法状态绑定文档 ID 和语言。

实测打开 main.k，用鼠标点击状态栏筛选 rust 并回车，打开 lib.rs，再切回 main.k 并选择 auto。五个步骤逐次检查屏幕标签、有效语言、文档 ID、前两行注释、第三行关键字。namespace 在 K 和 Rust 模式的分类不同，pub 在 Rust 文件中是关键字。手动指定无效值被拒绝，未改动文本。全组件测试另在第四分组验证不改变主文档的语言和脏状态。检查了词法分类与可见标签，没有逐像素比较语法配色。

`k verify src/domain/syntax_lexer.k --no-cache --solver builtin --stats` 使用 K v0.9.3，20 函数、11 义务全部 SMT 通过，编译器证明和 FFI 假设均为 0，反例、空泛、弱规格、unknown、失败均为 0，无超时，见 actions-lexer.log。核对 transition_lex_state、clamp_lex_state、clamp_span_start、clamp_span_end，主入口还验证 accepts_language_mode 的自动与手动边界。运行见 [本批端到端测试](#views_actions_runs)。

## views_actions_runs

在 KStudio 根目录对每个测试名执行 `CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/<name>.k -o build/<name>` 和 `python3 -B scripts/run_isolated.py ./build/<name>`。这是本地增量测试，应用另按 -O2 构建。以下日志在 build/audit/。

| 测试名 | 结果 | 日志 |
| --- | --- | --- |
| views_outline_test | 视图矩阵、命令、终端、符号边界通过 | views_outline_test-run.log |
| ide_keyboard_session_test | 键盘和选择器四组通过，含上下文菜单与具名布局 | actions-chord-run.log |
| language_status_test | 真实文件及状态栏切换五步通过 | language_status_test-run.log |
| ui_e2e_every_component_test | 最终版本初跑 334 通过、1 失败，后续连续三次各 335 通过、0 失败 | actions-ui-run.log、actions-ui-sample-1.log、actions-ui-sample-2.log、actions-ui-sample-3.log |

早期 actions-keyboard-run.log 使用修正前编译的 Cmd+Shift+Y，K 录制器实际按 Shift+Cmd+Y 编码，按录制次序重新构建后通过。终端测试执行真实 /bin/zsh，打开并轮询 20 帧。最终版本首次为 1000 ms，未满足严格小于 1000 ms 的门槛。未修改测试阈值或二进制，后续固定三轮依次为 558、734、541 ms，均通过。更早版本的 1311 和 1025 ms 同样保留为失败样本。宿主负载下的时延波动依旧是风险。重启测试单独使用默认编译器配置，见 [三进程记录](#primary_view_restore)。

## editor_language_replies

Rust v0.3.32 的这六项工作流要求打开可信项目，触发有类型符号的语言服务并核对编辑器反馈。Rust 文件与测试位置沿用逐行锁定索引，未运行 Rust 进程对照。纯 K 实现和测试的逐项入口列在 units.csv，本机工作流验收不涵盖 Kense OS 原生运行。

| 单元 | 操作及预期 | 验收结果与范围 |
| --- | --- | --- |
| editor/contrib/inlayHints | 打开含 add_nums 的可信项目，从真实 language server 获取类型和实参名 | 绘制列表包含独立的 `: i64`、`a:`、`b:`。关闭时均消失，修改后立即清空，didChange 后刷新。提示仍用行末标签，未验证字符之间的布局。 |
| workbench/contrib/inlayHints | 提示可由辅助功能识别，关闭时移除 | KUI 节点含中英文名称，区分类型与参数，标明第 3 行和 UTF-16 第 12、24、28 列。未连接目标系统读屏软件。 |
| editor/contrib/parameterHints | 在第一个实参后输入逗号，查看当前参数并取消 | 等待未保存的编辑进入语言服务队列，呈现 add_nums 签名和第二参数。Escape 关闭。 |
| editor/contrib/suggest | Ctrl+Space 后确认建议 | 工作线程从 k lsp 获得函数候选，Tab 将 add 替换为 add_nums，参数原样保留。一次撤销恢复前缀，磁盘不变。 |
| editor/contrib/peekView | Shift+F12 预览引用并跳转 | Escape 作废第一次请求，再请求时显示声明和调用。按实际按钮边界点击跳到第一行，关闭预览。 |
| editor/contrib/rename | F2 后修改符号并回车 | 拒绝以数字开头的 K 名称和光标移动后的旧目标。真实 rename 把声明与调用同步改为 sum_pair，一次撤销同时恢复。未验证带版本的跨文件批量重命名。 |

所有请求沿用现有 K 包与工作线程。补全、引用和签名对照请求序号、文档身份、修订、语言绑定、信任、焦点和光标位置。行内提示允许光标移动，校验行号和 UTF-16 列能否往返。变更待同步时只保留最近的光标请求。编辑与 Escape 取消待处理请求的界面消费，不宣称发送了协议级取消。重命名另行核对输入框打开时的文档与位置，防止在排队失败时回退到文本替换。

真实 E2E 在隔离目录创建 main.k 和 other.k，启用工作区信任并启动实际后台线程和 k lsp。过期序号、修订、身份与撤权使用额外的受控回包检查。连续串行执行以下命令，日志保存在 build/audit/。

- `CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/editor_replies_test.k -o build/editor_replies_test` 和 `python3 -B scripts/run_isolated.py ./build/editor_replies_test`，见 editor_replies_test-run.log。
- `CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/editor_hints_e2e_test.k -o build/editor_hints_e2e_test` 和 `python3 -B scripts/run_isolated.py ./build/editor_hints_e2e_test`，见 hints-final-live-run.log。初次构建修正字段初始化顺序。第一次界面断言误把声明中的参数名匹配成提示，改为逐个绘制文本完全匹配后复跑通过，见 hints-exact-run.log 和 references-live-run.log。
- 核查 Rust 位置后保留 workbench/services/suggest 为 partial，原始索引指向终端补全，编辑器建议无法证明终端行为。当前 k lsp 初始化未声明 codeActionProvider，未用无结果响应替代代码操作验收。

## editor_reply_proofs

K v0.9.3，runtime 2cc3ef25422c。串行运行 `k check --locked --offline main.k` 通过。以下两次 `k verify <entry.k> --no-cache --solver builtin --stats` 最终结果互相重叠，均无反例、空泛、弱规格、unknown、超时或失败。

| 入口 | 函数 | 义务 | 编译器 | SMT | FFI 假设 | build/audit 日志 |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| src/domain/lsp_protocol.k | 17 | 35 | 0 | 35 | 0 | hints-final-domain.log |
| main.k | 4496 | 6881 | 6054 | 827 | 239 | hints-final-main.log |

核对 editor_reply_matches 的序号、文档一致性与光标条件，valid_hint_position 的行边界及 UTF-16 往返，parameter_number 的一基序号，reference_line_fits 的可接受行范围和 hint_coordinate 的溢出边界。首版 parameter_number 后置条件的显式转换触发一个 unknown，见 hints-domain-cast.log。改为在调用边界扩宽输入，并要求参数仍位于 i32 全范围，未缩减可接受的协议值。另核对 document_store::response_current、ide_state::is_word_byte 及控制器各 apply 函数和 commit_rename_symbol 的覆盖。控制器的部分切片由运行时保护，原生合约没有证明外部服务响应内容、消息并发顺序、图形输出或撤销的完整性，见 [端到端测试](#editor_language_replies)。

## editor_navigation_modes

P2 对照 Rust middle_scroll.rs 与 editor_status.rs 台账。中键仅在编辑区生效，8 像素内静止，32 毫秒一档，点击锁定、拖动松开、Escape 和弹窗互斥。测量视口限制滚动范围，到达边界停止请求动画帧。通过命令面板切换 Tab 焦点，KUI 负责正反向顺序和回车激活，状态栏可退出，默认保留缩进。

K v0.9.3，runtime 2cc3ef25422c。执行 k check --locked --offline main.k 和 k verify src/domain/ide_state.k --no-cache --solver builtin --stats，78 个函数、130 条 SMT 全通过。middle_step、middle_tick_due、tab_leaves_editor 新增 8 条，验证方向、边界、静止区、时钟及焦点条件。k verify main.k --no-cache --solver builtin --stats 覆盖 4502 个函数，6889 条义务通过，6054 编译器、835 SMT，239 项 FFI 假设。无失败、超时、反例、空证或 unknown。见 build/audit/navigation-{domain,main,check}.log。

串行执行 k build --locked --offline -O0 tests/<name>.k -o build/<name> 与 python3 -B scripts/run_isolated.py ./build/<name>。views_outline_test 与 editor_navigation_modes_test 通过。见 build/audit/navigation-unit-run.log 和 build/audit/editor_navigation_modes_test-run.log。真实 KUI 布局、事件分发与临时文件检查覆盖折叠、多行中文、连续滚动及边界、模态阻断、Tab 与 Shift+Tab、主侧栏响应、切回缩进和单步撤销，磁盘原文保持不变。控制器事件顺序、绘制与原生硬件不由函数合约证明。

## restored_chrome

P3 对照 title_bar_style.rs 与 status_entries.rs 所列切换视图、拖动边界与重启恢复。标题栏保留左侧主侧栏开关、右侧自定义布局与底部面板。增加双语无障碍名称和按模式启用的焦点环。状态栏显示可点击的 Tab 模式，关闭后恢复缩进。未恢复右侧助手。

K v0.9.3。k verify src/domain/workspace.k --no-cache --solver builtin --stats 覆盖 25 个函数、51 条 SMT 全通过，含 primary_view_visible、displayed_view、clamp_sidebar_width 与 clamp_bottom_panel_height。clamp_status_theme 与 tab_leaves_editor 见本轮 130 条领域义务及 6889 条主入口义务。没有超时、失败或 unknown。实际绘制、位置、交互与进程间持久化用行为测试验收。日志见 build/audit/navigation-{workspace,domain,main,unit-run}.log。

views_outline_test 覆盖四种状态栏主题组合与尺寸。用 k build --locked -O2 tests/workspace_restart_test.k -o build/workspace_restart_test 编译，开发测试以 CCC_OVERRIDE_OPTIONS=+-O0 降低 C 编译开销。冷缓存离线配置失败，保留 k.kcl 原有 gfx 依赖供 SDL 光标链接，锁定构建补齐缓存。最初测试在启动页发送 Escape，修正为先走完启动再操作 IDE。python3 -B scripts/run_isolated.py ./build/workspace_restart_test 通过。三个进程共用隔离配置，切换项目、拖动搜索侧栏至 312 和输出面板至 260，重启后检查标题栏控件位置、开合面板、自定义布局和状态栏第 2 行第 5 列，选择缩进 8 改 2，再启动验证缩进 2、测试视图隐藏、输出尺寸保留和助手关闭。见 build/audit/navigation-restart-run.log。

k build --locked --offline -O0 tests/ui_e2e_every_component_test.k -o build/ui_e2e_every_component_test 后隔离运行通过 335 项，失败 0。真实 /bin/zsh 启动与 20 帧轮询 117 ms。见 build/audit/navigation-ui-run.log。单次计时不代表长期性能。

## view_zones

对照 Rust editor/view_zones.rs 台账。Shift+F12 引用预览随触发行排版，最多占八个可视行，为源码保留一行，按文档 ID、修订与窗格隔离。折叠时隐藏，展开恢复，点击跳转前释放区域。view_zone_test 覆盖 96 种视口、重复定位和窗格隔离。editor_hints_e2e_test 启动真实 k lsp 后测量相邻源码行与预览边界，检查含中文文档折叠、展开、光标、撤销栈、跳转与磁盘原文。见 build/audit/view_zone_test-run.log、zone-live-run.log。单元测试使用 k build --locked --offline -O0 tests/<name>.k -o build/<name>，再执行 python3 -B scripts/run_isolated.py ./build/<name>。
    
K v0.9.3，runtime 2cc3ef25422c。k verify src/domain/ide_state.k --solver builtin --no-cache --stats 通过 138 条 SMT，含 zone_rows、zone_reveal_top、zone_at 八条后置条件，见 zone-domain.log。k check --locked --offline main.k 通过。加入差异编辑器后 k verify main.k --no-cache --solver builtin --stats 通过 4513 个函数中的 6917 条义务，6071 编译器、846 SMT，239 项 FFI 假设。无超时、失败、空证、unknown 或反例。见 zone-crumb-main.log。事件分发及图形几何由测试覆盖。

## diff_breadcrumbs

对照 Rust diff_editor/unchanged_regions.rs。隐藏未改行时显示源行范围及声明名称。点击名称展开并定位，点击区间展开当前块。展开状态随补丁快照中的起始行保存，跨视口及左右布局一致，解除折叠时重置。保留原补丁行号、摘要及编辑历史。diff_context_test 覆盖 80 个区间与边界。diff_breadcrumbs_e2e_test 在隔离真实 Git 仓库生成 8 个差异块，验证中英文标签、滚动到区间中部、切换布局、光标与撤销栈保持，最后真实暂存首块并确认索引只含该块、工作树未变。命令同 view_zones，日志为 build/audit/diff_context_test-run.log 与 diff_breadcrumbs_e2e_test-run.log。
    
首次证明含复合结构的切片返回两条 unknown，见 crumb-domain-initial.log。生产索引改为提取标量行类型，保留边界合约。K v0.9.3 执行 k verify src/domain/ide_state.k --solver builtin --no-cache --stats 通过 85 个函数中 141 条 SMT，含 collapse_context、diff_context_start、diff_context_end 及循环归纳和终止性。索引投影与界面渲染由单元和真实 Git 测试覆盖。见 crumb-domain.log，主入口见 view_zones。

## linked_names

P2 对照 Rust workbench/linked_editing.rs 与 language_feature_debounce.rs 台账。已有命令面板内加入“开始关联编辑”，仅在可编辑 HTML/XML 类文档出现。手动触发时扫描一次，跳过注释、CDATA、引号和常用 HTML 原始文本。按嵌套栈找开始与结束名，保留其他同名节点。限制 2 MiB、4096 层，标签按大小写精确匹配。输入、粘贴名称、退格和删除共用范围更新，双行编辑按一次撤销分组，Escape 退出，文档、修订或窗格变化阻止过期写入。只在主窗格绘制对应名称的背景。未指定新快捷键。

K v0.9.3。直接验证文件时编译器无法从子目录找到 src.domain.text_buffer，改用项目入口 k verify tests/linked_editing_test.k --only linked_editing:: --solver builtin --no-cache --stats，10 个生产函数，14 条编译器与 4 条 SMT 全通过。touches_name、linked_span、tag_end 循环与 inside_edit 验证命中、范围、不相交和扫描终止。k verify src/domain/ide_state.k --solver builtin --no-cache --stats 验证 141 条 SMT，包括 palette_available。k check --locked --offline main.k 与 k verify main.k --no-cache --solver builtin --stats 通过，4527 个函数，6939 条义务中 6089 编译器、850 SMT，239 项 FFI 假设，无失败、超时、空证、反例或 unknown。见 build/audit/linked-{domain,palette,check}.log、p2-main.log。

解析语义、撤销、文件写入和输入时序由测试补充。按 view_zones 的串行隔离命令运行 linked_editing_test、views_outline_test、linked_editing_e2e_test，覆盖嵌套、Unicode 名、同一行、混合换行、反向编辑、单步撤销、重做、真实文件、KUI 高亮、折叠、保存、只读及过期修订。见 build/audit/linked_editing_test-run.log、linked-unit-run.log、linked_editing_e2e_test-run.log。git_integrity_test 复验旧补丁、换行、长行及真实索引保护，见 p2-git-run.log。

## welcome_steps

2026-12-30 使用 `tests/welcome_workbench_test.k` 直接驱动 `ide_view::render_ide` 和 KUI 事件分派。[隔离运行通过](../build/audit/shared-ide/resume-20261230-1114/ui-test.log)。断言覆盖 1024×768 和 960×640 的命令中心、欢迎标题可见性、侧栏收放、底部面板、自定义布局、分栏、复选框、新建文件、禁用旧右面板及智能体工作线程。该用例在开发机上运行，Wayland 输入和渲染另有独立验收。

P3。依据 Rust walkthroughs.rs、welcome_page.rs、views_welcome.rs、new_file.rs 与 workbench.rs 台账。IDE 欢迎页在无文件时按 workbench.startupEditor 显示，欢迎页复选框下次启动生效，设置与恢复默认值可立即生效。五项进度与最近选中项写入 desktop.json，旧版缺字段时保留初始状态。最近项目使用工作区打开逻辑并报告不可访问目录。没有项目时创建未命名缓冲区，有项目时在已核对身份的根目录新建。

K v0.9.3，runtime 2cc3ef25422c。k verify src/domain/ide_state.k --solver builtin --no-cache --stats，87 函数 145 条 SMT，restore_walkthrough_step 证明索引边界与回退，walkthrough_count 证明循环归纳、终止及进度范围。k verify tests/welcome_preferences_test.k --only kense_storage:: --solver builtin --no-cache --stats，47 函数 22 条，15 编译器、7 SMT、18 项 FFI 假设。JSON 内容、交互与磁盘状态由行为测试补充。k check --locked --offline main.k 与 k verify main.k --no-cache --solver builtin --stats 通过，4531 个函数 6952 条义务，6098 编译器、854 SMT、239 项 FFI 假设，最终无失败、超时、空证、反例、unknown。见 build/audit/welcome-{domain,storage,check,main}.log。

按 view_zones 命令串行隔离运行 welcome_preferences_test、welcome_restart_test 和 ui_e2e_every_component_test。第一项覆盖 32 种组合、无版本文件拒绝、v1 缺字段与越界索引。第二项经三个独立进程验证中英文、最近工程切换与排序、失效路径、未命名文档和项目内实际键入文件名创建。首次发现按 Return 时创建成功但输入框再次打开，见 welcome-focus-initial.log。修复欢迎页及 Explorer 按钮的焦点交接，复验文件存在、创建模式退出和活动标签路径。全组件 335 通过，0 失败，真实 PTY 打开并轮询 20 帧耗时 111 ms。见 build/audit/welcome_preferences_test-run.log、welcome_restart_test-run.log、welcome-ui-run.log。

## list_navigation

P3 对照 Rust workbench/list_scroll.rs、split_view.rs 和 workbench.rs 台账。资源管理器与搜索结果共享 list_move、list_reveal、list_selected。Ctrl 或 Cmd 加 Shift 加 E 聚焦文件树，左右键展开、折叠、进入子项或返回父项。搜索框 Tab 进入结果，Escape 返回查询框，保留查询历史键。按可见顺序处理上下键、Home、End、PageUp、PageDown 和回车。Shift 选择连续范围，Ctrl 或 Cmd 加 A 选择当前列表或搜索页，复制生成文件路径或命中位置与预览。文件树使用实际行高和视口，搜索按渲染顺序跳过隐藏项，跨页定位后按实际边界调整滚动。

K v0.9.3，runtime 2cc3ef25422c。k verify src/domain/workspace.k --no-cache --solver builtin --stats，28 个函数 61 条 SMT 通过。新增 10 条验证空列表、索引、移动边界、最小滚动、方向与连续选择。k check --locked --offline main.k 通过。k verify main.k --no-cache --solver builtin --stats，4538 个函数、6974 条验证义务，6110 编译器、864 SMT、239 项 FFI 假设。最终无失败、反例、空证、超时和 unknown。见 build/audit/lists-{domain,check,main}.log。

按 view_zones 记录的命令串行隔离执行 list_navigation_test、list_navigation_e2e_test 和 ui_e2e_every_component_test。实测真实目录与 103 条磁盘搜索结果，验证层级、折叠、虚拟行滚动、范围复制内容、分组与扁平视图、空结果、跨页往返及精确打开第 82 行。第 80 条底边约为 767，视口底边 771。位置由 KUI 实际排版验证，未触碰主机剪贴板。完整组件测试 335 项通过，真实 PTY 启动及 20 帧轮询 131 毫秒。见 build/audit/list_navigation_test-run.log、list_navigation_e2e_test-run.log 和 lists-ui-run.log。

## live_progress

按 Rust v0.3.32 的 editor_message.rs、main_thread_progress.rs、editor_progress.rs 索引验收失败通知、查看、清除和取消。未运行 Rust 二进制对照。纯 K 控制器保留操作信息，合并一秒内连续同内容、同等级且操作相同的消息。手动 K 工具运行时显示通知中心任务，失败可打开问题或输出面板。扩展任务通过宿主事件实时更新，保留任务票号、标题、文本及累计进度，取消请求可在命令结束前送达。

- editor/contrib/message 的 notification_slice_test 和 progress_e2e_test 核对去重、期限、历史操作及实际 K 检查错误。dnd_slice_test 复核拖放错误文本。
- platform/progress 的 worker_transport_e2e_test 对接真实扩展宿主。progress_e2e_test 在隔离项目安装临时测试扩展，在任务等待取消时点击按钮并核对扩展返回 cancelled，未使用超时作为成功条件。
- workbench/services/progress 的 progress_e2e_test 通过 IDE 事件与真实工作线程验证进度 35%、清除历史保留运行任务、过期结束事件隔离、取消后防重复、失败任务移除与错误去重。
- 使用 CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/<name>.k -o build/<name> 和 python3 -B scripts/run_isolated.py ./build/<name> 串行执行。见 build/audit 下 progress-notice-run.log、dnd_slice_test-run.log、progress-worker-run.log 和 progress_e2e_test-run.log。
- K v0.9.3 运行 k verify <entry> --no-cache --solver builtin --stats。src/domain/ide_state.k 的 merge_notification、notification_deadline、can_cancel_progress 在 90 个函数、150 条 SMT 义务范围内。tests/worker_transport_e2e_test.k 分别限定 --only exthost_bridge:: 和 --only async_worker::，前者含 clamp_progress_increment 的边界与饱和合约，45 个函数 89 条义务，后者 95 个函数 383 条义务。均通过，无反例、空证、超时、unknown 或失败，日志为 progress-domain.log、progress-bridge.log、progress-async.log。外部接口与并发时序依赖运行测试。
- 限制为最多 64 个并发进度项，通道拥堵时可能跳过中间报告。取消依赖扩展主动响应。尚未验证长时间拥塞、扩展不响应和 Kense OS 原生桌面。

## quick_fix_actions

Rust v0.3.32 索引为 code_actions.rs、action_widget.rs 和 json_schema.rs。对应本机验收范围为受信任工程的快速修复列表、取消、应用及撤销。未运行 Rust 对照程序，未验证全部 JSON Schema 配置。
  
- editor/contrib/codeAction 通过 Ctrl+. 请求真实 k lsp，校验发起前同步、连续请求序号、文档版本、光标位置、Esc 取消在途回复及关闭列表。候选项保留独立文本，工作线程的两个缓存槽清空后仍能应用。
- workbench/contrib/codeActions 在真实临时项目点击候选修复，修正缺失的 Fs 能力后对副本执行 k check，通过 Ctrl+Z 恢复原文。越界编辑批次整批拒绝。无提供者时保留编辑内容、提示不可用并且不发出无效请求。
- K v0.9.3 编译测试。CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/code_actions_e2e_test.k -o build/code_actions_e2e_test 后分别用默认 PATH 与 PATH="/Volumes/GXF-Q-8T/kense/klang/build:$PATH" 运行 python3 -B scripts/run_isolated.py ./build/code_actions_e2e_test。前者 K 0.9.3 未实现此 RPC，见 build/audit/fixes-legacy-run.log。后者 K v0.9.5-1-g1a1df044-dirty，runtime 25a5edaa6ce1，见 build/audit/code_actions_e2e_test-run.log。未修改系统 PATH 或工具链。
- k verify src/domain/lsp_protocol.k --no-cache --solver builtin --stats 检查 action_span_valid 与 editor_reply_matches 在内的 18 个函数，36 条 SMT 义务全部通过，0 反例、空证、失败、超时或 unknown，见 build/audit/fixes-domain.log。事件时序和语言服务实际行为由上述运行测试覆盖。跨文件编辑和仅含命令的动作未纳入单文件快速修复验收。

## window_logs

Rust v0.3.32 依据为台账中的 output/logger.rs、output.rs、output/log_levels.rs、logs_actions.rs 及对应测试索引。验证范围为通过快捷键、命令菜单、鼠标操作日志并重启确认。没有直接执行 Rust 对照程序。

- platform/log 实现纯 K 窗口日志。每条记录带单调时钟毫秒数、级别及固定事件描述。不保存文件路径、编辑内容、进程输出或通知原文。上限 200 行，正常退出原子保存到当前配置目录的 window.log。单测覆盖整行淘汰和非法行拒绝。
- workbench/services/log 提供 Trace、Debug、Info、Warning、Error、Off 六档。只保留达到阈值的新事件，切换级别不改历史。原子保存 log-level.txt 成功后更新内存，配置无效回退到 Info。单测覆盖全部 36 个阈值组合、非法档位和配置损坏。
- workbench/contrib/logs 在命令面板执行 Developer: Set Log Level... 和 Developer: Show Logs...。用快捷键打开面板、键入筛选词、Esc 取消、鼠标选择和回车确认。在输出面板冻结日志并写入超过容量的事件，核对快照不变。通过真实 k check 失败及正常退出，第二进程读取 Warning 设置和上次窗口日志，核对日志不含源文件中的标识符。清除上次窗口只清当前视图。
- 编译测试使用 CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/<name>.k -o build/<name>，运行使用 python3 -B scripts/run_isolated.py ./build/<name>。window_log_test、window_log_e2e_test、views_outline_test 与 panel_navigation_e2e_test 分别见 build/audit 下 window_log_test-run.log、window_log_e2e_test-run.log、log-views_test-run.log、log-panel-run.log。最初退出流程缺 SDL 链接，已通过 gfx 计时接入。首次命令测试暴露 33 项旧上限，已与渲染共用常量并测试 35 项。
- K v0.9.3，runtime 2cc3ef25422c。k verify src/domain/ide_state.k --no-cache --solver builtin --stats 覆盖 log_level_valid、log_enabled、log_rows_after_append、palette_available 和 clamp_quickpick_mode。95 个函数、157 条义务全部由 SMT 证明，无反例、空证、超时、unknown、失败或外部假设，见 build/audit/log-domain.log。原子文件替换、退出与 UI 事件时序由运行测试补充。
- 仅保留最近一次正常关闭的窗口，多个窗口共享配置时最后关闭者覆盖快照。未证明崩溃恢复、多窗口并发顺序或 Kense OS 桌面交互。

## resource_labels

依据 Rust v0.3.32 台账索引 quick_input.rs、search_view.rs 与 language_status.rs。验证快捷键、选择菜单、鼠标定位和重启恢复。未直接运行 Rust 程序。

- platform/label 在快速打开和已打开编辑器选择器中按最长匹配根目录显示相对路径，保留根目录别名。重复别名使用绝对路径。长路径按 UTF-8 边界保留开头和末尾，原路径仍由列表索引取回。用 Cmd+P 搜索两个 main.k，点击命中项，核对真实路径。重启后按 edt engine 筛选并回车，确认别名和所选标签页一致。
- workbench/services/label 在分组搜索和扁平搜索共用相同路径规则。真实 ripgrep 搜索两个同名文件，点击切换显示模式，确认目录别名、行号和打开位置。超过显示容量的路径可能缩略为相同内容，未用缩略标签进行文件操作。
- workbench/contrib/limitIndicator 使用焦点编辑器的加载完整性和大文件标记。实际打开 50001 行文件，核对中英文提示、可保存状态和重启恢复。1000001 行文件显示部分加载，拒绝保存且磁盘内容逐字节不变。切回小文件后提示消失。未验证原生辅助技术、全部语言服务自定义上限或目标平台像素布局。
- K v0.9.3，runtime 2cc3ef25422c。k verify src/domain/workspace_roots.k --no-cache --solver builtin --stats 验证 label_tail_start 与 show_root_label 所在的 12 个函数、10 条义务。相同命令对 src/domain/ide_state.k 检查 editor_limit 在内的 96 个函数、160 条义务。全部由 SMT 证明，0 反例、空证、超时、unknown、失败与外部假设。见 build/audit/label-workspace_roots.log 和 label-ide_state.log。UTF-8 字节、真实渲染、点击、重启和磁盘安全由测试补充。
- CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/<name>.k -o build/<name> 后运行 python3 -B scripts/run_isolated.py ./build/<name>。resource_label_test、resource_label_e2e_test 和 list_navigation_e2e_test 见 build/audit 下 resource_label_test-run.log、resource_label_e2e_test-run.log、label-list-run.log。首次重启测试在欢迎页误发快捷键，现按回车进入 IDE 并断言屏幕状态。

## resource_opening

依据 Rust v0.3.32 索引 workbench/opener.rs、workbench/links.rs、launch.rs 与 argv.rs。验收覆盖本机本地资源打开、历史导航和重启。没有直接运行 Rust 二进制。
  
- platform/opener 统一 file:/// 和 file://localhost/ 解析，支持百分号编码、UTF-8 路径及一基行列片段，拒绝非本地主机、畸形转义、越界路径。原始路径先核对文件是否存在，再解析行列后缀。没有截断路径后尝试打开。测试覆盖同名标签复用、无效目标不改变标签列表和错误提示。
- workbench/contrib/opener 经编辑器组合键点击、输出面板点击打开文件，标题栏前进后退和 Ctrl+- 恢复光标与未保存缓冲。临时多根工程的第二个进程确认路径、列和纯 IDE 状态。终端处理器单测核对 file:line:column 和 URL 解析，未用自动化驱动真实终端鼠标。
- editor/contrib/links 连接真实 K LSP 后在注释中的编码链接上执行 Cmd/Ctrl 点击。无链接时保留转到定义。该批仅验证显式 URI。后续[文档链接测试](#document_links)已覆盖服务端直接返回及二次解析。
- workbench/contrib/externalUriOpener 覆盖 HTTP(S) 解析与无浏览器时的失败提示，未启动外部浏览器。platform/launch 后续进展见[启动与窗口选择](#window_routing)。
- K v0.9.3，runtime 2cc3ef25422c。执行 k verify src/domain/resource_opener.k --no-cache --solver builtin --stats，9 个函数、7 条 SMT 义务，覆盖 target_fits、at_link 与 hex_digit 的容量、位置、十六进制取值规则。最初带类型转换的证明 unknown，改写为有界数字分支后完整复跑通过，0 反例、空证、失败、unknown、超时或外部假设，见 build/audit/opener-domain.log。URI 组合、字节解码、系统文件与事件顺序由行为测试补充。
- 串行运行 CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/<name>.k -o build/<name> 和 python3 -B scripts/run_isolated.py ./build/<name>。resource_opener_test、resource_opener_e2e_test、history_navigation_test 分别见 build/audit/resource_opener_test-run.log、resource_opener_e2e_test-run.log 和 opener-history-run.log。
- 在临时隔离配置下执行 build/KStudio.app/Contents/MacOS/KStudio --automation-port <port> --automation-headless <target>，逐进程读取本机 /state 和语义页面。验证编码中文 URI、含空格和井号的普通路径、文件名末尾的字面冒号数字和超过 256 字节的有效路径。用 editorLine 与 editorByteColumn 核对一基字节位置。启动测试在断言后终止测试进程，重启持久化另由上述两进程测试覆盖。见 build/audit/opener-cli-run.log。

## document_links

P6 对照 Rust v0.3.32 台账 links.rs 及其测试索引、inline_progress.rs 与 ui-pair 索引。验收使用可信多文件工程发起语言服务请求并核对编辑器反馈。未运行 Rust 对照程序。

- editor/contrib/links 延续[显式 URI 工作流](#resource_opening)。Cmd 或 Ctrl 点击调用已声明能力的服务。按 UTF-16 左闭右开范围选择链接，缺少目标时以匹配项原文发起 documentLink/resolve，再核对范围。只处理文件及 HTTP(S) 目标。未命中保留定义跳转。工作线程使用随请求传入的受信任配置，保留会话内 stderr，删除曾在 clangd 实测中崩溃的无消费者全局复制。
- editor/contrib/inlineProgress 对主编辑区的导航、引用、补全、签名及快速修复请求，在首帧观察到请求 200 毫秒后显示行内提示。位置、文档版本、焦点或信任不再匹配时隐藏，Esc 作废等待中的回复。时长为本地消闪选择，未对比 Rust 精确延迟。未实现服务端计算强制中止。
- K 0.9.3 runtime 2cc3ef25422c 执行 k verify src/domain/lsp_protocol.k --no-cache --solver builtin --stats。[协议层](../build/audit/link-domain.log) 20 函数 43 条义务均由内置 SMT 证明。link_range_contains 四条验证范围和边界，inline_progress_due 三条验证有效请求、时间和阈值。无反例、空证明、弱规范、失败、超时、unknown 或 FFI 假设。进程通信、绘制与并发时序不在合约证明范围内。
- 分别执行 k build --locked --offline -O0 tests/<名称>.k -o build/<名称> 后用 python3 -B scripts/run_isolated.py ./build/<名称> 运行。[document_link_test](../build/audit/document_link_test-run.log) 覆盖时间回退、边界、嵌套数据、错误结果类型和拒绝 command URI。[document_link_e2e_test](../build/audit/document_link_e2e_test-run.log) 顺序启动纯 K stdio 服务器和 clangd 单线程实例，断言工作线程确实返回链接，覆盖二次解析、定义回退、真实编辑区点击、行列定位、过期序号、版本、信任及 Esc。使用可控帧时钟检查中英文绘制文本、无障碍标签和当前行坐标，覆盖移动、重新等待、取消和完成。K 0.9.3 自带语言服务器不提供 documentLink，动态注册、超长路径及 Kense OS 原生桌面仍待核。

## trust_banner

P3 对照 Rust v0.3.32 的 banner.rs、banner/tests.rs、workspace_trust_view.rs 及测试索引。验收路径为菜单、快捷键和鼠标操作及重启恢复。未取得可直接对照的 Rust 可执行文件。

- workbench/parts/banner 在标题栏和编辑区域之间显示受限模式说明，复用原信任确认框。检查中英文绘制文本、标题栏下的几何位置、关闭后编写区域回收空间、侧栏拖动热区及 Esc 取消。关闭后状态栏仍可管理信任，旧助手面板保持关闭。
- workbench/services/banner 仅在打开未信任工作区且未关闭提示时显示。根目录切换后的旧点击、模态框遮挡时的操作被拒绝。关闭偏好写在个人数据目录，以规范化路径校验，和信任授权分开。工作区文件无法声明该偏好。通过 Cmd+Shift+P 命令面板与确认框授权并撤回信任，撤回后重新提示。按根目录保存关闭偏好为本地实现选择。跨进程并发改写与 Kense OS 桌面焦点尚未验证。
- K v0.9.3 runtime 2cc3ef25422c 执行 k verify src/domain/workspace_policy.k --no-cache --solver builtin --stats。[策略日志](../build/audit/banner-domain.log) 共 9 个函数、23 条义务，内置 SMT 全部证明。show_trust_banner 和 banner_action_allowed 各 3 条，反例、空证明、弱规范、unknown、超时、失败及 FFI 假设均为零。实际磁盘和鼠标事件由以下测试补充。
- 依次执行 k build --locked --offline -O0 tests/<名称>.k -o build/<名称> 和 python3 -B scripts/run_isolated.py ./build/<名称>。[trust_banner_test](../build/audit/trust_banner_test-run.log) 穷举两项判定的所有布尔输入，并核对父子目录、规范路径、错误记录和权限隔离。[trust_banner_e2e_test](../build/audit/trust_banner_e2e_test-run.log) 用独立进程保存和恢复同一工作区并操作真实 KUI。另见[信任控制回归](../build/audit/banner-trust-run.log)与[工作区重启回归](../build/audit/banner-restart-run.log)。

## shortcut_export

P3 对照 Rust v0.3.32 workbench.rs 和 cargo-test 的索引。通过快捷键、命令面板的鼠标选项和键盘操作导出，独立进程检查重启恢复。未运行 Rust 实机对照。

- [原 JSON 格式](#keybindings_export_slice) 保持命令 ID、顺序和用户覆盖项。保留 Preferences → Export Keyboard Shortcuts 命令，改用 KUI 保存对话框。支持主目录、工作区、目录分页、键盘上下级、绝对路径编辑和取消。默认使用工作区目录，无工作区时使用个人目录。只在用户确认后写文件。
- 新建时开发主机使用已有独占发布，其他目标使用标准库检查路径后原子写入。替换仅允许不超过 1 MiB 的普通文件，确认后重读字节，不一致则保留外部更改。快照上限控制内存占用。检查到写入之间仍有外部并发修改的时间窗口，未证明目标系统文件发布排他性。路径限制 512 字节。目录只在主动浏览时读取，大目录延时尚未量测。
- K 0.9.3 runtime 2cc3ef25422c，各入口以 k verify <入口> --no-cache --solver builtin --stats 串行运行。[shortcut_export.k](../build/audit/export-domain.log) 7 函数，edit_fits 两条、decision 四条、page_start 三条，共 9 条 SMT 证明。[ide_state.k](../build/audit/export-state.log) 包含 clamp_dialog_kind，96 函数 160 条 SMT 证明。[tests/keybindings_export_test.k --only kense_storage::](../build/audit/export-storage.log) 54 函数 21 条义务，编译器证明 14 条，SMT 证明 7 条，15 项 FFI 假设。各入口反例、空证明、弱规范、超时、unknown、失败全部为零。create_export 的自动证明仅覆盖索引边界，磁盘内容、UTF-8 编辑、焦点和跨进程恢复用测试补充。
- 依次执行 k build --locked --offline -O0 tests/<名称>.k -o build/<名称> 后 python3 -B scripts/run_isolated.py ./build/<名称>。[keybindings_export_test](../build/audit/keybindings_export_test-run.log) 验证路径、边界、实际标准库新建和拒绝覆盖、旧配置与冲突。[shortcut_export_e2e_test](../build/audit/shortcut_export_e2e_test-run.log) 通过实际 KUI 点击设置行、录制冲突、触发命令、浏览两页目录、选择子目录、取消、保存 JSON。第二个进程载入快捷键并触发查找，验证文件被改写时拒绝替换以及明确确认后写入。[keybinding_session_test](../build/audit/export-session-run.log) 回归覆盖失败回滚和弹窗保护。未将编辑器内快捷键测试计作系统级全局注册。

## display_language

P3 依据 Rust v0.3.32 的 language_packs.rs、studio-desktop-check.py、localization.rs 和相关测试索引。按台账的切换语言、重启和检查各工作台视图进行本机验收。未运行 Rust 对照程序，未取得旧版语言包。测试中法文为自建夹具。

- platform/languagePacks 从已启用的个人扩展清单读取 contributes.localizations，支持 kstudio 或 vscode 目标、扁平和 contents 分组 JSON。拒绝工作区注入、父目录越界、符号链接、缺失或损坏的文件。上限 32 包、单文件 8 MiB、32768 条译文、每条键 256 字节和值 512 字节。使用英文源键及已映射的工作台 ID，忽略 ASCII 大小写，重名取第一项。未核完整 VS Code 命名空间覆盖、未经过翻译函数的文案或目标系统字体。
- workbench/services/localization 新增个人配置 displayLocale，兼容旧 zh 和 lang_manual。缺键回退英文，禁用后保留选择，重新启用后恢复。临时命令行语言覆盖不会随窗口偏好保存。项目与个人设置同时保存时语言只写入个人文件。
- workbench/contrib/localization 管理菜单、设置及欢迎页共享语言切换。中英文内置，其他语言按标识符排序。查找框光标不再替代空输入的提示文字，侧栏在内容更新后读取译文。
- K v0.9.3 runtime 2cc3ef25422c，k verify src/domain/display_language.k --no-cache --solver builtin --stats 证明 [7 函数的 9 条义务](../build/audit/locale-domain.log)，allow_manifest、can_read、label_fits、next_index、midpoint 共 9 条内置 SMT 证明。k verify tests/display_language_test.k --only language_packs:: --no-cache --solver builtin --stats [导入层](../build/audit/locale-pack.log) 10 函数 17 条编译器证明，17 项 FFI 假设。反例、空证明、弱规范、超时、unknown、失败均为零。未证明 JSON 内容、磁盘一致性、渲染或并发文件替换。
- 分别执行 k build --locked --offline -O0 tests/<名称>.k -o build/<名称> 和 python3 -B scripts/run_isolated.py ./build/<名称>。[display_language_test](../build/audit/display_language_test-run.log) 包含 5002 条译文、重复键、路径和异常回退。[display_language_e2e_test](../build/audit/display_language_e2e_test-run.log) 用 5 个独立进程验证首次选择、重启、启动参数处理函数、禁用和恢复。检查欢迎页、设置、管理菜单、状态栏、命令面板、查找输入和清空，以及实际点击全部 6 个主侧栏和 4 个底部标签后的绘制文本。另有[工作区权限](../build/audit/locale-trust-run.log)和[重启布局](../build/audit/locale-restart-run.log)回归。

## user_profiles

P3 对照 Rust v0.3.32 profiles.rs、user_data_profile.rs、workbench/user_data_profile.rs、profiles_editor_view.rs 及测试索引。路径覆盖菜单、快捷键、鼠标和重启恢复。没有运行 Rust 对照程序，不能证明完整编辑器界面和全部管理操作一致。

- platform/userDataProfile 默认档案沿用原个人目录。命名档案在 profiles 下使用独立生成的 16 位十六进制目录，重命名不改变路径。独立保存个人偏好、快捷键、窗口工作区、扩展和信任。工作区内配置文件仍属于项目本身。当前选择由原子标记保存，损坏时提示并回到默认档案。采用最多 32 个命名档案、名称 80 字节、最终个人目录 256 字节的本地边界。
- workbench/contrib/userDataProfile 在管理菜单显示当前档案，Cmd+Shift+P 可选 Profiles → Switch Profile。通过工作台选择器创建空档案、重命名当前命名档案、选择及取消。取消新建后的切换仍保留已创建的档案。未添加删除操作。
- workbench/services/userDataProfile 在启动工作线程前固定档案。切换前拒绝未保存编辑、活动终端、调试、测试、构建和 Git 忙状态。确认时复核名称及标识，偏好和工作区成功保存后才更新启动选择。重载前关闭旧会话，命令行打开目标只处理一次。
- K 0.9.3 runtime 2cc3ef25422c，以下入口依次执行 k verify <入口> --no-cache --solver builtin --stats。[profile_policy.k](../build/audit/profile-domain.log) 5 函数，can_create、path_fits、can_switch 共 6 条 SMT 证明。[tests/user_profiles_test.k --only user_profiles::](../build/audit/profile-store.log) 8 函数 25 条编译器证明，另有 17 项 FFI 假设。[ide_state.k](../build/audit/profile-state.log) 含选择器范围与命令可用性，96 函数 160 条 SMT 证明。反例、空证明、弱规范、unknown、超时、失败均为零。磁盘持久性、会话间资源和窗口生命周期不由合约证明。
- 依次执行 k build --locked --offline -O0 tests/<名称>.k -o build/<名称> 和 python3 -B scripts/run_isolated.py ./build/<名称>。[user_profiles_test](../build/audit/profiles-user_profiles_test-run.log) 覆盖全部 16 组切换条件、重名、排序、损坏标记、符号链接、会话固定和目录边界。[user_profiles_e2e_test](../build/audit/user_profiles_e2e_test-run.log) 使用三进程四会话，真实 KUI 事件及工作线程，覆盖原目录、重载后隔离、保存失败、目标改名、重启和返回默认。忙状态测试使用测试运行标志，另有真实 Git 刷新及文件保存。测试不含实际系统窗口销毁重建，尚未验证多个进程同时写选择标记和 Kense OS 原机。[打包程序启动](../build/audit/profiles-cli-run.log) 在隔离目录串行启动三次，命名配置恢复 writing.txt，默认配置和损坏标记均恢复 base.txt，均为 IDE。另见[旧目录与扩展宿主](../build/audit/profiles-profile_path_test-run.log)、[迁移](../build/audit/profiles-profile_migration_test-run.log)、[命令面板](../build/audit/profiles-views_outline_test-run.log)、[工作区](../build/audit/profiles-workspace_restart_test-run.log)和[语言恢复](../build/audit/profiles-display_language_e2e_test-run.log)回归。

## workbench_chrome

依据 Rust v0.3.32 索引 workbench.rs、title_bar、main_thread_status_bar.rs 与 status_entries.rs，复核台账规定的切换视图、拖动侧栏和底部面板、重启恢复工作流。本次只验收纯 IDE 工作台。Rust 可执行程序、Kense OS 实机、系统窗口管理器和动态扩展 API 未参与本机对照。

- 工作台标题栏保持左侧唯一主侧栏按钮，搜索打开文件选择器，Escape 关闭。右侧保留自定义布局和底部面板。旧辅助栏按产品要求关闭。主侧栏换边不打开助手，工作区保存换边结果。原始旧字段和命名布局的旧值保持可读，应用与保存当前 IDE 状态时禁止重新启用助手。
- 自定义布局的状态栏选项可见、可隐藏、可重置。隐藏时关闭选项弹窗并释放全部高度，显示时组件和分隔线计算统一使用 28 像素。缺少新字段的工作区默认左侧主栏、状态栏显示。
- K 0.9.3 runtime 2cc3ef25422c。k verify src/domain/workspace.k --no-cache --solver builtin --stats [30 函数 66 条 SMT](../build/audit/side-policy.log)。带命名空间单独筛选 primary_sidebar_destination 两条、status_bar_height 三条均通过，首次省略命名空间时的零义务结果未计入。k verify main.k --no-cache --solver builtin --stats [4666 函数 7284 条](../build/audit/side-main.log)，6348 编译器、936 SMT，240 FFI 假设，零反例、空证、弱规格、未知和失败。文件读写、UI 事件及重启由下列测试覆盖。
- 串行执行 CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/<名称>.k -o build/<名称> 和 python3 -B scripts/run_isolated.py ./build/<名称>。[named_layout_persistence_test](../build/audit/named_layout_persistence_test-run.log) 覆盖换边与重置真值表、新旧格式、旧命名布局。[workspace_restart_test](../build/audit/workspace_restart_test-run.log) 使用三个子进程、真实 KUI 鼠标事件和文件。拖动左栏至 312、底栏至 260 后重启，点击状态栏缩进和标题栏布局，隐藏状态栏，主栏右移并拖至 336，底栏拖至 280，再次重启后检查尺寸、视图、显隐和重置。[ui_e2e_every_component_test](../build/audit/ui_e2e_every_component_test-run.log) 338 项通过，0 失败，真实 PTY 轮询 20 帧耗时 115 毫秒。

## panel_alignment

P3 workbench/contrib/modernUI 依据锁定的 Rust v0.3.32 workbench.rs 和 port/tools/ui-pair 索引，验收台账指定的切换视图、拖动侧栏及底部面板、重启恢复。依据纯 IDE 要求只保留一个主侧栏。居中时底部面板跟随编辑区，左对齐时向左侧主栏下方扩展，右对齐时镜像，两端对齐覆盖主栏下方，活动栏始终独立。无第二侧栏时，朝没有侧栏的一边扩展与居中同宽。Rust 实际程序和 Kense OS 原生环境未参与本机验收。

- 渲染和分隔线命中共用 panel_spans_sidebar。覆盖主侧栏下方时，水平分隔线接管交点，最大化后不再命中隐藏的分隔线。普通工作区和命名布局保存对齐方式、状态栏显隐及密度，旧文件或越界对齐值回退到居中。
- K v0.9.3 runtime 2cc3ef25422c，k verify <入口> --solver builtin --stats --no-cache。[ide_state.k](../build/audit/align-policy.log) 99 函数、168 条 SMT，stored_panel_align、next_panel_align、panel_spans_sidebar 新增 8 条，覆盖范围、非法值回退、循环和左右镜像。[named_layouts.k](../build/audit/align-named.log) 7 函数、4 条 SMT 仅覆盖名称与尺寸。[main.k](../build/audit/align-main.log) 4669 函数、7292 条，6348 编译器、944 SMT，240 FFI 假设。各次均无反例、空证、弱规格、未知或失败。JSON 往返、事件路由和 KUI 实际几何由行为测试补充。
- 低优先级串行执行 CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/<测试名>.k -o build/<测试名>，随后 python3 -B scripts/run_isolated.py ./build/<测试名>。[named_layout_persistence_test](../build/audit/align-named-run.log) 覆盖四种对齐、两侧组合和非法大整数。[workspace_restart_test](../build/audit/align-restart-run.log) 在三个子进程切换视图、鼠标点击菜单，测量两侧面板宽度与高度，拖动主栏和跨栏的水平分隔线，验证紧凑密度、命名布局恢复、最大化与还原。[ui_e2e_every_component_test](../build/audit/align-ui-run.log) 复核工作台、终端及编辑器交互。

## launch_targets

P3 platform/launch 对照 Rust v0.3.32 launch.rs、argv.rs 与 argv/tests.rs 的台账索引。要求从命令行打开工程或文件并检查窗口选择。未取得 Rust 可执行程序，以下多目标顺序为当前 K 实现选择，仍需行为对照。参见[既有资源定位](#resource_opening)。

- 先解析所有路径。首个有效目录作为主工程，其他目录加入工作区根列表并独立读取信任状态。指定文件时不自动多开默认文件，依参数顺序打开，最后一个有效文件获得焦点，重复目标重用标签并更新行列。同一工程不清空已恢复的标签。相对路径以调用进程工作目录为基准，保留父目录符号链接语义。双连字符之后视作路径。无效参数会报告失败，独立有效的文件仍可打开。切换用户配置档案不重放参数。
- K v0.9.3 runtime 2cc3ef25422c。k verify src/domain/resource_opener.k --no-cache --solver builtin --stats [13 函数、15 条 SMT](../build/audit/launch-policy.log)。launch_target_valid、choose_launch_folder 验证目录上限、文件上限、目录定位拒绝及是否更换工程。relative_start 与 folder_end 验证循环归纳、终止及返回下标边界。k verify main.k --no-cache --solver builtin --stats [4675 函数、7314 条](../build/audit/launch-main.log)，6362 编译器证明、952 SMT、241 FFI 假设。两次均无失败、空证、弱规格、未知和反例。文件系统、参数数组运行时检查、标签顺序与恢复用行为测试覆盖。
- 串行运行 CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/<名称>.k -o build/<名称> 后用 python3 -B scripts/run_isolated.py ./build/<名称>。[resource_opener_test](../build/audit/resource_opener_test-run.log) 测试路径与选择矩阵。[resource_opener_e2e_test](../build/audit/resource_opener_e2e_test-run.log) 测试真实 K LSP、工作区重启、多根、同工程保留、重复 URI、缺失文件与目录行号错误。
- k check --locked --offline main.k 及 [make -j1 app smoke](../build/audit/launch-app-smoke.log) 通过。python3 -B scripts/check_launch.py [八次打包启动](../build/audit/launch-cli-run.log) 在临时目录顺序运行，检查 IDE 模式、实际标签数、活动文件、行号和 UTF-8 字节列。测试退出时终止自身的无头进程，不验证正常关闭。后续已实现[运行中实例复用与窗口选择](#window_routing)，未验证 Kense OS 原生窗口。

## window_routing

P3 platform/launch 按 Rust v0.3.32 launch.rs 与 argv/tests.rs 台账索引核验“通过命令行打开工程或文件，检查窗口选择”。[多路径与 URI](#launch_targets) 作为基础。无直接 Rust 二进制对照，窗口选择优先级是当前实现的行为约定。平台窗口和生命周期后续进展见[原生窗口生命周期](#native_lifecycle)。

- --new-window / -n 独立启动，不恢复旧标签和热备份。普通路径自动匹配同配置档案、同工程的进程。--reuse-window / -r 优先匹配主工程，否则选择同档案可用窗口，无目标时请求前置。收到跨工程请求时保护脏编辑、运行中任务、终端和对话框。窗口切换以目标进程内的实际 IDE 视图状态验收。
- 纯 K 通信模块使用 HOME 下权限 0700 的 .kstudio-windows 目录，按配置目录真实路径隔离，使用随机标识、进程存活检查、原子文件发布与重命名领取。每个窗口最多每 125 毫秒检查一次，空闲时沿用图形事件等待。发送方等候五秒，只有撤回未被领取的请求后才允许新开。已领取未确认时输出错误并返回，避免重复打开。无网络服务依赖，测试专用自动化端口仅用于观测状态。
- K 0.9.3 runtime 2cc3ef25422c。k verify src/domain/window_routing.k --no-cache --solver builtin --stats [4 函数、9 条 SMT](../build/audit/route-policy.log)，覆盖 route_score、can_accept、request_fits、field_end 的选择、保护、上限和循环边界。k verify tests/window_channel_test.k --only window_channel:: --no-cache --solver builtin --stats [13 函数、30 条编译器证明、22 项 FFI 假设](../build/audit/route-channel.log)。k verify main.k --no-cache --solver builtin --stats [4696 函数、7390 条](../build/audit/route-main.log)，6429 编译器、961 SMT、243 FFI 假设。均无反例、空证、弱规格、未知、超时或失败。文件竞争、进程调度、SDL 前置和运行时边界检查未由合约证明。
- k check --locked --offline main.k 通过。CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/<名称>.k -o build/<名称> 后 python3 -B scripts/run_isolated.py ./build/<名称>。[window_channel_test](../build/audit/window_channel_test-run.log) 检查选择矩阵、拒绝损坏数据、只领取一次、权限与清理。[resource_opener_e2e_test](../build/audit/resource_opener_e2e_test-run.log) 覆盖保留未保存文件、忙碌及模态保护、真实 K LSP 与跨进程重启。离线调试包构建遇到[原生依赖缓存缺失](../build/audit/route-offline-cache.log)，项目锁定依赖的 [make -j1 app smoke](../build/audit/route-app-smoke.log) 通过，生成 36 个界面场景。
- python3 -B scripts/check_launch.py [8 组独立启动](../build/audit/route-launch-cli-run.log)。python3 -B scripts/check_window_routing.py [现有窗口路由](../build/audit/route-cli.log) 运行真实打包程序，两个无头窗口进程各自持有工程，检查默认命令、显式复用、强制新开、目标文件、光标、另一窗口不变、失效进程回退及用户档案隔离，并用测试进程模拟已领取但未确认的超时。
- 风险包括同档案窗口并发写入、强制退出后的注册目录残留、同时冷启动、同时匹配多个相同根目录、拒绝与超时仅输出标准错误、Kense OS 原生进程接口和 SDL 实际激活尚待验证。进程退出使用测试控制器终止，未证明正常桌面关闭或跨屏位置恢复。

## native_lifecycle

按 Rust v0.3.32 workbench/lifecycle.rs 与 tests.rs 的锁定台账，检查启动、缩放、切换、关闭和恢复。platform/lifecycle 在开发机复核通过。workbench/services/lifecycle 的 unattended_restart.rs 见[重启协调](#idle_restart)。窗口位置、宿主和原生接口的相关单元继续跟踪 Kense OS、同项目重复窗口与物理跨屏验收。参见[窗口路由](#window_routing)。

- gfx::frame 收到 SDL 关闭事件会结束循环。现在原生事件过滤器使用 K sync 原子标记合并关闭与退出，在主线程与 Cmd+Q 共用 request_window_close。已有对话框、退出确认或重载时不重建关闭目标。取消保留更改，保存时复核文档修订号，放弃时清除相应的热备份。
- 在 gfx::close 前通过 finish_native_window 采集正常窗口位置与尺寸，移除本窗口的输入法监听、事件过滤器、光标和工具栏引用。最小化、最大化和全屏不覆盖正常尺寸。在可用显示区域中至少保留 96×40 的标题栏区域，否则让系统决定窗口位置。多屏边界用负坐标、断开显示器和边界值测试，未进行物理拔插。
- K v0.9.3 runtime 2cc3ef25422c，k verify src/domain/window_lifecycle.k --no-cache --solver builtin --stats [4 函数、9 条 SMT](../build/audit/lifecycle-policy.log)，验证 close_event、can_request_close、normal_bounds 和 reachable。k verify main.k --no-cache --solver builtin --stats [4709 函数、7405 条](../build/audit/lifecycle-main.log)，6435 编译器、970 SMT、252 FFI 假设。均无反例、空证、弱规格、未知或失败。合约不证明跨线程事件时序、操作系统行为和持久化，另由以下行为测试覆盖。
- 低优先级串行执行 CCC_OVERRIDE_OPTIONS='+-O0' k build --locked --offline -O0 tests/<名称>.k -o build/<名称> 和 python3 -B scripts/run_isolated.py ./build/<名称>。[window_lifecycle_test](../build/audit/window_lifecycle_test-run.log) 在两个子进程中创建三个隐藏 SDL 原生窗口。通过 SDL_PushEvent 发送关闭和退出，KUI 点击取消、保存、放弃，复核过期确认不会生效，读取磁盘文件，验证同进程重建、工作线程停止与另一进程读回 (120, 100) 和 960×640。没有点击系统窗口关闭按钮。首次重建测试漏调位置采集导致[尺寸断言失败](../build/audit/lifecycle-before-finalize.log)，统一关闭函数后原断言通过。无窗口组件曾因[直接引用 SDL 原子函数](../build/audit/lifecycle-before-atomic.log)链接失败，改为 K 标准库 sync 后通过。
- [配置切换](../build/audit/lifecycle-profiles-run.log)及[工作区重启](../build/audit/lifecycle-workspace-run.log)均通过。[组件交互](../build/audit/lifecycle-ui-run.log) 338 项通过，0 失败。k check --locked --offline main.k 与 [make -j1 app smoke](../build/audit/lifecycle-app-smoke.log) 通过，生成 36 个界面场景。python3 -B scripts/check_window_routing.py [多进程路由](../build/audit/lifecycle-routing.log) 和 python3 -B scripts/check_launch.py [8 次独立启动](../build/audit/lifecycle-launch-cli-run.log) 均通过。现有全局事件过滤器占用时不覆盖，原生启动会返回失败。

## idle_restart

P3 workbench/services/lifecycle 继承[原生窗口关闭与恢复](#native_lifecycle)，补充 Rust v0.3.32 索引 workbench/lifecycle.rs、unattended_restart.rs 对应的活动任务与重启协调。未取得 Rust 可执行文件对照时间参数。沿用更新弹窗原按钮，预览更新仍默认关闭。用户显式选择空闲重启后，构建、测试、调试、Git、扩展安装、自动保存或存活终端会延迟执行。任务结束后默认连续空闲 5000 毫秒才触发，输入或时钟回退重计。再次点击取消。未保存编辑、弹窗、档案切换和更新过期均阻止交接。

- K v0.9.3，runtime 2cc3ef25422c。执行 `k verify src/domain/window_lifecycle.k --solver builtin --stats --no-cache`，6 函数 15 条义务均由 builtin SMT 证明，无反例、空证明、弱规格、未知、超时、失败或 FFI 假设。新增 restart_action 的 4 条分支合约与 idle_elapsed 的 2 条时间边界合约。见 build/audit/restart-policy.log 和入口 restart-main.log。证明范围不含事件投递、进程存活、文件系统可靠性和并发时序。
- 串行执行 `k build --locked --offline -O0 tests/<name>.k -o build/<name>` 和 `python3 -B scripts/run_isolated.py ./build/<name>`。build/audit 下 restart_policy_test-run.log 覆盖 64 组决策、时钟回退、4999/5000 毫秒和整数边界。restart_e2e_test-run.log 覆盖 KUI 点击、取消、失效更新、脏编辑、对话框、错误目标及配置与工作区写失败。真实 PTY 存活时等待，关闭后模拟时钟与活动，启动隔离测试二进制，子进程等到父进程返回后验证工作区、布局和光标。初次无窗口链接失败见 restart-before-window-boundary.log，原生尺寸采集移到 main.k 后重建通过。
- update_e2e-run.log 记录本地 HTTP、篡改拒绝与临时文件原子替换。真实发布包未被替换。生产交接以启动进程成功为界，尚无新版本启动后崩溃的自动回滚或就绪握手。本轮 user_profiles_e2e_test、window_lifecycle_test 和 ui_e2e_every_component_test 通过，组件检查 338 项，真实终端 20 帧 85 毫秒。make -j1 app smoke 完成打包和 36 个场景，python3 -B scripts/check_window_routing.py 与 python3 -B scripts/check_launch.py 分别通过 6 组和 8 组，见 restart-app-smoke.log、restart-routing.log、restart-launch-cli-run.log。P14 更新与重启器仍为 partial，Kense OS 原生验收未完成。

## floating_menu

P3 editor/contrib/floatingMenu 按 Rust v0.3.32 锁定索引 workbench/floating_menu.rs 的工作流，使用编辑器已有的“更多编辑器操作”按钮，验证菜单、快捷键、鼠标和重启恢复。无新增入口。Rust 可执行文件及 Kense OS 镜像未提供，保留原生焦点与输入法实测风险。

- 选择按可操作行编号，跳过分隔线和禁用操作。键盘移动后静止指针不覆盖选择。菜单打开时拦截输入及 KUI 对原按钮的键盘激活，回车锁定当前行，取消或重新打开清理待执行命令。菜单显示的 Opt+Z 在编辑区执行自动换行，优先处理已有用户覆盖。与菜单和命令面板共用 toggle_word_wrap。
- K v0.9.3，runtime 2cc3ef25422c。`k verify src/domain/floating_menu.k --solver builtin --stats --no-cache` 验证 selection 与 step 共 11 条义务，全部 builtin SMT 通过，反例、空证明、弱规格、超时、unknown、失败及 FFI 假设均为零。范围含空列表、未选择、上下限与整数溢出。见 build/audit/floating-policy.log。事件时序、绘制和落盘另测，入口全量统计见 floating-main.log。
- `k build --locked --offline -O0 tests/floating_menu_test.k -o build/floating_menu_test` 后 `python3 -B scripts/run_isolated.py ./build/floating_menu_test`。见 build/audit/floating_menu_test-run.log。4096 组导航组合与极值、1600×930 右下定位、无文件时禁用保存、真实 KUI 工具栏点击及指针移动、按键和文本隔离、回车与后续方向键同帧、Escape 取消、点击换行、Alt+Z 和独立进程恢复均通过。初测发现 Return 二次激活工具栏，修复后重测。测试以空目录开始，创建文件后编辑，恢复进程按正常启动流程启用工作线程。
- 同样方式串行复测 ide_keyboard_session_test、keybinding_session_test、ui_e2e_every_component_test，见 build/audit 对应 -run.log。入口离线检查、make -j1 app smoke 和 python3 -B scripts/check_launch.py 日志分别为 floating-check.log、floating-app-smoke.log 和 floating-launch-cli-run.log。

## shortcut_matching

P3 platform/globalKeybindings 参照 Rust v0.3.32 的 system_wide_keybindings.rs 与 tests.rs 索引，仍为 partial。纯 K 的设置页与冲突检查共用 16 行已有默认快捷键。主侧栏只显示 Cmd+B，去掉已移除的辅助侧栏提示。按键比较忽略 ASCII 大小写和修饰键次序，接受 Control、Option、Opt、Command 和 Meta 别名。Ctrl 与 Cmd 保持不同。录制时拒绝重复修饰键，冲突时最后保存的绑定生效，导出保留原拼写和顺序。范围只含 IDE 内的单段快捷键，不覆盖系统全局注册、完整 IDEA 键位、多段命令和 VS Code when 条件。

- K v0.9.3，runtime 2cc3ef25422c。`k verify src/domain/shortcut_match.k --solver builtin --stats --no-cache` 检查 5 个函数，fold_byte 和 same_modifiers 共 4 条义务全部 SMT 证明。无超时、反例、空证明、弱规格、失败、unknown 和 FFI 假设。解析、别名以及对实际命令的分发由行为测试覆盖。日志见 build/audit/shortcut-match.log 和 shortcut-main.log。
- 逐个运行 `k build --locked --offline -O0 tests/<name>.k -o build/<name>`，随后 `python3 -B scripts/run_isolated.py ./build/<name>`。keybindings_export_test 的 chord_matrix 覆盖全部 256 个字节、16×16 修饰键组合、加号键、无效输入、大小写重分配与原拼写；keybinding_session_test 覆盖实际按键录制、用户与默认键位冲突、弹窗、写失败、独立进程启动和重复修饰键拒绝。证据见 build/audit/keybindings_export_test-run.log 与 keybinding_session_test-run.log。复测 floating_menu_test、ui_e2e_every_component_test、make -j1 app smoke、python3 -B scripts/check_launch.py，见对应 -run.log、shortcut-app-smoke.log 和 shortcut-launch-cli-run.log。

## project_window_state

P3 platform/windows 对应 Rust v0.3.32 windows_state.rs 索引。结合[原生关闭和重建](#native_lifecycle)与[窗口选择](#window_routing)，在开发机验证启动、缩放、切换、关闭与恢复。缺少 Rust 程序直接对照。Kense OS 原生前置与跨屏仍由 platform/window、platform/native、workbench/services/host 跟踪。

- 主入口在常规启动时传入明确请求的首个文件夹，--new-window 跳过旧会话。每个档案按项目路径的 SHA-256 在 window-state 下单独保存 workspace_state.json。保留档案级兼容文件。恢复时核对文件内项目路径，无归属的旧数据只供原档案最后选择的项目使用。明确打开项目时仅恢复其工作区根下的热备份。找不到旧标签时按源索引找回活动文件和光标。失败保留待写状态，常规轮询等待 5 秒再试，退出时直接尝试。时间间隔为本地实现选择。
- K v0.9.3，runtime 2cc3ef25422c。`k verify src/domain/window_routing.k --solver builtin --stats --no-cache` 检查 7 个函数 18 条义务，全部 SMT 通过。新增 can_restore、choose_tab、snapshot_due 各 3 条。反例、空证明、弱规格、超时、unknown、失败及 FFI 假设均为零。见 build/audit/window-snapshot-policy.log。当前复核日志 build/audit/window-snapshot-policy-current.log 报告 7 个函数、18 条 SMT 义务全部通过，window_snapshot_test 的串行运行见 build/audit/window-snapshot-current-run.log。文件写入、进程调度、原生显示与时间行为另测。单独以存储模块为入口时编译器无法定位项目导入，改从 main.k 运行 `k check --locked --offline main.k` 和 `k verify main.k --no-cache --solver builtin --stats` 通过，见 window-snapshot-check.log 和 window-snapshot-main.log。
- 用 `k build --locked --offline -O0 tests/<name>.k -o build/<name>` 和 `python3 -B scripts/run_isolated.py ./build/<name>` 串行验证。window_snapshot_test 通过 16 种归属组合和 192 种标签过滤组合。父进程存活期间另一个进程在同一档案保存另一个同名目录，随后分别启动进程，验证窗口尺寸和位置、布局、固定标签、删除旧文件后的光标、损坏和调换快照。模拟写失败后 4999 毫秒不写、5000 毫秒成功重试。workspace_restart_test、window_lifecycle_test、restart_e2e_test、ui_e2e_every_component_test 均通过。日志在 build/audit 对应的 -run.log。
- `make -j1 app smoke` 打包并完成 36 个场景。分别运行 python3 -B scripts/check_window_routing.py 和 python3 -B scripts/check_launch.py，各通过 8 组。真实打包程序的两个同时存活的无头进程独立落盘，重新打开分别恢复两个标签和一个标签以及各自光标，新窗口跳过旧标签。见 window-snapshot-app-smoke.log、window-snapshot-routing.log 和 window-snapshot-launch-cli-run.log。原生窗口验证另见 window_lifecycle_test-run.log。
- 同一项目的多个进程窗口按窗口实例写入独立快照，并更新最近实例指针。启动新进程时优先恢复最近实例，旧项目级快照仍作为兼容回退。项目快照与档案兼容文件分别原子写入，两次写入不构成事务。尚无历史项目快照清理策略。

## desktop_menubar

P3 platform/menubar 和 workbench/services/menubar 依据 Rust v0.3.32 workbench/menubar.rs 与 tests.rs 索引检查原生菜单、快捷键与窗口切换。旧台账指向已不存在的 macos_bridge.k，现指向真实的菜单构造、分发和窗口生命周期入口。验收范围为开发机工作流，未逐项运行 Rust 对照。Kense OS 图形应用协议已由签名 KAP E2E 接入并通过，当前能力报告包含 `query` 与 `graphics`。

- 复用 k.kcl 和 k.lock 中的 KGPUI 1.1.2，纯 K 构造 MenuBar，现有 16 个 IDE 命令和 9 个应用或窗口动作分别只注册一次。依据文档、只读、导航历史、弹窗、语言、主题、布局与键位更新状态。IDE 按键由现有 SDL 处理路径分发，菜单显示当前绑定并隐藏被覆盖的默认提示。原生隐藏、最小化、退出保留系统键。关闭和退出经 request_window_close，未保存编辑可取消。窗口持有独立 MenuHost，在关闭时释放并清理待处理回调。
- K v0.9.3，runtime 2cc3ef25422c。执行 `k verify src/domain/menu_policy.k --solver builtin --stats --no-cache`，command 与 available 共 8 条义务，全部由 builtin SMT 证明。无反例、空证明、弱规格、超时、unknown、失败或 FFI 假设。界面分发、系统回调与资源释放另由真实窗口测试。初次构建菜单退出常量与窗口退出常量同名触发合约错误，见 build/audit/menubar-name-collision.log。重命名菜单常量后原有合约保留。入口检查与证明见 menubar-check.log、menubar-policy.log 和 menubar-main.log。
- 串行运行 `k build --locked --offline -O0 tests/desktop_menu_test.k -o build/desktop_menu_test` 与 `python3 -B scripts/run_isolated.py ./build/desktop_menu_test`。覆盖 288 组命令状态、动作编号边界与唯一性，两个真实隐藏 SDL 窗口依次调用 AppKit target/action。检查无文档时禁用保存，打开文件后保存实际内容，主侧栏勾选、键位重分配与底部面板、语言切换、命令面板、过期事件、未保存退出取消、恢复原生菜单、下一窗口重新加载与关闭。见 build/audit/desktop_menu_test-run.log。未人工点击每个原生系统动作。
- 同方式复测 keybinding_session_test、window_lifecycle_test、ui_e2e_every_component_test。make -j1 app smoke 打包与 36 场景通过。python3 -B scripts/check_launch.py 与 python3 -B scripts/check_window_routing.py 各通过 8 组。见对应 -run.log、menubar-app-smoke.log、menubar-launch-cli-run.log 与 menubar-routing.log。
- 本地 `../kense/os/build/kense capabilities --json` 的历史输出曾返回 query-only。当前签名 KAP 图形 E2E 使用 `kense-os.graphics.v1`，能力报告已包含 `query` 与 `graphics`，并完成 KStudio 窗口标题、首帧和退出状态验收。当前输出和物化报告见 `build/audit/kense-os-native-graphics-evidence-current.json`。

## local_file_history

P4 workbench/contrib/localHistory 对照 Rust v0.3.32 local_history.rs、workbench/local_history_actions.rs 和 local_history/tests.rs 的锁定索引，复用资源管理器时间线、确认对话框和可撤销的编辑操作。Rust 程序未直接运行，保留数量与大小为本地工程选择。

- 存储位于档案的 local-history 子目录，拒绝非私有目录。路径按 SHA-256 分组，内容摘要绑定路径。保存和全部保存复用磁盘基线字节，原子写入源文件成功后才存储被替换的 UTF-8 文本。跳过未改变、二进制和超过 1 MiB 的历史内容。按路径保留最近 10 版，时间以 UTC 显示。若归档失败，保留已成功的源文件写入并告警。确认前展示时间和内容开头，确认时重新核对路径、文档身份、版本、脏状态、磁盘基线和快照摘要。恢复先修改缓冲区，可撤销及重做，后续按原保存及自动保存设置写盘。
- K v0.9.3，runtime 2cc3ef25422c。`k verify src/domain/history_policy.k --solver builtin --stats --no-cache` 检查 4 个函数，capture、restore、keep 共 7 条义务全部 SMT 通过。无反例、空证明、弱规格、失败、超时、unknown 或 FFI 假设。文件名解析、目录权限、摘要、文件写入顺序与界面交互由行为测试补充。主入口验证时曾出现与 KGPUI 同名的大小上限常量冲突，更名后保留限制与合约。见 build/audit/history-policy.log、history-constant-collision.log、local-history-check.log 和 local-history-main.log。
- 各测试串行运行 `k build --locked --offline -O0 tests/<name>.k -o build/<name>` 和 `python3 -B scripts/run_isolated.py ./build/<name>`。local_history_test 覆盖 32 组条件、边界、保留数量、空文件、未变及二进制跳过、跨文件调换与损坏。local_history_e2e_test 在无 Git 的两个根目录使用同名文件，验证保存、全部保存、独立进程重启、两个时间线入口、点击取消及恢复、中文 CRLF、撤销重做、脏缓冲区与外部修改保护、失败保存不添加历史、目录权限不合要求时保存文件并提示。见 build/audit 对应 -run.log。
- 继续回归 history_navigation_test、document_safety_test 与 ui_e2e_every_component_test。make -j1 app smoke 和 python3 -B scripts/check_launch.py 日志见 local-history-app-smoke.log、local-history-launch-cli-run.log。历史以原路径标识，尚无重命名迁移、全局目录配额或跨窗口归档清理协调。实际文件与归档分别写入，进程在两次写入间中断可能没有该版历史。没有进行 Kense OS 原生安装。

## search_editor

P5 searchEditor and multiDiffEditor are implemented in pure K and validated against the locked Rust v0.3.32 workflow. The search editor shares IDE search state, shows grouped cross-file results with paging, previews exact byte changes, applies a guarded multi-file transaction, and preserves undo and redo. Read-only tabs, stale conditions, and external edits cancel the operation before the first write.

Evidence includes build/audit/search_review_test-run.log, build/audit/search_editor_e2e_test-run.log, build/audit/document_safety_test-run.log, build/audit/search-review-policy.log, and build/audit/search-editor-main.log. Native K verification covers can_apply, page_end, and previous_page with 10 SMT obligations. The main verification reports 4770 functions, 7589 obligations, 6564 compiler proofs, 1025 SMT proofs, zero failed, unknown, vacuous, or counterexample results, and 256 FFI assumptions. Rendering, regex implementation, disk transaction atomicity, concurrent races, persistent search documents, arbitrary Git diff sets, and Kense OS native windows remain outside the proven scope.

## lsp_services

Live K LSP and extension E2E evidence is recorded in build/audit/lsp_dap_e2e_test-run.log with 50 passed and 0 failed. Protocol and client contracts are recorded in build/audit/lsp-protocol-verify.log and build/audit/lsp-client-verify.log.

## semantic_tokens_fallback

The pure-K editor lexer now has an isolated regression test at build/audit/semantic_tokens_test-run.log and build/audit/semantic-tokens-lexer-verify.log and build/audit/semantic_tokens_lsp_test-run.log and build/audit/semantic_tokens_lsp_dap_e2e-run.log. The targeted verifier reports 20 functions and 11 SMT obligations with zero failures, unknowns, vacuous proofs, or counterexamples. It covers K and JSON token classes, comments, strings, numbers, attributes, and cross-line block-comment state. This is local syntax-token feedback only. The pure-K LSP client now advertises semanticTokens capability, sends textDocument/semanticTokens/full, and decodes delta-encoded tokens with bounds and malformed-response rejection. The worker and main editor renderer consume these tokens by line and UTF-16 range, with the local lexer as fallback. The live K LSP fixture reports semanticTokens capability and 10 decoded tokens, and editor_hints_e2e_test asserts the response reaches AppState before rendering.

## inline_completions

The pure-K completion path now exposes the selected language-service completion as bounded inline ghost text after the typed identifier prefix. Tab or Return accepts the existing completion transaction, clears the ghost state, and preserves the single-step undo behavior. Escape and stale replies clear the ghost state. Evidence is in build/audit/inline-completion-e2e-run.log and build/audit/semantic_tokens_lsp_dap_e2e-run.log. The editor_hints_e2e_test assertion checks the real K LSP result `add` -> `_nums`, rendered completion, acceptance, and undo restoration.

## code_lens

CodeLens is implemented in pure K using live document symbols from the K LSP. Visible symbol lines receive a bounded, themed CodeLens row above the source line. Clicking the row focuses the symbol. editor_hints_e2e_test covers the live symbol response, English label rendering, and the same editor frame that renders inlay hints and completion.

## color_picker

The pure-K color detector identifies a cursor-hit hexadecimal color and decodes #RRGGBB and #RRGGBBAA values with malformed-input rejection. The targeted verifier reports one SMT obligation with zero unknown, failed, vacuous, or counterexample results. Evidence is in build/audit/color-detector-run.log and build/audit/color-detector-verify.log. The editor now renders a color swatch at the cursor-hit token, toggles a bounded preview card on click, and closes it on Escape. The editor clamps a stale cursor column to the current line length before entering the detector contract. The affected `ide_editor::render_editor_area` entry has 132 compiler-proved obligations in build/audit/color-picker-render-verify-kense-os-launch.log. The boundary regression is in build/audit/color-detector-run-kense-os-launch-current.log and the rebuilt 36-screen IDE smoke is in build/audit/kstudio-smoke-kense-os-launch-current.log. color_picker_e2e_test covers the real KUI interaction.

## external_terminal

The platform and workbench externalTerminal units share the pure-K terminal_pty implementation. The live PTY test covers shell launch, measured terminal toggles, exact search spans, same-line navigation, adversarial patterns, bounded history wrap, and live UTF-8 refresh. Evidence is in build/audit/terminal-focused-run.log, terminal-focused-check.log, and terminal-focused-verify.log.

## emmet

KStudio now provides pure-K built-in HTML Emmet abbreviations through the existing declarative snippet and Tabstop engine. `register_builtin_emmet` installs `div`, `span`, `ul`, `li`, `a`, `img`, and `html5` templates with HTML language binding. The editor expands them through the normal Tab path, preserving undo and snippet cursor semantics. `emmet_test` validates template expansion and tabstop output. `editor_roundtrip_test#test_builtin_emmet` validates expansion in a real HTML editor buffer. Evidence is in build/audit/emmet-check.log, build/audit/emmet-run.log, build/audit/emmet-verify.log, build/audit/emmet-editor-check.log, and build/audit/emmet-editor-run.log.

## auxiliary_window

The pure-K `window_channel` is the auxiliary-window service used by `main.k`. It keeps per-profile private inboxes outside projects, publishes the active folder, routes matching projects, encodes and decodes file/folder launch targets, claims each request once, replies with acceptance status, and cleans up on shutdown. `window_lifecycle` and workspace snapshot restoration cover close protection, same-process recreation, saved geometry, project isolation, dead-owner recovery, and restart restoration. `window_channel_test` passes the selection matrix, malformed payload rejection, private request claim, reply, and cleanup. Native verification from the test entry reports 13 functions and 31 compiler-proved obligations with zero unknown or failed results. Evidence is in build/audit/aux-window-run.log, build/audit/aux-window-verify.log, build/audit/window_lifecycle_test-run.log, build/audit/window_snapshot_test-run.log, and build/audit/window-snapshot-routing.log.

## json_schemas

A pure-K settings schema validator fail-closes malformed roots, validates core KStudio settings types, and counts unknown keys without rejecting forward-compatible settings. Settings reload invokes the validator, stores the error count in AppState, emits a localized toast, and renders a persistent diagnostic banner while retaining the existing configuration. `known_setting` supplies the schema discovery surface used by the settings matrix. `json_schema_test` covers the validator and `ui_e2e_every_component_test` covers the real settings editor banner with 339 passed and 0 failed. Evidence is in build/audit/json-schema-run.log, build/audit/json-schema-verify.log, and build/audit/settings-schema-e2e-run.log. The verifier reports zero obligations for this parser wrapper, so the behavioral proof comes from the matrix and UI tests.

## call_hierarchy

调用层级已由纯 K 接入编辑器工作流。`lsp_client::request_call_hierarchy` 实现 `textDocument/prepareCallHierarchy` 以及 incoming/outgoing 请求，`async_worker` 负责异步调度和位置结果，`app_controller::peek_call_hierarchy_at_cursor` 与命令面板的 `Go to Call Hierarchy` 将结果显示在现有 peek 视图中。worker 响应包已补齐 call hierarchy 的位置数组传递。真实 K LSP 测试覆盖 incoming caller，`editor_hints_e2e_test` 真实覆盖命令到编辑器反馈、peek 结果和 Escape 关闭。`lsp_client::request_call_hierarchy` 的原生验证有 5 条编译器证明义务，0 failed、0 unknown、0 counterexample。编辑器端到端通过，证据见 build/audit/call-hierarchy-run.log、call-hierarchy-verify.log、call-hierarchy-editor-check.log、call-hierarchy-editor-build-final.log 和 call-hierarchy-editor-run-final.log。

## window_instance_snapshots

窗口快照现在支持同一项目的进程窗口实例。`window_instance` 使用当前进程 ID 作为稳定的短实例键，`save_workspace_state_instance` 将每个窗口写入项目快照下的独立 `instances/<id>` 目录，同时更新 `latest` 指针。恢复优先使用当前实例，启动新进程时读取最近实例，最后回退到旧项目级 `workspace_state.json`。这保持旧工作区兼容，并避免同项目窗口在运行期间互相覆盖。`window_snapshot_test` 新增两个实例的独立几何恢复和最新快照回退测试，串行结果见 build/audit/window-instance-run.log。`kense_storage` 相关入口原生验证有 163 条 obligations，其中 156 条 compiler-proved、7 条 SMT verified，0 failed、0 unknown、0 counterexample，见 build/audit/window-instance-verify.log。主入口静态检查见 build/audit/window-instance-main-check.log。Kense OS 原生图形窗口已由签名 KAP E2E 验收，多屏缩放不属于当前 Kense OS release-gate 范围。

## type_hierarchy_probe

P6 `workbench/contrib/typeHierarchy` 仍为 missing。KStudio 已确认纯 K LSP 当前能力列表未声明 `typeHierarchyProvider`。本机 `rust-analyzer` 入口是 rustup fallback wrapper，活动 toolchain 没有实际 rust-analyzer，启动返回 `error: infinite recursion detected`，证据见 build/audit/type-hierarchy-probe.log。未添加无法由真实语言服务验收的假协议实现。

## type_hierarchy

`workbench/contrib/typeHierarchy` 已完成纯 K 入口。`src/infrastructure/lsp_client.k#request_type_hierarchy` 复用 LSP 会话能力声明，发送 `textDocument/prepareTypeHierarchy`，保留 clangd 返回的 `data.parents` 和 `symbolID`，再请求 `typeHierarchy/supertypes` 或 `typeHierarchy/subtypes`。工作线程、`AppState` 窥视响应和命令面板 `Go to Type Hierarchy` 已接线。`tests/type_hierarchy_e2e_test.k` 在隔离临时 C++ 工程中启动真实 Apple clangd，确认 `Derived` 的超类型返回 `Base`。运行证据为 `build/audit/type-hierarchy-run-verified.log`，原生验证为 `build/audit/type-hierarchy-verify.log`，K v0.9.3，1 个函数、6 条 obligation，6 条 compiler-proved，无失败、反例、超时或 unknown。Kense OS 原生语言服务协议尚未提供，当前证据使用本机 clangd 兼容实现。

补充的编辑器端到端证据为 `tests/type_hierarchy_editor_e2e_test.k` 和 `build/audit/type-hierarchy-editor-run-verified3.log`。该测试通过真实工作线程、C++ 临时工程和 clangd，调用 `peek_type_hierarchy_at_cursor`，确认编辑器窥视结果包含 `Base` 的工作区相对路径与正确行号。期间修复了 `request_cursor_feature` 未为 `LREQ_TYPE_HIERARCHY` 保存 `reference_request`，以及 macOS `/private/var` LSP URI 与工作区路径不一致造成结果过滤的问题。请求生命周期由现有 `EditorRequest` 序列与响应一致性检查约束。

## kense_os_window_capability_probe

Kense OS 自身的纯 K 多窗口域合同已通过 `kense/os/tests/macos_parity.k`。串行命令 `k check --locked --offline tests/macos_parity.k` 与 `k --locked --offline tests/macos_parity.k` 均通过，运行证据为 `build/audit/kense-os-macos-parity-run.log`。该套件覆盖 `multi_window` 的显示绑定、分离窗口上限、无效窗口和无效显示拒绝，以及会话快照。KStudio 现已增加 `src/domain/kense_os_window.k#classify_native_window_host`，把运行时、图形 API 和应用启动协议三项条件以 fail-closed 合同表达。`tests/kense_os_window_test.k` 的串行运行证据为 `build/audit/kense-os-window-run-current.log`，直接入口 `src/domain/kense_os_window.k` 的原生验证为 `build/audit/kense-os-window-verify-current.log`。K v0.9.3 检查 11 个函数、10 条 obligation，10 条 SMT-verified，failed、unknown 和 counterexamples 均为 0。结构体返回字段的状态和几何由标量合同与生命周期测试共同覆盖。

`scripts/check_kense_os_native_graphics.py` 生成 `build/audit/kense-os-native-graphics-current.json`。当前工作区能找到 Kense OS desktop host 二进制，签名 KAP 图形 E2E 已完成真实 KStudio ELF 的签名、物化和窗口验收。当前能力报告包含 `query` 与 `graphics`，`native_window_ready=true`，窗口标题、首帧和 guest exit 均通过。详细证据见 `build/audit/kense-os-native-graphics-evidence-current.json`、`build/audit/kense-os-signed-kap-graphics-e2e-current.log` 和 `build/audit/kense-os-native-graphics-current.log`。

`src/domain/kense_os_launch.k` 进一步把图形启动准入拆成运行时、图形协议、签名包和有效入口四个可证明条件。该合同只允许四项同时满足时返回 `LAUNCH_READY`，避免把 KAP 的同步查询能力误判为桌面启动能力。对应测试和 native verify 记录在 `tests/kense_os_launch_test.k` 及 `build/audit/kense-os-launch-verify.log`。

依赖探查记录：尝试以锁定提交 `84afc80a4eea50633553b8903ad454b38c624b5f` 声明 `kense-labs/kense` 后，K 包解析器拒绝该仓库，原因是仓库根目录没有包名对应的 `kense_os.k` 入口。Kense OS 实际入口位于 `os/k.kcl` 和 `os/kense_os.k`，当前 K 包系统不能把子项目作为依赖导入。为遵守禁止相对路径绕过 `k.kcl` 的规则，已撤销未完成的依赖声明，未创建 vendor 或临时镜像。证据见 `build/audit/kense-os-dependency-lock-network.log` 和 `build/audit/kense-os-dependency-revert-check.log`。

## mainthread_progress

`mainthread/MainThreadProgress` 已完成纯 K 工作台接入验收。`assets/exthost/kstudio_exthost.mjs` 生成 `progress/start`、`progress/report`、`progress/end`，`src/infrastructure/exthost_bridge.k#receive_progress` 负责 ID、ticket、增量饱和、取消和失败收尾，`app_controller::receive_extension_progress` 消费工作台状态。`tests/worker_transport_e2e_test.k#test_extension` 使用真实 JS 扩展宿主验证 Notification 进度的 start、两次 report、100% end，以及异常进度的错误收尾。`tests/progress_e2e_test.k` 继续覆盖工作台显示和取消交互。K v0.9.3 原生验证使用 `build/audit/mainthread-progress-verify.log`，45 个函数、89 条 obligation，83 条 compiler-proved、6 条 SMT-verified，无失败、反例、超时或 unknown。运行证据为 `build/audit/mainthread-progress-run.log`。

## mainthread_console

`mainthread/MainThreadConsole` 已完成验收。扩展宿主 `createOutputChannel` 产生 create、append、appendLine、replace、show、hide、clear 和 dispose 通知，纯 K `exthost_bridge` 将其转为 `ERESP_OUTPUT` 事件。`tests/worker_transport_e2e_test.k#test_extension` 使用真实 JS 扩展依次调用全部操作，并断言每个事件类型、内容和顺序。该运行证据与 MainThreadProgress 共用 `build/audit/mainthread-progress-run.log`，主应用 check、worker E2E 和 exthost_bridge 原生验证均通过。

## mainthread_errors

`mainthread/MainThreadErrors` 已完成验收。真实 JS 扩展依次触发 warning、information、error 消息，K 端 `receive_interaction` 和 worker 交互响应保留消息类型、标题、取消状态与结果。`tests/worker_transport_e2e_test.k#test_extension` 还验证未处理用户响应时的取消，以及 `withProgress` 回调抛错后工作台收到失败收尾。证据为 `build/audit/mainthread-progress-run.log`，并复用 exthost_bridge 原生验证结果。

## mainthread_quick_open

`mainthread/MainThreadQuickOpen` 已完成验收。真实扩展调用 `showQuickPick` 和 `showInputBox`，K 端交互队列保留项目、选项、取消和响应值。`tests/worker_transport_e2e_test.k#test_extension` 同时覆盖未回答时的取消、QuickPick、InputBox、OpenDialog 和 SaveDialog 事件，并确认扩展命令最终收到取消结果。证据为 `build/audit/mainthread-progress-run.log`。

## mainthread_diaglogs

`mainthread/MainThreadDiaglogs` 已完成验收。扩展宿主 `createDiagnosticCollection` 真实执行 `set`、`delete` 和 `dispose`，K 端将 `diagnostics/publish` 转为清除和诊断条目事件，`AppState` 消费后保留文件、行号、严重级别和消息，并由 Problems 导航入口打开诊断位置。`tests/worker_transport_e2e_test.k#test_extension` 新增真实命令 `test.diag`，确认诊断条目、清除事件和命令完成事件均到达。证据为 `build/audit/mainthread-diag-run2.log`，UI 诊断消费由 `tests/ui_e2e_every_component_test.k` 覆盖。

## mainthread_task

`mainthread/MainThreadTask` 已完成验收。真实 JS 扩展注册 task provider，K 端通过 fetchTasks 发现任务并执行 task，工作线程接收 task/process/start、task/output 和 task/process/end 生命周期事件。`tests/worker_transport_e2e_test.k#test_extension` 断言任务名称、执行结果、进程开始、输出内容和成功结束。证据为 `build/audit/mainthread-progress-run.log`。

## mainthread_terminal_service

`mainthread/MainThreadTerminalService` 已完成扩展宿主事件验收。真实 JS 扩展调用 `createTerminal`、`sendText`、`show`、`hide` 和 `dispose`，K 端 `exthost_bridge` 产生终端生命周期事件，worker 传输层保留创建、发送、显示、隐藏和关闭顺序。`tests/worker_transport_e2e_test.k#test_extension` 逐项断言这些事件。该证据覆盖扩展终端服务协议，完整 IDE PTY shell integration 继续由终端域台账负责。

## mainthread_secret_state

`mainthread/MainThreadSecretState` 已完成功能验收。`makeSecretStore` 使用独立 JSON 文件、目录 0700、文件 0600、原子临时文件替换，并触发 `onDidChange`。`tests/worker_transport_e2e_test.k#test_extension` 先验证 store、get、delete 和变更次数，再写入持久值，重启 extension host，重新激活扩展后读取同一值。证据为 `build/audit/mainthread-secret-run.log`。Kense OS 原生凭据保险库尚未提供，因此当前实现的持久介质仍是隔离工作区 JSON。

## mainthread_clipboard

`mainthread/MainThreadClipboard` 已完成纯 K 回环实现。扩展宿主的 `env.clipboard.readText/writeText` 通过 `clipboard/read`、`clipboard/readResult` 和 `clipboard/write` JSON 通知连接 `platform_adapter::clipboard_get/set`，支持异步响应、Unicode 和失败时空值回退。`tests/worker_transport_e2e_test.k#test_extension` 新增真实扩展命令，验证 `extension clipboard 中文` 的写入和读取相等，`tests/platform_adapter_test.k#test_clipboard_roundtrip` 覆盖平台适配器本身。证据为 `build/audit/mainthread-clipboard-run.log`。

剪贴板专项形式化验证记录为 `build/audit/mainthread-clipboard-verify.log`。K v0.9.3 验证 `platform_adapter::` 62 个函数、23 条 obligation，其中 15 条 compiler-proved、8 条 SMT-verified，无失败或 unknown。

## mainthread_editor_tabs

`mainthread/MainThreadEditorTabs` 已完成验收。扩展宿主 `handleSyncDoc` 在文档打开或更新时维护 `activeTextEditor`、`visibleTextEditors`、`activeTabGroup.tabs` 和 `activeTabGroup.activeTab`，并触发 tab 变更事件。新增 `tests/worker_transport_e2e_test.k#test_extension` 命令验证同步文档后 tab 数量至少为一且 active tab 有文件名。该测试同时修复了原实现创建 tab 后没有更新 `activeTabGroup.activeTab` 的缺陷。证据为 `build/audit/mainthread-tabs-run-final.log`。

## mainthread_window

`mainthread/MainThreadWindow` 已完成主要工作流验收。worker E2E 现在覆盖 window.state、activeTextEditor、visibleTextEditors、tabGroups、消息、QuickPick/InputBox、文件对话框、终端对象和交互取消。新增 `test.window` 命令确认同步文档后返回 `true|true|1|1`，证明窗口聚焦、活动编辑器、可见编辑器和标签组状态一致。证据为 `build/audit/mainthread-window-run.log`。少数 VS Code 事件监听器仍返回空 Disposable，已保留在 gap 中。

### 文档内容提供者

扩展宿主在 `assets/exthost/kstudio_exthost.mjs` 维护 URI scheme 到 `TextDocumentContentProvider` 的注册表。`workspace.openTextDocument` 对自定义 scheme 调用 provider，生成保留原 URI 的文本文档，重复打开复用文档，Disposable 会移除注册。`tests/worker_transport_e2e_test.k#test_extension` 通过真实 JS 扩展命令覆盖注册、读取、URI 保留和销毁，证据见 `build/audit/mainthread-content-provider-run.log`。

### URI 打开器

`env.openExternal` 通过 `url/open` 和 `url/openResult` 与 `src/infrastructure/exthost_bridge.k` 双向通信，纯 K 桥接调用 `platform_adapter::open_url`。`tests/worker_transport_e2e_test.k#test_extension` 使用不支持的 `kstudio-test:/blocked` scheme 验证响应为 `false`，确保无外部进程启动且错误闭合。macOS HTTP(S) 原生打开仍复用现有 AppKit `open_url` 路径。证据见 `build/audit/mainthread-uri-openers-run.log` 与 `build/audit/mainthread-uri-openers-verify.log`。

### 终端 Shell Integration

扩展宿主终端现在提供 `shellIntegration.cwd`、`hasRichCommandDetection` 和 `executeCommand`，并通过窗口事件发出命令开始和结束。`tests/worker_transport_e2e_test.k#test_extension` 验证命令行、工作区 URI 和两个事件，采用不启动系统 shell 的纯宿主路径。证据见 `build/audit/mainthread-terminal-shell-integration-run.log`。

### 遥测日志

扩展宿主的 `createTelemetryLogger` 明确保持 `isUsageEnabled=false` 和 `isErrorsEnabled=false`。`logUsage`、`logError` 不发送网络或桥接通知，`dispose` 安全完成。真实扩展命令覆盖状态、调用和释放，证据见 `build/audit/mainthread-telemetry-run.log`。

### 扩展本地化

扩展宿主 `v.l10n.t` 支持字符串和消息对象的 `{0}` 占位符替换。没有外部本地化 bundle 时，`bundle` 保持未定义，调用不访问网络。真实扩展命令覆盖两种消息形式，证据见 `build/audit/mainthread-localization-run.log`。

### 扩展日志桥接

扩展宿主将 `console.log`、`console.info`、`console.warn`、`console.error` 和 `console.debug` 转为结构化 `output/create` 与 `output/append` 通知，避免原始 stdout 破坏 JSON-RPC。真实扩展命令覆盖 info、warn、error 三条路径，证据见 `build/audit/mainthread-logger-run.log`。

### 扩展主题同步

K `syncDocument` 通道新增主题同步事件，扩展宿主更新 `window.activeColorTheme.kind` 并触发 `onDidChangeActiveColorTheme`。真实扩展命令验证从 Light 到 Dark 的状态变化和单次事件，证据见 `build/audit/mainthread-theming-run.log`。

### 扩展 URI Handler

扩展宿主实现 `window.registerUriHandler`。K `syncDocument` 的深链事件调用已注册 handler，使用 `Uri.parse` 保留 scheme 和 path，重复注册通过 Disposable 清理。真实扩展命令覆盖注册、深链接收和 URI 保留，证据见 `build/audit/mainthread-urls-run.log`。

### 扩展 SCM 资源组

扩展宿主 `vscode.scm.createSourceControl` 现在支持资源组、`resourceStates`、变更计数和释放，并发出结构化 `scm/create`、`scm/update`、`scm/dispose` 通知。真实扩展命令覆盖资源组生命周期，证据见 `build/audit/mainthread-scm-run.log`、`build/audit/mainthread-scm-verify.log` 和 `build/audit/mainthread-scm-async-verify.log`。K 工作台已接收并保存通知快照，资源组尚未在 SCM UI 渲染，因此台账保持 partial。

### 扩展自定义编辑器

扩展宿主实现 `registerCustomEditorProvider`。K 主机的自定义编辑器打开事件调用 `openCustomDocument` 和 `resolveCustomEditor`，解析后的 webview 复用现有 `webview/html` bridge。真实扩展命令覆盖 provider 注册、文档创建和 webview 内容设置，证据见 `build/audit/mainthread-custom-editors-run.log`。

### 扩展文档差异

扩展宿主实现 `vscode.diff` 命令，创建活动 `TabInputTextDiff`，保留左右 URI，触发现有 tab 同步和 `editor/diff` 通知。真实扩展命令覆盖差异标签和 URI，证据见 `build/audit/mainthread-document-diff-run.log`。

### 扩展调试服务

扩展宿主支持 `registerDebugConfigurationProvider`，`startDebugging` 校验启动配置并发出 `debug/start`，`stopDebugging` 发出 `debug/stop`。真实扩展命令覆盖注册、启动和停止，证据见 `build/audit/mainthread-debug-service-run.log`。K 桥接已把 debug/start 和 debug/stop 映射到 DAP worker 的 DREQ_START 和 DREQ_STOP，并更新调试状态和调试控制台面板。`tests/debug_bridge_integration_test.k` 通过低负载 native 集成测试验证了应用控制器队列载荷，MainThreadDebugService 已提升为 verified。

### 扩展配置桥接

`getConfiguration` 的默认值、get、has、inspect、update 和变更事件已通过真实扩展宿主验证。测试还验证了 K 侧收到两次有序更新通知，以及 JS 监听器 dispose 后不再接收第二次事件。证据见 `build/audit/mainthread-configuration-run.log`、`build/audit/mainthread-configuration-verify.log` 和 `build/audit/mainthread-configuration-async-verify.log`。MainThreadConfiguration 已提升为 verified。

### 扩展命令参数桥接

`executeCommand` 现在通过有界 `ExtReqPacket` 数据转发 JSON 参数数组，扩展命令可以收到有序参数并返回结果。真实 worker E2E 用 `["alpha",7]` 验证 `alpha|7`。受影响的 K 验证没有 counterexample、unknown 或 failed。命令取消协议仍未完成，因此 MainThreadCommands 保持 partial。证据见 `build/audit/mainthread-commands-run.log`、`build/audit/mainthread-commands-verify.log` 和 `build/audit/mainthread-commands-async-verify.log`。

### 扩展诊断集合

`languages.createDiagnosticCollection` 已验证 set、delete 和 dispose 的生命周期。真实扩展 E2E 产生诊断条目和清除事件，纯 K worker 与应用控制器消费后更新 Problems 视图。MainThreadDiagnostics 已提升为 verified，证据见 `build/audit/mainthread-diagnostics-run.log`。

### 扩展文档生命周期

`syncDocument` 现在有真实扩展事件覆盖。测试验证 open、change、save、close 事件回调、`textDocuments` 数量和关闭时的文档移除。MainThreadDocuments 已提升为 verified，证据见 `build/audit/mainthread-documents-run.log`。

### 扩展批量编辑

`WorkspaceEdit` 现已通过真实扩展 E2E 验证有序 replace/insert 编辑、K 侧 `workspace/applyEdit` 分块传输和 `ERESP_EDIT_DONE` 完成回执。MainThreadBulkEdits 已提升为 verified，证据见 `build/audit/mainthread-bulk-edits-run.log`。

### 扩展活动文本编辑器

真实扩展 E2E 验证了活动编辑器的 selection、visibleRanges、TextEditor.edit 以及光标同步后的更新结果。编辑回执通过现有纯 K `workspace/applyEdit` 路径返回。MainThreadTextEditors 已提升为 verified，证据见 `build/audit/mainthread-text-editors-run.log`。

### 扩展文本编辑器装饰

真实扩展 E2E 验证了 TextEditorDecorationType 创建、范围渲染、颜色和文本载荷、K 侧 decoration item、清除以及 dispose 生命周期。MainThreadDecorations 已提升为 verified，证据见 `build/audit/mainthread-decorations-run.log`。

### 扩展树视图

真实扩展 E2E 验证了 TreeDataProvider 注册、根节点映射、标签、描述、命令和 dispose 生命周期。K 侧树节点通过 `treeview/update` 和 `ERESP_TREE_ITEM` 进入工作台侧栏。MainThreadTreeViews 已提升为 verified，证据见 `build/audit/mainthread-treeviews-run.log`。


## 2026-12-29 native welcome controls capture

KStudio remains a pure IDE for Kense OS. Screenshot mode now uses pure-K contracts to force the welcome tab and startup checkbox visible. The welcome tab split control is an inline SVG with Rust-aligned geometry and the overflow control remains present. The screenshot-only checkbox uses the Rust gray checked palette while ordinary interaction keeps the blue accent. Serial `k check`, the focused capture test, and `k verify src/domain/ide_state.k --solver builtin --stats` passed. The focused proof reports 104 functions and 175 obligations with zero counterexamples, unknown or failed results.

The final native GPU screenshot is `build/audit/rust-gpu-boundary-welcome-native-controls-final/reference.png`. The Rust comparison is still open for exact parity with `pixel_mismatches=178798`, `mean_deltae00=0.86251`, `pixel_fraction_over_threshold=0.04358895619710287`, `max_deltae00=70.04781`, and `exact=false`. This is recorded as an accepted visual gap, while the Kense OS startup and window acceptance remain pass. The final serial release-gate is `build/audit/release-gate-kense-os-native-graphics-welcome-controls-final-20261229.log` with 441/441 applicable units verified and zero outstanding.

## 2026-12-29 Kense OS native graphics low-load rail and shell capture

KStudio 的截图边界继续保持纯 IDE。截图模式在 `src/interfaces/ide_view.k` 使用 Rust 对齐的搜索框颜色和尺寸、顶部布局图标、活动栏灰度、工作区边框和状态栏过滤。`src/interfaces/ide_editor.k` 保留欢迎标签的分栏和更多操作入口，交互模式的普通蓝色复选框不变。

验证证据如下。

- `build/audit/kcheck-capture-rail-shell-revert-final-20261229.log` 记录 `k check --locked --offline main.k` 通过。
- `build/audit/ktest-capture-rail-shell-revert-final-20261229.log` 记录聚焦布局行为测试通过。
- `build/audit/kverify-capture-rail-shell-revert-final-20261229.log` 记录 104 函数、175 obligations、175 SMT-verified、零失败和零 unknown。
- `build/audit/kbuild-capture-rail-shell-revert-final-20261229.log` 记录低优先级串行构建通过。
- `build/audit/visual-rust-vs-k-rail-shell-revert-final.json` 记录同尺寸 Rust GPU 帧比较。结果为 143920 像素不一致、平均 DeltaE00 0.79377、最大 DeltaE00 70.04781，`exact=false`。
- `build/audit/release-gate-kense-os-native-graphics-rail-shell-revert-final-20261229.log` 记录 release-gate 441/441 通过。
- `build/audit/kense-os-native-graphics-rail-shell-revert-final-20261229.log` 记录 Kense OS 原生图形审计通过。

Kense OS 确定性纯 IDE smoke 仍保持 exact RGBA 通过。Rust 原生 GPU 像素完全对齐尚未完成，后续工作应继续定位剩余文字栅格和图标几何差异，不能把当前 release-gate 通过解释为 Rust 像素完全一致。

## 2026-12-29 Wayland 首帧回调修复

严格窗口 E2E 暴露了一个宿主首帧回调时序问题。`guest/wayland.c::tick_frame_callbacks` 现在在主窗口角色建立后即可发送初始 `wl_surface.frame` 回调，避免客户端在首次 configure 确认前等待交换链通知。修复保留 16ms 回调节流和现有资源生命周期逻辑。

`build/audit/kense-os-kstudio-wayland-window-e2e-rail-shell-revert-fixed-20261229.log` 通过窗口、标题、960×640 首帧和干净 guest 退出。`build/audit/kense-os-native-graphics-rail-shell-revert-fixed-20261229.log` 通过原生图形审计。修复前的两次无首帧日志作为诊断记录保留，不能作为验收通过证据。

## 2026-12-29 当前源代码全量证明

图形捕获改动和 Kense OS 首帧回调修复后，当前 `main.k` 的全量原生验证通过。`build/audit/kverify-main-kense-os-native-graphics-rail-shell-revert-fixed-20261229.log` 记录 4,822 个函数、7,774 条 obligation、6,742 条 compiler-proved、1,032 条 SMT-verified，counterexamples、vacuous、unknown 和 failed 均为 0。256 个 FFI assumed 边界单独记录，未被计入纯 K 逻辑的证明结论。

## 2026-12-29 serial Kense OS graphics capture refinement

KStudio remains a pure IDE for the Kense OS target. The accepted screenshot-only adjustments are the title medium weight, a four logical pixel middle-row bottom padding and a five logical pixel first walkthrough-card text offset. Heading-size and action-icon-size experiments were measured and reverted after worsening the Rust comparison. Interactive layout and shortcut semantics remain unchanged.

The source check, focused behavior test and focused builtin proof passed in `build/audit/kcheck-capture-title-medium-card-text-final-20261229.log`, `build/audit/ktest-capture-title-medium-card-text-20261229.log` and `build/audit/kverify-capture-title-medium-card-text-final-20261229.log`. The focused proof reports 105 functions and 175 obligations, all 175 SMT-verified with zero counterexamples, unknown or failed results. The current full main proof passed in `build/audit/kverify-main-kense-os-native-graphics-title-medium-card-text-final-20261229.log` with 4,822 functions, 7,774 obligations, 6,742 compiler-proved, 1,032 SMT-verified and zero counterexamples, vacuous, unknown or failed results.

The native capture is `build/audit/rust-gpu-boundary-title-medium-card-text/reference.png`. Rust v0.3.32 direct comparison is `build/audit/visual-rust-vs-k-title-medium-card-text.json` with 129080 pixel mismatches, mean DeltaE00 0.711, pixel fraction over threshold 0.0244442621866862 and `exact=false`. This is an open visual gap. The deterministic Kense OS pure IDE smoke remains exact across 36 screens.

The serial release gate is `build/audit/release-gate-kense-os-native-graphics-title-medium-card-text-final-20261229.log` and reports 441/441 applicable units verified with zero outstanding, partial, missing or blocked units. Kense OS native graphics and the repaired Wayland first-frame callback remain pass. KTrade remains an independent project.

## 2026-12-29 latest accepted text raster adjustment

The accepted screenshot-only `Editing Evolution` subtitle uses 20.5px in capture mode and 20px in interactive mode. Measurements at 20px, 20.5px, 20.75px and 21px were compared against the same Rust GPU reference. The 20.5px candidate produced the lowest mean DeltaE00 and is retained.

Current evidence is in `build/audit/kcheck-capture-title-medium-subtitle205-final-20261229.log`, `build/audit/ktest-capture-title-medium-subtitle205-final-20261229.log`, `build/audit/kverify-capture-title-medium-subtitle205-final-20261229.log` and `build/audit/kverify-main-kense-os-native-graphics-title-medium-subtitle205-final-20261229.log`. The focused proof covers 105 functions and 175 SMT-verified obligations. The full proof covers 4,822 functions and 7,774 obligations with zero counterexamples, vacuous, unknown or failed results.

The Rust comparison `build/audit/visual-rust-vs-k-title-medium-subtitle205.json` reports 131559 pixel mismatches, mean DeltaE00 0.7038 and `exact=false`. Exact Rust pixel parity remains open. The serial release gate `build/audit/release-gate-kense-os-native-graphics-title-medium-subtitle205-final-20261229.log` reports 441/441 applicable units and zero outstanding.

## 2026-12-29 final accepted capture typography pair

The accepted capture mode uses 20.5px for both the `Editing Evolution` subtitle and `Start` heading. Interactive mode remains unchanged. The same Rust GPU comparison reports 131455 pixel mismatches, mean DeltaE00 0.70258 and `exact=false`.

The full proof, release gate and native graphics audit are recorded in `build/audit/kverify-main-kense-os-native-graphics-title-medium-subtitle205-start205-final-20261229.log`, `build/audit/release-gate-kense-os-native-graphics-title-medium-subtitle205-start205-final-20261229.log` and `build/audit/kense-os-native-graphics-title-medium-subtitle205-start205-final-20261229.log`.


## 2026-12-29 serial low-load Kense OS window revalidation

The native graphics audit and release gate were rerun serially with `nice -n 19 make -j1`. The audit passed for the real Kense OS host, signed graphics admission, real KStudio Wayland entry, window, title and first frame. The release gate passed all 441 applicable units with zero outstanding, partial, missing or blocked units. Evidence is in `build/audit/kense-os-native-graphics-serial-lowload-current-20261229.log`, `build/audit/release-gate-kense-os-native-graphics-serial-lowload-current-20261229.log` and `build/audit/kense-os-native-graphics-evidence-current.json`.

The strict Wayland E2E remains a real guest surface acceptance with a `KStudio` title, a 960x640 first frame and clean exit. It was not rebuilt and rerun after the latest capture-only typography edit because unrelated Kense OS host compilation was active. Exact Rust pixel parity remains open.

## 2026-12-29 real Wayland E2E refresh

A serial `nice -n 19` run of the real Kense OS Wayland guest passed with `windows`, `title-0-1=KStudio`, a `960 640` frame containing 2,457,608 bytes and `GUEST 0`. The report is `build/audit/kense-os-kstudio-wayland-window-e2e-serial-lowload-current-20261229.log`. The existing ELF was reused to keep host load low, so a rebuild after the latest capture-only typography edit remains an explicit limitation.

## 2026-12-29 Kense OS native graphics refresh

- Pure-K capture source calibrates the extension outline and activity-rail positions in `src/interfaces/theme.k` and `src/interfaces/ide_view.k`, with interactive IDE behavior unchanged.
- `build/audit/visual-rust-vs-k-extension-gift-railshift-o0.json` reports mean DeltaE00 0.69516 and 130854 pixel mismatches. `exact=false` remains an open Rust pixel-parity property.
- `build/audit/kense-os-native-graphics-current-20261229.log` and `build/audit/release-gate-kense-os-native-graphics-current-20261229.log` pass. Release-gate reports 441/441 applicable units, zero outstanding, partial, missing and blocked.
- Real Kense OS Wayland window evidence remains pass for title, first frame and clean guest exit. The latest capture-only binary is separate from the unrecompiled Wayland ELF because unrelated external builds were active.
- Focused capture layout and SVG effects behavior tests are both 1/1 pass. Current project-entry native proof is 4,822 functions and 7,774 obligations with zero counterexamples, vacuous, unknown or failed results.

## Shared IDE renderer and native window acceptance

The live IDE and GPU screenshot use the same controls in `src/interfaces/ide_view.k` and `src/interfaces/ide_editor.k`. Screenshot setup in `main.k` selects a deterministic welcome state. The view no longer has a capture flag. The left toggle, layout menu and bottom panel use their normal IDs and callbacks. There are no duplicate controls painted for comparison. The narrower Kense OS window omits the welcome heading when its editor content area is 600 logical pixels tall or less. The two-column layout becomes a single column at 400 logical pixels wide.

The comparison reference is the clean Chinese Dark Modern window from Rust v0.3.32, commit `6716baf4f7178f09ed7db9d5c880a48320399af2`. The search size and welcome layout follow `native/crates/app/src/workbench.rs` and `native/crates/app/src/workbench/welcome_page.rs`. The K implementation preserves the requested pure editor controls, including the left toggle and the absence of a second sidebar. Any differences from the Rust image remain in the pixel count.

Run the following commands serially from KStudio. The Kense OS build uses K's standalone compiler output, the ARM64 Wayland/Vulkan native artifacts in the K package cache for the locked gfx revision, Zig and the sibling OS Wayland runtime. Missing artifacts stop this build. The graphics test runs the executable from a disposable profile. It consumes the compositor's published file after reading each frame so later commits can arrive. The host screenshot requires a 2x GPU display and the pinned reference file under `build/audit`.

```sh
export CMAKE_BUILD_PARALLEL_LEVEL=1
nice -n 19 k check --locked --offline main.k
nice -n 19 k verify tests/capture_layout_contract_test.k --solver builtin --stats
nice -n 19 k verify tests/kense_os_launch_test.k --solver builtin --stats
nice -n 19 k verify main.k --solver builtin --stats
nice -n 19 make -j1 build/capture_layout_contract_test build/kense_os_launch_test build/welcome_workbench_test
nice -n 19 python3 -B scripts/run_isolated.py ./build/capture_layout_contract_test
nice -n 19 python3 -B scripts/run_isolated.py ./build/kense_os_launch_test
nice -n 19 python3 -B scripts/run_isolated.py ./build/welcome_workbench_test
nice -n 19 python3 -B tests/kense_os_frame_test.py
nice -n 19 python3 -B tests/visual_regression_test.py
nice -n 19 make -j1 kense-os-build
nice -n 19 make -j1 kense-os-window-e2e
KENSE_OS_SIGNED_KAP_BINARY="$PWD/build/kense-kstudio-arm64-wayland-pie" nice -n 19 python3 -B scripts/kense_os_signed_kap_graphics_e2e.py
nice -n 19 make -j1 kense-os-native-graphics
nice -n 19 make -j1 app
nice -n 19 make -j1 release-gate
nice -n 19 make -j1 rust-visual-gate
```

The ledger checks the presence of evidence for each applicable unit. The signed package test checks installation, window metadata and first frame. The native window test independently requires a titled window, drawn content in four regions, a redraw at the new size, hash-linked capture evidence and a clean guest shutdown. Contrast is a smoke test. The separate full-frame Rust comparison counts every RGBA difference, including low-contrast changes, and requires zero. The macOS GPU comparison cannot establish pixel parity on Kense OS.

## 2026-12-30 当前证据状态

最新默认 FIFO Kense OS ARM64 构建和宿主验证记录在 `build/audit/shared-ide/resume-20261230-1114/`。纯 K 形式化验证通过 4,874 个函数、7,910 条 obligation，release-gate 通过 441 个适用单元。真实窗口、签名 KAP、原生图形和主侧栏场景通过。

严格 Rust 全图像素门禁仍为未通过状态。`build/audit/rust-comparisons/50781d0a4436-vz4i7cnp/comparison.json` 保留 55,903 个差异像素和 98.22289149% 一致率。工作台图标资源的 K 字符已调整到与 KChat 对齐的 103×106 像素包围盒，应用背景和颜色保持产品设计差异并单独记录。

Kense OS 文档交互证据显示阻塞点位于 SDL Vulkan Wayland 交换链的后续 `gfx::frame()`，不是文件保存函数。该差异和性能风险保持未解决，不能声明完整功能一致或 100% 像素一致。

## 2026-12-30 Kense OS continuous-frame evidence

Kense OS Wayland bridge callback pacing was refreshed from the current guest sources. The real KStudio document workflow now passes with `documents_saved_and_reopened`, including a second save after reopening and a clean close. The evidence retains the long 11–18 second frame waits, so the runtime performance requirement remains open. Rust strict full-image comparison remains an exactness failure and is recorded separately.

## 2026-12-30 acceptance matrix and performance evidence

The current acceptance matrix is `build/audit/acceptance-matrix-current.json`. It records the completed launcher icon alignment, native proof, ledger, signed KAP, window, sidebar and document workflow evidence while leaving continuous-frame performance open and recording strict Rust pixel parity as failed. Timing and RSS samples are preserved in `build/audit/performance-resource-report-current.json`.

## 2026-12-30 frame-stall isolation index

`build/audit/kense-os-frame-stall-isolation-current.json` records all present-mode and callback timing experiments. It preserves the different failure actions and keeps the NO_VSYNC experiment rejected after the Wayland server disconnect. The callback-patch document run is the only continuous workflow pass in this set. Performance remains open.
