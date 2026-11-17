# Chronicle — kstudio 自举衍进

---

## 2026-11-17 · YOLO 签名 DMG + KUI SearchField

**变更：** Developer ID 双架构 DMG（`--no-notarize`）；打包优先 stable Browser；KUI 原生 SearchField 地址栏。  
**范围：** `scripts/bundle-macos.sh` · `browser/kui-chrome` · `dist/kstudio-0.2.2-macos-*.dmg` · 证据 W106–W109。  
**声明：** 签名≠公证；总体仍 unmet。

---

## 2026-11-17 · YOLO Browser × KUI chrome

**变更：** companion 默认窗挂 `kense-kui` WASM iframe（工具栏/标签/书签）；URL chip → HTML omnibox 编辑；`build-browser.sh` 软编 kui；`dist/KStudio.app` 重打含 kui-pkg。  
**范围：** `browser/kui-chrome/` · `browser/src/mainview/` · `docs/browser-kui-chrome.md` · 证据 `T20261117-yolo-w93`…`w103`。  
**声明：** KUI 壳近完成 ≠ 总体 Pass；公证仍停放。

---

## 2026-11-17 · YOLO Browser companion → App

**变更：** ActivityBar 浏览器 companion（Electrobun）P0/P1 壳落地；打进 `Contents/Resources/browser/`；控制台深链 `open_prefer_companion`；CI `--skip-browser` 防无 Hutch 红灯。公证/push 停放。  
**范围：** `browser/` · `src/ops/browser.rs` · `scripts/bundle-macos.sh` · `.github/workflows/release.yml` · 证据 `T20261117-yolo-w66`…`w89`。  
**声明：** 本地工程可试 ≠ 日常默认可装 Pass；总体仍 unmet。

---

## 2026-11-16 · `/k-yolo` 停机纪律

**变更：** Done 靶改为 `GOALS.md` **总体目标**；近期硬目标绿 / 单切片公证·推送硬阻 ≠ 战役停；硬阻先局部换路。L3 闸门锁停机短语；`/k-yolo` 命令条写入 Stop discipline。  
**范围：** `.kstudio/skills/k-yolo` · `share/kstudio-skills/k-yolo` · `docs/conductor-skills.md` §4.6 · `verify-ai-eng` · `sync-k-skills` write_command。  
**声明：** 技能修复 ≠ 产品 Pass；总体仍未达标。

---

## 2026-11-16 · DeepWiki 图解 / 图谱 / 轨迹

**变更：** `/k-wiki` 构建自动生成 Kense OS 纸面风格架构·流程·时序 SVG；Obsidian 式知识图谱；按任务证据做轨迹分析与回放。  
**范围：** `.kstudio/workflow/wiki-site.py` · `wiki_diagrams.py` · `wiki-assets/` · 出厂 `share/kstudio-workflow-tools`。  
**声明：** wiki / 图谱 / 轨迹 ≠ Pass。

---

## 2026-11-15 · 军事简报 · 美金代价 · P19

**决策：** 任务/进度/状态/简报 BLUF；代价约 `$… USD tokens`；指挥规划前必读短报写教训。  
**权威：** P11 / P19 · D0024（kstudio）/ D0032（inkstone）。

---

## 2026-11-15 · 可读工单（去线框 / 去刀禁）

**决策：** 派工/短报改普通人话字段（机器 / 做 / 不要）；废除线框与 `diff` 伪着色、「刀·禁」口癖。  
**权威：** `docs/agent-report-copy-format.md` · D0023（kstudio）/ D0031（inkstone）。  
**落地：** share `tty-fmt`/`print-paste` + 双仓 skills/`sync-k-skills`。

## 2026-11-15 · 按产品规划启用 `.kstudio`

本仓同时是产品与示范项目。启用稳定核 + 扩展带 + Conductor P10。

→ [D0001](decisions/D0001-follow-product-design-plan.md) · [D0002](decisions/D0002-conductor-never-writes-code.md)

---

## 2026-11-15 · ARIL 席位码 + 指挥输出

采用军事 C2 式 RoleID（O/B/R/M/H/D）。  
O 输出强制 stc-answer，默认 TTY Profile。  
写入 `billets.json`、出厂模板与合规 L3 清单。

→ [D0003](decisions/D0003-aril-role-ids.md) · [D0004](decisions/D0004-conductor-stc-tty-output.md)

---

## 2026-11-15 · P10c 当面交付

指挥回复必须在消息里直接贴「发给执行席」。禁止只丢链接。

→ [D0007](decisions/D0007-deliver-copy-blocks-in-reply.md)

---

## 2026-11-15 · P10d 不给指挥自己派工

跟指挥对话时不贴「发给 O」。`print-paste.sh` 默认跳过 O。

→ [D0008](decisions/D0008-no-self-assign-conductor.md)

---

## 2026-11-15 · P10e 要规划者即指挥

向谁要规划，谁升为指挥。不必另贴「发给 O」。

→ [D0009](decisions/D0009-conductor-elevation-on-planning.md) · `docs/conductor-elevation.md`

---

## 2026-11-15 · P12 机器环境提示

派工须写清 `机器：`；先选机器再开执行会话。

→ [D0010](decisions/D0010-environment-prompt-on-assign.md) · `docs/environment-prompt.md`

---

## 2026-11-15 · I 研究员 · S 参谋长 · P13

通用席 O/B/R/M/I/S/D；H→I；指挥派工避冲突。

→ [D0011](decisions/D0011-investigator-and-chief-of-staff.md)

---

## 2026-11-15 · P11 代价复盘

Token 视同士兵生命。短报强制代价三行；指挥简报强制「代价」节。

→ [D0006](decisions/D0006-token-cost-after-action.md)

---

## 2026-11-15 · AI 工程 L3 落地闸门

本仓 dogfood：`verify-ai-eng.py` Pass；`ROUND.md`；人话 `print-paste.sh`；迁移回执 `migration/2026-11-15-ai-eng-l3-landed.md`。

---

## 2026-11-15 · 产品总控覆写

`docs/product-design-plan.md` 收束：P1a / P10–P10b、席位口诀、人话便签、L3 自举与路线图「复制发给 X」对齐现行规范族。

---

## 下一步

- App 读 MANIFEST / billets 并做 RoleID 校验  
- 角色板「复制发给 X」对人话便签  
- W0–W4 实现与提示词对齐阶段 B  
 


---

## 2026-11-15 · AI 工程对齐 P10f / P14

**做法：** 产品文落地后，本仓 `.kstudio` 同步：MANIFEST principles、O 席、verify 闸门、ROUND/STATUS、I 粘贴块去 H、出厂模板 I/S。  
与 inkstone 双仓 L3 同闸。

→ [D0012](decisions/D0012-conductor-succession-and-first-principles.md)

## 2026-11-15
- TTY 工单面落地：派工/短报 `diff` 线框 + 进度条；`tty-fmt.py`；P10a/P10b/P11 收紧。

## 2026-11-15 · `/k-goal` 纠偏双仓落地

- 产品：一题一原生表单；不扩产品边界；禁聊天 JSON；禁对用户说「北辰」。
- 闸门：双仓 `sync-k-skills` + `verify-ai-eng L3` Pass。
- 迁移：`.kstudio/migration/2026-11-15-k-goal-native-form-no-boundary-expand.md`

## 2026-11-16 · /k-yolo W5–W7

- W5：0.2.2 无公证 DMG + 绑定 `workflow start` + Copy/Move 禁用原因。
- W6：wiki share 对齐；激活测试 12/48；review checks_passed。
- W7：运行时空态 CTA；快捷键字形路径。
- 停放：公证凭证、push 口令。总体未达标；%≠Pass。
