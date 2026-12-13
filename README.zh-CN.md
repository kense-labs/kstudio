# KStudio

[English](README.md) · **简体中文** · [构建与验证](#构建与验证) · [参与贡献](CONTRIBUTING.md) · [安全反馈](SECURITY.md)

KStudio 是 Kense 开发的原生桌面代码编辑器。打开 K 项目就能使用语法高亮和代码片段，也可以沿用 IntelliJ IDEA 快捷键，在熟悉的 VS Code 工作台里搜索代码、管理 Git 变更、调试和使用终端。

![macOS 上的简体中文 KStudio 正在编辑 main.k，左侧是项目目录，编辑区显示 K 语法高亮和代码缩略图](port/assets/editor-zh-cn.png)

*macOS 实机截图，使用简体中文界面、Material 文件图标和 Fira Code 字体。*

## 快速开始

在 Apple 芯片的 Mac 上，先安装 Xcode 命令行工具、Git、[just](https://just.systems/)、[rustup](https://rustup.rs/) 和带有 npm、npx 的 Node.js。然后在终端运行以下命令。

```sh
git clone https://github.com/kense-labs/kstudio.git
cd kstudio
just dev .
```

首次运行需要联网下载指定版本的 VS Code 源码、准备工具链并编译编辑器。后续启动会复用本地缓存。运行 `just dev` 可直接启动，也可以用 `just dev src/main.k` 打开指定的文件或传入项目目录。

## 打开第一个项目

- **编写 K 程序**　打开 `.k` 文件，输入 `main`，从补全列表插入程序入口。语法高亮、代码片段和 Markdown 中的 K 代码块高亮都能离线使用。
- **检查和运行**　安装 [K 编译器](https://github.com/kense-labs/klang)，把 `k` 加入 PATH 或设置 `klang.compilerPath`。在受信任的项目中，从命令面板搜索 K 的检查、JIT 运行和可执行文件构建命令。语言服务配置见 [K 扩展文档](port/extensions/klang/readme.md)。
- **使用其他语言**　内置 Kotlin、Zig、Elixir 和 EEx 的语法高亮与括号规则。编译器、语言服务器和调试器按项目需要安装。
- **切换显示语言**　默认跟随系统，提供英文和 13 种离线语言包。在命令面板中运行“配置显示语言”，然后重启所有窗口。也可以退出应用后用 `just dev --locale zh-cn` 临时指定简体中文。暂未翻译的文案和部分扩展消息会显示英文。

### 常用快捷键

| 操作 | macOS | Windows 和 Linux |
| --- | --- | --- |
| 快速打开 | 连按两次 Shift | 连按两次 Shift |
| 查找操作 | ⇧⌘A | Ctrl+Shift+A |
| 打开文件 | ⇧⌘O | Ctrl+Shift+N |
| 重命名符号 | Shift+F6 | Shift+F6 |

个人快捷键设置优先。要恢复基础键位，可以在扩展中禁用 `kense-labs.idea-keymap` 并重新加载窗口。也可以运行 `just dev --disable-extension kense-labs.idea-keymap`，仅本次启动禁用。重命名等操作需要对应语言服务支持。

### 设置和数据目录

新配置默认使用 [Material 文件图标](https://github.com/material-extensions/vscode-material-icon-theme)、[Fira Code 字体](https://github.com/tonsky/FiraCode) 和 Kense 紫蓝色。设置页支持按名称或配置键搜索，例如 `editor.fontSize`。终端未单独配置字体时会使用编辑器字体。

用户设置和扩展位于 `~/.kstudio`，共享数据位于 `~/.kstudio-shared`。工作区设置依次优先读取 `.kstudio`、`.rscode`、`.vsrustium`、`.vscode`。

## 构建与验证

KStudio 基于 [RSCode](https://github.com/rokartur/rscode)，用 Rust 和 GPUI 实现 VS Code 工作台，通过 Bun 运行扩展。不同扩展的兼容性有差异，Windows 支持仍在完善。当前版本不包含微软服务、遥测、AI 工作页和远程隧道。

[手动构建步骤](README.md#build)列出了工具版本和完整命令。开发进度见[工作台覆盖情况](README.md#coverage)和[翻译覆盖情况](README.md#translation)。

| 命令 | 验证内容 |
| --- | --- |
| `just studio-language-check` | 内置语言包和文件关联 |
| `just studio-update-recovery-check` | 无窗口验证 macOS 更新回滚和拒绝安装。设置 `UPDATE_CHECK_PACKAGES` 可额外验证签名安装包。 |
| `just studio-perf-check` | 无窗口串行测量快速打开、大文件输入、滚动和终端输入延迟，不含 GPU 绘制 |
| `just studio-desktop-check` | 逐一检查 13 个内置语言包的工作台页面，保存窗口缩放设置并在重启后核对界面尺寸 |
| `just studio-desktop-check --search zh-cn` | 检查只读提示，恢复写权限后重试表情符号后的整词替换，核对两个文件并重新搜索 |
| `just studio-desktop-check --terminal zh-cn` | 检查默认终端和新建终端的配置选择器，按 Escape 取消，不启动 Shell |
| `just studio-desktop-check --indent zh-cn` | 检查 C++、HTML、Lua 和 Ruby 的回车缩进、撤销、重做和保存后的空白字符 |
| `just studio-desktop-check --editing zh-cn` | IDEA 快捷键、撤销与重做后的文件内容，以及从输出面板返回分屏编辑 |
| `just studio-desktop-check --closing zh-cn` | 取消关闭标签，再模拟保留文件大小和修改时间的外部改写，核对编辑器和磁盘中的两个版本 |
| `just studio-desktop-check --save-as zh-cn` | 通过原生对话框另存副本，核对原文件与副本内容 |
| `just studio-desktop-check --walkthroughs zh-cn` | 在视频教程和主题选择之间切换，检查本地化按钮和完成状态 |
| `just studio-desktop-check --notifications zh-cn` | 工作台通知、通知中心的打开、隐藏、重新打开与清除，以及配置错误和确认框 |
| `just studio-desktop-check --recommendations zh-cn` | 使用 Open VSX 公开信息验证仓库扩展推荐和按钮 |
| `just studio-desktop-check --startup zh-cn` | 指定目录和未指定目录时的窗口恢复 |
| `just studio-desktop-check --find zh-cn` | 检查编辑器内本地化查找/替换框、匹配计数、全部替换、Escape 关闭与保存后的文件内容 |
| `just studio-desktop-check --klang zh-cn` | 检查内置 K 语言模式状态指示、回车自动缩进、撤销、重做与保存后的字节内容 |
| `just studio-desktop-check --scm zh-cn` | 在临时 Git 仓库中检查本地化源代码管理树、`vscode.git` 激活与修改文件条目 |
| `just studio-desktop-check --terminal-run zh-cn` | 检查集成终端真实 PTY 命令执行、磁盘落盘验证、终端无障碍缓冲区回显与进程清理 |
| `just studio-desktop-check --diff zh-cn` | 检查并排与行内 Diff 视图切换、变更导航及仅保存修改侧而不污染原文件 |
| `just studio-desktop-check --editor-ops zh-cn` | 检查多光标同步编辑、原子撤销/重做、代码折叠/展开跳过隐藏行与保存后的字节内容 |
| `just studio-desktop-check --debug zh-cn` | 检查本地化调试视图、断点切换、断点树无障碍暴露与清空全部断点 |
| `just studio-formal-check` | 使用 Z3 检查编辑器、启动、保存和本地化的部分性质 |
| `just studio-candidate` | 生成 macOS 本地测试包，检查文件清单、校验和与启动流程 |

桌面测试需要安装 `agent-desktop`，并授予辅助功能和屏幕录制权限。测试要求应用支持后台启动，使用独立配置和限定窗口的后台输入。后台操作失败时会停止，不会切换到物理输入。省略语言参数可覆盖全部内置语言包。形式化检查需要在 Python 环境安装 `z3-solver`。

每次桌面测试在 `native/target/studio-evidence/desktop/` 下使用独立目录。仅在整轮通过后生成 `passed.json`，记录被测程序和截图的哈希。通知测试同时核对无障碍文本和通知区域的可见笔画。

开发前可查阅[架构说明](ARCHITECTURE.md)、[打包文档](docs/packaging.md)和[贡献指南](CONTRIBUTING.md)。普通问题请在 [Issues](https://github.com/kense-labs/kstudio/issues) 提供复现步骤，安全问题请按[安全策略](SECURITY.md)反馈。

## 许可证

KStudio 原创部分采用 [MIT 许可证](LICENSE.txt)。RSCode 和内置 K 扩展保留 [Apache-2.0 许可证](LICENSE-APACHE.txt)。[版权声明](NOTICE.txt)保留了 VS Code 的 MIT 授权信息。其他第三方组件沿用各自的许可证。

KStudio 独立于微软运营。Visual Studio Code 是微软的商标。
