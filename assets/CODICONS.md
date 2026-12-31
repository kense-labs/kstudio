# 工作台图标透明度蒙版

`codicons.bin` 由 [KStudio 内置的 VS Code Codicon SVG](../src/interfaces/codicon.k) 生成。每个图标按 `kind_id` 升序排列，依次存储边长 24、32、40、48、64、80、96 的正方形蒙版。每个像素一个透明度字节，按行从左至右、从上至下排列。每个图标占 25,216 字节，共 24 个图标、168 张蒙版。颜色与控件透明度在运行时应用。未收录尺寸使用纯 K 路径栅格器。

修改 SVG、图标顺序或尺寸时，用 [Material 图标离线工具环境](material-icons/SOURCES.md) 中的 `@resvg/resvg-js@2.6.2` 在项目目录执行以下命令。应用构建与运行不依赖 Node。

```sh
node scripts/build_codicons.mjs
node scripts/build_codicons.mjs --check
```

检查命令从矢量源重新生成所有蒙版并逐字节比对。`tests/codicon_test.k` 另行验证分块边界、透明度字节、缺失尺寸回退与缓存行为。
