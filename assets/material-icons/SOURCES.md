# KStudio 文件图标

原始资源来自 Rust 版 KStudio 提交 `6716baf4f7178f09ed7db9d5c880a48320399af2` 的 `port/extensions/`。

* `material-icon-theme/` 5.41.0 提供 1,261 张 SVG 和 `dist/material-icons.json`。Material Extensions 的 MIT 许可见 `NOTICE.txt`。
* `klang/fileicons/` 来自 K Language 0.4.0，提供两张 K 语言 SVG。Apache 2.0 许可见 `LICENSE-klang.txt`。

离线编译把 SVG 等比居中绘制为 64 × 64 像素的 RGBA PNG，按图标 ID 的 UTF-8 字节顺序拼接为 `icons.bin`。`icons.tsv` 依次列出 ID、从零开始的十进制字节偏移、十进制字节长度。原版全部 1,263 个定义均保留，包括 60 个未被当前规则直接引用的图标。

`rules.tsv` 的三列为规则段、小写键、图标 ID，按前两列的 UTF-8 字节顺序排列。默认值使用 `*`，浅色及高对比度的覆盖规则使用 `light.` 和 `highContrast.` 前缀。原版的高对比度规则为空。两份表均无表头，使用单个 TAB 分列并以 LF 换行。

## 离线重建

运行和打包 KStudio 直接使用这里的资源。更新资源时，在项目根目录准备原版工作树和独立的渲染工具目录。下面的 npm 命令仅用于准备工具，已有相同版本时可跳过。

```sh
tools_dir="$(mktemp -d)"
npm install --prefix "$tools_dir" --ignore-scripts --no-audit --no-fund @resvg/resvg-js@2.6.2
export NODE_PATH="$tools_dir/node_modules"
extensions="/path/to/kstudio-rust/port/extensions"
node scripts/build_material_icons.mjs "$extensions"
node scripts/build_material_icons.mjs "$extensions" --check
```

`--check` 重新渲染并逐字节校验 PNG、索引、映射和许可文件，不写入资源目录。脚本禁用系统字体，生成阶段无需网络。
