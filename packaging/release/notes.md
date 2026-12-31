## KStudio 0.3.34 for macOS

Fixes the K updater failing on long GitHub redirects when downloading checksums. Network diagnostics now omit query strings and skip paths that exceed the capture limit. The Universal app and disk image are signed with Developer ID and notarized by Apple.

**Updating from 0.3.33** — Save your work and quit KStudio. Download [KStudio-0.3.34-universal.dmg](https://github.com/kense-labs/kstudio/releases/download/v0.3.34/KStudio-0.3.34-universal.dmg), open it, and drag KStudio into Applications, replacing the old app. This one-time manual upgrade avoids the download issue in the previous updater. Your profile is stored separately.

The 0.3.32 macOS updater can use Check for Updates. This switches from Rust to K. Existing Rust profiles are kept separately and are not imported automatically. Extension and feature support differ. Windows and Linux remain on 0.3.32.

## macOS 更新说明

修复纯 K 更新器下载校验文件时因 GitHub 重定向地址过长而报错的问题。网络诊断不再记录查询参数，路径超长时跳过记录。安装包同时支持 Apple Silicon 和 Intel，已完成 Developer ID 签名和 Apple 公证。

**从 0.3.33 升级**请先保存文件并退出应用。下载上方 DMG，打开后将 KStudio 拖到“应用程序”并替换旧版。旧版更新器自身存在下载问题，需要手动安装这一次。用户配置独立保留。

macOS 0.3.32 可以使用“检查更新”。从 Rust 版切换到纯 K 版时，旧配置独立保留，不自动导入，功能和扩展兼容性有所差异。Windows 和 Linux 保留 0.3.32。
