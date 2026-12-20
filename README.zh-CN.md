<div align="center">
  <img src="port/assets/icon.png" alt="KStudio 图标" width="96" height="96" />
  <h1>KStudio</h1>
  <p><strong>基于 Rust 与 GPUI 打造的原生桌面 IDE，为 K 语言与现代多语言开发而生。</strong></p>
  <p>
    <a href="https://github.com/kense-labs/kstudio/releases/latest"><img src="https://img.shields.io/github/v/release/kense-labs/kstudio?label=release&color=4f46e5" alt="最新版本" /></a>
    <a href="LICENSE.txt"><img src="https://img.shields.io/badge/license-MIT-2da44e" alt="MIT 协议" /></a>
    <img src="https://img.shields.io/badge/macOS-Apple%20Silicon%20%2B%20Intel%20(已公证)-111827" alt="macOS Apple Silicon + Intel" />
    <img src="https://img.shields.io/badge/built%20with-Rust%20%2B%20GPUI-ea580c" alt="Rust + GPUI" />
  </p>
  <p>
    <a href="README.md">English</a> ·
    <strong>简体中文</strong> ·
    <a href="#下载与安装">下载安装</a> ·
    <a href="#产品截图">产品截图</a> ·
    <a href="#构建与验证">构建验证</a> ·
    <a href="#隐私与零遥测">隐私说明</a> ·
    <a href="CONTRIBUTING.md">参与贡献</a>
  </p>
</div>

---

KStudio 将 **Rust + GPUI** 的原生 GPU 渲染性能与熟悉的 VS Code 工作台结合，内置 IntelliJ IDEA 快捷键方案、Open VSX 扩展生态，以及开箱即用的 **K 语言（`.k`）** 与 **Kense 配置语言（`.kcl`）** 支持；全程零遥测，并提供经 Apple 官方公证的原生安装包与自动更新。

![macOS 上的简体中文 KStudio 正在编辑 K 语言项目，显示语法高亮、Material 文件图标、Fira Code 字体与代码缩略图](port/assets/editor-zh-cn.png)

*macOS 实机截图：简体中文界面、`k lsp` 语言服务零报错、Material 文件图标、Fira Code 字体与代码缩略图。*

## 核心特性

- **原生 GPUI 高性能体验** — 采用 Rust 与 Retained-Mode GPUI 原生渲染，内置基于 `libghostty-vt` 的 GPU 终端，冷启动迅速、内存占用显著低于 Electron。
- **开箱即用的 K（`.k`）与 KCL（`.kcl`）支持** — 内置语法高亮、代码片段、`k.kcl` 实时诊断/补全/悬停文档/格式化/大纲（受限模式下亦可直接使用），并自动发现 `k.kcl` 入口对接 `k lsp` 提供完整语义智能感知。
- **熟悉的工作台与 IDEA 快捷键** — 预装 `kense-labs.idea-keymap`，集成 Git 源代码管理、PTY 终端、并排/行内 Diff、多光标编辑、代码折叠与 DAP 调试器。
- **兼容 VS Code 扩展生态** — 内嵌 Bun 扩展宿主直接运行标准 VS Code 扩展，内置 Open VSX 扩展市场。
- **13 种离线语言包** — 默认跟随系统语言，离线内置英文及 13 种显示语言（含简体中文、繁体中文、日语、韩语、德语、法语等）。
- **原生自定义安装器与自动更新** — 提供经 Developer ID 签名与 Apple 三重公证的 macOS 离线 DMG 安装器；应用内自动检测 GitHub Releases 新版本，经 SHA-256 与同证书验签后原地原子替换升级并支持失败自动回滚。
- **隐私优先、MIT 开源** — 彻底移除遥测与微软云端服务，项目采用 MIT 协议开源。

## 下载与安装

### macOS（Apple Silicon 和 Intel）

直接前往 **[GitHub Releases](https://github.com/kense-labs/kstudio/releases/latest)** 下载已签名公证的离线安装包：

1. Apple Silicon 机型下载 `KStudio-Installer-<version>-darwin-arm64.dmg`，Intel 机型下载 `KStudio-Installer-<version>-darwin-x64.dmg`。
2. 双击挂载 DMG，运行 **KStudio Installer**（已通过 Apple Developer ID 签名与公证，无需进入系统「隐私与安全性」手动放行）。
3. 勾选许可协议并点击 **「立即使用」**，安装器会原子安装到 `/Applications/KStudio.app`（非管理员账号自动降级至 `~/Applications/KStudio.app`）并直接启动。

安装后，KStudio 会自动从 GitHub Releases 检测更新、后台下载校验并在重启时一键完成原地升级。

### 从源码开发启动

在 Apple Silicon Mac 上安装 Xcode Command Line Tools、Git、[just](https://just.systems/)、[rustup](https://rustup.rs/) 与 Node.js（含 `npm`/`npx`）后运行：

```sh
git clone https://github.com/kense-labs/kstudio.git
cd kstudio
just dev .
```

首次运行会拉取固定版本的 VS Code 参考源码、构建 Bun 扩展宿主并编译原生编辑器；后续启动直接复用本地缓存。可直接运行 `just dev`，或传入目录/文件如 `just dev src/main.k`。

## 产品截图

### 内置 `.kcl` 语法高亮与智能感知

![KStudio 编辑 k.kcl，内置 KCL 语法高亮与语言模式](port/assets/kcl-editor.png)

*macOS 实机截图：内置 `kstudio.kcl` 扩展完整支持 `k.kcl`、`kpm.kcl`、`kboot.dev.kcl` 等配置文件的语法高亮、补全、悬停文档、大纲、格式化与实时诊断。*

### 原生 GPUI 自定义安装器（浅色 / 深色自适应）

<table>
  <tr>
    <td align="center" width="50%">
      <img src="port/assets/installer-light.png" alt="KStudio 原生安装器浅色界面" />
      <br />
      <em>浅色外观 — 一键离线/在线安装</em>
    </td>
    <td align="center" width="50%">
      <img src="port/assets/installer-dark.png" alt="KStudio 原生安装器深色下载进度界面" />
      <br />
      <em>深色外观 — 实时下载与 SHA-256 校验进度</em>
    </td>
  </tr>
</table>

## 打开第一个项目

- **编写 K 语言（`.k`）** — 打开 `.k` 文件即可使用离线语法高亮、代码片段（输入 `main` 插入入口）和 Markdown 中的 K 代码块高亮。安装 [K 编译器](https://github.com/kense-labs/klang)（将 `k` 加入 `PATH` 或配置 `klang.compilerPath`）并信任工作区后，自动拉起 `k lsp` 提供类型推导、悬停、跳转定义、补全、重构和诊断，并在命令面板提供 **K: Check Program**、**K: Run with JIT** 与 **K: Build Executable**。详见 [K 扩展文档](port/extensions/klang/readme.md)。
- **编辑 KCL（`.kcl`）** — 所有 `.kcl` 配置文件在受限与信任模式下均可直接获得语法高亮、块/属性/值补全、悬停说明、大纲导航、格式化及语法/重复键检查。
- **多语言开发** — 内置 Kotlin、Zig、Elixir、EEx、Rust、TypeScript、Python、Go、C/C++、Markdown、JSON、YAML、TOML 等语言的语法高亮与括号规则。
- **切换显示语言** — 在命令面板运行 **「配置显示语言」** 并重启所有窗口，即可在英文与 13 种离线语言包间切换。

### 常用快捷键

| 操作 | macOS | Windows 和 Linux |
| --- | --- | --- |
| 快速打开（全局搜索） | 连按两次 Shift | 连按两次 Shift |
| 查找操作 | `⇧⌘A` | `Ctrl+Shift+A` |
| 打开文件 | `⇧⌘O` | `Ctrl+Shift+N` |
| 重命名符号 | `Shift+F6` | `Shift+F6` |

用户自定义快捷键始终优先。如需恢复默认 VS Code 键位，可在扩展面板禁用 `kense-labs.idea-keymap` 并重载窗口（或单次执行 `just dev --disable-extension kense-labs.idea-keymap`）。

### 设置与数据目录

新配置默认启用 [Material 文件图标](https://github.com/material-extensions/vscode-material-icon-theme)、[Fira Code 字体](https://github.com/tonsky/FiraCode) 与 Kense 紫蓝主题色。

- 用户设置与扩展：`~/.kstudio`
- 共享数据：`~/.kstudio-shared`
- 工作区配置优先级：`.kstudio` > `.rscode` > `.vsrustium` > `.vscode`

## 构建与验证

完整的手动编译步骤见 [英文构建指南](README.md#build)，工作台迁移与翻译统计见 [工作台覆盖率](README.md#coverage) 与 [翻译覆盖率](README.md#translation)。架构与发版规范见 [ARCHITECTURE.md](ARCHITECTURE.md)、[docs/packaging.md](docs/packaging.md)、[CONTRIBUTING.md](CONTRIBUTING.md) 与 [SECURITY.md](SECURITY.md)。

| 命令 | 验证内容 |
| --- | --- |
| `just studio-language-check` | 13 套离线语言包、80 种内置语言 ID（含 `klang` 与 `kcl`）及文件类型关联 |
| `just studio-update-recovery-check` | 无窗口验证 macOS 更新原子替换、失败回滚与篡改签名/哈希拒绝 |
| `just studio-installer-check` | 严格后台原生 GPUI 安装器端到端（离线、在线、SHA-256 拒绝、重试恢复） |
| `just studio-perf-check` | 无窗口串行测量快速打开、大文件输入、滚动与终端输入延迟 |
| `just studio-desktop-check` | 覆盖 13 种内置语言包的工作台页面与窗口缩放持久化校验 |
| `just studio-desktop-check --search zh-cn` | 只读提示、恢复写权限与表情符号后整词替换核对 |
| `just studio-desktop-check --terminal zh-cn` | 终端配置选择器与 Escape 取消检查 |
| `just studio-desktop-check --terminal-run zh-cn` | 集成终端真实 PTY 命令执行、磁盘落盘与无障碍缓冲区回显 |
| `just studio-desktop-check --indent zh-cn` | C++、HTML、Lua、Ruby 回车缩进、撤销/重做与字节级校验 |
| `just studio-desktop-check --editing zh-cn` | IDEA 快捷键、磁盘撤销/重做与分屏编辑 |
| `just studio-desktop-check --closing zh-cn` | 取消关闭标签与外部修改冲突保护 |
| `just studio-desktop-check --save-as zh-cn` | 原生对话框另存副本并核对两份文件 |
| `just studio-desktop-check --walkthroughs zh-cn` | 演练步骤切换、本地化按钮与完成状态 |
| `just studio-desktop-check --notifications zh-cn` | 通知中心全生命周期、配置报错与确认弹窗 |
| `just studio-desktop-check --recommendations zh-cn` | 基于 Open VSX 公开信息的仓库扩展推荐验证 |
| `just studio-desktop-check --startup zh-cn` | 指定/未指定目录的窗口恢复测试 |
| `just studio-desktop-check --find zh-cn` | 编辑器内查找/替换、匹配计数、全部替换与保存字节校验 |
| `just studio-desktop-check --klang zh-cn` | K 语言模式指示、回车自动缩进与撤销/重做验证 |
| `just studio-desktop-check --scm zh-cn` | 本地化 Git 源代码管理树与修改文件条目验证 |
| `just studio-desktop-check --diff zh-cn` | 并排/行内 Diff 切换、变更导航与单侧隔离保存 |
| `just studio-desktop-check --editor-ops zh-cn` | 多光标同步编辑、原子撤销/重做与代码折叠导航 |
| `just studio-desktop-check --debug zh-cn` | 本地化调试视图、断点切换与一键清空断点 |
| `just studio-formal-check` | 26 项 Z3 SMT 形式化证明（编辑器、启动、保存、本地化、Diff 与安装器不变量） |
| `just studio-candidate` | 本地 macOS 打包、CycloneDX 清单、校验和与冒烟测试 |

桌面端到端测试统一在严格后台模式（`KSTUDIO_BACKGROUND_DESKTOP_CHECK=1`）下通过 `agent-desktop` 运行，不抢占前台焦点与鼠标，验收截图与结果保存在 `native/target/studio-evidence/desktop/`。

## 隐私与零遥测

- **零遥测** — KStudio 不采集任何使用统计、遥测数据或崩溃日志，并在构建期移除微软遥测与云端服务。
- **网络行为透明** — 仅在用户主动通过 Open VSX 安装扩展、按 `update.mode` 检查 `github.com/kense-labs/kstudio/releases` 更新，或在已信任工作区中运行工具/扩展时产生网络请求。
- **本地优先** — 所有配置、缓存与工作区状态均保存在本机 `~/.kstudio` 与 `~/.kstudio-shared`。

## 许可证

KStudio 采用 **[MIT 许可证](LICENSE.txt)** 开源。

第三方组件及上游项目（包括 VS Code、RSCode 与内置扩展）的版权声明保留在 [NOTICE.txt](NOTICE.txt) 中。KStudio 由 Kense Labs 独立开发与维护，与微软公司无关。Visual Studio Code 是微软公司的商标。
