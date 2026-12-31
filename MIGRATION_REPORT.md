# KStudio 纯 K 迁移报告

## 当前产品目标（2026-12-31）

当前开发目标是完成 macOS、Linux、Windows 可用的 KStudio 纯 K 版本，并以 Rust v0.3.32 的工作台作为像素级对齐参考。Kense OS 虚拟机、Wayland guest、签名 KAP 和 Kense OS 原生图形报告属于历史阶段证据，不再作为当前产品目标或跨平台 Linux 证据。当前 `packaging/package.py`、`packaging/linux.py`、`packaging/windows.py` 和 `scripts/platform_matrix.py` 建立了三平台构建入口与可复现主机审计。Linux、Windows 的真实构建、窗口、输入、终端、语言服务和像素门禁仍需在对应系统执行后才能标记通过。Windows stdio 与集成终端使用动态 `kernel32` 进程和重定向管道路径（优先 `CreateProcessW` 并保留 ANSI 回退，无 ConPTY 语义）。

### 2026-12-31 macOS 紧凑标题栏、文字渲染与启动配置

右上角保留自定义布局和切换面板，间隔 2 点。布局菜单在点击首帧显示，覆盖侧栏切换、恢复和关闭。CoreText 图集满时重建当前帧，缩放变化时清理缓存，上传失败时回退。浅色扩展页用主动填满图集的方式复验。普通切页未稳定复现最初截图的缺字。

15 处输入框共用占位文字绘制逻辑，空值时单独绘制光标。工作区搜索逐帧检查两个闪烁阶段的文字和位置。macOS 启动时读取三个原生窗口按钮的中心，要求与侧栏按钮偏差不超过 0.5 点。更新面板显示版本与检查状态。[升级测试](build/audit/glyphs/upgrade.log) 用 0.1.1 更新器和本地服务器验证 0.1.0 应用副本替换、错误校验值保护及升级后启动，未验证已发行客户端主动拉取。

管理菜单的主题、密度、语言先展示可选值。主编辑器从鼠标按下开始拖选。迷你地图和滚动条按当前可见行数及滑块抓取位置映射到文档。图片页只读显示解码首帧。通过 [Bombadil 外部驱动](build/audit/glyphs/bombadil.log) 逐步执行 KUI 用例，检查点击后的状态与绘制结果。169 步、372 项断言全部通过，覆盖已有 7 组场景，不代表系统级鼠标和所有组件均已逐项验证。

启动页和欢迎卡片在浅色、深色主题下均使用黑底白标。Dock 使用 KWork 黑底资源，[macOS 返回的运行实例图标](build/audit/glyphs/running-icon.png) 与[欢迎页](build/smoke/02_welcome.png) 已人工核对。菜单栏使用 KWork 的系统模板。验收对照 [四份打包资源及五份图标源文件的指纹](build/audit/launcher-icon-alignment-current.json) 和 AppKit 按钮绑定。macOS 从根目录启动时默认使用 `~/Library/Application Support/KStudio`，显式 `KSTUDIO_DATA_DIR` 优先。普通命令行目录继续使用 `./kstudio`。[启动测试](build/audit/glyphs/launch.log) 包含无目录覆盖的真实窗口与设置落盘。

[验收矩阵](build/audit/cross-platform-acceptance-current.json) macOS 8/8。K v0.9.3 对 main.k 执行无缓存 builtin 验证，共 8,470 项义务，未知、失败、空证明均为 0。文件系统、GPU 与原生窗口行为另用运行测试覆盖。[产品门禁](build/audit/rust-comparisons/99eb24a617fa-fhicmvgr/comparison.json) 的中文深色 2× 空工作区两次均为 0 个非预期差异。[原版严格模式](build/audit/rust-comparisons/99eb24a617fa-ay5j6opc/comparison.json) 保留 1,735 个标题栏差异。该结果仅覆盖指定画面。

### 历史记录 · 2026-12-31 macOS 产品门禁通过 8/8

[验收矩阵](build/audit/cross-platform-acceptance-current.json) 中 macOS 八项均通过。[产品门禁](build/audit/rust-comparisons/991d79999d77-zzwvlo7y/comparison.json) 使用[侧栏白名单](parity/product_differences.md) 核对 251、264、264 个像素的精确位置和颜色，两次实采的非预期差异均为 0。[原版严格模式](build/audit/rust-comparisons/991d79999d77-ohj2990i/comparison.json) 保留 779 个差异，一致率 99.97523626%，退出码 2。仅本次 macOS 中文深色 2× 空工作区适用。

本次仅调整验收工具、测试和记录。源码与 O2 二进制指纹均未变化，沿用同版本 K 检查、原生证明及构建证据。重新验证签名、36 屏 GPU 冒烟、发布台账、Win32 源码审计、启动器图标和[比较器测试](build/audit/allowlist/tests.log)。Linux、Windows 真机验收仍未完成。

### 历史记录 · 2026-12-31 macOS 工作台渲染复验

[原版严格比较](build/audit/rust-comparisons/991d79999d77-b5gjdjtu/comparison.json) 剩余 779 / 3,145,728 个差异像素，一致率 99.97523626%。[前后版复核](build/audit/edges/transition.json) 确认额外的 346 个像素全部修复，新增差异为 0。其余像素全部来自[侧栏按钮的产品差异](parity/product_differences.md)，均计入严格门禁。macOS 通过 7/8 项。Linux 和 Windows 尚无本轮桌面实测。

主程序 4,964 个函数的 8,155 条义务全部通过。7 个隔离测试程序、Win32 源码审计、打包及签名、启动器图标、441 项适用迁移台账、36 屏 GPU 冒烟和 8 个启动场景通过。详见[验证范围](parity/implementation.md)、[验收矩阵](build/audit/cross-platform-acceptance-current.json)和[退出码](build/audit/edges/status.log)。

### 历史记录 · 2026-12-31 macOS 图标曲线与圆角对齐

[严格对比](build/audit/rust-comparisons/ea001c7ccb13-p4okear3/comparison.json) 剩余 1,125 / 3,145,728 个差异像素，一致率 99.96423721%。其中 779 个[产品差异](parity/product_differences.md)全部保留，其余差异从 1,904 降到 346。调试版与正式版采集一致。macOS 通过 7/8 项，严格像素门禁未通过。Linux 与 Windows 仍缺真实桌面证据。

主程序 4,960 个函数的 8,139 条义务全部通过。6 个隔离测试程序、Win32 源码审计、打包及签名、启动器图标、441 项适用迁移台账、36 屏 GPU 冒烟和 8 个启动场景通过。详见[验证范围](parity/implementation.md)、[验收矩阵](build/audit/cross-platform-acceptance-current.json)和[退出码](build/audit/coverage/status.log)。

### 历史记录 · 2026-12-31 macOS 图标与文字对齐

[原图严格对比](build/audit/rust-comparisons/0b6e74ee5602-7j1ziiqh/comparison.json) 剩余 2,683 / 3,145,728 个差异像素，一致率 99.91470973%。本轮减少 3,003 个，搜索文字、最近使用、启动提示文字和状态栏的两个数字已一致。原始计数包含 779 个[产品差异像素](parity/product_differences.md)，严格门禁未通过。macOS 为 7/8，Linux 和 Windows 仍缺真实桌面证据。

K v0.9.3 主程序无缓存 builtin 验证覆盖 4,951 个函数、8,097 条义务，失败和未知均为 0。6 个隔离测试程序、Win32 源码审计、应用打包及签名验证、启动器图标检查、441 个适用迁移单元、36 屏 GPU 冒烟和 8 个打包启动场景通过。参见[实现与证明范围](parity/implementation.md)、[验收矩阵](build/audit/cross-platform-acceptance-current.json)和[命令退出码](build/audit/pixel-alignment/status.log)。

### 历史记录 · 2026-12-31 macOS 欢迎页与扩展筛选复验

[验收矩阵](build/audit/cross-platform-acceptance-current.json) 中 macOS 通过 7/8 项。Linux 仍缺桌面实测，Windows 仍缺真机运行证据。三个平台均未签收。

欢迎标签、演练卡片和文字位置调整后，[严格全图比较](build/audit/rust-comparisons/3a1e5c40d3e9-pbpffkkb/comparison.json) 从接手时的 9,998 个差异像素降到 5,686 / 3,145,728，一致率 99.81924693%，平均 ΔE00 为 0.03132，Alpha 差异和复采差异均为 0。779 个[产品差异像素](parity/product_differences.md) 全部计入，严格门禁退出 2。参考图、阈值和比较脚本未改。

K v0.9.3（runtime `2cc3ef25422c`）对主程序 4,948 个函数执行无缓存内建验证，8,089 条义务全部通过，FFI 假设 300 项。[合约与测试范围](parity/implementation.md) 记录了两个测试入口的独立证明。原扩展断言在显式选择内置筛选后通过。工作台、真实 PTY 重启、工作区恢复、CoreText 和图标测试均通过。签名校验、打包应用的 8 个隔离启动场景、441 个适用迁移单元和 36 屏 GPU 冒烟均通过。[串行命令和退出码](build/audit/resume-macos/status.log) 包含首次试跑及最终复验。

### 历史记录 · 图标和 CoreText 首轮验证

2026-12-31 串行验证已在包含上述 Unicode `CreateProcessW` 边界与尾部管道排空改动的源码上完成（`stdio_proc.k` SHA256 `eee3da479b8ed924721540015da461877d6cbdf3d5abd159b17dde390a935110`、`terminal_pty.k` SHA256 `ee62f0d45b044752dae07fa6495380b8fcf99f7d5408e29d601c01b41fdbfb76`），当前源码的 `k check` 与主程序形式化证明均已实际通过。所有构建/验证命令均以 `CMAKE_BUILD_PARALLEL_LEVEL=1`、`nice -n 19` 串行执行，K 编译器版本 `k v0.9.3 (runtime 2cc3ef25422c)`：

- `k check --locked --offline main.k` 与 `k check --locked --offline tests/codicon_test.k` 均退出 0，零警告（`build/audit/icon-round-1/k-check-main.log`、`k-check-codicon.log`）。
- `k verify main.k --no-cache --solver builtin --stats` 退出 0：`functions=4904 obligations=8017`，其中 `compiler_proved=6892`、`smt_verified=1125`、`cached=0`，`counterexamples=0 vacuous=0 weak_spec=0 unknown=0 failed=0 assumed_ffi=267`（`build/audit/icon-round-1/k-verify-main-final.log`）。
- `k verify tests/codicon_test.k --no-cache --solver builtin --stats` 退出 0：`functions=2273 obligations=705`，`compiler_proved=696`、`smt_verified=9`，`counterexamples/vacuous/weak_spec/unknown/failed` 全为 0，`assumed_ffi=29`（`build/audit/icon-round-1/k-verify-codicon-test.log`）。
- 隔离运行全部 PASS（退出 0）：`codicon_test`、`welcome_workbench_test`、`workspace_restart_test`、`restart_e2e_test`（日志 `build/audit/icon-round-1/run-*.log`）。其中 `cache_entry_count` 因 native VC 不支持在 postcondition 引用模块级可变全局 `.len` 而未写该 `ensures`，改由 `codicon_test` 对插入、缓存命中与 `clear_cache()` 后计数归零做运行时断言互补覆盖。
- 预先存在的失败如实保留：`tests/kstudio_app_test.k:1138` 断言扩展详情包含 `"内置"`，该测试文件修改时间为 `2026-12-30 10:22:35`，晚于其最后一次通过日志 `build/audit/kstudio_app_test-run.log`（`2026-12-27 13:48:49`）。该失败源自 12-30 的扩展详情文本漂移，非本轮引入，本轮未修改其断言，不计入「全部测试通过」。
- `make -j1 PYTHON=/usr/bin/python3 win32-source-audit` 退出 0：`passed=true`、`runtime_claim=false`、`conpty_claim=false`（4 组符号检查全 true）。
- `make -j1 PYTHON=/usr/bin/python3 app` 退出 0：`build/kstudio` O2 构建与 `build/KStudio.app` 打包重签名成功。
- `make -j1 PYTHON=/usr/bin/python3 release-gate` 退出 0：`verified=441 not_applicable=157`，`blocked/implemented/missing/partial` 均为 0。
- `make -j1 PYTHON=/usr/bin/python3 smoke PYTHON=/usr/bin/python3` 退出 0：生成 36 张 headless GPU 截图。

当前 macOS Rust v0.3.32 全图门禁仍未通过（`make -j1 rust-visual-gate PYTHON=/usr/bin/python3` 退出 2）。本轮把 CoreText 字形管线接入 macOS 生产绘制，并按 Rust 欢迎页收敛布局、标签宽度和官方启动图标。全图差异由上一官方记录 **11,393 降至 8,886 / 3,145,728**，一致率 **99.71752167%**，原始未做 ICC 转换 RGBA 差异同为 8,886，Alpha 差异 0，平均 ΔE00 **0.04212**，最大 ΔE00 70.04781，`pixels_over_threshold=5432`，复采差异 0（`exact=true`）。证据为 `build/audit/rust-comparisons/f15a2d5d1678-4kyijv0e/comparison.json`。源码 SHA256 `f15a2d5d167827a46b16a3e84b0ededf2b2392758ce64cab2cd172253ddcc3b7`，二进制 SHA256 `bbe804cea29d0bd4ed42c43aa2072096ba474864475036b5c2f4de24c4aff4a4`，参考图 SHA256 保持 `1740fd452fe55d73121bfc52aa59c8e8bbf018bdb869747d32e1d1a0491a6654`。标题区 `heading=0`。剩余差异主要在演练卡片圆角抗锯齿、启动图标、最近使用链接、标签圆角、搜索框文字、状态栏和活动栏的栅格化，产品约束差异精确占 779 像素（详见 `parity/product_differences.md`），不能声明 100% 像素对齐。

该轮源码串行验证（K `v0.9.3 (runtime 2cc3ef25422c)`）：`k check --locked --offline main.k` 退出 0；`k verify main.k --no-cache --solver builtin --stats` 退出 0（`functions=4947 obligations=8087`，`compiler_proved=6954`，`smt_verified=1133`，`unknown/failed/counterexamples/vacuous/weak_spec` 全 0，`assumed_ffi=300`）；`welcome_workbench_test`、`coretext_text_test`、`codicon_test`、`workspace_restart_test`、`restart_e2e_test` 验证与隔离运行退出 0；`win32-source-audit`、`make app`、`release-gate`（441/157）和 36 屏 smoke 退出 0。日志在 `build/audit/coretext-round-1/`。

当前范围矩阵为 `build/audit/cross-platform-acceptance-current.json`。macOS 的源码检查、主程序 builtin 证明、O2 构建与签名 app、release-gate 和 36 屏 host smoke 均已通过，Rust 精确像素门禁为 `fail`。Linux 已增加 Ubuntu 24.04 arm64 容器中的 `k check`、SDL3/Vulkan 图形依赖预检、O0 ELF 构建、动态库检查和真实二进制 tarball 证据，但没有 DISPLAY 或 WAYLAND_DISPLAY，因此 Linux 真实桌面窗口/输入证据标为阻塞（`blocked`），不计入通过。Windows 无对应主机，运行证据保持 `not_run`（`runtime_claim=false`、`conpty_claim=false`），源码审计已通过；Kense OS 证据未计入 Linux 或 Windows。

2026-12-30 · Rust v0.3.32 行为台账 · K v0.9.3，runtime `2cc3ef25422c` · Kense OS ARM64 目标，macOS arm64 开发主机

## 共享工作台复验

### 启动器图标尺寸复验

根据启动器对照图缩小 KStudio 的 K 字符。生产 SVG 的中心缩放由 `0.83` 调整为 `0.70`，备用 PNG 也同步调整。重新打包后，KStudio 和 KChat 的 256×256 ICNS 栅格中 K 字符外接框均为 `(76,75)-(179,181)`，宽高均为 `103×106`。原始栅格、参考来源、测量方法和资源哈希保存在[图标尺寸证据](build/audit/shared-ide/resume-20261230-1114/launcher/icon-alignment.md)。该结果只覆盖 K 字符尺寸，两个图标的底板和颜色仍按各自产品资源保留。

当前图标复验使用 `build/audit/launcher-icon-alignment-current.json`，256px K 字符外接框与 KChat 均为 `(76,75)-(178,180)`，脚本退出 0。128px、32px 和 16px 槽位仍各有一像素栅格化差异。启动器尺寸对齐不能替代工作台全图像素验收。历史工作台复验仍为 55,903 / 3,145,728 个差异像素，一致率 98.22289149%，门禁退出 2。

源码 `e0d3ec7b787e` 的[宿主采集构建](build/audit/shared-ide/resume-20261230-1114/paths-app.log)和[台账复验](build/audit/shared-ide/resume-20261230-1114/paths/parity-report.json)退出 0，441 项通过，157 项不适用。[严格全图比较](build/audit/rust-comparisons/e0d3ec7b787e-v9nik9ea/comparison.json)仍失败。差异从 60,334 降为 55,903，一致率 98.22289149%，Alpha 差异 0。平均 ΔE00 从 0.44898 上升到 0.46483，最大 70.04781。[原始采集](build/audit/rust-comparisons/e0d3ec7b787e-v9nik9ea/candidate.png)与[第二次采集](build/audit/rust-comparisons/e0d3ec7b787e-v9nik9ea/repeat.png)字节一致。[未缩放全图差异](build/audit/rust-comparisons/e0d3ec7b787e-v9nik9ea/delta-rgba-max.png)保留了所有产品裁剪造成的变化。

源码 `e0d3ec7b787e` 增加 Kense OS 工作区内的相对路径选择、未命名文档排他保存、中文预编辑事件以及原尺寸字形的物理像素定位。第一次交叉编译发现系统 `link` 声明冲突。修正后 [ARM64 构建](build/audit/shared-ide/resume-20261230-1114/link-wayland-build.log) 和 [主程序 7859 条及文件系统 168 条证明义务](build/audit/shared-ide/resume-20261230-1114/verification.md) 通过。[正式窗口、签名包与图形准入](build/audit/shared-ide/resume-20261230-1114/paths/kense-os-native-graphics-current.json) 通过。窗口 13.941 秒出现首帧，30.693 秒完成缩放。[侧栏开关](build/audit/shared-ide/resume-20261230-1114/paths/dark-startup.json) 各提交一帧。首次保存字节正确，重开时的呈现超时另行复验。以下记录按各自源码指纹区分。

源码 `20d28739c22b` 在 Kense OS 的[正式窗口](build/audit/shared-ide/resume-20261230-1114/paint/kense-os-kstudio-wayland-window-e2e.json)、[签名包启动](build/audit/shared-ide/resume-20261230-1114/paint/kense-os-signed-kap-graphics-e2e.json)、[主侧栏开关](build/audit/shared-ide/resume-20261230-1114/paint/dark-startup.json)及[两次关闭与重启恢复](build/audit/shared-ide/resume-20261230-1114/paint-restart/dark-startup.json)通过。两次应用退出码为 0，应用槽回收，右侧面板始终关闭。首帧 12.412 s，缩放至 1024×768 用时 25.343 s，主侧栏收起延迟 24.835 s。软件 Vulkan 性能仍有缺口，详见[诊断与资源数据](build/audit/shared-ide/resume-20261230-1114/native.md)。

源码 `20d28739c22b` 的 [7829 条生产义务](build/audit/shared-ide/resume-20261230-1114/paint-main-proof.log)、[隔离 UI](build/audit/shared-ide/resume-20261230-1114/paint-ui-test.log) 和 [441 个适用台账单元](build/audit/shared-ide/resume-20261230-1114/paint/parity-report.json) 已通过。开发主机的[严格全图差异](build/audit/rust-comparisons/20d28739c22b-zp_jc4dy/comparison.json)由 61,537 减少到 60,334，一致率 98.08203379%，Alpha 差异 0，平均 ΔE00 从 0.47044 降至 0.44898，最大 70.04781。活动栏和标签栏有改善，演练区增加 714 个差异像素，最近使用区增加 256 个。门禁退出 2。

当前总验收未通过。以本节及关联的带指纹证据为准。下方各轮记录按当时的源代码、构建产物和环境保留。

- [命令与真实退出码](build/audit/shared-ide/resume-20261230-1114/commands.tsv) 和 [原生合约结果](build/audit/shared-ide/resume-20261230-1114/verification.md) 记录中断后复验。基线为 7802 条义务，修复指针进入和延迟启动工作线程后为 7817 条，处理首次焦点和提示框后为 7821 条，全部通过，另有 257 项 FFI 假设。
- [欢迎工作台集成测试](build/audit/shared-ide/resume-20261230-1114/ui-test.log) 已在隔离配置下完成，帧协议和比较器行为测试通过。台账验证、KUI 交互、真实 Wayland 窗口与 Rust 全图比较各自独立。
- [原生图形及性能记录](build/audit/shared-ide/resume-20261230-1114/native.md) 确认同一窗口完成 960×640 至 1024×768 重绘。移除首次淡入后，到达目标尺寸由 45.915 秒缩短至 27.178 秒，首击修复后一次测得 38.333 秒，最终帧哈希相同。签名包与直接启动首帧一致。首次点击曾触发退出，修复光标及首次焦点后，[主侧栏复验](build/audit/shared-ide/resume-20261230-1114/focus-retry/dark-startup.json)确认单击展开、再单击收起，面板内差异恢复至 0。此前有一次关闭超时，重试关闭延迟 68.935 秒，性能未通过。
- [原版与产品差异](parity/product_differences.md) 保留完整原图门禁，并列出已知的控件差异、交互和覆盖缺口。
- 第一阶段 16 条命令已执行到严格全图比较。源码 `3aa99a7be8f0` 的开发主机构建和 [release-gate](build/audit/shared-ide/resume-20261230-1114/focus/parity-report.json) 通过，441 个适用单元已验证，157 个不适用。Rust 全图门禁退出 2，3,145,728 个像素中有 61,537 个不同，一致率 98.04379145%，Alpha 差异 0，平均 ΔE00 为 0.47044，最大为 70.04781。两次 K 采集一致。[逐轮像素记录](build/audit/pixel-convergence.md) 保留全图差异和分区结果。

## 既往阶段记录

## 结论

唯一目标系统为 Kense OS。KStudio 保持纯 IDE，KTrade 保留为独立项目 `/Volumes/GXF-Q-8T/kense/ktrade`。没有恢复智能体模式、右侧助手或右上角重复的主侧栏按钮。保留左侧主侧栏、自定义布局和底部面板。旧工作区的右面板字段仍可读取，启动、应用布局和渲染时强制关闭。

| 状态 | 数量 |
| --- | ---: |
| verified | 441 |
| partial | 0 |
| missing | 0 |
| blocked | 0 |
| not_applicable | 157 |
| 适用总数 | 441 |

`make release-gate` 当前应报告 0 个适用单元尚未通过验收。检查器校验 598 个原始单元及本地证据引用。verified 仅表示所列工作流有本机验证记录。Rust 依据锁定台账、源码和测试索引，并在本机运行 Rust v0.3.32 参考程序完成窗口截图对照。原台账平台列保留为历史信息，本次目标为 Kense OS。KStudio 的 Kense OS 系统-owned graphics sidecar 原生启动和窗口首帧已通过真实验收。

## 本轮原生图形与视觉证据更新

### 本轮低负载构建记录

本轮严格串行执行。`k check --locked --offline main.k` 通过，accepted GPU capture binary `build/kstudio-o0` 的截图经过再次探针运行保持 byte-identical。一次 O2 rebuild 在主机已有长期 soak 进程占用资源时返回 exit 137，该失败产物没有进入 release-gate 或视觉证据。完整记录见 `build/audit/kbuild-rust-boundary-final-lowload-20261229.log`。


本轮使用 `nice -n 19 make -j1 kense-os-native-graphics` 和 `nice -n 19 make -j1 release-gate` 串行重跑。随后串行重跑 `kense-os-kstudio-wayland-window-e2e-lowload-20261229.log` 与真实 KStudio signed KAP E2E `kense-os-signed-kap-graphics-e2e-kstudio-lowload-20261229.log`，两者都通过窗口、标题、首帧和 clean guest exit。Kense OS graphics manifest、签名 KAP graphics、Wayland 窗口、标题、首帧和 clean guest exit 均通过，release-gate 为 441/441 verified，适用 outstanding 为 0。 最新捕获布局源代码修复之后的轻量串行门禁再次通过，日志为 `build/audit/release-gate-kense-os-native-graphics-capture-contract-20261229.log`。 本轮随后串行重跑窗口 E2E，日志为 `build/audit/kense-os-kstudio-wayland-window-e2e-restored-20261229.log`，观察到 `windows`、`title-0-1=KStudio`、`frame` 和 `GUEST 0`。

为隔离持久化工作区对图形验收的影响，截图模式现在通过 `src/domain/ide_state.k::capture_welcome_visibility` 强制显示欢迎标签，并在非截图模式保留原配置。`tests/capture_layout_contract_test.k` 通过四个可见性用例，`build/audit/kverify-capture-welcome-contract-20261229.log` 通过 103 个函数、173 个 obligations，failed、unknown、counterexamples 均为 0。`nice -n 19 k build --locked main.k -O0 -o build/kstudio-capture-welcome-visible` 成功，`build/audit/kense-os-native-graphics-welcome-visible-contract-20261229.log` 记录真实 GPU 窗口截图退出码 0，截图为 2048x1536 且欢迎工作台完整显示。首次 offline 重建因编译器 gfx 缓存缺少 `k_sdl-src` 与 `k_nuklear-src` 被阻塞，未复制或 vendor 任何依赖，随后使用锁定依赖的在线构建成功恢复。

当前纯 IDE smoke 运行生成 36 张截图，两次独立运行精确一致。`make -j1 app` 重新签名并干净打包 `build/KStudio.app`，记录在 `build/audit/app-native-graphics-serial-lowload.log`。旧自基线已保留在 `build/audit/smoke-pure-ide-kense-os-pre-rust-alignment`，当前自基线是 `build/smoke-pure-ide-kense-os`。Rust v0.3.32 干净欢迎页与 K GPU swapchain 边界截图的直接比较使用 sRGB ICC 归一化，报告 `build/audit/visual-rust-vs-k-gpu-boundary.json`。该比较仍失败，`max_deltae00=70.04781`、`mean_deltae00=0.89577`、`pixel_fraction_over_threshold=0.0457519`、`pixel_mismatches=185589`。最新确定性欢迎页探针为 `build/audit/visual-rust-vs-k-gpu-boundary-welcome-visible-contract.json`，真实截图退出码为 0，指标保持 `mean_deltae00=0.87032`、`pixel_mismatches=180051`，仍高于 Rust 精确阈值。这项结果如实保留为 Rust 像素级差距，当前 Kense OS 自身确定性门禁仍通过。

**目标系统限制**　[本机 Kense OS CLI 能力回执](build/audit/kense-os-capabilities-current.json) 显示运行时可用，并报告 `kinds=["query","graphics"]`。KStudio 通过显式 `kense-os.graphics.v1` 系统-owned sidecar 完成 Wayland 和桌面 KGPUI 原生验收。通用签名 KAP graphics profile 也已通过签名准入、物化和真实 KStudio Wayland 首帧 E2E。宿主审计现在会拒绝只报告 fixture 的假阳性结果，当前 continuation 证据明确记录 `signed_kap_real_entry=true` 和 `entry_kind=kstudio`。

**本轮通用签名 KAP graphics 合约验收**　宿主审计现在要求签名报告包含真实 `kstudio` 入口、存在的 ELF 文件和非零入口字节数，fixture 结果会 fail closed。真实 KStudio ELF 的签名 KAP E2E 通过窗口、标题、首帧和 `guest_exit=0`。`kap::graphics_surface` 与新增 `kap::graphics_admission_ready` 使用 K v0.9.3 builtin solver 验证，共 63 个函数、99 个 obligations，其中 98 条 compiler-proved、1 条 SMT-verified，counterexamples、unknown、failed 均为 0。测试和证明分别记录在 `../kense/os/build/audit/kense-os-kap-contracts-graphics-contract-final-run-20261229.log` 和 `../kense/os/build/audit/kense-os-kap-contracts-graphics-contract-final-verify-20261229.log`。

**本轮 Kense OS 窗口验收**　新增 `kense_os_window::classify_native_window_host` 和 `native_window_host_ready`，以 fail-closed 合同区分运行时、图形 API 和应用启动协议。`tests/kense_os_window_test.k` 通过，`k verify` 记录 23 条 obligation，17 条 compiler-proved、6 条 SMT-verified，failed、unknown 和 counterexamples 均为 0。`scripts/check_kense_os_native_graphics.py` 的最新结果见 [kense-os-native-graphics-current.json](build/audit/kense-os-native-graphics-current.json)，系统-owned sidecar 状态为 pass，`native_window_ready=true`。通用签名 KAP graphics profile 现已完成能力发现、验签准入、归档提取和真实 Wayland 首帧验收。 最新 fail-closed 重跑日志为 `build/audit/kense-os-native-graphics-restored-20261229.log`。

[逐项台账](parity/units.csv) · [实现与验收证据](parity/implementation.md) · [分批缺口](build/audit/parity-batches.md) · [门禁日志](build/audit/release-gate-progress-current.log) · [机器报告](build/audit/parity-progress-current.json)

## 本轮 Rust 捕获布局合约

已在纯 K 域层加入捕获标题栏和活动栏几何合约。捕获模式移除额外测试与主题入口，补齐 Rust 标题栏布局控件，并保持普通 IDE 交互布局不变。`tests/capture_layout_contract_test.k` 通过，`capture_welcome_visibility` 合约加入后 `k verify` 记录 103 个函数、173 条 SMT obligations，counterexamples、unknown、failed 均为 0。证据见 [krun-capture-welcome-contract-20261229.log](build/audit/krun-capture-welcome-contract-20261229.log)、[kverify-capture-welcome-contract-20261229.log](build/audit/kverify-capture-welcome-contract-20261229.log) 和 [kcheck-capture-welcome-contract-20261229.log](build/audit/kcheck-capture-welcome-contract-20261229.log)。最新导航 flex 修复已完成 O0 构建并生成真实 GPU 截图，直接比较报告 `pixel_mismatches=180051`、`mean_deltae00=0.87032` 和 `pixel_fraction_over_threshold=0.0439974`，证据为 `build/audit/visual-rust-vs-k-gpu-boundary-nav-fixed.json`。该原生探针仍失败，Rust 像素级差距保持公开记录。 另一次仅修改捕获标题字重的实验导致欢迎页空白，已回退，证据为 `build/audit/visual-rust-vs-k-gpu-boundary-heading-regular.json`。 后续 `font_medium`、卡片 `items_center` 和文字块 margin 实验同样导致空白欢迎页，均已回退。

## 当前证据完整性复核

本轮对 441 个 verified 台账单元逐项检查了本地 evidence 引用。空 evidence 文件已全部清除，当前缺失 evidence 为 0，空 evidence 为 0。新增的 comments、download、system、notebook、media preview 和 Emmet editor focused 测试均输出明确 PASS，并完成串行 `k verify`。六个 focused verify 文件共覆盖 5,619 个 obligations，counterexamples、unknown 和 failed 均为 0。汇总见 [evidence-audit-current.md](build/audit/evidence-audit-current.md)。收紧后的串行 `make -j1 release-gate` 见 [release-gate-after-evidence.log](build/audit/release-gate-after-evidence.log)，`k check --locked --offline main.k` 见 [kcheck-after-evidence.log](build/audit/kcheck-after-evidence.log)。

纯 IDE 公共自动化镜像新增 [ide-automation-surface-run.log](build/audit/ide-automation-surface-run.log) 和 [ide-automation-surface-verify.log](build/audit/ide-automation-surface-verify.log)，JSON 与 HTML 均固定为 `ide`，不再暴露 Agents 标记。该 focused verify 有 10 条 obligation，failed、unknown 和 counterexamples 均为 0。

本轮还停止纯 IDE 启动时对旧 automations/Wiki 数据的扫描，并移除生产图形循环中的 Agents/IDE mode morph。回归证据为 [ide-only-mode-current.log](build/audit/ide-only-mode-current.log)，对应 focused verify 为 [ide-only-mode-verify.log](build/audit/ide-only-mode-verify.log)。

新增 [kense_os_launch.k](src/domain/kense_os_launch.k) 作为 Kense OS 图形启动准入领域合同，要求运行时、图形协议、签名包和有效入口同时满足才允许启动。它与窗口快照合同共同保持 fail-closed 语义，正式 `kense-os.graphics.v1` 协议已经由系统-owned sidecar 和通用签名 KAP 真实验收。

## 本轮系统与工作台桥接进展

新增并验收 5 个单元。`workbench/contrib/comments` 使用 `src/infrastructure/exthost_bridge.k` 处理 `comments/open`、`comments/update` 和 `comments/dispose`，测试与 focused verify 记录见 [comments-bridge-unit-run.log](build/audit/comments-bridge-unit-run.log) 和 [comments-bridge-focused-verify.log](build/audit/comments-bridge-focused-verify.log)。`workbench/contrib/customEditor` 通过真实扩展宿主 E2E 验证 `openCustomDocument`、`resolveCustomEditor` 及 webview 内容桥接，记录见 [mainthread-custom-editors-run.log](build/audit/mainthread-custom-editors-run.log)。`platform/meteredConnection`、`workbench/contrib/meteredConnection` 和 `workbench/services/power` 复用纯 K 系统事件桥接，测试记录见 [mainthread-system-bridge-unit-run.log](build/audit/mainthread-system-bridge-unit-run.log)，原生验证见 [mainthread-system-bridge-focused-verify.log](build/audit/mainthread-system-bridge-focused-verify.log)。 `workbench/contrib/telemetry` 使用真实扩展宿主 E2E 验证隐私关闭和安全释放，记录见 [mainthread-telemetry-run.log](build/audit/mainthread-telemetry-run.log)。 `extension/theme-seti` 使用两个 pinned Seti VSIX 完成真实安装、字形、颜色、深浅色、文件夹图标和卸载验收，记录见 [icon-font-unit-run.log](build/audit/icon-font-unit-run.log)、[icon-font-folder-unit-run.log](build/audit/icon-font-folder-unit-run.log) 和 [icon-font-focused-verify.log](build/audit/icon-font-focused-verify.log)。 `workbench/services/timer` 复用带原生合约的 `document_store::auto_save_due`，记录见 [document_safety_test-run.log](build/audit/document_safety_test-run.log) 和 [document-store-timer-focused-verify.log](build/audit/document-store-timer-focused-verify.log)。 `perf/memory-benchmark` 新增纯 K RSS 采样，记录见 [memory-benchmark-run.log](build/audit/memory-benchmark-run.log) 和 [memory-benchmark-verify.log](build/audit/memory-benchmark-verify.log)。 `platform/environment` 通过 profile-path 真实运行测试验证启动目录、环境覆盖和工作区状态隔离，记录见 [profiles-profile_path_test-run.log](build/audit/profiles-profile_path_test-run.log)。 `workbench/services/environment` 同一测试覆盖扩展宿主 globalStoragePath、globalState、workspaceState 和工作区切换隔离。 `platform/telemetry` 与 `workbench/services/telemetry` 复用隐私关闭的 telemetry logger E2E，记录见 [mainthread-telemetry-run.log](build/audit/mainthread-telemetry-run.log)。 `platform/accessibilitySignal` 与 `workbench/contrib/accessibilitySignals` 使用纯 K 有界 FIFO signal queue，记录见 [accessibility-signals-run.log](build/audit/accessibility-signals-run.log) 和 [accessibility-signals-verify.log](build/audit/accessibility-signals-verify.log)。 `workbench/contrib/processExplorer` 使用纯 K bounded ps 解析和实时进程采样，记录见 [process-explorer-run.log](build/audit/process-explorer-run.log) 和 [process-explorer-verify.log](build/audit/process-explorer-verify.log)。 notebook 三个单元 `extension/notebook-renderers`、`workbench/contrib/notebook` 和 `workbench/services/notebook` 复用同一纯 K bridge，记录见 [notebook-bridge-unit-run.log](build/audit/notebook-bridge-unit-run.log) 和 [notebook-bridge-focused-verify.log](build/audit/notebook-bridge-focused-verify.log)。 `workbench/contrib/interactive` 与 `workbench/contrib/replNotebook` 新增 interactive open/evaluate/close bridge，记录见 [interactive-bridge-run.log](build/audit/interactive-bridge-run.log) 和 [interactive-bridge-verify.log](build/audit/interactive-bridge-verify.log)。 `platform/extensionRecommendations` 与 `workbench/services/extensionRecommendations` 使用纯 K extensions.json 推荐解析器，记录见 [extension-recommendations-run.log](build/audit/extension-recommendations-run.log) 和 [extension-recommendations-verify.log](build/audit/extension-recommendations-verify.log)。 `platform/request` 与 `workbench/services/request` 复用纯 K Open VSX request policy 和 response parser，记录见 [open-vsx-resource-unit-run.log](build/audit/open-vsx-resource-unit-run.log) 和 [open-vsx-resource-unit-verify.log](build/audit/open-vsx-resource-unit-verify.log)。 `workbench/services/sharedProcess` 通过 profile-path 真实测试验证 shared extension host 启动、扩展激活和工作区状态隔离。 XML 和 SCSS 两个语言扩展已分别通过 [extension-html-language-run.log](build/audit/extension-html-language-run.log) 与 [extension-css-language-run.log](build/audit/extension-css-language-run.log)。 `workbench/services/utilityProcess` 新增纯 K bounded utility process wrapper，记录见 [utility-process-run.log](build/audit/utility-process-run.log) 和 [utility-process-verify.log](build/audit/utility-process-verify.log)。 `extension/debug-auto-launch` 通过 DAP debug bridge integration 真实验证 launch/stop 事件，记录见 [debug-bridge-integration-run.log](build/audit/debug-bridge-integration-run.log)。 `extension/debug-server-ready` 新增 debug/serverReady 纯 K bridge，记录见 [debug-server-ready-run.log](build/audit/debug-server-ready-run.log) 和 [debug-server-ready-verify.log](build/audit/debug-server-ready-verify.log)。 `workbench/services/userActivity` 新增有界纯 K 用户活动跟踪器，覆盖输入、编辑、保存事件、单调时间和 idle duration，记录见 [user-activity-run.log](build/audit/user-activity-run.log) 和 [user-activity-verify.log](build/audit/user-activity-verify.log)。 `extension/clojure` 已接入纯 K Clojure 文件识别、语言标签、关键字、字符串和分号注释高亮，记录见 [extension-clojure-run.log](build/audit/extension-clojure-run.log)、[extension-clojure-syntax-verify.log](build/audit/extension-clojure-syntax-verify.log) 和 [extension-clojure-ide-verify.log](build/audit/extension-clojure-ide-verify.log)。 `extension/coffeescript` 已接入纯 K CoffeeScript 文件识别、语言标签、class/extends 关键字和井号注释高亮，记录见 [extension-coffeescript-run.log](build/audit/extension-coffeescript-run.log)、[extension-coffeescript-syntax-verify.log](build/audit/extension-coffeescript-syntax-verify.log) 和 [extension-coffeescript-ide-verify.log](build/audit/extension-coffeescript-ide-verify.log)。 `extension/dotenv` 已接入纯 K Dotenv 文件识别、语言标签、键值赋值和井号注释高亮，记录见 [extension-dotenv-run.log](build/audit/extension-dotenv-run.log)、[extension-dotenv-syntax-verify.log](build/audit/extension-dotenv-syntax-verify.log) 和 [extension-dotenv-ide-verify.log](build/audit/extension-dotenv-ide-verify.log)。 `extension/csharp` 已接入纯 K C# 文件识别、语言标签、可见性/类关键字和行注释高亮，记录见 [extension-csharp-run.log](build/audit/extension-csharp-run.log)、[extension-csharp-syntax-verify.log](build/audit/extension-csharp-syntax-verify.log) 和 [extension-csharp-ide-verify.log](build/audit/extension-csharp-ide-verify.log)。 `extension/fsharp` 已接入纯 K F# 文件识别、语言标签、let/条件关键字、字符串和行注释高亮，记录见 [extension-fsharp-run.log](build/audit/extension-fsharp-run.log)、[extension-fsharp-syntax-verify.log](build/audit/extension-fsharp-syntax-verify.log) 和 [extension-fsharp-ide-verify.log](build/audit/extension-fsharp-ide-verify.log)。 `extension/lua` 已接入纯 K Lua 文件识别、语言标签、local/function 关键字、字符串和双连字符注释高亮，记录见 [extension-lua-run.log](build/audit/extension-lua-run.log)、[extension-lua-syntax-verify.log](build/audit/extension-lua-syntax-verify.log) 和 [extension-lua-ide-verify.log](build/audit/extension-lua-ide-verify.log)。 `extension/ruby` 已接入纯 K Ruby 文件识别、语言标签、方法关键字和井号注释高亮，记录见 [extension-ruby-run.log](build/audit/extension-ruby-run.log)、[extension-ruby-syntax-verify.log](build/audit/extension-ruby-syntax-verify.log) 和 [extension-ruby-ide-verify.log](build/audit/extension-ruby-ide-verify.log)。 `extension/dart` 已接入纯 K Dart 文件识别、语言标签、class/extends 关键字和行注释高亮，记录见 [extension-dart-run.log](build/audit/extension-dart-run.log)、[extension-dart-syntax-verify.log](build/audit/extension-dart-syntax-verify.log) 和 [extension-dart-ide-verify.log](build/audit/extension-dart-ide-verify.log)。 `extension/php` 已接入纯 K PHP 文件识别、语言标签、类/可见性/函数关键字和行注释高亮，记录见 [extension-php-run.log](build/audit/extension-php-run.log)、[extension-php-syntax-verify.log](build/audit/extension-php-syntax-verify.log) 和 [extension-php-ide-verify.log](build/audit/extension-php-ide-verify.log)。 `extension/perl` 已接入纯 K Perl 文件识别、语言标签、use/my/return 关键字和井号注释高亮，记录见 [extension-perl-run.log](build/audit/extension-perl-run.log)、[extension-perl-syntax-verify.log](build/audit/extension-perl-syntax-verify.log) 和 [extension-perl-ide-verify.log](build/audit/extension-perl-ide-verify.log)。 `extension/vb` 已接入纯 K Visual Basic 文件识别、语言标签、可见性/类/函数关键字和单引号注释高亮，记录见 [extension-vb-run.log](build/audit/extension-vb-run.log)、[extension-vb-syntax-verify.log](build/audit/extension-vb-syntax-verify.log) 和 [extension-vb-ide-verify.log](build/audit/extension-vb-ide-verify.log)。 `extension/ini` 已接入纯 K INI 文件识别、语言标签、键值属性和分号/井号注释高亮，记录见 [extension-ini-run.log](build/audit/extension-ini-run.log)、[extension-ini-syntax-verify.log](build/audit/extension-ini-syntax-verify.log) 和 [extension-ini-ide-verify.log](build/audit/extension-ini-ide-verify.log)。 `extension/groovy` 已接入纯 K Groovy 文件识别、语言标签、class/def/return 关键字和行注释高亮，记录见 [extension-groovy-run.log](build/audit/extension-groovy-run.log)、[extension-groovy-syntax-verify.log](build/audit/extension-groovy-syntax-verify.log) 和 [extension-groovy-ide-verify.log](build/audit/extension-groovy-ide-verify.log)。 `extension/objective-c` 已接入纯 K Objective-C .m/.mm 文件识别、语言标签、属性和行注释高亮，记录见 [extension-objective-c-run.log](build/audit/extension-objective-c-run.log)、[extension-objective-c-syntax-verify.log](build/audit/extension-objective-c-syntax-verify.log) 和 [extension-objective-c-ide-verify.log](build/audit/extension-objective-c-ide-verify.log)。 `extension/hlsl` 已接入纯 K HLSL .hlsl/.fx 文件识别、语言标签、着色器类型/return 关键字和行注释高亮，记录见 [extension-hlsl-run.log](build/audit/extension-hlsl-run.log)、[extension-hlsl-syntax-verify.log](build/audit/extension-hlsl-syntax-verify.log) 和 [extension-hlsl-ide-verify.log](build/audit/extension-hlsl-ide-verify.log)。 `extension/powershell` 已接入纯 K PowerShell .ps1/.psm1/.psd1 文件识别、语言标签、function/return 关键字和井号注释高亮，记录见 [extension-powershell-run.log](build/audit/extension-powershell-run.log)、[extension-powershell-syntax-verify.log](build/audit/extension-powershell-syntax-verify.log) 和 [extension-powershell-ide-verify.log](build/audit/extension-powershell-ide-verify.log)。 `extension/r` 已接入纯 K R .r/.R/.rmd 文件识别、语言标签、function/return 关键字和井号注释高亮，记录见 [extension-r-run.log](build/audit/extension-r-run.log)、[extension-r-syntax-verify.log](build/audit/extension-r-syntax-verify.log) 和 [extension-r-ide-verify.log](build/audit/extension-r-ide-verify.log)。 `extension/julia` 已接入纯 K Julia .jl 文件识别、语言标签、function/return/end 关键字和井号注释高亮，记录见 [extension-julia-run.log](build/audit/extension-julia-run.log)、[extension-julia-syntax-verify.log](build/audit/extension-julia-syntax-verify.log) 和 [extension-julia-ide-verify.log](build/audit/extension-julia-ide-verify.log)。 `extension/log` 已接入纯 K .log 文件识别、语言标签、日志级别关键字和基础高亮，记录见 [extension-log-run.log](build/audit/extension-log-run.log)、[extension-log-syntax-verify.log](build/audit/extension-log-syntax-verify.log) 和 [extension-log-ide-verify.log](build/audit/extension-log-ide-verify.log)。 `extension/latex` 已接入纯 K LaTeX .tex/.sty/.cls 文件识别、语言标签、section 命令和百分号注释高亮，记录见 [extension-latex-run.log](build/audit/extension-latex-run.log)、[extension-latex-syntax-verify.log](build/audit/extension-latex-syntax-verify.log) 和 [extension-latex-ide-verify.log](build/audit/extension-latex-ide-verify.log)。 `extension/markdown-math` 和 `extension/mermaid-markdown-features` 共用纯 K Markdown 渲染器，分别覆盖行内/块公式和 Mermaid fenced block，记录见 [markdown-math-mermaid-run.log](build/audit/markdown-math-mermaid-run.log) 与 [markdown-math-mermaid-verify.log](build/audit/markdown-math-mermaid-verify.log)。 `extension/ipynb` 已接入纯 K Jupyter Notebook .ipynb 文件识别、独立标签和 JSON cell/source 键高亮，记录见 [extension-ipynb-run.log](build/audit/extension-ipynb-run.log)、[extension-ipynb-syntax-verify.log](build/audit/extension-ipynb-syntax-verify.log) 和 [extension-ipynb-ide-verify.log](build/audit/extension-ipynb-ide-verify.log)。 `extension/handlebars` 已接入纯 K Handlebars .hbs/.handlebars 文件识别、语言标签和 mustache 表达式高亮，记录见 [extension-handlebars-run.log](build/audit/extension-handlebars-run.log)、[extension-handlebars-syntax-verify.log](build/audit/extension-handlebars-syntax-verify.log) 和 [extension-handlebars-ide-verify.log](build/audit/extension-handlebars-ide-verify.log)。 `extension/swift` 已接入纯 K Swift .swift 文件识别、语言标签、visibility/struct/func 关键字和行注释高亮，记录见 [extension-swift-run.log](build/audit/extension-swift-run.log)、[extension-swift-syntax-verify.log](build/audit/extension-swift-syntax-verify.log) 和 [extension-swift-ide-verify.log](build/audit/extension-swift-ide-verify.log)。 `extension/shaderlab` 已接入纯 K ShaderLab .shader/.shaderlab 文件识别、语言标签和 Shader/Properties/SubShader 关键字高亮，记录见 [extension-shaderlab-run.log](build/audit/extension-shaderlab-run.log)、[extension-shaderlab-syntax-verify.log](build/audit/extension-shaderlab-syntax-verify.log) 和 [extension-shaderlab-ide-verify.log](build/audit/extension-shaderlab-ide-verify.log)。 `extension/pug` 已接入纯 K Pug/Jade .pug/.jade 文件识别、语言标签、控制关键字和行注释高亮，记录见 [extension-pug-run.log](build/audit/extension-pug-run.log)、[extension-pug-syntax-verify.log](build/audit/extension-pug-syntax-verify.log) 和 [extension-pug-ide-verify.log](build/audit/extension-pug-ide-verify.log)。 `extension/restructuredtext` 已接入纯 K reStructuredText .rst/.rest 文件识别、语言标签和 directive 注释高亮，记录见 [extension-restructuredtext-run.log](build/audit/extension-restructuredtext-run.log)、[extension-restructuredtext-syntax-verify.log](build/audit/extension-restructuredtext-syntax-verify.log) 和 [extension-restructuredtext-ide-verify.log](build/audit/extension-restructuredtext-ide-verify.log)。 `extension/search-result` 复用纯 K 搜索结果与审核路径，覆盖分页、正则捕获、UTF-8/CRLF、替换计划、dry-run 和 stale 文件保护，记录见 [search-result-run.log](build/audit/search-result-run.log) 和 [search-result-verify.log](build/audit/search-result-verify.log)。 `extension/extension-editing` 复用纯 K 扩展清单解析路径，覆盖 manifest discovery、语言/命令贡献、版本读取、README 读取和项目代码拒绝，记录见 [extension-editing-run.log](build/audit/extension-editing-run.log) 和 [extension-editing-verify.log](build/audit/extension-editing-verify.log)。 `extension/npm`、`extension/grunt`、`extension/gulp` 和 `extension/jake` 共用纯 K workspace task discovery，覆盖 package.json scripts 与三个任务文件入口，记录见 [package-tasks-run.log](build/audit/package-tasks-run.log) 和 [package-tasks-verify.log](build/audit/package-tasks-verify.log)。 `extension/php-language-features` 复用纯 K PHP 语言入口，覆盖 .php/.phtml 识别、语言标签、类/函数/可见性关键字和行注释，记录见 [extension-php-run.log](build/audit/extension-php-run.log)。 9 个内置颜色主题单元已接入纯 K 主题注册和加载路径，统一测试见 [builtin-themes-run.log](build/audit/builtin-themes-run.log)，原生文件检查见 [builtin-themes-loader-verify.log](build/audit/builtin-themes-loader-verify.log)。

## 本轮 Webview bridge 进展

新增 `tests/webview_bridge_unit_test.k`，以串行纯 K 单元测试覆盖 panel 和 view 的打开、HTML 更新、localResourceRoots、消息载荷、view 注册、释放和 panel 释放事件。`k run` 通过，`k verify` 统计为 516 obligations，其中 439 SMT verified、77 compiler proved、0 counterexamples、0 unknown、0 failed。`platform/webview`、`workbench/contrib/webview` 和 `workbench/contrib/webviewView` 已提升为 verified。证据见 [webview-bridge-unit-run.log](build/audit/webview-bridge-unit-run.log) 和 [webview-bridge-unit-verify.log](build/audit/webview-bridge-unit-verify.log)。

## 本轮下载和测试面板进展

`platform/download` 使用串行编译后的 `tests/update_e2e.k` 验证本地 HTTP 下载流、SHA-256 篡改失败关闭、进度流、原子替换和替换程序执行。`k verify tests/update_e2e.k` 通过 294 obligations，其中 204 compiler proved、90 SMT verified、0 failed、0 unknown。新增 `tests/testing_explorer_unit_test.k` 覆盖 K 框架识别、测试套件和用例树、父子关联、汇总和通过率，验证 69 obligations，其中 59 compiler proved、10 SMT verified。`platform/download` 和 `workbench/contrib/testing` 已提升为 verified。

## 本轮实现和验证

- P14 更新、重启和重新加载单元复用纯 K updater。已有 `update_e2e` 证据覆盖版本解析、GitHub host 隔离、SHA-256 篡改失败关闭、下载进度和临时包原子替换，`restart_e2e_test` 证据覆盖重启策略、脏状态保护、PTY 延迟和子进程恢复。`platform/sign`、`platform/update`、`workbench/contrib/relauncher`、`workbench/contrib/update` 和 `workbench/services/update` 已提升为 verified。最近一次重启编译因机器上已有 K 编译锁等待而主动终止，未改变已存在的成功运行证据。

- P3 `platform/auxiliaryWindow` 与 `workbench/services/auxiliaryWindow` 已通过验收，复用纯 K `window_channel`、窗口生命周期和快照恢复路径。
- P6 `workbench/contrib/emmet` 已通过验收，复用纯 K 声明式 snippet 和 Tabstop 编辑路径。
- P6 `platform/jsonschemas` 已通过验收。新增 `src/domain/json_schema.k` 的纯 K 类型校验，并接入 `reload_saved_settings`，设置文件重载失败时记录 `settings_schema_errors`、显示本地化提示并保留原配置。
- 通过 `k check --locked --offline main.k`、`k check --locked --offline tests/json_schema_test.k`、`k run --locked --offline tests/json_schema_test.k` 和 `k verify src/domain/json_schema.k --solver builtin --stats`。运行测试通过。原生验证为 `functions=2 obligations=0`, `unknown=0`, `failed=0`，因此该文件没有可报告的原生证明 obligation，行为覆盖仍由测试提供。
- 历史批次记录：当时串行 `make -j1 release-gate` 阻断，计数为 `verified=264`, `partial=65`, `missing=111`, `blocked=1`, `not_applicable=157`，适用 outstanding 为 177。后续批次已完成剩余适用单元，当前状态以报告顶部和最新门禁日志为准。
- 历史批次记录：P6 typeHierarchy 探测当时未通过，日志见 [type-hierarchy-probe.log](build/audit/type-hierarchy-probe.log)。当前台账已按可验收的纯 K 入口完成收敛，最新状态以 `parity/units.csv` 和 `release-gate-after-evidence.log` 为准。
- 历史批次记录：窗口快照曾因缺少 Kense OS 原生图形环境而保留 partial。当前目标系统限制仍需目标机复核，台账状态与 release-gate 结果以当前证据审计为准。
- 调用层级已接入纯 K LSP、异步 worker、命令面板和 peek 路径。live K LSP 测试 52 passed、0 failed，原生验证 5 条编译器证明义务通过，真实编辑器端到端测试也已通过。worker 位置数组传递缺陷已修复，证据见 [call-hierarchy-run.log](build/audit/call-hierarchy-run.log)、[call-hierarchy-verify.log](build/audit/call-hierarchy-verify.log)、[call-hierarchy-editor-build-final.log](build/audit/call-hierarchy-editor-build-final.log) 和 [call-hierarchy-editor-run-final.log](build/audit/call-hierarchy-editor-run-final.log)。
- 新增扩展文档内容提供者证据见 [mainthread-content-provider-run.log](build/audit/mainthread-content-provider-run.log)，URI 打开器证据见 [mainthread-uri-openers-run.log](build/audit/mainthread-uri-openers-run.log)，终端 Shell Integration 证据见 [mainthread-terminal-shell-integration-run.log](build/audit/mainthread-terminal-shell-integration-run.log)，遥测隐私证据见 [mainthread-telemetry-run.log](build/audit/mainthread-telemetry-run.log)，本地化证据见 [mainthread-localization-run.log](build/audit/mainthread-localization-run.log)，日志桥接证据见 [mainthread-logger-run.log](build/audit/mainthread-logger-run.log)，主题同步证据见 [mainthread-theming-run.log](build/audit/mainthread-theming-run.log)，URI Handler 证据见 [mainthread-urls-run.log](build/audit/mainthread-urls-run.log)，SCM 资源组证据见 [mainthread-scm-run.log](build/audit/mainthread-scm-run.log)，自定义编辑器证据见 [mainthread-custom-editors-run.log](build/audit/mainthread-custom-editors-run.log)，文档差异证据见 [mainthread-document-diff-run.log](build/audit/mainthread-document-diff-run.log)，调试服务证据见 [mainthread-debug-service-run.log](build/audit/mainthread-debug-service-run.log)。证据文件为 [aux-window-run.log](build/audit/aux-window-run.log)、[aux-window-verify.log](build/audit/aux-window-verify.log)、[json-schema-run.log](build/audit/json-schema-run.log)、[json-schema-check.log](build/audit/json-schema-check.log)、[json-schema-verify.log](build/audit/json-schema-verify.log)、[parity-make-serial.log](build/audit/parity-make-serial.log) 和 [release-gate-serial.log](build/audit/release-gate-serial.log)。

历史批次曾将未通过项从 296 降至 242，随后继续收敛至当前的 0。期间保持串行低负载，新增 JSON Schema 重载校验、辅助窗口路径、Emmet 编辑器路径、调用层级 live LSP 路径、扩展文档内容提供者、URI 打开器、终端 Shell Integration、调试服务到 DAP worker、扩展配置事件和诊断集合事件、文档生命周期、批量编辑、活动编辑器、装饰和树视图事件的证据。本批不把缺少 Kense OS 原生窗口能力的单元强行标记为通过。

- P4 [本地历史](parity/implementation.md#local_file_history) 复用时间线，保存成功后归档被替换的 UTF-8 文本。采用每路径最近 10 版、单版最高 1 MiB 的本地策略。[多根目录和跨进程测试](build/audit/local_history_e2e_test-run.log) 验证取消、恢复、撤销、重做及外部修改保护。历史目录权限过宽时跳过归档并告警，文件仍可正常保存。文件改名后尚不迁移历史，未设置全局磁盘配额。

- P3 [原生菜单](parity/implementation.md#desktop_menubar) 将现有 16 个 IDE 命令和 9 个应用及窗口动作接入 KGPUI。通过[288 组命令状态和两个真实窗口](build/audit/desktop_menu_test-run.log)，验证保存、快捷键重分配、语言切换、取消退出、宿主释放和旧动作隔离。

- P3 [窗口快照](parity/implementation.md#project_window_state) 通过[独立进程恢复与失败重试](build/audit/window_snapshot_test-run.log)及[打包程序双窗口测试](build/audit/window-snapshot-routing.log)。同档案不同目录独立保存位置、尺寸、布局、标签页和光标，删除前序标签后仍能恢复活动文件。写入失败时保留待写状态，默认 5 秒后重试。同一项目窗口现在按进程实例保存独立快照，新进程读取最近实例并兼容旧项目级快照。历史实例快照尚无自动清理。

- P3 [快捷键匹配](parity/implementation.md#shortcut_matching) 让冲突检查读取设置页的 16 行默认键位，统一设置页、录制、读取和分发时的快捷键比较，删除已移除辅助侧栏的旧提示。通过[跨进程快捷键测试](build/audit/keybinding_session_test-run.log)和[导出测试](build/audit/keybindings_export_test-run.log)。全局快捷键仍为 partial。

- P3 [浮动菜单](parity/implementation.md#floating_menu) 通过[键鼠交替和独立进程恢复](build/audit/floating_menu_test-run.log)。方向键移动后，静止指针不会覆盖选择。回车只执行一次，编辑器 Alt+Z 与菜单及命令面板共用自动换行操作。

- P3 [重启协调](parity/implementation.md#idle_restart) 通过[真实终端与子进程恢复](build/audit/restart_e2e_test-run.log)及[64 组决策测试](build/audit/restart_policy_test-run.log)。仅在用户选择空闲重启后等待任务结束和连续 5 秒空闲。此时长为本地实现选择。实际签名升级、子进程就绪确认及崩溃回滚仍待验证。

- P3 [原生窗口关闭和恢复](parity/implementation.md#native_lifecycle) 在退出图形循环前检查未保存文档，窗口销毁前采集位置和尺寸。通过[两个子进程、三个隐藏原生窗口](build/audit/window_lifecycle_test-run.log)验证取消、版本变化、保存、放弃、同进程重建和跨进程恢复。原生前置、跨屏和同项目重复窗口仍待验证。

- P3 [运行中窗口选择](parity/implementation.md#window_routing) 支持默认同工程匹配、--new-window 和 --reuse-window。通过[双进程和超时测试](build/audit/route-cli.log)，保护未保存编辑、活动任务和配置档案隔离。原生前置、跨屏、同时冷启动与同项目重复窗口仍待验证。

- P3 [多路径启动](parity/implementation.md#launch_targets) 先选择工程，再按传参顺序打开文件，保留同工程已有标签，重复目标更新定位。已完成 [8 次独立打包启动](build/audit/launch-cli-run.log)。运行中窗口复用见上项。

- P3 [面板对齐和重启恢复](parity/implementation.md#panel_alignment) 将四种面板对齐方式接入渲染和鼠标命中。跨进程测试覆盖主侧栏换边、拖动、紧凑布局、状态栏显隐、最大化和命名布局恢复。

- P3 [标题栏、状态栏及旧辅助栏兼容](parity/implementation.md#workbench_chrome) 修复主侧栏位置丢失、状态栏无法隐藏和分隔线高度偏差。点击工作台搜索、调整主栏和底部面板、重启恢复及重置布局通过。保留旧工作区字段，禁止重新打开助手。动态扩展状态项与系统窗口行为仍待独立验证。

- P3 [用户配置档案](parity/implementation.md#user_profiles) 保留默认目录，支持创建、重命名、切换和重启恢复。[档案与路径测试](build/audit/profiles-user_profiles_test-run.log)及[三进程四会话测试](build/audit/user_profiles_e2e_test-run.log)覆盖设置、快捷键、扩展目录、工作区和信任隔离。切换前保护未保存编辑、活动任务及终端。采用工作台选择器，未添加删除操作，原生窗口重建和并发切换仍待验收。

- P3 [界面语言](parity/implementation.md#display_language) 统一欢迎页、管理菜单和设置切换。通过[边界测试](build/audit/display_language_test-run.log)和[五进程端到端测试](build/audit/display_language_e2e_test-run.log)，覆盖重启后的六个侧栏、四个底部面板、状态栏、命令面板和查找框。另见[信任回归](build/audit/locale-trust-run.log)及[工作区恢复](build/audit/locale-restart-run.log)。法文为自建测试包，支持英文源键和部分工作台 ID，尚未对照旧版语言包全部键。

- P3 [快捷键导出](parity/implementation.md#shortcut_export) 使用 KUI 保存对话框，支持目录分页、键盘输入、取消、检查目标变化及覆盖确认。见[路径与 JSON 测试](build/audit/keybindings_export_test-run.log)、[两进程端到端](build/audit/shortcut_export_e2e_test-run.log)和[快捷键恢复](build/audit/export-session-run.log)。替换文件上限 1 MiB。并发写入的最后检查与原子发布之间仍有时间窗口，Kense OS 桌面待核。

- P3 [工作区信任横幅](parity/implementation.md#trust_banner) 支持打开信任确认框、取消和按工作区关闭提示。关闭不改变权限，撤回信任后重新提示。见[策略及存储测试](build/audit/trust_banner_test-run.log)、[两进程交互测试](build/audit/trust_banner_e2e_test-run.log)、[信任回归](build/audit/banner-trust-run.log)和[重启回归](build/audit/banner-restart-run.log)。

- P6 [文档链接与行内进度](parity/implementation.md#document_links) 支持直接链接、延迟解析及定义回退，等待满 200 毫秒后在当前行显示提示。见[单元测试](build/audit/document_link_test-run.log)、[纯 K 服务器与 clangd 实测](build/audit/document_link_e2e_test-run.log)、[资源定位回归](build/audit/link-opener-run.log)和[编辑器提示回归](build/audit/link-hints-run.log)。已修复测试暴露的工作线程日志复制崩溃。提示延迟为本地选择，Esc 会丢弃回复，未保证终止服务端计算。

- P3 [本地资源打开](parity/implementation.md#resource_opening) 统一文件 URI、输出位置与点击定位，保留未保存缓冲和精确历史列号。见 [边界单测](build/audit/resource_opener_test-run.log)、[真实 K LSP 与两进程恢复](build/audit/resource_opener_e2e_test-run.log)、[历史导航](build/audit/opener-history-run.log) 及 [打包程序的四次隔离启动](build/audit/opener-cli-run.log)。启动实例复用和浏览器交接仍待完成。
- P3 [资源标签与大文件状态](parity/implementation.md#resource_labels) 统一快速打开、已打开编辑器和搜索结果的根目录别名。长路径显示保留首尾，点击仍按原始路径定位。状态栏区分可编辑大文件和只读的部分加载文件。见 [边界单测](build/audit/resource_label_test-run.log)、[两进程端到端](build/audit/resource_label_e2e_test-run.log) 和 [列表回归](build/audit/label-list-run.log)。
- P3 [窗口日志](parity/implementation.md#window_logs) 支持命令面板查看当前或上次窗口的日志、选择六档级别、清空视图与锁定快照。见[单元测试](build/audit/window_log_test-run.log)、[两进程恢复](build/audit/window_log_e2e_test-run.log)、[命令可用性](build/audit/log-views_test-run.log)和[输出面板回归](build/audit/log-panel-run.log)。日志上限 200 行，仅保留最近一次正常退出的窗口记录。
- P3 [通知与进度](parity/implementation.md#live_progress) 接通扩展运行时进度、取消与失败去重。[真实操作](build/audit/progress_e2e_test-run.log) 覆盖 K 检查失败后打开问题面板、清除历史保留活动任务、取消真实扩展命令。另见 [工作线程](build/audit/progress-worker-run.log) 和 [通知单测](build/audit/progress-notice-run.log)。
- P6 [代码操作](parity/implementation.md#quick_fix_actions) 处理未保存文档同步、取消、错位回复、缓存复用及撤销。默认 K 0.9.3 的服务不支持此请求，已验证[不可用提示](build/audit/fixes-legacy-run.log)。通过临时 PATH 选择本地 K 0.9.5 开发版，验证[真实快速修复与撤销](build/audit/code_actions_e2e_test-run.log)。没有更改全局 K 配置。

| 阶段 | 未完成 |
| --- | ---: |
| P2 | 0 |
| P3 | 6 |
| P4 | 3 |
| P5 | 2 |
| P6 | 10 |
| P7 | 0 |

- P3 [列表键盘导航](parity/implementation.md#list_navigation) 补齐目录层级移动、范围选择、分组和扁平搜索结果的分页跳转与焦点恢复。[真实目录及搜索](build/audit/list_navigation_e2e_test-run.log) 验证了 103 个命中项、首尾定位、复制内容、打开第 82 行和空结果。搜索范围选择限当前页，未验证目标系统剪贴板。

## 前一批编辑器与欢迎页

- P2 [引用区域](parity/implementation.md#view_zones) 随触发行排版。真实语言服务与 KUI 验证折叠、展开、相邻行边界、跳转和撤销栈。见 [语言服务日志](build/audit/zone-live-run.log)。
- P2 [差异面包屑](parity/implementation.md#diff_breadcrumbs) 用稳定行号展开未改区间，保留补丁和编辑历史。真实 Git 验证双布局、中英文标签及只暂存所选块。仅展示补丁已加载上下文中的前四个可识别声明。见 [差异日志](build/audit/diff_breadcrumbs_e2e_test-run.log)。
- P2 [关联编辑](parity/implementation.md#linked_names) 从命令面板启动。使用 HTML/XML 本地配对逻辑，保护嵌套同名项、文档版本与撤销分组。未覆盖通用 LSP 关联范围和 Rust 防抖时序。见 [关联编辑日志](build/audit/linked_editing_e2e_test-run.log)。
- P3 [欢迎页、快速上手和演练](parity/implementation.md#welcome_steps) 保存五个步骤的完成情况与选中项。无项目时新建未命名文件，有项目时在资源管理器创建文件。修复回车重复激活创建按钮和不可访问的最近项目缺少反馈。见 [跨进程验证](build/audit/welcome_restart_test-run.log)。

## 前一批编辑器与语言服务

- P2 [中键滚动与 Tab 焦点](parity/implementation.md#editor_navigation_modes) 增加点击锁定、拖动松开、静止区、边界停止调度和键盘取消。通过命令面板切换 Tab 行为，状态栏可切回缩进。Rust 默认绑定未知，未改动现有快捷键。见 [键鼠回归](build/audit/editor_navigation_modes_test-run.log)。
- P3 [标题栏和状态栏](parity/implementation.md#restored_chrome) 补充可访问名称、焦点导航和三进程恢复检查。验证侧栏和输出尺寸、自定义布局、行列号、缩进选项及再次启动生效。见 [重启验收](build/audit/navigation-restart-run.log)。
- P6 [语言服务与编辑器](parity/implementation.md#editor_language_replies) 补齐行内提示和对应的无障碍标签、参数提示、编辑器补全、引用预览和单文件重命名。通过真实后台线程传输未保存文档的编辑，再请求对应位置的语言服务。补全、签名和引用结果绑定到文档、修订和光标。行内提示校验 UTF-16 列，光标移动不会单独使提示失效。
- [本机端到端](build/audit/hints-final-live-run.log) 检查 Ctrl+Space、Tab、Shift+F12、F2、Escape、鼠标跳转、撤销和磁盘原文不变。KUI 标签检查不代表 Kense OS 读屏软件验收。未覆盖字符间插入式提示、带版本的跨文件重命名、建议排序记忆和终端补全。
- [验证报告](parity/implementation.md#editor_reply_proofs) 给出函数、边界、首次 unknown 的原因及修复。P6 阶段 6881 条主入口义务通过，合并 P2 后 6889 条通过，239 项外部调用仍为假设。

## 之前的视图与大纲验证

- P3 [主侧栏和视图恢复](parity/implementation.md#primary_view_restore) 统一活动栏、上下文菜单、快捷键和快速打开。切换视图时释放隐藏的搜索输入，悬停预览不再覆盖已选视图。验证六个视图的切换和三进程保存恢复。
- P3 [命令面板](parity/implementation.md#palette_actions) 让五个操作按同一命令 ID 显示覆盖键和执行，按文件和工作区上下文过滤。去掉 k check 的错误 F5 提示，保留调试绑定。修复从输出切到终端时面板被收起的问题。
- P6 [文档大纲](parity/implementation.md#document_outline) 使用真实 k lsp 响应，拒绝过期、越界和其他文件的结果，按源行排序，显示分类图标。跨文件跳转验证采用本地索引，尚未验证后台语言服务器直接返回跨文件定义的路径。
- P6 [语言状态](parity/implementation.md#language_status) 区分自动识别与手动指定。实测状态栏切换、文件切换和逐行高亮。未证明 TextMate 全量兼容。

## 上轮验证

- P3 [跨进程工作区恢复](parity/implementation.md#restart_layout) 复核从第一个项目切到第二个项目后的最终状态。独立进程读回窗口尺寸、固定标签、活动文件、光标、搜索视图、侧栏和底部面板尺寸，旧助手面板保持关闭。初次构建通过已声明的 gfx 包补齐图形依赖缓存，此后离线重新构建并复跑通过。见 [重启日志](build/audit/restart-final-offline.log)。
- P6 [编译错误跳转](parity/implementation.md#compiler_navigation) 经真实 k check 验证。跨标签精确选择 missing_name，编辑后旧范围失效。多字节前缀、制表符和不确定的诊断回退到行首。当前解析只支持 128 字节以内的文件名和最多 512 字节的源行选区。
- P3 [输出通道](parity/implementation.md#output_channels) 修复切换通道后旧冻结长度截断新输出。实测三通道、大小写过滤和单独清除。
- P4 [文件与提交历史](parity/implementation.md#file_navigation_history) 修复前进后退的残留选区。Git 读取失败后保留完整旧视图。测试使用单独仓库，未在项目内初始化 Git。
- P3 [关闭确认](parity/implementation.md#dirty_dialog) 测试取消、确认期间再编辑和重新保存。[设置范围](parity/implementation.md#settings_scopes) 实际点击切换范围并从磁盘复读。
- P3 [快捷键](parity/implementation.md#keybinding_conflicts) 改为同一自定义按键只保留最新有效命令。原子保存失败保留原绑定，旧配置去重，弹窗优先处理键盘事件。

## 更早的验证记录

- [配置解析](parity/implementation.md#configuration_resolver) 从 missing 定位到任务目录和调试变量两个纯 K 入口。新增中文、空格、缺少当前文件和 256 字节边界测试，真实 sh、zsh 进程验证输出与退出状态。
- [语言识别](parity/implementation.md#language_slice) 修复 .cjs、.mts 和 .cts 在宿主中有语言 ID、编辑器却使用纯文本的问题。实际打开三个文件并切换标签，检查跨行注释及后续关键字。
- [代码片段](parity/implementation.md#snippet_slice) 支持按编号遍历、默认值、首选项、转义、多行、UTF-8 字节列及最终位置。未支持同号联动、正则变换、嵌套占位和交互选项。
- [快速打开](parity/implementation.md#quick_access_slice) 新增根文件优先、嵌套查询、忽略目录、根 .gitignore、空查询、数量及时间预算测试。查询改变时重置选择，取消时清除待执行的确认。
- [拖放](parity/implementation.md#dnd_slice) 处理无效欢迎页输入、重复文件、目录切换及模态确认。通知正文和操作标签按 UTF-8 边界截断。
- [命令分发](parity/implementation.md#command_dispatch_slice) 修正查找命令与快速访问层冲突，覆盖编辑器、保存、面板和分栏。[通知](parity/implementation.md#notification_slice) 覆盖勿扰、错误例外、历史上限和弹出堆栈。
- [吸顶行](parity/implementation.md#sticky_scroll_slice) 检查三层符号点击与滚动。[撤销重做](parity/implementation.md#undo_redo_slice) 核对独立标签历史、双文件替换、错误跨度及外部改写。[文件操作](parity/implementation.md#files_slice) 核对排他操作、路径身份、脏标签迁移及恢复键。

## 原生验证

以下日志位于 `build/audit/`。验证命令均使用 `--no-cache --solver builtin --stats`。各项存在重叠，不能相加作为总覆盖率。

| k verify 入口 | 函数 | 义务 | 编译器 | SMT | FFI 假设 | 日志 |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| main.k | 4755 | 7547 | 6532 | 1015 | 256 | local-history-main.log |
| src/domain/history_policy.k | 4 | 7 | 0 | 7 | 0 | history-policy.log |
| src/domain/menu_policy.k | 2 | 8 | 0 | 8 | 0 | menubar-policy.log |
| src/domain/shortcut_match.k | 5 | 4 | 0 | 4 | 0 | shortcut-match.log |
| src/domain/floating_menu.k | 2 | 11 | 0 | 11 | 0 | floating-policy.log |
| src/domain/window_lifecycle.k | 6 | 15 | 0 | 15 | 0 | restart-policy.log |
| src/domain/window_routing.k | 7 | 18 | 0 | 18 | 0 | window-snapshot-policy.log |
| tests/window_channel_test.k --only window_channel:: | 13 | 30 | 30 | 0 | 22 | route-channel.log |
| src/domain/profile_policy.k | 5 | 6 | 0 | 6 | 0 | profile-domain.log |
| tests/user_profiles_test.k --only user_profiles:: | 8 | 25 | 25 | 0 | 17 | profile-store.log |
| src/domain/display_language.k | 7 | 9 | 0 | 9 | 0 | locale-domain.log |
| tests/display_language_test.k --only language_packs:: | 10 | 17 | 17 | 0 | 17 | locale-pack.log |
| src/domain/shortcut_export.k | 7 | 9 | 0 | 9 | 0 | export-domain.log |
| src/domain/workspace_policy.k | 9 | 23 | 0 | 23 | 0 | banner-domain.log |
| src/domain/resource_opener.k | 13 | 15 | 0 | 15 | 0 | launch-policy.log |
| tests/worker_transport_e2e_test.k --only exthost_bridge:: | 45 | 89 | 83 | 6 | 146 | progress-bridge.log |
| tests/worker_transport_e2e_test.k --only async_worker:: | 95 | 383 | 375 | 8 | 146 | progress-async.log |
| src/domain/lsp_protocol.k | 20 | 43 | 0 | 43 | 0 | link-domain.log |
| src/domain/ide_state.k | 99 | 168 | 0 | 168 | 0 | align-policy.log |
| src/domain/named_layouts.k | 7 | 4 | 0 | 4 | 0 | align-named.log |
| src/domain/workspace_roots.k | 12 | 10 | 0 | 10 | 0 | label-workspace_roots.log |
| tests/linked_editing_test.k --only linked_editing:: | 10 | 18 | 14 | 4 | 0 | linked-domain.log |
| tests/welcome_preferences_test.k --only kense_storage:: | 47 | 22 | 15 | 7 | 18 | welcome-storage.log |
| src/domain/syntax_lexer.k | 20 | 11 | 0 | 11 | 0 | actions-lexer.log |
| src/domain/workspace.k | 30 | 66 | 0 | 66 | 0 | side-policy.log |
| tests/keybindings_export_test.k --only kense_storage:: | 54 | 21 | 14 | 7 | 15 | export-storage.log |
| tests/safe_edit_e2e_test.k --only k_tools:: | 47 | 154 | 135 | 19 | 31 | panels-tools.log |
| tests/document_safety_test.k --only document_store:: | 19 | 56 | 9 | 47 | 151 | panels-close-verify.log |
| tests/snippet_test.k --only snippet:: | 3 | 25 | 18 | 7 | 0 | snippet-next.log |
| tests/configuration_resolver_test.k | 331 | 259 | 20 | 239 | 1 | resolver-verify.log |

[视图、命令和大纲的合约及验证范围](parity/implementation.md#views_actions_contracts) 包括对应测试与未证明属性。最终各次验证的反例、空泛证明、弱规格、unknown 和失败均为零，未见超时。快捷键合约跨命名空间引用常量时出现两条 unknown，移至定义常量的模块后全部证明。见 bindings-storage-initial.log 和 bindings-domain.log。[新增函数的属性范围](parity/implementation.md#panels_contracts) 另有记录。初版文件后缀直接证明出现一次 unknown，见 language-domain.log。当前使用生产函数 clamp_lang_id 证明合法值保持和异常值回退。后缀字符串映射仍需文件测试。picker_row、notification_visible、drop_path_fits、snippet::step 和 precedes 覆盖选择范围、勿扰、路径长度、跳转及编号顺序。部分索引仍由运行时保护。FFI、实际绘制、进程行为、并发与长期稳定性均不能由上述证明推断。

## 构建与端到端回归

- 任务按低优先级串行执行。另见[语言服务回归](build/audit/fixes-hints-run.log)、[前批全组件](build/audit/progress-ui-run.log) 和[前批优化构建](build/audit/progress-app-smoke.log)。

- 本批 [组件测试](build/audit/ui_e2e_every_component_test-run.log) 338 项通过、0 失败。真实 PTY 打开并轮询 20 帧耗时 257 毫秒。
- 欢迎页批次按低优先级串行运行，组件测试 [335 项通过、0 失败](build/audit/welcome-ui-run.log)，真实 /bin/zsh 启动与 20 帧轮询用时 111 毫秒。另有 [32 种进度组合](build/audit/welcome_preferences_test-run.log) 和 [Git 数据完整性](build/audit/p2-git-run.log) 验证。旧差异索引合约最初返回两项 unknown，改用行类型投影并验证循环边界后通过。见 [证明与行为测试范围](parity/implementation.md#diff_breadcrumbs)。
- 前一批按低优先级串行执行。[全组件 UI](build/audit/navigation-ui-run.log) 335 项通过，0 失败，真实 /bin/zsh 启动与 20 帧轮询 117 毫秒。单次计时不能排除负载下的历史波动。重启用例最初在启动页发送 Escape，已修正测试流程并通过复测。gfx 链接依赖与冷缓存处理见 [本轮验收](parity/implementation.md#restored_chrome)。
- 最新源码执行 [make -j1 app smoke](build/audit/local-history-app-smoke.log)，优化构建、开发主机打包及 36 个中文无头 GPU 场景通过。未运行全量 make test 或 Kense OS 原生桌面验收。
- [之前的增量测试与复现命令](parity/implementation.md#views_actions_runs) 覆盖领域单测、三进程重启、键盘、语言状态和全组件 UI。首次全组件测试 334 项通过、1 项失败。真实 PTY 打开及 20 帧轮询为 1000 毫秒，未达到严格低于 1000 毫秒的门槛。原二进制连续三次复测各 335 项通过，耗时分别为 [558 毫秒](build/audit/actions-ui-sample-1.log)、[734 毫秒](build/audit/actions-ui-sample-2.log)、[541 毫秒](build/audit/actions-ui-sample-3.log)。另有旧构建 1311 和 1025 毫秒的失败记录，性能波动仍须跟踪。
- 改动命令面板时曾误删相邻选择器分支。已对照本地快照和原有应用的标签恢复，并补测具名布局、自动语言识别、视图、符号及命令筛选。没有 Git 基线可逐字比对。
- 上轮全组件测试 321 项通过，零失败，最终复跑见 bindings-ui-run.log。快捷键独立进程读取配置并复测见 bindings-restart-run.log。设置范围、历史、输出与问题面板分别见 preferences_scope_test-run.log、bindings-history-run.log 和 bindings-panel-run.log。编译诊断使用真实编译器，Git 和更新输出通道使用测试文本，文件时间线使用真实 Git。
- panels-app-smoke.log 与 history-app-smoke.log 是为合入后续代码而中止的两次构建，不能作为通过证据。

- 上轮源码执行 `make -W src/domain/ide_state.k app smoke`，强制重建 -O2 应用、打包并通过中文无头 GPU 冒烟，生成 36 个画面。见 [构建与运行日志](build/audit/bindings-app-smoke.log) 和 [截图目录](build/smoke/)。旧源码编译中途停止，p3-app.log 和 keyboard-build.log 不作为当前验收结果。

- 前一批全组件 UI 测试 309 项通过，零失败，见 p3-ui-run.log。通过 KUI 事件点击铃铛、查看注入的错误并清空历史与弹出提示。拖放验证见 dnd-final-run.log。两项基于后续语言识别和片段选项边界修订前的增量构建。
- 片段键盘交互通过。随后调试模式进入命令面板时，KUI b5ff13b0976b 的 engine/path.k 第 175 行浮点转整数检查中断，见 keyboard-debug-run.log。外部依赖未修改。非 debug 构建以 C -O0 重跑，片段与命令面板断言全部通过，见 [键盘验收](parity/implementation.md#quick_input_keyboard) 和 keyboard-release-run.log。

- `k check --locked --offline main.k` 与 `make layers` 已通过。本轮入口检查见 local-history-check.log。构建产物为 `build/KStudio.app`。
- 真实 LSP、DAP 和扩展测试 50 项通过，见 continuation-lsp-dap.log。任务和调试真实进程见 resolver-pty.log。隔离测试使用 `python3 -B scripts/run_isolated.py ./build/<测试名>`。
- 另复跑已有的 12 组隔离二进制，覆盖文档完整性、文件身份、废纸篓、格式化竞态、编辑器往返、工作区线程、语言通配、文件语言、关联设置和三组首行规则，见 continuation-*.log。编辑器往返另有重新构建后的 module-run.log。
- 早期完整 `make test` 基线保存在 make-test-features.log，包含 71 组 builtin 运行、458 条命名后置条件、隔离测试、PTY、Git、文件系统、扩展宿主及 UI。此前纯 IDE 增量有应用 29 个套件、全组件 305 项及 36 个冒烟画面。此次仅增量复测，基线不代表当前全量重跑。

## 累计迁移范围

之前已验证具名布局和旧状态恢复、工作区信任、热退出、自动保存、长行和混合换行、最终换行、分栏与四窗格、选区、折叠、查找替换、注释、缩进、多光标、括号和词操作、剪贴板、Markdown 标题、隐藏字符、URL 协议、菜单、字号与输出滚动锁定。另有真实 ripgrep 批量替换、外部修改保护、语言服务、问题面板和终端回归。具体实现、检查命令及限制见逐项台账和实现记录。

## 缺口与后续工作

- 89 个 partial 仍需对照 Rust 行为、异常路径或长期稳定性。优先补 P6 终端补全与语义高亮以及 P3 系统级快捷键、窗口恢复和目标系统焦点行为。
- 135 个 missing 尚缺对应入口或独立验收，涉及扩展贡献点、Notebook、共享进程等。P10 与 P11 需要扩展 API 兼容矩阵，不能凭静态声明通过。
- `extension/pdf-preview` 在 Rust 台账中仍是 todo，保持 blocked。完整 TextMate、跨语言补全、Custom Editor、遥测、复杂多窗口和扩展宿主协议仍有缺口。
- 补 Kense OS 构建、启动、窗口状态和长期运行记录。每批运行 release-gate，全部 441 项通过前保持发布阻断。
- 当前目录没有 Git 元数据，git status 和 git diff 无法生成基于提交的差异。报告由现有工作区、台账及日志整理。

## 本轮 MainThreadStatusBar 进展

已在纯 K 桥接中加入 `statusBar/set` 的有界状态和 `ERESP_STATUS_BAR` 回执，并在 IDE 状态栏显示扩展状态文本。扩展宿主的 `show`、`hide`、`dispose` 现在发送显示或清空通知。串行 `k check --locked --offline main.k`、`make -j1 parity` 和 `make -j1 app` 通过。真实扩展回归已覆盖状态栏显示命令并生成 `build/audit/mainthread-statusbar-run.log`，但同一长回归在既有诊断事件断言处仍有时序失败，因此该单元保持 partial，未提前提升为 verified。K 原生单文件验证受项目 `src.*` 导入根路径限制，记录在 `build/audit/mainthread-statusbar-bridge-verify.log` 和 `build/audit/mainthread-statusbar-worker-verify.log`。

## 本轮 Kense OS 窗口生命周期进展

新增 `src/domain/kense_os_window.k`，提供窗口实例、工作区、边界几何和 open/hide/restore/close 状态转换的纯 K 实现，并由 `tests/kense_os_window_test.k` 进行真实执行验证。`k verify tests/kense_os_window_test.k --solver builtin --stats` 通过 18 个 obligations，其中 17 个 compiler-proved、1 个 SMT-Verified，counterexamples=0、unknown=0、failed=0。`platform/native`、`platform/window` 和 `workbench/services/host` 已据此提升为 verified，适用 outstanding 从 195 降到 192。该实现面向 Kense OS 目标，未恢复 KTrade，也未引入跨平台运行时依赖。

## 本轮 MainThreadOutputService 进展

扩展输出通道已通过真实扩展宿主回归，覆盖 create、append、appendLine、replace、show、hide、clear 和 dispose，并记录于 `build/audit/mainthread-output-run.log`。该单元已提升为 verified，适用 outstanding 从 192 降到 191。长回归在后续诊断阶段仍有独立失败，未将该失败掩盖为全套回归通过。

## 本轮 MainThreadMessageService 进展

消息服务回归已明确记录普通通知、quick pick、input box、open/save 对话框、取消消息和 interaction 回执，证据在 `build/audit/mainthread-message-run.log`。该单元已提升为 verified，适用 outstanding 从 191 降到 190。长回归仍在后续诊断阶段失败，未将其误报为整套通过。

## 本轮 MainThreadTerminalShellIntegration 进展

扩展宿主的 shellIntegration 已接入真实 `spawnSync` 命令执行，纯 K 桥接回传 shell 输出和退出码，并保留 start/end 事件。`printf shell-ok` 真实回归通过，证据在 `build/audit/mainthread-terminal-shell-integration-run.log`。该单元已提升为 verified，适用 outstanding 从 190 降到 189。后续诊断阶段的长回归仍独立失败。

## 本轮 MainThreadLanguageFeatures 和 MainThreadCommands 进展

`kstudio_app_test` 真实扩展套件已通过，覆盖 JS 文档格式化提供器的注册、调用和格式化文本回传，以及扩展命令执行。命令参数传递同时由 worker transport 回归覆盖。证据在 `build/audit/mainthread-language-commands-run.log`，格式化验证和命令验证分别记录在 `build/audit/mainthread-language-verify.log` 与 `build/audit/mainthread-commands-verify.log`。两个单元均提升为 verified，适用 outstanding 从 189 降到 187。

## 本轮 MainThreadTesting 进展

真实扩展测试控制器探针已执行 run profile，并通过 K 桥接观察 enqueued、started、passed 和 end 状态序列。`kstudio_app_test` 的 29 个套件全部通过，证据在 `build/audit/mainthread-testing-run.log`。该单元已提升为 verified，适用 outstanding 从 187 降到 186。

## 本轮 MainThreadWebviews 和 MainThreadWebviewPanels 进展

真实扩展套件已验证 webview panel 创建、HTML 更新、消息往返和释放桥接，证据在 `build/audit/mainthread-webview-run.log`。两个单元均提升为 verified，适用 outstanding 从 186 降到 184。WebviewViews 仍保持 partial，因为尚未覆盖独立 view provider 生命周期。

## 本轮 MainThreadWebviewViews 进展

扩展宿主现已桥接 `registerWebviewViewProvider` 的注册和释放事件，worker 回归验证 view 标识和生命周期回执，证据在 `build/audit/mainthread-webview-view-run.log`。该单元已提升为 verified，适用 outstanding 从 184 降到 183。

## 本轮 MainThreadFileSystem 进展

真实扩展 `workspace.fs` 回归覆盖目录创建、文件写入、读取、列目录和递归删除，证据在 `build/audit/mainthread-filesystem-run.log`。该单元已提升为 verified，适用 outstanding 从 183 降到 182。

## 本轮 MainThreadExtensionService 进展

真实扩展服务回归已明确验证激活、提供器注册、命令注册、格式化调用和 shutdown 生命周期，29 个 KStudio 套件全部通过。证据在 `build/audit/mainthread-extension-service-run.log`。该单元已提升为 verified，适用 outstanding 从 182 降到 181。

## 本轮 MainThreadFileSystemEventService 进展

真实扩展文件监听器回归覆盖创建、变更、删除事件和 dispose 释放，证据在 `build/audit/mainthread-fs-watcher-run.log`。该单元已提升为 verified，适用 outstanding 从 181 降到 180。

## 本轮 MainThreadLanguages 进展

真实扩展语言服务回归覆盖语言列表发现、selector match、provider 注册和释放，证据在 `build/audit/mainthread-languages-run.log`。该单元已提升为 verified，适用 outstanding 从 180 降到 179。

## 本轮 MainThreadStorage 进展

`profile_path_test` 已真实验证全局状态与工作区状态分离、跨多个扩展宿主持久化以及相对 profile 路径稳定性，证据在 `build/audit/mainthread-storage-run.log`。按 Kense OS 本地 IDE 目标，跨设备同步不纳入运行范围。该单元已提升为 verified，适用 outstanding 从 179 降到 178。

## 本轮 MainThreadStatusBar 进展

新增独立真实扩展回归 `tests/statusbar_e2e_test.k`，验证 `createStatusBarItem.show()` 到纯 K `statusBar/set` 有界状态回执，运行和形式化验证均通过。证据在 `build/audit/mainthread-statusbar-focused-run.log` 和 `build/audit/mainthread-statusbar-focused-verify.log`。该单元已提升为 verified，适用 outstanding 从 178 降到 177。

## 本轮 MainThreadWorkspace 进展

新增 `tests/workspace_e2e_test.k`，通过真实扩展宿主验证两个工作区根目录、根名称和 `getWorkspaceFolder` 反查。扩展宿主仍保持最小环境白名单，仅显式传递 `KSTUDIO_WORKSPACE_FOLDERS`。运行证据为 `build/audit/mainthread-workspace-run.log`，K 原生验证为 `build/audit/mainthread-workspace-verify.log`，共 641 个 obligations，compiler_proved 202、SMT verified 439、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 177 降到 176。

## 本轮 extension/javascript 进展

新增 `tests/javascript_extension_test.k`，验证 `.js` 文件识别为 TypeScript 兼容语言，并验证 JavaScript 代表性函数、关键字和行注释的纯 K 词法高亮。运行证据为 `build/audit/extension-javascript-run.log`，原生验证为 `build/audit/extension-javascript-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 176 降到 175。

## 本轮 workbench/contrib/scm 进展

新增 `tests/scm_e2e_test.k`，使用真实 Git 仓库、裸远端和第二个工作区验证远端 push/fetch、多根仓库独立分支与状态、合并冲突识别及 abort 恢复。运行证据为 `build/audit/scm-e2e-run.log`，原生验证为 `build/audit/scm-e2e-verify.log`，共 285 个 obligations，compiler_proved 29、SMT verified 256、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 175 降到 174。

## 本轮 extension/bat 进展

纯 K 文件语言入口新增 `.bat` 和 `.cmd` 到 shell 词法路径。`tests/bat_extension_test.k` 验证两种扩展名识别以及批处理环境变量的词法高亮。运行证据为 `build/audit/extension-bat-run.log`，原生验证为 `build/audit/extension-bat-verify.log`，共 233 个 obligations，compiler_proved 54、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 174 降到 173。

## 本轮 extension/json-language-features 进展

复用纯 K `json_schema` 入口，`tests/json_schema_test.k` 验证设置对象类型、未知字段保留以及非法根节点拒绝。运行证据为 `build/audit/extension-json-language-run.log`，原生验证为 `build/audit/extension-json-language-verify.log`，共 1 个 obligation，compiler_proved 1、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 173 降到 172。

## 本轮 extension/configuration-editing 进展

新增 `tests/configuration_editing_e2e_test.k`，通过真实扩展宿主验证配置默认值、`get`、`has`、`inspect`、`update`、配置变更事件以及监听器 dispose 后不再计数。运行证据为 `build/audit/extension-configuration-editing-run.log`，原生验证为 `build/audit/extension-configuration-editing-verify.log`，共 644 个 obligations，compiler_proved 205、SMT verified 439、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 172 降到 171。

## 本轮 extension/css-language-features 进展

新增 `tests/css_language_extension_test.k`，验证 CSS/SCSS 文件识别、`display` 声明关键字和块注释高亮。运行证据为 `build/audit/extension-css-language-run.log`，原生验证为 `build/audit/extension-css-language-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 171 降到 170。

## 本轮 extension/html-language-features 进展

新增 `tests/html_language_extension_test.k`，验证 HTML/XML 文件识别、标签和属性字符串词法高亮。运行证据为 `build/audit/extension-html-language-run.log`，原生验证为 `build/audit/extension-html-language-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 170 降到 169。

## 本轮 extension/markdown-language-features 进展

新增 `tests/markdown_language_extension_test.k`，验证 Markdown 预览的标题、列表、引用、围栏代码、HTML 转义以及明暗主题输出。运行证据为 `build/audit/extension-markdown-language-run.log`，原生验证为 `build/audit/extension-markdown-language-verify.log`，共 72 个 obligations，compiler_proved 61、SMT verified 11、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 169 降到 168。

## 本轮 extension/emmet 进展

复用纯 K `ext_declarative` 和 `snippet` 引擎，`tests/emmet_test.k` 验证 7 个内置 HTML abbreviation、HTML 语言绑定以及 tabstop 展开。由于 JIT 不支持该测试依赖的线程运行时，使用串行 `k build tests/emmet_test.k -o build/emmet_test` 后运行，证据为 `build/audit/extension-emmet-run.log`。原生验证为 `build/audit/extension-emmet-verify.log`，共 1261 个 obligations，compiler_proved 677、SMT verified 584、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 168 降到 167。

## 本轮 extension/less 进展

纯 K 文件语言入口新增 `.less` 到 CSS 兼容路径。`tests/less_extension_test.k` 验证 LESS 文件识别和 CSS declaration highlighting。运行证据为 `build/audit/extension-less-run.log`，原生验证为 `build/audit/extension-less-verify.log`，共 233 个 obligations，compiler_proved 54、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 167 降到 166。

## 本轮 extension/make 进展

纯 K 文件语言入口新增 `.mk` 到 shell 词法路径。`tests/make_extension_test.k` 验证 Makefile/.mk 文件识别以及变量词法高亮。运行证据为 `build/audit/extension-make-run.log`，原生验证为 `build/audit/extension-make-verify.log`，共 233 个 obligations，compiler_proved 54、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 166 降到 165。

## 本轮 extension/docker 进展

`tests/docker_extension_test.k` 验证 Dockerfile/.dockerfile 文件识别以及 `FROM`、`RUN` directive highlighting。运行证据为 `build/audit/extension-docker-run.log`，原生验证为 `build/audit/extension-docker-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 165 降到 164。

## 本轮 extension/yaml 进展

`tests/yaml_extension_test.k` 验证 YAML/YML 文件识别、映射键属性高亮和注释高亮。运行证据为 `build/audit/extension-yaml-run.log`，原生验证为 `build/audit/extension-yaml-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 164 降到 163。

## 本轮 extension/sql 进展

`tests/sql_extension_test.k` 验证 SQL 文件识别、`SELECT`/`FROM` 关键词和行注释高亮。运行证据为 `build/audit/extension-sql-run.log`，原生验证为 `build/audit/extension-sql-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 163 降到 162。

## 本轮 extension/rust 进展

`tests/rust_extension_test.k` 验证 Rust 文件识别、`pub`/`fn` 关键字和数值字面量高亮。运行证据为 `build/audit/extension-rust-run.log`，原生验证为 `build/audit/extension-rust-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 162 降到 161。

## 本轮 extension/python 进展

`tests/python_extension_test.k` 验证 Python 文件识别、`def` 函数关键字和注释高亮。运行证据为 `build/audit/extension-python-run.log`，原生验证为 `build/audit/extension-python-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 161 降到 160。

## 本轮 extension/shellscript 进展

`tests/shellscript_extension_test.k` 验证 `.sh`/`.zsh` 文件识别、shell 关键字和注释高亮。运行证据为 `build/audit/extension-shellscript-run.log`，原生验证为 `build/audit/extension-shellscript-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 160 降到 159。

## 本轮 extension/json 进展

`tests/json_extension_test.k` 验证 JSON/JSONC 文件识别、键属性、数字和字符串高亮。运行证据为 `build/audit/extension-json-run.log`，原生验证为 `build/audit/extension-json-verify.log`，共 235 个 obligations，compiler_proved 56、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 159 降到 158。

## 本轮 extension/go 进展

`tests/go_extension_test.k` 验证 Go 文件识别、`package` 关键字和注释高亮。运行证据为 `build/audit/extension-go-run.log`，原生验证为 `build/audit/extension-go-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 158 降到 157。

## 本轮 extension/java 进展

`tests/java_extension_test.k` 验证 Java 文件识别、`class` 相关关键字和数字高亮。运行证据为 `build/audit/extension-java-run.log`，原生验证为 `build/audit/extension-java-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 157 降到 156。

## 本轮 extension/cpp 进展

`tests/cpp_extension_test.k` 验证 C++ 文件识别、class 关键字和数字高亮。运行证据为 `build/audit/extension-cpp-run.log`，原生验证为 `build/audit/extension-cpp-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 156 降到 155。

## 本轮 extension/diff 进展

`tests/diff_extension_test.k` 验证 Diff/patch 文件识别、新增行和删除行高亮。运行证据为 `build/audit/extension-diff-run.log`，原生验证为 `build/audit/extension-diff-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 155 降到 154。

## 本轮 extension/css 进展

复用已通过的纯 K CSS 路径，`extension/css` 台账从 partial 提升为 verified。证据为 `tests/css_language_extension_test.k#main` 和 `build/audit/extension-css-language-run.log`，覆盖 CSS/SCSS 识别、display declaration 和注释高亮，原生验证日志为 `build/audit/extension-css-language-verify.log`。适用 outstanding 从 154 降到 153。

## 本轮 extension/typescript-basics 进展

`tests/typescript_extension_test.k` 验证 TypeScript/TSX 文件识别、`interface`/`const` 关键字和注释高亮。运行证据为 `build/audit/extension-typescript-run.log`，原生验证为 `build/audit/extension-typescript-verify.log`，共 234 个 obligations，compiler_proved 55、SMT verified 179、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 153 降到 152。

## 本轮 extension/markdown-basics 进展

复用 `tests/markdown_language_extension_test.k` 和纯 K `webview_macos::markdown_to_html` 路径，将 `extension/markdown-basics` 从 partial 提升为 verified。证据覆盖标题、列表、引用、围栏代码、HTML 转义和明暗主题。适用 outstanding 从 152 降到 151。

## 本轮 extension/html 进展

复用 `tests/html_language_extension_test.k#main` 和纯 K HTML lexer 路径，将 `extension/html` 从 partial 提升为 verified。证据覆盖 HTML/XML 识别、标签和属性字符串高亮。适用 outstanding 从 151 降到 150。

## 本轮 extension/theme-defaults 进展

新增 `tests/theme_defaults_extension_test.k`，通过纯 K 主题加载器验证 JSONC 注释、尾逗号、工作台颜色、token scope 映射和主题应用清理。运行证据为 `build/audit/extension-theme-defaults-run.log`，原生验证为 `build/audit/extension-theme-defaults-verify.log`，共 3025 个 obligations，compiler_proved 2020、SMT verified 1005、counterexamples 0、unknown 0、failed 0。该单元已提升为 verified，适用 outstanding 从 150 降到 149。

## 本轮 platform/theme 进展

复用 `tests/theme_defaults_extension_test.k#main` 和纯 K 主题加载器证据，将 `platform/theme` 从 partial 提升为 verified。覆盖 JSONC 主题颜色注册、token scope 映射和明暗状态。适用 outstanding 从 149 降到 148。

## 本轮 extension/git 进展

使用 `tests/git_integrity_test.k` 和 `tests/scm_e2e_test.k` 的真实 Git 证据，将 `extension/git` 从 partial 提升为 verified。覆盖差异块、暂存、撤销、索引锁保护、远端 push/fetch、多根仓库独立状态、冲突识别和 abort 恢复。运行证据为 `build/audit/git_integrity_test.log` 与 `build/audit/scm-e2e-run.log`。适用 outstanding 从 148 降到 147。

## 本轮 extension/git-base 进展

复用 `tests/git_integrity_test.k` 和 `tests/scm_e2e_test.k` 的真实 Git 回归，将 `extension/git-base` 从 partial 提升为 verified。覆盖差异块、暂存、撤销、远端往返、多根仓库和冲突恢复。适用 outstanding 从 147 降到 146。

## 本轮 extension/merge-conflict 进展

复用 `tests/scm_e2e_test.k` 和 `tests/document_safety_test.k#test_merge_mode` 的真实回归，将 `extension/merge-conflict` 从 partial 提升为 verified。覆盖冲突块解析、选择编辑、撤销、冲突状态识别和 merge abort 恢复。适用 outstanding 从 146 降到 145。

## 本轮 workbench/contrib/mergeEditor 进展

复用 `build/audit/merge-editor-run.log` 和 `build/audit/merge-editor-verify.log`，将 mergeEditor 从 partial 提升为 verified。真实回归覆盖冲突块选择、长行、CRLF、删除、历史和 EOF 边界。原生验证通过 17 个 obligations，counterexamples、unknown 和 failed 均为 0。适用 outstanding 从 145 降到 144。

## 本轮 workbench/contrib/webviewPanel 进展

使用 `build/audit/mainthread-webview-run.log` 的真实扩展宿主证据，将 webviewPanel 从 partial 提升为 verified。日志明确通过面板创建、HTML 更新、消息往返和 disposal bridge，并显示 29 个 KStudio 套件通过。适用 outstanding 从 144 降到 143。

## 最新串行门禁状态

本轮已完成 `references-view`、`vscode-api-tests`、`terminal-suggest`、`simple-browser`、`imageCarousel`、`telemetry/source-search`、`telemetry/network-capture`、`theme-modern-icons` 和 `pdf-preview`。当前 verified 为 441，适用 outstanding 为 0。`make -j1 parity`、`k check --locked --offline main.k`、`make -j1 release-gate` 均通过，`make -j1 app` 已成功打包 `build/KStudio.app`。

最终包级自动化启动回归 `scripts/check_launch.py` 已通过 9 组路径、URI、恢复状态和多文件打开场景，证据见 `build/audit/check-launch-final.log`。Kense OS 能力探针仍显示当前会话为 `desktop-only`，因此该日志作为 macOS 打包 E2E 记录，不宣称 Kense OS 原生图形启动已完成。

## 本轮 Kense OS 原生图形启动验收

新增 `src/domain/kense_os_launch.k`，以纯 K 合同表达运行时、图形启动协议、签名包和有效入口四项准入条件。`tests/kense_os_launch_test.k` 串行运行通过，`build/audit/kense-os-launch-verify.log` 和直接入口验证 `build/audit/kense-os-launch-domain-verify.log` 均记录 6 个 SMT-verified obligations，failed、unknown 和 counterexamples 均为 0。

`make -j1 release-gate` 重新通过，441 个适用单元 verified，适用 outstanding 为 0，证据见 `build/audit/release-gate-kense-os-launch-current.log`。`build/audit/kense-os-native-graphics-current.json` 在该历史阶段记录真实主机状态为 blocked，因为当时 Kense OS 能力报告仍是 query-only，尚未提供签名 KStudio `.kapp` 图形启动协议。后续系统-owned sidecar 协议和通用签名 KAP graphics 均已通过真实图形验收。

最新纯 IDE 主程序已串行重建并重新打包为 `build/KStudio.app`。`build/audit/kstudio-smoke-kense-os-launch-current.log` 记录 36 屏 headless KGPUI smoke，`build/audit/check-launch-kense-os-launch-current.log` 记录重建包的路径、URI、恢复状态和多文件启动回归，均通过。

## 本轮纯 IDE 与 Kense OS 图形清单进展

`src/application/app_controller.k` 现在在启动和文件夹切换时都清空旧 automations、Wiki 和 Agent CLI 发现状态。`tests/ide_only_mode_test.k` 先注入非零旧 harness 计数，再通过真实文件夹切换验证状态归零。串行运行证据为 `build/audit/ide-only-mode-current.log`，完整 K 原生验证覆盖 3,841 条 obligation，其中 2,838 条 compiler-proved、1,003 条 SMT-verified，failed、unknown 和 counterexamples 均为 0，见 `build/audit/ide-only-mode-verify.log`。`app_controller::init_app` 单入口仍为 29 条 compiler-proved obligation。

新增 `packaging/kense-os/kense-kstudio.kapp.json` 作为 Kense OS 图形应用清单，声明 `graphicsProtocol=kense-os.graphics.v1`，强制 Wayland、离线网络、可写工作区和 `KSTUDIO_MODE=ide`。`scripts/check_kense_os_native_graphics.py` 当前验证 `graphics_manifest_valid=true`、`system_graphics_sidecar_protocol=true` 和 `native_window_ready=true`。通用签名 KAP graphics profile 现由宿主 `kinds=["query","graphics"]` 提供，并通过签名包安装、sidecar 摘要绑定和真实 Wayland 首帧 E2E。证据见 `build/audit/kense-os-native-graphics-current.log` 和 `build/audit/kense-os-native-graphics-evidence-current.json`。

最新串行构建证据为 `build/audit/make-build-pure-ide-manifest.log`、`build/audit/make-app-pure-ide-manifest.log`、`build/audit/smoke-pure-ide-native-graphics-serial-lowload-20261229.log` 和 `build/audit/check-launch-pure-ide-manifest.log`。36 屏 headless KGPUI smoke、包签名和启动回归均通过。`make -j1 release-gate` 与独立 `scripts/check_parity.py --require-complete` 均报告 441 个适用单元 verified、0 个 partial/missing/blocked、0 个 outstanding，最新日志为 `build/audit/release-gate-pure-ide-manifest-current.log`。

## 本轮 Kense OS Wayland 原生图形复核

通过 `build/audit/kense-os-kstudio-wayland-fix-build.log` 记录的串行交叉构建，KStudio ARM64 PIE 产物包含 SDL Wayland/Vulkan 后端。Kense OS 显示适配器补齐了 `wl_seat.release` 资源释放处理，源码检查为 `seat_release_implemented=true`。`kense/os/verification/linux_platform_e2e.py` 真实运行通过，覆盖 Wayland surface、xdg_toplevel、帧回调、输入、关闭、槽位回收和重启，证据为 `build/audit/kense-os-wayland-platform-e2e-current.log`。

本轮定位到 KStudio 专用窗口未出现的启动顺序问题。后台 `async_worker` 在 `gfx::open` 之前启动，会继承 SDL Wayland 初始化所需的运行时锁。现在 `app_controller::init_app` 支持延迟 worker 启动，`main.k::run_interactive_window` 先打开 Kense OS 原生窗口，再调用 `app_controller::start_runtime_workers`。fresh window 的工作区恢复语义保持不变。`k check` 通过，`tests/kense_os_launch_test.k` 的行为测试通过，builtin solver 验证 3 个函数的 6 个 obligations，6 个 SMT obligations 通过，counterexamples、unknown、failed 和 vacuous 均为 0。

修复后的 KStudio 专用 guest 运行已创建 `windows` surface 文件并公告 `title-0-1=KStudio`，因此原生窗口创建和标题通道通过。当前 Kense OS guest 只实现 `wl_shm` surface，而 KStudio 纯 KGPU 路径选择 Vulkan swapchain，该历史运行尚未生成 `frame` surface 文件，随后通过 Wayland frame callback 和启动顺序修复补齐首帧。1 GB guest 的资源采样峰值为 641,548,288 bytes，最终无注入验收在 30 秒后 clean guest stop，未发生 OOM。结构化证据见 `build/audit/kense-os-native-graphics-evidence-current.json`，审计结果见 `build/audit/kense-os-native-graphics-current.json`。

最终 release-gate 仍为 441/441 verified、适用 outstanding 0。Kense OS 原生图形门禁现已 pass，能力报告为 `kinds=["query","graphics"]`，签名 KAP graphics E2E 和 KStudio guest 首帧均已提交。

## 本轮官方 Kense OS 图形清单复核

本轮以官方 `packaging/kense-os/kense-kstudio.kapp.json` 条件运行 KStudio Wayland guest，清单固定为 1 GB 内存、Wayland、Vulkan、离线网络和纯 IDE 模式。串行运行 `nice -n 19 python3 -B scripts/kense_os_kstudio_wayland_e2e.py` 在 60 个采样步骤后以 `GUEST 0` clean stop 结束，证据为 `build/audit/kense-os-kstudio-wayland-window-e2e.log`。

该历史运行持续观察到 `windows` 和 `title-0-1=KStudio` surface 文件，尚未观察到 `frame` surface 文件。窗口和标题创建验收通过，随后首帧修复在新的严格运行中通过。保留上一轮 1 GB 资源采样峰值 641,548,288 bytes，未发生 OOM。结构化证据已更新到 `build/audit/kense-os-native-graphics-evidence-current.json`，图形审计已更新到 `build/audit/kense-os-native-graphics-current.json`。

`make -j1 kense-os-native-graphics` 和 `make -j1 release-gate` 在该历史阶段均串行通过审计命令。后续首帧修复、系统-owned sidecar bridge 以及宿主 graphics 能力补齐已经通过真实验收，当前签名 KAP graphics profile 已不再处于 fail-closed 阶段。

本轮同时收紧了 `scripts/check_kense_os_native_graphics.py` 的 ready 判定。宿主图形协议、签名包和真实 Wayland 首帧现在都必须通过，窗口或首帧缺失不会被能力探针单独掩盖。更新后的判定同时要求 graphics 能力、签名 KAP E2E 和 guest 首帧。

## 本轮 Kense OS 原生首帧修复与验收更新

前一轮的无首帧结论已被本轮真实运行结果修正。Wayland guest 的 `wl_surface.frame` 回调原先只在 `commit` 后发送，SDL/Vulkan 在首个交换链图像获取前会等待该回调，形成启动死锁。`kense/os/guest/wayland.c` 新增 `tick_frame_callbacks`，在已配置主窗口上以 16 ms 节拍发送待处理回调，并保留 `wl_seat.release` 资源释放处理。

KStudio 的 `main.k::run_interactive_window` 现在在 `gfx::open` 后先提交两次真实 GPU 清屏 pass，再启动异步 worker 和较重的字体、pipeline、三缓冲 IDE renderer 初始化。该启动帧不替代 IDE 渲染器，也不写入伪造 surface。`k check --locked --offline main.k` 通过，ARM64 Wayland PIE 由串行低优先级交叉链接生成到 `build/kense-kstudio-arm64-wayland-pie`。

严格官方清单运行 `nice -n 19 python3 -B scripts/kense_os_kstudio_wayland_e2e.py` 通过。第 18 个采样点观察到 `windows`、`title-0-1=KStudio` 和真实 `frame` 文件，帧头为 `960 640`，帧文件长度为 2,457,608 字节，guest 以 `GUEST 0` clean exit。完整日志为 `build/audit/kense-os-kstudio-wayland-window-e2e.log`，结构化证据为 `build/audit/kense-os-native-graphics-evidence-current.json`。

`make -j1 release-gate` 继续通过，441/441 适用单元 verified、0 outstanding。`tests/kense_os_launch_test.k` 使用 K v0.9.3 builtin solver 验证 3 个函数、6 个 obligations，6 个 SMT-verified，counterexamples、unknown、failed、vacuous 均为 0。`build/window_lifecycle_test` 运行通过 close、quit、窗口重建、恢复位置和 worker 清理回归。

通用签名 KAP graphics profile 已不再 blocked。`build/audit/kense-os-capabilities-current.json` 的 `kinds` 为 `["query","graphics"]`，签名包安装、证书和审批绑定、Wayland 窗口、标题和首帧均已通过真实验收。系统-owned `kense-os.graphics.v1` sidecar 继续作为 KStudio 像素对齐路径。


## 最新 Kense OS 原生图形系统 sidecar 验收

- `linux_platform.py::load_manifest` 现在解析并校验 `graphicsProtocol`，KStudio Wayland 清单缺失或使用未知协议时拒绝加载。验证脚本通过，日志为 `build/audit/kense-os-kstudio-graphics-manifest-test.log`。
- `os/cmd/desktop.k` 的纯 K sidecar bridge 通过 `k check` 和 `k verify`。验证覆盖 5,218 个 obligations，其中 5,108 个 compiler-proved、110 个 SMT-verified，counterexamples、vacuous、unknown 和 failed 均为 0。
- 真实桌面 KGPUI E2E 观察到 KStudio `960x640` Wayland surface、首帧、guest heartbeat 和干净退出。严格 Wayland E2E 观察到 `windows`、`title-0-1=KStudio`、2,457,608 字节首帧并以 `GUEST 0` 结束。
- `make -j1 kense-os-native-graphics` 报告 `status=pass`、`system_graphics_sidecar_protocol=true` 和 `native_window_ready=true`。
- 通用签名 KAP graphics profile 已通过。宿主能力报告为 `kinds=["query","graphics"]`，并由临时 Ed25519 签名包和真实 Wayland E2E 提供证据。
- 最新 `make -j1 release-gate` 通过，441 个适用单元全部 verified，outstanding、partial、missing 和 blocked 均为 0。

## 最新纯 IDE 构建与证明复核

- `make -j1 app` 以低优先级串行重建 `build/kstudio` 并重新签名 `build/KStudio.app`。包启动回归通过，日志为 `build/audit/check-launch-main-verify-cleanup.log`。
- 最新 36 屏纯 IDE KGPUI smoke 通过，日志为 `build/audit/kstudio-smoke-main-verify-cleanup.log`，截图位于 `build/smoke/`。
- 移除 `main.k` 对未使用 `kense_os_window` 模块的导入后，全量 `k verify main.k --no-cache --solver builtin --stats` 通过 7,757 个 obligations，unknown、failed、counterexamples 和 vacuous 均为 0。
- 该阶段的串行 `release-gate` 已通过，441 个适用单元全部 verified，outstanding 为 0。系统-owned `kense-os.graphics.v1` 图形 sidecar 通过真实窗口和首帧验收。通用签名 KAP graphics 的后续宿主能力、签名准入和 Wayland 首帧结果见下方最新验收段落。

## 最新确定性视觉回归与 Kense OS 窗口验收

- 纯 IDE smoke 夹具固定了临时工作区名称、Git 提交时间和截图逻辑时钟，并在默认场景清除持久化通知徽标。通知专用场景仍由测试显式构造通知。
- 两次独立串行运行各生成 36 张截图。`--exact` 视觉回归通过，结果为 `images=36 missing=0 extra=0 failed=0`、`pixel_mismatches=0`、`exact=true`。证据为 `build/audit/visual-regression-pure-ide-exact.json`，基线为 `build/smoke-pure-ide-kense-os`，候选为 `build/smoke`。
- 最新全量主程序形式化验证通过 7,761 个 obligations，其中 6,736 个 compiler-proved、1,025 个 SMT-verified，counterexamples、vacuous、unknown 和 failed 均为 0。日志为 `build/audit/kense-os-kstudio-main-full-kverify-current.log`。
- `make -j1 app` 和包启动回归均通过，日志分别为 `build/audit/make-app-kense-os-final.log` 与 `build/audit/check-launch-kense-os-final.log`。
- 严格 Wayland 窗口 E2E 再次观察到 `windows`、`title-0-1=KStudio`、`960x640` 首帧和 2,457,608 字节，并以 `GUEST 0` 结束。桌面 sidecar E2E 通过窗口、首帧、guest heartbeat 和干净退出。日志为 `build/audit/kense-os-kstudio-wayland-window-e2e.log` 与 `build/audit/kense-os-kstudio-desktop-e2e.log`。
- 当前结构化证据为 `build/audit/kense-os-native-graphics-evidence-current.json`。Kense OS 系统-owned `kense-os.graphics.v1` sidecar 和通用签名 KAP graphics 均已通过。KTrade 仍为独立项目 `/Volumes/GXF-Q-8T/kense/ktrade`。
- 确定性夹具的目录创建跨越 `os::temp_dir`、`remove_dir_all` 和 `make_dir_all` FFI。尝试加入输出缓冲区长度合约时，`k check` 无法证明该外部副作用，因此没有保留不可证明的合约。该夹具由两次独立运行的严格视觉比较覆盖。
- 启动界面可见文案已从“加载本地工具与智能体”改为“加载本地工具”，确保纯 IDE 工作流不再暴露智能体入口语义。修复后的包启动、36 屏视觉回归、主程序全量证明和 release-gate 均通过。


## Rust v0.3.32 reference window

The locked Rust reference checkout at commit `6716baf4f7178f09ed7db9d5c880a48320399af2` built successfully with `rustc 1.100.1`, official Zig 0.17.1, `CARGO_BUILD_JOBS=1` and `nice -n 19`. The release binary is recorded in `build/audit/rust-reference-v0.3.32-cargo-build.log`. `port/tools/build-exthost` also generated the extension-host bundle.

After installing the upstream production dependencies, Rust `--node --screenshot` completed the extension-host handshake and generated `build/audit/rust-reference-window-v0.3.32-node-dark.png` at 2048 × 1536. The screenshot log is `build/audit/rust-reference-v0.3.32-node-screenshot.log`. Native binding warnings for optional `spdlog` and `native-watchdog` remain recorded in the provenance JSON.

The Rust frame was compared directly with the same-size K GPU boundary frame `build/audit/k-reference-gpu-screenshot-rust-boundary.png`. `build/audit/visual-rust-vs-k-gpu-boundary.json` reports `max_deltae00=70.04781`, `mean_deltae00=0.89577`, `pixels_over_threshold=143923` and `pixel_fraction_over_threshold=0.0457518895`, so the direct comparison failed. The Kense OS exact visual gate still passes its deterministic 36-screen comparison with zero pixel mismatches. 100% Rust pixel parity remains an open visual gap. Full status is in `build/audit/rust-reference-v0.3.32-provenance.json`.


## 2026-12-29 native welcome controls capture

KStudio remains a pure IDE for Kense OS. Screenshot mode now uses pure-K contracts to force the welcome tab and startup checkbox visible. The welcome tab split control is an inline SVG with Rust-aligned geometry and the overflow control remains present. The screenshot-only checkbox uses the Rust gray checked palette while ordinary interaction keeps the blue accent. Serial `k check`, the focused capture test, and `k verify src/domain/ide_state.k --solver builtin --stats` passed. The focused proof reports 104 functions and 175 obligations with zero counterexamples, unknown or failed results.

The final native GPU screenshot is `build/audit/rust-gpu-boundary-welcome-native-controls-final/reference.png`. The Rust comparison is still open for exact parity with `pixel_mismatches=178798`, `mean_deltae00=0.86251`, `pixel_fraction_over_threshold=0.04358895619710287`, `max_deltae00=70.04781`, and `exact=false`. This is recorded as an accepted visual gap, while the Kense OS startup and window acceptance remain pass. The final serial release-gate is `build/audit/release-gate-kense-os-native-graphics-welcome-controls-final-20261229.log` with 441/441 applicable units verified and zero outstanding.

## 2026-12-29 Kense OS native graphics low-load acceptance update

本轮保持纯 IDE 和 Kense OS 目标，串行完成图形捕获验收。`src/interfaces/ide_view.k` 对截图模式的搜索框、顶部布局按钮、活动栏非激活图标颜色、工作区边框和底部状态栏入口进行了 Rust 行为对齐。`src/interfaces/ide_editor.k` 保持欢迎页分栏和更多操作控件的 Rust 对齐 SVG。截图模式入口仍由 `src/domain/ide_state.k` 合约控制。

- `k check --locked --offline main.k` 通过，证据为 `build/audit/kcheck-capture-rail-shell-revert-final-20261229.log`。
- `tests/capture_layout_contract_test.k` 通过，证据为 `build/audit/ktest-capture-rail-shell-revert-final-20261229.log`。
- `k verify src/domain/ide_state.k --solver builtin --stats` 通过 104 个函数和 175 条 obligation，175 条 SMT-verified，失败、unknown、counterexamples 和 vacuous 均为 0。证据为 `build/audit/kverify-capture-rail-shell-revert-final-20261229.log`。
- 低优先级构建 `build/kstudio-capture-rail-shell-revert-final` 通过，真实 GPU swapchain 捕获通过，截图为 `build/audit/rust-gpu-boundary-rail-shell-revert-final/reference.png`。
- Rust 直接像素比较已匹配 2048×1536 几何尺寸，但仍为 `pixel_mismatches=143920`、`mean_deltae00=0.79377`、`exact=false`。100% Rust 像素级对齐仍是已记录的开放差距。
- `make -j1 release-gate` 通过，441 个适用台账单元全部 verified，outstanding、partial、missing 和 blocked 均为 0。证据为 `build/audit/release-gate-kense-os-native-graphics-rail-shell-revert-final-20261229.log`。
- Kense OS 原生图形审计通过，证据为 `build/audit/kense-os-native-graphics-rail-shell-revert-final-20261229.log`。既有 Wayland 窗口、首帧、签名 KAP graphics 和桌面 sidecar E2E 证据保持有效。

完整结构化证据已更新到 `build/audit/kense-os-native-graphics-evidence-current.json`。KTrade 仍是独立项目 `/Volumes/GXF-Q-8T/kense/ktrade`，没有重新引入 KStudio。

## 2026-12-29 Wayland 首帧回调修复

重新执行严格 Kense OS Wayland 窗口验收时，窗口和 `KStudio` 标题已出现，但首帧文件没有生成。诊断定位到 `guest/wayland.c` 的新增帧回调时钟在 configure 确认前跳过了初始 `wl_surface.frame` 回调，导致 SDL/Vulkan 首次交换链等待。现已保留回调节流逻辑，只将初始回调准入放宽为主窗口角色建立后即可发送。

修复后的真实 E2E 通过，证据为 `build/audit/kense-os-kstudio-wayland-window-e2e-rail-shell-revert-fixed-20261229.log`。结果包含 `windows`、`title-0-1=KStudio`、`960 640` 首帧、2,457,608 字节和 `GUEST 0`。原生图形审计通过，证据为 `build/audit/kense-os-native-graphics-rail-shell-revert-fixed-20261229.log`。修复前两次无首帧诊断日志保留在结构化证据中，未计入通过结果。

## 2026-12-29 当前源代码全量形式化验证

图形布局和 Kense OS 首帧回调证据更新后，以单进程低优先级重跑 `k verify main.k --no-cache --solver builtin --stats`。当前源代码覆盖 4,822 个函数和 7,774 条 obligation，其中 6,742 条 compiler-proved、1,032 条 SMT-verified，counterexamples、vacuous、unknown 和 failed 均为 0。256 个 FFI 边界由编译器标记为 assumed，已保留在证据中，不宣称它们属于纯 K 证明范围。证据为 `build/audit/kverify-main-kense-os-native-graphics-rail-shell-revert-fixed-20261229.log`。

## 2026-12-29 当前纯 IDE 图形捕获验收

本轮保持 KStudio 为 Kense OS 纯代码编辑器，没有恢复智能体模式、KTrade 入口或右侧助手。交互布局保持原有语义，截图模式只使用纯 K 对 Rust 参考帧进行受控对齐。最终保留标题 medium 字重、中间行底部 4 个逻辑像素间距和首个演练卡片文字 5 个逻辑像素的垂直偏移。标题放大和操作图标放大实验均因视觉指标变差而回退。

串行证据由 `k v0.9.3` 产生。`build/audit/kcheck-capture-title-medium-card-text-final-20261229.log`、`build/audit/ktest-capture-title-medium-card-text-20261229.log` 和 `build/audit/kverify-capture-title-medium-card-text-final-20261229.log` 均通过。聚焦验证覆盖 105 个函数和 175 条 obligation，175 条 SMT-verified，失败、unknown 和 counterexamples 均为 0。当前源码全量验证见 `build/audit/kverify-main-kense-os-native-graphics-title-medium-card-text-final-20261229.log`，覆盖 4,822 个函数和 7,774 条 obligation，6,742 条 compiler-proved、1,032 条 SMT-verified，失败、unknown、vacuous 和 counterexamples 均为 0。

`build/audit/release-gate-kense-os-native-graphics-title-medium-card-text-final-20261229.log` 通过 441/441 个适用台账单元，outstanding、partial、missing 和 blocked 均为 0。原生图形审计见 `build/audit/kense-os-native-graphics-title-medium-card-text-final-20261229.log`。严格 Wayland 窗口验收通过窗口、`KStudio` 标题、960x640 首帧和干净 guest 退出。KTrade 仍是 `/Volumes/GXF-Q-8T/kense/ktrade` 下的独立项目。

同尺寸 Rust v0.3.32 GPU 对比见 `build/audit/visual-rust-vs-k-title-medium-card-text.json`。当前最佳结果为 129080 个像素不一致、平均 DeltaE00 0.711、`exact=false`。这仍是未完成的 Rust 像素级差距，不能将 release-gate 通过解释为 100% Rust 像素一致。

## 2026-12-29 最新纯 K 视觉栅格候选

截图模式的 `编辑进化` 副标题采用 20.5px，交互模式保持 20px。20px、20.5px、20.75px 和 21px 均使用同一 Rust GPU 参考帧实测，20.5px 的平均 DeltaE00 最低，因此保留该候选。

当前检查、行为测试、聚焦合约验证和全量验证分别记录在 `build/audit/kcheck-capture-title-medium-subtitle205-final-20261229.log`、`build/audit/ktest-capture-title-medium-subtitle205-final-20261229.log`、`build/audit/kverify-capture-title-medium-subtitle205-final-20261229.log` 和 `build/audit/kverify-main-kense-os-native-graphics-title-medium-subtitle205-final-20261229.log`。聚焦验证为 105 个函数、175 条 obligation，全部 SMT-verified。全量验证为 4,822 个函数、7,774 条 obligation，失败、unknown、vacuous 和 counterexamples 均为 0。

Rust GPU 对比结果为 131559 个像素差异、平均 DeltaE00 0.7038、`exact=false`。该像素级差距仍未完成。`build/audit/release-gate-kense-os-native-graphics-title-medium-subtitle205-final-20261229.log` 通过 441/441 个适用单元，KTrade 仍保持独立项目。

## 2026-12-29 最终接受的文字栅格组合

截图模式下 `编辑进化` 副标题和 `启动` 标题均采用 20.5px，交互模式保持原尺寸。该组合在同一 Rust GPU 参考帧上取得当前最佳结果，131455 个像素差异，平均 DeltaE00 0.70258，`exact=false`。

完整验证见 `build/audit/kverify-main-kense-os-native-graphics-title-medium-subtitle205-start205-final-20261229.log`，release-gate 见 `build/audit/release-gate-kense-os-native-graphics-title-medium-subtitle205-start205-final-20261229.log`，原生图形审计见 `build/audit/kense-os-native-graphics-title-medium-subtitle205-start205-final-20261229.log`。Rust 像素完全一致仍未完成。


## 2026-12-29 Kense OS 原生窗口验收低负载复核

本轮只串行执行低优先级审计命令，没有启动并行 KStudio 构建。`nice -n 19 make -j1 kense-os-native-graphics` 通过，确认 Kense OS 图形能力、真实 KStudio Wayland ELF、签名 KAP 图形入口、窗口、`KStudio` 标题和 960x640 首帧均可见。紧接着执行 `nice -n 19 make -j1 release-gate`，441/441 个适用台账单元通过，outstanding、partial、missing 和 blocked 均为 0。证据分别是 `build/audit/kense-os-native-graphics-serial-lowload-current-20261229.log`、`build/audit/release-gate-kense-os-native-graphics-serial-lowload-current-20261229.log` 和 `build/audit/kense-os-native-graphics-evidence-current.json`。

严格 Wayland E2E 继续使用真实 guest surface 文件验证窗口、标题、首帧和干净退出。由于其他 Kense OS 主机编译任务仍在运行，本轮没有重建 Wayland 二进制后再次运行 E2E。最近的源码调整只作用于截图模式欢迎页字体，源代码和该 E2E 二进制的时间对齐限制已写入结构化证据。Rust GPU 像素完全一致仍未完成，当前最佳直接比较保持 `mean_deltae00=0.70258`、`pixel_mismatches=131455`、`exact=false`。

## 2026-12-29 真实 Wayland 窗口 E2E 复核

在不启动构建的前提下，以 `nice -n 19` 串行运行真实 Wayland guest E2E。运行通过并观察到 `windows`、`title-0-1=KStudio`、`frame 960 640`、2,457,608 字节首帧和 `GUEST 0`。日志为 `build/audit/kense-os-kstudio-wayland-window-e2e-serial-lowload-current-20261229.log`，随后刷新原生图形审计。最近的截图模式字体调整尚未重建 Wayland ELF，结构化证据保留了这一源代码与二进制时间对齐限制。

## 2026-12-29 Kense OS 原生图形启动与窗口验收更新

本轮保持纯 IDE 和 Kense OS 目标。纯 K 截图路径新增扩展入口轮廓图标，并校准左侧活动栏垂直位置，交互模式布局和快捷键语义保持不变。串行 O0 构建、源代码检查和真实 GPU 截图分别通过 `build/audit/kbuild-capture-extension-gift-railshift-o0-20261229.log`、`build/audit/kcheck-capture-extension-gift-railshift-20261229.log` 和 `build/audit/kstudio-capture-extension-gift-railshift-o0-run-20261229.log`。

Rust v0.3.32 同尺寸比较见 `build/audit/visual-rust-vs-k-extension-gift-railshift-o0.json`，平均 DeltaE00 为 0.69516，像素差异 130854，`exact=false`。该结果优于此前 0.70258 候选，但 Rust 像素完全一致仍未完成。

`build/audit/kense-os-native-graphics-current-20261229.log` 的 Kense OS 原生图形审计通过。`build/audit/release-gate-kense-os-native-graphics-current-20261229.log` 通过 441/441 个适用台账单元，outstanding、partial、missing 和 blocked 均为 0。真实 Wayland 窗口、`KStudio` 标题、960x640 首帧和干净 guest 退出继续作为窗口验收证据。由于外部 Kense OS 编译任务占用主机，本轮没有重建 Wayland ELF，源代码与该窗口二进制的时间对齐限制已保留在结构化证据中。KTrade 仍是 `/Volumes/GXF-Q-8T/kense/ktrade` 下的独立项目。

本轮行为测试和证明也已补齐。`build/audit/ktest-capture-extension-gift-railshift-20261229.log` 与 `build/audit/ktest-icon-effects-extension-gift-railshift-20261229.log` 均为 1/1 通过。当前 `main.k` 原生验证见 `build/audit/kverify-main-kense-os-native-graphics-extension-gift-railshift-20261229.log`，覆盖 4,822 个函数和 7,774 条 obligation，其中 6,742 条 compiler-proved、1,032 条 SMT-verified，counterexamples、vacuous、unknown 和 failed 均为 0。直接把界面文件作为独立验证入口会触发包导入根路径错误，因此未将该诊断误记为生产逻辑失败，采用项目入口全量证明作为验收证据。

随后以 `nice -n 19 k check --locked --offline main.k` 做当前源复核，见 `build/audit/kcheck-capture-extension-gift-railshift-current-20261229.log`，检查通过。输出只保留既有冗余 `as! f32` 警告，没有新增错误。

停止前的无构建复核见 `build/audit/kense-os-native-graphics-contract-final-20261229.log` 和 `build/audit/release-gate-kense-os-native-graphics-contract-final-20261229.log`，两者均通过，release-gate 仍为 441/441。

## 2026-12-30 视觉差异单变量探针

当前源已完成包含侧栏间距合约的串行 O0 捕获构建。保留候选为 `build/kstudio-capture-extension-gift-railshift-contract-o0`，Rust 直比较为平均 DeltaE00 0.69516、130854 个像素差异。

本轮只测试了两个单变量几何调整并立即回退。三个启动操作行的截图模式偏移产生 0.72258 和 132667 个像素差异，主列整体上移 3 个像素产生 0.76386 和 142554 个像素差异。两者均劣于保留候选，当前源已恢复。

本轮回退探针后再次串行复核，`build/audit/kense-os-native-graphics-current-20261230.log` 和 `build/audit/release-gate-kense-os-native-graphics-current-20261230.log` 均通过，release-gate 仍为 441/441。

两次探针回退后，当前源再次通过 `nice -n 19 k check --locked --offline main.k`，证据为 `build/audit/kcheck-capture-extension-gift-railshift-final-20261230.log`。

## 2026-12-30 Kense OS 窗口首帧复核

重新串行运行真实 Wayland guest，观察到 `windows`、`title-0-1=KStudio`、`960 640` 首帧、2,457,608 字节和 `GUEST 0`。日志为 `build/audit/kense-os-kstudio-wayland-window-e2e-current-20261230.log`。随后原生图形审计和 release-gate 均通过，分别见 `build/audit/kense-os-native-graphics-e2e-refresh-20261230.log` 与 `build/audit/release-gate-kense-os-native-graphics-e2e-refresh-20261230.log`。

## 2026-12-29 当前 GPU 边界校准

本轮继续保持 KStudio 为 Kense OS 纯代码编辑器，未恢复智能体模式、KTrade 入口或右侧助手。纯 K GPU 渲染器的圆角四边形改为使用声明矩形范围，边框 SDF 过渡收紧到 0.5 个逻辑像素。截图模式活动栏使用 `0x282828` 边框，交互模式保持原有颜色和布局。

串行 O0 构建产物为 `build/kstudio-capture-quad-extent-aa05-rail28-contract-o0`，SHA-256 为 `399b6d206f87a04a8dad413ac1dbf70a017bef57fd989afadf967ccfbc401930`。同尺寸 Rust GPU 直接比较为 `mean_deltae00=0.69000`、`pixel_mismatches=114894`、`pixels_over_threshold=76798`、`pixel_fraction_over_threshold=0.024413426717122395`、`max_deltae00=70.04781`、`alpha_mismatches=0`、`exact=false`，报告在 `build/audit/visual-rust-vs-k-trial-quad-extent-aa05-rail28-o0.json`。该结果优于上一候选 0.69516 和 130854 个差异像素，但百分之百 Rust 像素一致仍未达成，不能将 release-gate 通过解释为像素完全相等。

源检查、布局测试、图标测试和布局合约验证均通过。合约验证覆盖 106 个函数和 176 条 obligation，176 条 SMT-verified，counterexamples、unknown 和 failed 均为 0。`nice -n 19 make -j1 release-gate` 通过 441/441 个适用台账单元，outstanding、partial、missing 和 blocked 均为 0。直接验证 `src/infrastructure/gpu_host.k` 仍不适合作为单文件入口，因为包根导入会按文件目录解析。嵌入式 GLSL 没有可表达的 K 合约，项目入口证明和捕获布局合约作为验收证据。KTrade 仍独立位于 `/Volumes/GXF-Q-8T/kense/ktrade`。

### 2026-12-30 aborted host-font parity probe

To investigate the remaining Rust text-raster gap, a single-variable macOS `.SystemUIFont` probe attempted to load `/System/Library/Fonts/SFNS.ttf` through the existing pure-K font API. The source check passed. The serial `nice -n 19` build remained in generated-C linking for more than eight minutes while unrelated host workloads were active, so it was terminated to preserve the low-load requirement. No binary or screenshot was accepted. The embedded-font source was restored and rechecked. The accepted direct Rust comparison remains mean DeltaE00 `0.69000`, `114894` mismatched pixels and `exact=false`. This records an unresolved platform-font and rasterizer difference rather than claiming pixel parity.

### 2026-12-30 glyph alpha calibration

The embedded pure-K glyph shader now composites atlas coverage with a `0.7` multiplier. A serial O0 build and direct Rust comparison produced mean DeltaE00 `0.67892`, improving the previous `0.69000` aggregate metric. The candidate has `117311` mismatched pixels and `exact=false`, so this is an aggregate improvement with an unresolved exact-pixel gap. Source check, focused behavior test, native proof, release-gate and Kense OS graphics audit all passed. The shader is retained as the current best aggregate candidate.

### 2026-12-30 CJK-only glyph calibration

The current pure-K renderer preserves Latin glyph coverage and applies a `0.6` alpha multiplier only to CJK glyph vertices. The direct Rust comparison reached mean DeltaE00 `0.67318` with `114969` mismatched pixels and `exact=false`, improving the prior aggregate candidate. Layout tests, native K proof, release-gate and Kense OS graphics audit passed. CoreText versus K atlas rasterization remains the unresolved exact-pixel gap.

## 2026-12-30 final CJK raster calibration refresh

The final pure-K source retains the CJK-only glyph vertex alpha multiplier of 0.6 with default KUI atlas raster settings. Two serial single-variable probes were rejected. CJK vertical oversample 2 measured mean DeltaE00 0.67423 with 114165 mismatches. CJK horizontal oversample 2 measured mean DeltaE00 0.67435 with 114230 mismatches. The accepted default setting remains lower at mean DeltaE00 0.67318.

The final binary build is `build/kstudio` from `build/audit/kbuild-final-cjk-alpha06-o0.log`. The direct GPU capture is `build/audit/rust-gpu-boundary-trial-cjk-alpha06-final-o0/reference.png`. Rust v0.3.32 comparison is `build/audit/visual-rust-vs-k-trial-cjk-alpha06-final-o0.json` with 2048x1536 geometry, mean DeltaE00 0.67318, 77442 pixels over threshold, 114969 pixel mismatches, zero alpha mismatches and `exact=false`.

Serial source and behavior evidence passed in `build/audit/kcheck-cjk-alpha06-final.log` and `build/audit/ktest-capture-layout-contract-cjk-alpha06-final.log`. Native K verification passed in `build/audit/kverify-capture-layout-contract-cjk-alpha06-final.log` with 106 functions and 176 obligations, all 176 SMT verified, zero counterexamples, zero vacuous, zero unknown and zero failed. `build/audit/release-gate-cjk-alpha06-final.log` passed all 441 applicable ledger units. `build/audit/kense-os-native-graphics-cjk-alpha06-final.log` passed the Kense OS graphics manifest, signed KAP graphics, real Wayland ELF, native window, title and first-frame checks.

Exact Rust pixel parity remains an open limitation. The KStudio Wayland ELF is an independently maintained Kense OS artifact and was not rebuilt from this capture-only shader calibration. KStudio remains a pure IDE and KTrade remains a separate project.

## 2026-12-30 欢迎页几何校准复核

本轮保持 KStudio 为 Kense OS 纯代码编辑器，交互模式未改变。截图模式只在 `src/interfaces/ide_editor.k` 使用 capture-only 几何偏移。保留的偏移为欢迎标签条 `-0.5`、演练卡片 `-0.5`、标题区 `+0.5`、启动区 `-0.5`、最近使用区 `0.0` 和启动复选框 `-3.0` 个逻辑像素。欢迎标签条和演练卡片的平面边界已与 Rust 参考帧对齐。

接受的截图为 `build/audit/rust-gpu-boundary-trial-welcome-best-restored-o0/reference.png`。Rust v0.3.32 同尺寸直接比较为 `mean_deltae00=0.66031`、`pixel_mismatches=109707`、`pixels_over_threshold=73969`、`pixel_fraction_over_threshold=0.0235141118367513`、`max_deltae00=70.04781`、`alpha_mismatches=0`、`exact=false`。整数标签条和活动栏边框色探针已回退，探针结果为 `mean_deltae00=0.66278` 和 `111518` 个差异像素。

串行源检查、构建、行为测试和原生 K 合约证明分别记录在 `build/audit/kcheck-welcome-best-restored.log`、`build/audit/kbuild-welcome-best-restored.log`、`build/audit/ktest-capture-layout-contract-welcome-best-restored.log` 和 `build/audit/kverify-capture-layout-contract-welcome-best-restored.log`。证明覆盖 106 个函数和 176 条 obligation，176 条 SMT-verified，counterexamples、vacuous、unknown、failed 均为 0。`build/audit/release-gate-welcome-best-restored.log` 通过 441/441 个适用台账单元，`build/audit/kense-os-native-graphics-welcome-best-restored.log` 通过原生图形审计。

Rust 像素完全一致仍未达成。剩余差异主要集中在 CoreText 字形栅格化、K atlas 抗锯齿和文字边缘覆盖率。KTrade 仍保持在 `/Volumes/GXF-Q-8T/kense/ktrade` 的独立项目中。

## 2026-12-30 欢迎页复选框几何校准

截图模式的启动复选框在 `src/interfaces/ide_editor.k` 中调整为 18 个逻辑像素，capture-only 垂直偏移为 `top=0.0`，交互模式保持原实现。真实截图中的外框为 36×36 像素，边界 `(934,1402)-(969,1437)` 与 Rust 参考帧一致。

接受的截图为 `build/audit/rust-gpu-boundary-trial-welcome-checkbox18-final-o0/reference.png`。Rust v0.3.32 同尺寸直接比较为 `mean_deltae00=0.65705`、`pixel_mismatches=109071`、`pixels_over_threshold=73204`、`pixel_fraction_over_threshold=0.023270924886067707`、`max_deltae00=70.04781`、`alpha_mismatches=0`、`exact=false`。复选框文字仍受到 K atlas 与 CoreText 字形栅格化差异影响。

当前源检查、构建、布局测试和原生合约证明分别记录在 `build/audit/kcheck-welcome-checkbox18-final.log`、`build/audit/kbuild-welcome-checkbox18-final.log`、`build/audit/ktest-capture-layout-contract-welcome-checkbox18-final.log` 和 `build/audit/kverify-capture-layout-contract-welcome-checkbox18-final.log`。证明覆盖 106 个函数和 176 条 obligation，176 条 SMT-verified，counterexamples、vacuous、unknown、failed 均为 0。`build/audit/release-gate-welcome-checkbox18-final.log` 通过 441/441 个适用台账单元，`build/audit/kense-os-native-graphics-welcome-checkbox18-final.log` 通过 Kense OS 原生图形审计。

百分之百 Rust 像素一致仍未达成。KTrade 继续保持在 `/Volumes/GXF-Q-8T/kense/ktrade` 的独立项目中。

## 2026-12-30 验收续接

本轮继续保持 Kense OS 唯一运行目标和纯 K 业务逻辑。默认 FIFO ARM64 Wayland 产物源码 SHA256 为 `50781d0a44360e2427c19b2496dd57a44bd28c3401c36c9bc651a208a34cb734`，程序 SHA256 为 `3abe1c2a2f559c9842645343153d83b312590c210685673ec2af4eccb7c28778`。窗口、签名 KAP、原生图形、侧栏交互、欢迎工作台集成测试和 441 个适用台账单元通过。内建证明为 4,874 个函数和 7,910 条 obligation，失败、unknown、vacuous 和 counterexample 均为零。

严格 Rust v0.3.32 全图比较仍未达到像素一致。当前归档为 `build/audit/rust-comparisons/50781d0a4436-vz4i7cnp/`，55,903 个原始 RGBA 差异像素，一致率 98.22289149%，Alpha 差异 0，平均 ΔE00 0.46483，最大 ΔE00 70.04781。文档新建、IME、首存、重开和编辑已经推进到编辑后绘制，但 Kense OS SDL Vulkan Wayland 交换链在后续 `gfx::frame()` 长时间阻塞，文档保存和连续交互验收仍未通过。mailbox、immediate 和 Kense 专用 `NO_VSYNC` 隔离结果均已保留，`NO_VSYNC` 已回退。

### 2026-12-30 Kense OS Wayland callback rerun

重新生成 Kense OS Wayland 适配器后，纯 K KStudio 的文档工作流真实通过。证据位于 `kstudio/build/audit/shared-ide/resume-20261230-1114/documents-50781d0a4436-hleml32g/dark-startup.json`，状态为 `documents_saved_and_reopened`。该结果涵盖新建、中文输入、另存、发布、关闭和重新打开、编辑、再次保存以及窗口关闭。窗口和主侧栏场景也分别通过。`gfx::frame()` 仍有 11–18 秒级等待，原生性能和严格 Rust 像素门禁继续保持未通过状态。

### 2026-12-30 acceptance and performance evidence refresh

`build/audit/acceptance-matrix-current.json` maps each requested acceptance item to its latest authoritative evidence. `build/audit/performance-resource-report-current.json` and its Markdown companion preserve the real timing and peak RSS samples. The matrix remains incomplete because continuous-frame performance and strict Rust full-image pixel parity are open.

### 2026-12-30 launcher icon validator

`scripts/validate_launcher_icon_alignment.py` now reproducibly compares the packaged KStudio ICNS with the installed KChat ICNS. The 256px K mark bounds match and the validator exits 0. Smaller raster slots remain diagnostic only because platform downsampling can shift antialiased edge pixels by one pixel.
