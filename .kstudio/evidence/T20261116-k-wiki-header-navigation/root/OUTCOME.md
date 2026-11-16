# 返回与头部对齐复盘

- 任务：T20261116-k-wiki-header-navigation；2026-11-16；本轮局部完成，Wiki ≠ 整产品 Pass。
- 根因：共享返回链接定位在右下角，analysis 又把链接移入回放条，导致入口不符合页面导航习惯。
- 结果：唯一 SVG 返回链接直接放入 Graph/Analysis 真实 header 首位，明确返回文档首页；保留 H1，删除旧角落 bar 与 JS 搬运。复用现有 flex 行，不叠第二条标题栏；空任务保留 47px header，窄屏 settings 下移并保留可滚动高度。
- 验证：21 项生成回归、23 组持久浏览器、6 组独立真实站点检查通过；后者覆盖三 route × 五宽度、按钮/图标/控件中心误差≤1px、无遮挡、Tab、Enter/点击回文档。零任务与 320×300 短窗由持久回归覆盖；sync12/L3 通过；Graph 引擎两份 SHA 未变。
- 证据：acceptance.json、independent-headers.json、source-verification.json、source-diff.txt、header-preview.html、site-links.json；B handoff.json 与 final-checks/workbench-browser.json。此前两项 Wiki 任务证据均保留。
- 限制：Linux Chromium file:// 验证；宿主 macOS 原生窗口与 Safari 未验；未 commit/push。
- 代价：约 $1 USD tokens（B 粗估，单价待确认）；主席与总计费仪表未知。只移动现有返回链接并修正样式，删除旧行为，未增依赖、导航状态或第二条栏。
- 教训：导航必须纳入真实 header 验收；检查位置、居中、命中和空态，不能只确认 DOM 中存在一个链接。
