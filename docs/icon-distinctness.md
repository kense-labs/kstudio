# 图标区分度优化（2026-11-11 18:21 起）

用户反馈「存在大量图标相似的问题」。本报告把「相似」拆成三类可验证的问题，逐类修复并加防回退门禁。对应 `docs/full-function-ux-audit.md` §5.7 的第 10 条与状态相关问题。

## 1. 诊断（先量化，再改）

**静态审计**（`/tmp/kstudio-e2e/icon-audit.json`）：

| 指标 | 值 |
|---|---|
| `assets.rs` 注册图标 | 350（含 5 套风格变体 `fl-/hg-/mc-/pf-/so-`） |
| 基础图标（去掉风格变体） | 91 |
| 实际使用 | 81，仅 10 个基础图标未用 |
| 全 `src/ui` 图标调用 | 222 次 / 65 个名字 |

**真碰撞**（同一图标承担不同语义）：

| 图标 | 用途 | 判断 |
|---|---|---|
| `info` | 镜像详情「概览」tab、信息通知、`RuntimeDialog::None`、设置「关于」tab | **4 个不同语义**，最严重 |
| `scroll-text` | 「事件 / 实时事件」表头 与「操作日志」表头 | 两种不同信息流 |
| `cpu` | CPU 指标卡 与「进程」表头 | 指标 vs 列表 |
| `hard-drive` | 卷资源页 与「磁盘」指标 | 语义相关，保留一致性 |
| `settings` | 系统页 与 设置对话框 | 语义相关，保留一致性 |

**视觉证据**（188 张全功能截图中的三处）：

1. `65-entity-services`：`failed` / `running` / `dead` **全部是同一个 7px 实心圆**，只换红/绿/白颜色。违反 WCAG 1.4.1（不能只靠颜色传达状态），且 `dead` 白点与文字同色难辨。
2. `10-overview` 左侧运行时 13 页：图标全是 16px 单色细线，`box`/`hard-drive`/`layers` 都是矩形轮廓，`activity`/`terminal`/`scroll-text` 都是细线符号；且**选中项图标与其它项同为 `theme.text_muted`**，只靠背景区分。
3. `C10-menu-session-actions`：8 个菜单项图标都是小圆形/箭头类，同色、无分组。

## 2. 修复清单

| # | 改动 | 文件 |
|---|---|---|
| 1 | 新增 `kit::status_glyph()`：`failed/error/unhealthy` → 红色 `circle-x` 叉圈；`dead/exited/stopped/offline` → 灰色**空心环**；健康 → 绿色实心圆。三种形状 + 保留右侧文字状态 | `src/ui/kit.rs` |
| 2 | 服务页 2 处状态列（服务表 / Compose 容器表）弃用裸 `kit::dot(dot, …)`，改用 `status_glyph` | `src/ui/services.rs` |
| 3 | 侧栏运行时图标：`ICON_SM` 16 → 18px；选中项图标 `theme.text`（亮），非选中 `theme.text_muted`（灰） | `src/ui/runtime.rs` |
| 4 | 镜像详情「概览」tab：`info` → `eye`，四个 tab 图标互不相同 | `src/ui/runtime.rs` |
| 5 | 设置「关于」tab：`info` → `book-open`；`info` 只剩「信息通知」一个语义 | `src/ui/settings.rs` |
| 6 | 表头：「操作日志」`scroll-text` → `book-open`（事件流继续用 `scroll-text`）；「进程」`cpu` → `activity`（CPU 指标继续用 `cpu`） | `src/ui/table.rs` |
| 7 | 新增防回退门禁 `check-icon-distinctness.py` | `scripts/` |

新用的 4 个图标（`circle-x`、`eye`、`book-open`、`activity`）都在 `assets.rs` 白名单内，`check-runtime-icons.py` 校验通过。

## 3. 门禁规则（`scripts/check-icon-distinctness.py`）

1. `kit.rs` 必须存在 `status_glyph`，且保留叉圈 / 空心环 / 实心圆三种形状分支。
2. `services.rs` 主状态列**不得**再出现裸 `kit::dot(dot,`；至少 2 处 `status_glyph`；必须保留 `svc-state-*` 文字标签。
3. 四个图标映射函数内，不同语义 key 的图标必须互不相同：
   - `RuntimePage::icon` 13/13
   - `image_detail_tab_icon` 4/4
   - `table_icon` 11/11（修复前 11 个里 `scroll-text` 重复）
   - `SettingsTab::icon` 9/9
4. 侧栏选中项图标必须随 `selected` 提亮。
5. 5 条具体图标指派不得回退（眼睛 / 书 / 活动折线 / 事件文本 / 关于）。

运行：`python3 scripts/check-icon-distinctness.py`（退出码 0/1，含负例自检语义）。

## 4. 验证

| 检查 | 结果 |
|---|---|
| `cargo build --locked -p kstudio --bin kstudio` | 零 warning（仅上游依赖的 future-incompat 提示） |
| `check-icon-distinctness.py` | OK：13/13、4/4、9/9、11/11 唯一；2 个形状化状态、0 裸圆点 |
| `check-runtime-icons.py` | OK（350 注册名） |
| `check-runtime-parity.py` / `check-actions.py` / `check-empty-cta.py` / `check-copy-feedback.py` | 全 OK |
| `git diff --check`、`py_compile` | OK |
| 重采截图（agent-desktop，无焦点） | `65-entity-services`、`10-overview`、`20-detail`、`90-settings-general`、`17-events`、`16-activity` 6/6 PASS；服务页因 demo 异步加载首拍为加载态，用 `--settle 10` 重采 1/1 PASS；前台顶替 0 / 聚焦 0 |
| 视觉复核 | 服务页 `failed` 红叉圈 / `running` 绿实心圆 / `dead` 灰空心环 + 右侧文字；侧栏「概览」图标明显更亮更大；镜像 4 个 tab 图标（眼/层/滑杆/代码）互不相同 |
| `cargo test --workspace --locked` | **405 passed / 3 failed**（既有：`fleet::ssh::a_machine_that_isnt_there_says_so_in_ssh_words`、`ops::engine_tests::controls_a_local_runner`、`fleet::workspaces::local_end_to_end`）。第一次跑出 404/4，第 4 个 `update::tests::ttl_skips_the_network_and_force_sends_etag` 单跑通过、全量重跑回到 405/3，判为并行时序偶发；本次未改任何测试 |

## 5. 仍然存在（如实，不假装解决）

- **侧栏 13 个细线图标本身仍相似**：已通过「选中态提亮 + 18px」增强可辨识，但 `box`/`hard-drive`/`layers` 仍是矩形轮廓家族。这是产品图标风格（统一细线）的取舍，彻底区分需要换一套图标语言或给每组加彩色背景胶囊——会破坏全局一致性，未擅自改。
- **菜单项图标仍相近**：`C10` 的 8 项都是小圆形/箭头、同色、无分组。建议按「Git 操作 / 审查 / 冲突 / 提示词」分组 + 终止动作危险色，属菜单信息架构改造，未在本轮改动。
- **`hard-drive`（卷 vs 磁盘）、`settings`（系统页 vs 设置弹窗）、`clock`（快照页 vs 快照弹窗）** 保留复用：它们表达同一概念在不同层级，复用是**一致性**而非歧义，强行拆开反而更难认。

## 6. 改动文件

`src/ui/kit.rs`、`src/ui/services.rs`、`src/ui/runtime.rs`、`src/ui/table.rs`、`src/ui/settings.rs`、`scripts/check-icon-distinctness.py`（新增）、`docs/icon-distinctness.md`（新增）。

工作区里还有前几轮的 WIP（`scripts/e2e/collect.py`、`src/ui/root.rs`、`docs/full-function-ux-audit.md`、`scripts/e2e/ux_audit.py`、`scripts/e2e/ux_pixels.swift`、`docs/build-optimization.md`、`scripts/fast-build.py`），本次未触碰也**未提交 / 未 push**。
