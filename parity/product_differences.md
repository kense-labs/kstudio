# 原版界面与纯编辑器的差异

当前运行目标为 macOS、Linux 和 Windows。Kense OS 记录只保留为历史证据，不计入当前门禁。原始比较基准为 [Rust v0.3.32 欢迎页](../build/audit/rust-reference-window-v0.3.32-node-dark-clean.png)，提交 `6716baf4f7178f09ed7db9d5c880a48320399af2`，2048×1536，逻辑尺寸 1024×768，2×，中文 Dark Modern。文件 SHA256 为 `1740fd452fe55d73121bfc52aa59c8e8bbf018bdb869747d32e1d1a0491a6654`。

## 必须保留的产品差异

|原始场景|KStudio 约束|复核方法|
|---|---|---|
|标题栏右侧有自定义布局、主侧栏、底部面板、辅助侧栏四个操作|主侧栏只在左侧提供切换按钮。右侧保留自定义布局和底部面板，连续排列|对照 [Rust 标题栏](https://github.com/kense-labs/kstudio/blob/6716baf4f7178f09ed7db9d5c880a48320399af2/native/crates/app/src/workbench.rs#L1529-L1535) 与 `ide_view::render_ide`。在 `tests/welcome_workbench_test.k` 中点击真实按钮|
|旧工作区可能保存右面板及非编辑器模式|只兼容读取，进入和渲染工作区都关闭旧面板，禁用智能体输入和工作线程|核对 `normalize_workspace_mode`、`close_removed_secondary_panel` 和隔离 UI 测试的断言|
|智能体、助手和交易功能|不提供入口、模式或后台服务，KTrade 独立维护|静态检查入口、测试旧状态恢复。不能将未出现在当前参考图中的功能计为像素差异|

完整比较保留所有原始像素。区域坐标是左闭右开的物理像素区间。标题栏中 `left_controls` 和 `layout_controls` 同时含有产品要求造成的差异、图标绘制和布局误差。不能把两个区域的总量都归为产品差异或减去这些像素。只要差异非零，原版严格门禁就应失败。另行获取的产品版参考必须记录独立的来源、改动、指纹和结果。

### macOS 产品门禁白名单

在 macOS 中文深色 1024×768、2× 空工作区，`make -j1 rust-visual-gate` 使用[标题栏白名单](macos_titlebar_pixels.json)。文件 SHA256 为 `d22b96cb55efe9efc8d1f5808d37d92cf6995d6bb96c9ce834884241574e257a`，采集图 SHA256 为 `48a18f93b902beba68e8213b5bf2f1eded536430eedf868bb8b41b8b82e4db7c`。每行记录起点 x、y 和连续 RGBA 字节。门禁不会更新白名单。

按已确认的紧凑布局，移除两个空槽。以原 779 像素批准图为起点，将右侧两枚图标的中心横坐标从 1846、1950 移至 1924、1984。[整帧复核](../build/audit/glyphs/translation.json) 未发现其他变化。相对原版，左侧 251 个像素、右侧 1,484 个像素，共 1,735 个像素有差异。

[产品门禁](../build/audit/rust-comparisons/99eb24a617fa-fhicmvgr/comparison.json) 的首采和复采都要求 RGBA 与 sRGB 逐点符合期望，包括按钮间空白。两次非预期差异均为 0。[严格模式](../build/audit/rust-comparisons/99eb24a617fa-ay5j6opc/comparison.json) 用 `python3 -B scripts/check_rust_pixels.py --strict` 保留 1,735 个差异，退出码 2。其他平台或参考图仍走严格模式。

### 历史记录 · 标题栏槽位与产品差异像素实测（2026-12-31 图标轮）

Rust `workbench.rs::layout_actions` 的四个右侧槽位定义如下，K 版只绘制槽 1 和槽 3，槽 2（右上角重复主侧栏开关，禁止恢复）和槽 4（副侧栏）保留槽位坐标但不绘制：

|槽位|Rust 含义|K 版处理|物理图标盒（2×）|该区域实测差异像素|
|---|---|---|---|---|
|槽 1|Customize Layout（`layout`）|保留并绘制官方 codicon `layout`，`eid_cust_lay`|左 `1830`、顶 `21`，32×32（与 Rust 完全一致）|该图标轮廓仅 18 个边缘 AA 差异像素|
|槽 2|Toggle Primary Side Bar（`layout-sidebar-left`）|**不绘制**（产品约束：主侧栏只在左侧切换）|槽位保留不占用视觉墨迹|Rust 墨迹 `x=1884..1911, y=23..50`，产生恰好 **264** 个差异像素|
|槽 3|Toggle Panel（`layout-panel` / `layout-panel-off`）|保留并绘制官方 codicon，`eid_toggle_bot`|左 `1934`、顶 `21`，32×32（与 Rust 完全一致）|该图标轮廓仅 11 个边缘 AA 差异像素|
|槽 4|Toggle Secondary Side Bar（`layout-sidebar-right`）|**不绘制**（副侧栏不恢复）|槽位保留不占用视觉墨迹|Rust 墨迹 `x=1988..2015, y=23..50`，产生恰好 **264** 个差异像素|

左侧主侧栏切换按钮 `kense-ide-sb-toggle` 按产品约束保留在左侧，对应差异框 `x=174..201, y=23..46`，恰好 **251** 个差异像素（即 `left_controls` 分区的全部差异）。

[本轮区域复核](../build/audit/edges/final.json) 确认左侧开关 251 个差异像素，右侧省略的两个按钮各 264 个。右侧保留的两个控件均为 0。上表的 18 和 11 是历史轮次的测量值。

[白名单启用前的严格比较](../build/audit/rust-comparisons/991d79999d77-b5gjdjtu/comparison.json) 计入全部 779 个差异像素，一致率 99.97523626%，Alpha 与复采差异均为 0。[前后版本对照](../build/audit/edges/transition.json) 确认这 779 个像素与上轮完全相同，其余 346 个差异全部消除。当前产品要求和原版零差异要求在这三个控件上无法同时满足。

## 待修复的差异

- 点击演练卡片时，[Rust 版本](https://github.com/kense-labs/kstudio/blob/6716baf4f7178f09ed7db9d5c880a48320399af2/native/crates/app/src/workbench/welcome_page.rs#L542-L549) 进入分类详情，并单独维护完成进度。K 版已实现分类详情、返回、进度、隐藏/显示全部和重启恢复，真实窗口输入仍需独立复验。
- 启动器 K 字符已按 KChat 的 256×256 ICNS 栅格完成尺寸对齐，证据见 [图标尺寸记录](../build/audit/shared-ide/resume-20261230-1114/launcher/icon-alignment.md)。工作台内部图标、字体度量、抗锯齿、底部状态栏、活动栏视图和主题入口仍需逐项核对。宿主字体可用性与 Kense OS 不同。宿主截图不能证明原生渲染一致。
- 当前参考只覆盖一种尺寸、主题、语言和空工作区状态。其他尺寸、焦点、悬停、编辑态、语言与主题需要独立的真实参考与交互记录。

## 历史 Kense OS 运行记录

|场景|实际证据和待验证条件|
|---|---|
|窗口和启动|[窗口、签名与计时记录](../build/audit/shared-ide/resume-20261230-1114/native.md)对应特定版本的 ARM64 程序。Kense OS 的 knix 隔离会话以软件 Vulkan 呈现。没有物理设备 GPU 验收记录。|
|交互与状态|KUI 隔离测试包含主侧栏、布局选择器、底部面板、分栏、欢迎页及新建文档。Wayland 主侧栏开合、[两次正常关闭及重启恢复](../build/audit/shared-ide/resume-20261230-1114/paint-restart/dark-startup.json)通过，右面板两次均关闭。每次关闭仍需约 12 s。未保存文档和异常恢复待验。|
|打开和保存|Kense OS 复用路径选择器，挂载工作区内的打开和首次保存已接入文档流程。[隔离目录测试](../build/audit/shared-ide/resume-20261230-1114/link-fs-test.log) 覆盖文件名冲突与过期文档。来宾中还需核对重开、写入字节、脏状态和保存失败。|
|键盘和输入法|已记录 Wayland 键盘焦点和输入法协议。启动日志中 xkbcommon 找不到 C.UTF-8 的 Compose 文件。键盘、中文合成、滚动和焦点恢复需要实际输入确认。|
|开发工具|签名启动与台账检查不执行 Git、全局查找、替换、终端、K 工具或语言服务。当前包为离线模式，必须分别验证来宾环境中的可用性、诊断和错误恢复。|
|图标和字体|[原生浅色窗口](../build/audit/shared-ide/resume-20261230-1114/paint/kense-os-kstudio-workbench-resized.png)已显示矢量星形。字重、边缘和中文纹理采样仍有差异。原生 1× 窗口与 2× 参考图不是等尺寸样本，禁止拉伸后计入全图验收。|
|长期运行|测试进程峰值 RSS 与来宾退出码不能证明无泄漏。需要重复打开、关闭、释放工作线程以及长时资源曲线。|
