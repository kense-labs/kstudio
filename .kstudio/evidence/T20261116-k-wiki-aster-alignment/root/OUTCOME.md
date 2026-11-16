# Wiki 图谱与轨迹分析对齐 Aster Studio

- 完成日期：2026-11-16（Asia/Shanghai）。
- 范围：`/k-wiki` 静态生成器、图谱与轨迹工作台、字体资源、出厂副本、技能镜像及必要回归；普通文档保留 KRun 样式。
- 参考：当前 Aster `KnowledgeGraphView` / `KnowledgeGraphControls` 与 `WorkspaceAnalysisPage` / Map / Loop / Inspector / PlaybackControls / Timeline 的实际源码；[原组件与同数据页面对照](comparison.html)。

## 实际验证

- [B 源码交接](../b/handoff.json) 的 19 个文件哈希经[独立比对](source-verification.json)全部吻合。
- `python3 scripts/test_wiki_site.py`：[19/19](final-generator.log)。覆盖链接解析、包含边界、完整证据目录、脚本嵌入与跨任务产物依赖。
- [持久浏览器回归](../b/final-checks/workbench-browser.txt)：18 组通过，零页面脚本错误。
- [独立浏览器验收](independent-browser.json)：18 组通过，直接打开 `file://`，包括真实指针/键盘、重叠事件选择、不等时间间隔、OR 筛选、回放/范围、字体离线加载、五尺寸以及普通文档菜单返回。
- 同数据图谱：66 节点 / 128 连接；与 Aster 原解析器的 128 条边集合完全一致。
- [技能同步](final-sync.log) 12 技能通过；[L3](final-l3.log)通过；[全站与轨迹 payload 链接检查](site-links.json)记录最终目标与锚点结果。
- 实际任务证据缺少运行统计时保留未知；文件修改时间不会充当执行时间，验收文件名不会充当成功证据。

## 可复跑

```sh
python3 .kstudio/workflow/wiki-site.py
python3 scripts/test_wiki_site.py
PLAYWRIGHT_MODULE=/path/to/existing/@playwright/test CHROMIUM_PATH=/path/to/chromium node scripts/test_wiki_workbenches.cjs
python3 .kstudio/evidence/T20261116-k-wiki-aster-alignment/root/check-site-links.py
```

参考组件使用本目录 `reference.rsbuild.ts` / `reference.tsx` 构建；合成语料与最终截图保留在本目录，临时构建和浏览器夹具在 `/tmp`，不作为执行事件包装。参考页容器组合说明见[验收范围](requirements.md)。

## 限制与复盘

- 未验证原生 macOS 窗口 / 宿主 Safari；使用本机隔离 Linux Chromium。宿主 Chromium/WebKit 启动失败与旧 Aster 测试入口失效的证据保留，未当作页面通过。
- 未 commit/push。Wiki 与本任务验证 ≠ 整产品 Pass。
- 代价：约 $16 USD tokens（B 约 $8，参考渲染与独立验收约 $8；数量级估算，单价待确认，非账单）。
- 教训：以原组件与相同数据先建立参考；共享 CSS 用真实几何断言兜底；所有轨迹 payload 与 HTML/CSS 依赖在一次统一打包后查链。保留初始 581 个失效目标、首次控件命中失败及独立验收误用工具结束时刻的旧红，修复后另存最终结果。
