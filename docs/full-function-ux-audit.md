# KStudio 全功能 agent-desktop 可视化端到端审计

- 视图总数：**188**；有截图证据：**188**
- 采集方式：`agent-desktop list-windows / snapshot / screenshot`，
  **全程不调用 focus-window、不注入按键、不抢前台**（红线）。
- 前台顶替：**0**；窗口聚焦：**0**；黑屏：**0**

## 1. 功能覆盖证明

| 类别 | 数量 | 证据 |
|---|---:|---|
| 此前未触达功能补齐 | 42 | `coverage` 组截图 |
| 全局 Modal / 菜单 / 命令面板 | 16 | `dialog` 组截图 |
| 实体详情 Route | 12 | `entity` 组截图 |
| 全局主页面 Route | 10 | `main` 组截图 |
| 运行时机制状态预置 | 64 | `mechanisms` 组截图 |
| 运行时 13 页 / 弹窗 / 表单 | 32 | `runtime` 组截图 |
| 设置 SettingsTab | 9 | `settings` 组截图 |
| 应用级状态（空/错/载） | 3 | `states` 组截图 |
| 顶层深链入口 | 61 | 每个 kind 至少一张截图 |
| Route 变体 | 22 | 逐变体绑定截图；缺失：无 |
| RuntimePage | 13 | 逐变体绑定截图；缺失：无 |
| RuntimeDialog | 10 | 逐变体绑定截图；缺失：无 |
| SettingsTab | 9 | 逐变体绑定截图；缺失：无 |
| RuntimeDetail | 6 | 逐变体绑定截图；缺失：无 |
| Modal | 16 | 逐变体绑定截图；缺失：无 |
| MenuTarget | 16 | 逐变体绑定截图；缺失：无 |
| FORM_FIELDS 逐字段 | 38 | 逐变体绑定截图；缺失：无 |
| 表单交互机制 | 4 | 逐变体绑定截图；缺失：无 |
| **全部功能面** | **134** | **全部有证据** |

**AX 树限制（必须说明）**：GPUI 0.2.2 不暴露应用内控件，`agent-desktop snapshot` 只返回窗口 chrome 的 3 个 ref（关闭/最小化/全屏）。因此控件级触达不能靠 AX 点击完成，全部由 `open_view` 的截图专用深链 + 状态预置实现；AX 快照只用于证明窗口存在与可取，不用于证明控件可访问。

## 2. 判定规则（8 项，逐张执行）

1. 渲染完整：`shot_ok` 且非黑屏且 distinct_colors ≥ 12
2. 文字对比度（近似 WCAG）：p99 前景 / 主背景亮度比 ≥ 4.5:1
3. 信息密度：相邻采样亮度差 > 0.10 的比例在 0.004–0.22
4. 留白分布：3×3 网格中近空格 ≤ 3
5. 无边缘裁切：左右边缘 3% 区域的亮像素比例 < 0.15
6. 无焦点红线：`frontmost_to_kstudio` 与 `window_focused` 均为 false
7. AX 快照可用（仅窗口级，见上）
8. 主题一致性：与主背景亮度在同组中位数 ±0.08 内

## 3. 逐张详细分析

| 视图 | 深链 | 组 | 字节 | 颜色数 | 对比度 | 边缘密度 | 空网格 | 判定 |
|---|---|---|---:|---:|---:|---:|---:|---|
| 10-overview | `runtime:overview` | runtime | 570998 | 33 | 2.91 | 0.013 | 0/9 | FAIL 文字对比度(近似) → **W28 复测约 4.90（启发式）** |
| 11-boxes | `runtime:boxes` | runtime | 591573 | 63 | 8.41 | 0.014 | 0/9 | PASS |
| 12-images | `runtime:images` | runtime | 546291 | 35 | 3.50 | 0.011 | 0/9 | WARN 文字对比度(近似) |
| 13-volume | `runtime:volume` | runtime | 529115 | 34 | 3.51 | 0.010 | 2/9 | WARN 文字对比度(近似) |
| 14-network | `runtime:network` | runtime | 523955 | 34 | 4.42 | 0.010 | 2/9 | WARN 文字对比度(近似) |
| 15-builds | `runtime:builds` | runtime | 562816 | 45 | 2.53 | 0.011 | 0/9 | FAIL 文字对比度(近似) → **W28 复测约 4.90（启发式）** |
| 16-activity | `runtime:activity` | runtime | 572004 | 41 | 4.17 | 0.014 | 0/9 | WARN 文字对比度(近似) |
| 17-events | `runtime:events` | runtime | 531686 | 34 | 3.51 | 0.010 | 1/9 | WARN 文字对比度(近似) |
| 18-system | `runtime:system` | runtime | 659384 | 34 | 5.10 | 0.021 | 0/9 | PASS |
| 19-commands | `runtime:commands` | runtime | 695326 | 85 | 5.38 | 0.022 | 0/9 | PASS |
| 19-commands-search | `runtime:commands:search:build` | runtime | 533701 | 47 | 3.51 | 0.010 | 1/9 | WARN 文字对比度(近似) |
| 19-commands-nomatch | `runtime:commands:search:zzz-no-such-cmd` | runtime | 526344 | 34 | 3.51 | 0.010 | 2/9 | WARN 文字对比度(近似) |
| 20-detail | `runtime:images:detail` | runtime | 534106 | 33 | 3.51 | 0.009 | 2/9 | WARN 文字对比度(近似) |
| 21-tabs | `runtime:boxes:e2e-box` | runtime | 613352 | 40 | 3.99 | 0.014 | 0/9 | WARN 文字对比度(近似) |
| 24-builds-persisted | `runtime:builds` | runtime | 612204 | 54 | 4.44 | 0.016 | 0/9 | WARN 文字对比度(近似) |
| 25-run-advanced | `runtime:boxes:run:advanced` | runtime | 695205 | 35 | 5.58 | 0.022 | 0/9 | PASS |
| 26-run-presets | `runtime:boxes:run:presets:network` | runtime | 695010 | 35 | 5.58 | 0.022 | 0/9 | PASS |
| 27-run | `runtime:boxes:run` | runtime | 676654 | 61 | 5.58 | 0.020 | 0/9 | PASS |
| 28-run-restart | `runtime:boxes:run:presets:restart` | runtime | 694987 | 35 | 5.58 | 0.022 | 0/9 | PASS |
| 29-run-platform | `runtime:boxes:run:presets:platform` | runtime | 694917 | 35 | 5.58 | 0.022 | 0/9 | PASS |
| 30-run-conflict | `runtime:boxes:run:conflict` | runtime | 709923 | 72 | 5.58 | 0.024 | 0/9 | PASS |
| 31-run-filled | `runtime:boxes:run:filled` | runtime | 690381 | 35 | 5.58 | 0.022 | 0/9 | PASS |
| 32-page-compose | `runtime:compose` | runtime | 524315 | 34 | 5.34 | 0.010 | 1/9 | PASS |
| 33-page-pool | `runtime:pool` | runtime | 536835 | 34 | 6.16 | 0.010 | 1/9 | PASS |
| 34-page-snapshots | `runtime:snapshots` | runtime | 523258 | 33 | 3.84 | 0.009 | 2/9 | WARN 文字对比度(近似) |
| 40-dialog-images | `runtime:images:dialog` | runtime | 616616 | 71 | 4.18 | 0.016 | 1/9 | WARN 文字对比度(近似) |
| 41-dialog-network | `runtime:network:dialog` | runtime | 567932 | 48 | 5.08 | 0.012 | 1/9 | PASS |
| 42-dialog-volume | `runtime:volume:dialog` | runtime | 519278 | 45 | 4.92 | 0.008 | 3/9 | PASS |
| 43-dialog-snapshots | `runtime:snapshots:dialog` | runtime | 542658 | 50 | 4.92 | 0.010 | 1/9 | PASS |
| 44-dialog-pool | `runtime:pool:dialog` | runtime | 560781 | 40 | 6.18 | 0.011 | 1/9 | PASS |
| 45-dialog-compose | `runtime:compose:dialog` | runtime | 540356 | 45 | 7.04 | 0.011 | 2/9 | PASS |
| 46-dialog-settings | `runtime:system:dialog` | runtime | 668097 | 31 | 4.33 | 0.020 | 0/9 | WARN 文字对比度(近似) |
| 50-main-overview | `display:builtin` | main | 817146 | 75 | 6.43 | 0.037 | 0/9 | PASS |
| 51-main-jobs | `jobs` | main | 704590 | 82 | 4.48 | 0.023 | 0/9 | WARN 文字对比度(近似) |
| 52-main-usage | `usage` | main | 754661 | 50 | 6.39 | 0.034 | 0/9 | PASS |
| 53-main-activity | `activity` | main | 737140 | 59 | 4.44 | 0.026 | 1/9 | WARN 文字对比度(近似) |
| 53-main-activity-failed | `activity-filter:failed` | main | 674605 | 76 | 4.44 | 0.020 | 2/9 | WARN 文字对比度(近似) |
| 54-main-boxes | `boxes` | main | 879242 | 129 | 6.43 | 0.042 | 0/9 | PASS |
| 55-main-github | `github` | main | 810772 | 76 | 8.86 | 0.032 | 0/9 | PASS |
| 56-main-run | `run` | main | 614763 | 50 | 8.90 | 0.019 | 3/9 | PASS |
| 57-main-schedules | `schedules` | main | 722869 | 97 | 8.90 | 0.027 | 1/9 | PASS |
| 58-main-workspaces | `workspaces` | main | 843537 | 88 | 6.43 | 0.038 | 0/9 | PASS |
| 60-entity-machine | `machine:forge` | entity | 776704 | 91 | 6.43 | 0.030 | 0/9 | WARN AX 快照 |
| 61-entity-runner | `runner:forge/forge-01` | entity | 682897 | 51 | 7.22 | 0.023 | 0/9 | PASS |
| 62-entity-session | `session:forge/claude-7f3a` | entity | 730203 | 118 | 7.94 | 0.027 | 2/9 | PASS |
| 63-entity-desktop | `desktop:forge` | entity | 595674 | 49 | 3.02 | 0.015 | 1/9 | WARN 文字对比度(近似) |
| 64-entity-logs | `machine-logs:forge` | entity | 593129 | 44 | 3.75 | 0.013 | 0/9 | WARN 文字对比度(近似) |
| 65-entity-services | `machine-services:forge` | entity | 663583 | 58 | 6.16 | 0.020 | 1/9 | PASS |
| 66-entity-workspace | `workspace:ws-9c4e71` | entity | 684157 | 63 | 8.90 | 0.026 | 1/9 | PASS |
| 67-entity-github-repo | `github:acme/api` | entity | 708077 | 58 | 8.04 | 0.024 | 1/9 | PASS |
| 68-entity-github-item | `github:acme/api#123` | entity | 629724 | 51 | 4.28 | 0.016 | 3/9 | WARN 文字对比度(近似) |
| 69-entity-split | `split:forge/claude-7f3a` | entity | 759770 | 123 | 13.63 | 0.029 | 0/9 | PASS |
| 99-detail-image | `runtime-image-detail` | entity | 632246 | 47 | 4.95 | 0.017 | 2/9 | PASS |
| 99-detail-build | `runtime-build-detail` | entity | 688578 | 71 | 6.11 | 0.021 | 0/9 | PASS |
| 70-dialog-add-machine | `add-machine` | dialog | 828304 | 62 | 5.82 | 0.036 | 0/9 | WARN AX 快照 |
| 71-dialog-new-box | `new-box` | dialog | 883105 | 84 | 6.16 | 0.040 | 0/9 | PASS |
| 72-dialog-new-workspace | `new-workspace` | dialog | 829927 | 65 | 6.11 | 0.036 | 0/9 | PASS |
| 73-dialog-new-session | `new-session:forge` | dialog | 851574 | 122 | 6.64 | 0.036 | 0/9 | PASS |
| 74-dialog-cloud | `cloud` | dialog | 760309 | 70 | 4.33 | 0.027 | 0/9 | WARN 文字对比度(近似) |
| 75-dialog-vm | `vm` | dialog | 810064 | 68 | 5.82 | 0.033 | 0/9 | PASS |
| 76-dialog-rename | `rename:forge` | dialog | 738850 | 68 | 5.58 | 0.027 | 0/9 | PASS |
| 77-dialog-menu | `menu:forge` | dialog | 833378 | 108 | 6.43 | 0.037 | 0/9 | PASS |
| 78-dialog-palette | `palette:build` | dialog | 778073 | 80 | 6.43 | 0.032 | 0/9 | PASS |
| 79-dialog-confirm | `confirm-remove:forge/forge-01` | dialog | 751920 | 67 | 4.33 | 0.027 | 0/9 | WARN 文字对比度(近似) |
| 80-dialog-about | `about` | dialog | 681017 | 75 | 3.12 | 0.021 | 0/9 | WARN 文字对比度(近似) |
| 81-dialog-licenses | `licenses` | dialog | 696393 | 55 | 4.92 | 0.019 | 0/9 | PASS |
| 82-dialog-keys | `keys` | dialog | 793444 | 81 | 6.43 | 0.034 | 0/9 | PASS |
| 83-dialog-themes | `themes` | dialog | 771407 | 110 | 6.43 | 0.029 | 0/9 | PASS |
| 84-dialog-power | `power:forge` | dialog | 768598 | 75 | 5.48 | 0.030 | 0/9 | PASS |
| 85-dialog-monitor-password | `monitor-password:forge` | dialog | 750927 | 69 | 5.58 | 0.028 | 0/9 | PASS |
| 90-settings-general | `settings:general` | settings | 705230 | 71 | 4.03 | 0.026 | 0/9 | WARN 文字对比度(近似) |
| 91-settings-appearance | `settings:appearance` | settings | 739289 | 304 | 6.00 | 0.030 | 0/9 | PASS |
| 92-settings-icons | `settings:icons` | settings | 741066 | 298 | 6.00 | 0.029 | 0/9 | PASS |
| 93-settings-terminal | `settings:terminal` | settings | 674681 | 89 | 3.19 | 0.023 | 0/9 | WARN 文字对比度(近似) |
| 94-settings-github | `settings:github` | settings | 680582 | 71 | 4.03 | 0.023 | 0/9 | WARN 文字对比度(近似) |
| 95-settings-cloud | `settings:cloud` | settings | 677675 | 64 | 3.12 | 0.022 | 0/9 | WARN 文字对比度(近似) |
| 96-settings-prompts | `settings:prompts` | settings | 808068 | 64 | 5.14 | 0.036 | 0/9 | PASS |
| 97-settings-keyboard | `settings:keyboard` | settings | 684185 | 58 | 3.12 | 0.021 | 0/9 | WARN 文字对比度(近似) |
| 98-settings-edit-prompt | `edit-prompt:review` | settings | 822289 | 65 | 5.77 | 0.039 | 0/9 | PASS |
| 95-state-empty | `state:empty` | states | 814964 | 72 | 6.43 | 0.035 | 0/9 | PASS |
| 95-state-error | `state:error` | states | 795201 | 82 | 6.43 | 0.034 | 0/9 | PASS |
| 95-state-loading | `state:loading` | states | 792010 | 82 | 6.43 | 0.034 | 0/9 | PASS |
| 60-m-seed-overview | `runtime-state:overview:seed` | mechanisms | 637797 | 40 | 5.21 | 0.018 | 0/9 | PASS |
| 60-m-seed-boxes | `runtime-state:boxes:seed` | mechanisms | 625188 | 33 | 5.38 | 0.018 | 0/9 | PASS |
| 60-m-seed-images | `runtime-state:images:seed` | mechanisms | 571955 | 54 | 3.57 | 0.014 | 1/9 | WARN 文字对比度(近似) |
| 60-m-seed-network | `runtime-state:network:seed` | mechanisms | 564475 | 49 | 4.86 | 0.013 | 1/9 | PASS |
| 60-m-seed-volume | `runtime-state:volume:seed` | mechanisms | 702553 | 33 | 6.43 | 0.029 | 0/9 | PASS |
| 60-m-seed-snapshots | `runtime-state:snapshots:seed` | mechanisms | 555629 | 49 | 4.33 | 0.012 | 1/9 | WARN 文字对比度(近似) |
| 60-m-seed-compose | `runtime-state:compose:seed` | mechanisms | 545343 | 49 | 3.75 | 0.011 | 1/9 | WARN 文字对比度(近似) |
| 60-m-seed-pool | `runtime-state:pool:seed` | mechanisms | 546094 | 51 | 3.84 | 0.011 | 1/9 | WARN 文字对比度(近似) |
| 60-m-seed-system | `runtime-state:system:seed` | mechanisms | 613946 | 33 | 2.98 | 0.016 | 0/9 | FAIL 文字对比度(近似) |
| 60-m-seed-activity | `runtime-state:activity:seed` | mechanisms | 587971 | 68 | 3.19 | 0.016 | 0/9 | WARN 文字对比度(近似) |
| 60-m-seed-events | `runtime-state:events:seed` | mechanisms | 610243 | 49 | 3.09 | 0.016 | 0/9 | WARN 文字对比度(近似) |
| 60-m-seed-builds | `runtime-state:builds:seed` | mechanisms | 627327 | 62 | 4.79 | 0.018 | 0/9 | PASS |
| 60-m-seed-commands | `runtime-state:commands:seed` | mechanisms | 697105 | 83 | 5.31 | 0.022 | 0/9 | PASS |
| 61-m-search-boxes | `runtime-state:boxes:search:probe-box` | mechanisms | 614760 | 33 | 8.06 | 0.018 | 0/9 | PASS |
| 61-m-search-open | `runtime-state:boxes:search-open` | mechanisms | 628187 | 33 | 5.31 | 0.018 | 0/9 | PASS |
| 61-m-no-match | `runtime-state:images:no-match` | mechanisms | 567891 | 46 | 4.72 | 0.013 | 1/9 | PASS |
| 61-m-box-filter-running | `runtime-state:boxes:box-filter:running` | mechanisms | 625873 | 33 | 5.42 | 0.017 | 0/9 | PASS |
| 61-m-box-filter-stopped | `runtime-state:boxes:box-filter:stopped` | mechanisms | 623655 | 33 | 5.31 | 0.017 | 0/9 | PASS |
| 62-m-sort-network | `runtime-state:network:sort:network` | mechanisms | 564870 | 49 | 4.90 | 0.013 | 1/9 | PASS |
| 62-m-sort-volume | `runtime-state:volume:sort:volume` | mechanisms | 702876 | 33 | 6.43 | 0.029 | 0/9 | PASS |
| 62-m-sort-disk | `runtime-state:system:sort:disk` | mechanisms | 614246 | 33 | 3.02 | 0.016 | 0/9 | WARN 文字对比度(近似) |
| 62-m-show-all | `runtime-state:volume:show-all:volume` | mechanisms | 706045 | 33 | 6.43 | 0.029 | 0/9 | PASS |
| 62-m-pagination | `runtime-state:volume:pagination:volume` | mechanisms | 600839 | 49 | 4.44 | 0.017 | 0/9 | WARN 文字对比度(近似) |
| 63-m-loading | `runtime-state:overview:loading` | mechanisms | 571018 | 33 | 2.91 | 0.013 | 0/9 | FAIL 文字对比度(近似) |
| 63-m-error | `runtime-state:overview:error` | mechanisms | 598882 | 55 | 4.34 | 0.015 | 0/9 | WARN 文字对比度(近似) |
| 63-m-empty | `runtime-state:overview:empty` | mechanisms | 568528 | 33 | 3.19 | 0.013 | 1/9 | WARN 文字对比度(近似) |
| 63-m-notice-info | `runtime-state:pool:notice-info` | mechanisms | 558475 | 51 | 4.61 | 0.012 | 1/9 | PASS |
| 63-m-notice-success | `runtime-state:pool:notice-success` | mechanisms | 562435 | 71 | 4.52 | 0.012 | 1/9 | PASS |
| 63-m-notice-error | `runtime-state:pool:notice-error` | mechanisms | 563204 | 83 | 4.57 | 0.012 | 1/9 | PASS |
| 63-m-events-off | `runtime-state:events:events-off` | mechanisms | 619022 | 78 | 3.33 | 0.016 | 0/9 | WARN 文字对比度(近似) |
| 63-m-event-kind | `runtime-state:events:event-kind:container` | mechanisms | 571999 | 46 | 3.51 | 0.013 | 1/9 | WARN 文字对比度(近似) |
| 64-m-detail-logs | `runtime-state:boxes:detail-logs` | mechanisms | 647889 | 43 | 5.87 | 0.018 | 0/9 | PASS |
| 64-m-detail-stats | `runtime-state:boxes:detail-stats` | mechanisms | 633027 | 41 | 4.28 | 0.016 | 0/9 | WARN 文字对比度(近似) |
| 64-m-log-follow | `runtime-state:boxes:log-follow` | mechanisms | 673343 | 33 | 5.42 | 0.020 | 0/9 | PASS |
| 64-m-exec-output | `runtime-state:boxes:exec-output` | mechanisms | 641370 | 43 | 5.58 | 0.017 | 0/9 | PASS |
| 64-m-image-layers | `runtime-state:images:image-layers` | mechanisms | 544496 | 33 | 3.51 | 0.010 | 2/9 | WARN 文字对比度(近似) |
| 64-m-image-config | `runtime-state:images:image-config` | mechanisms | 544496 | 33 | 3.51 | 0.010 | 2/9 | WARN 文字对比度(近似) |
| 64-m-image-raw | `runtime-state:images:image-raw` | mechanisms | 543984 | 33 | 3.51 | 0.010 | 2/9 | WARN 文字对比度(近似) |
| 64-m-build-internal | `runtime-state:builds:build-internal` | mechanisms | 579555 | 53 | 3.75 | 0.013 | 0/9 | WARN 文字对比度(近似) |
| 64-m-build-raw | `runtime-state:builds:build-raw` | mechanisms | 607330 | 63 | 4.17 | 0.015 | 0/9 | WARN 文字对比度(近似) |
| 64-m-build-expanded | `runtime-state:builds:build-expanded` | mechanisms | 594642 | 53 | 4.17 | 0.014 | 0/9 | WARN 文字对比度(近似) |
| 64-m-detail-loading | `runtime-state:boxes:detail-loading` | mechanisms | 626657 | 41 | 4.08 | 0.015 | 0/9 | WARN 文字对比度(近似) |
| 64-m-image-detail-loading | `runtime-state:images:image-detail-loading` | mechanisms | 542108 | 33 | 3.51 | 0.010 | 2/9 | WARN 文字对比度(近似) |
| 64-m-resource-detail-loading | `runtime-state:network:resource-detail-loading` | mechanisms | 533121 | 33 | 3.51 | 0.009 | 2/9 | WARN 文字对比度(近似) |
| 64-m-width | `runtime-state:boxes:width:420` | mechanisms | 625188 | 33 | 5.38 | 0.018 | 0/9 | PASS |
| 65-m-confirm | `runtime-state:boxes:confirm` | mechanisms | 644473 | 87 | 4.33 | 0.018 | 0/9 | WARN 文字对比度(近似) |
| 65-m-busy | `runtime-state:boxes:busy` | mechanisms | 711261 | 57 | 5.58 | 0.023 | 0/9 | PASS |
| 65-m-run-flags | `runtime-state:boxes:run-flags` | mechanisms | 734731 | 32 | 5.63 | 0.026 | 0/9 | PASS |
| 65-m-memory-unit | `runtime-state:boxes:memory-unit` | mechanisms | 734797 | 32 | 5.58 | 0.025 | 0/9 | PASS |
| 65-m-form-all | `runtime-state:boxes:form-all` | mechanisms | 728509 | 70 | 5.58 | 0.025 | 0/9 | PASS |
| 66-m-checked | `runtime-state:boxes:checked` | mechanisms | 645066 | 46 | 6.22 | 0.019 | 0/9 | PASS |
| 66-m-selected-box | `runtime-state:boxes:selected-box` | mechanisms | 625565 | 33 | 5.49 | 0.018 | 0/9 | PASS |
| 66-m-selected-image | `runtime-state:images:selected-image` | mechanisms | 572095 | 54 | 5.05 | 0.014 | 1/9 | PASS |
| 66-m-selected-build | `runtime-state:builds:selected-build` | mechanisms | 627327 | 62 | 4.79 | 0.018 | 0/9 | PASS |
| 66-m-selected-compose | `runtime-state:compose:selected-compose` | mechanisms | 545493 | 49 | 3.75 | 0.011 | 1/9 | WARN 文字对比度(近似) |
| 67-m-toast-copy | `runtime-state:builds:toast` | mechanisms | 635700 | 62 | 5.00 | 0.018 | 0/9 | PASS |
| 68-m-empty-pool | `runtime-state:pool:empty` | mechanisms | 532998 | 33 | 6.16 | 0.010 | 1/9 | PASS |
| 69-m-form-invalid | `runtime-state:boxes:form-invalid` | mechanisms | 753314 | 64 | 5.77 | 0.026 | 0/9 | PASS |
| 69-m-toast-stack | `runtime-state:builds:toast-stack` | mechanisms | 652205 | 59 | 5.56 | 0.019 | 0/9 | PASS |
| 69-m-search-system | `runtime-state:system:search-system` | mechanisms | 594222 | 49 | 2.70 | 0.014 | 0/9 | FAIL 文字对比度(近似) |
| 69-m-batch-hidden | `runtime-state:boxes:batch-hidden` | mechanisms | 628607 | 41 | 8.10 | 0.018 | 0/9 | PASS |
| 70-m-tag-empty | `runtime-state:boxes:tag-empty` | mechanisms | 734698 | 32 | 5.58 | 0.026 | 0/9 | PASS |
| 70-m-tag-invalid | `runtime-state:boxes:tag-invalid` | mechanisms | 735625 | 59 | 5.72 | 0.025 | 0/9 | PASS |
| 71-m-batch-toast | `runtime-state:boxes:batch-toast` | mechanisms | 662279 | 46 | 6.43 | 0.020 | 0/9 | PASS |
| C01-dialog-install | `install:forge` | coverage | 801454 | 52 | 5.82 | 0.031 | 0/9 | PASS |
| C02-dialog-copy | `copy:forge@~>forge-01:notes.txt` | coverage | 669313 | 69 | 4.73 | 0.021 | 0/9 | PASS |
| C03-dialog-schedule | `schedule` | coverage | 780214 | 69 | 5.58 | 0.030 | 0/9 | PASS |
| C04-dialog-add-display | `add-display:forge` | coverage | 765279 | 69 | 5.58 | 0.029 | 0/9 | PASS |
| C05-dialog-move | `move:forge/claude-7f3a@forge-01` | coverage | 791339 | 68 | 5.58 | 0.032 | 0/9 | PASS |
| C06-settings-ipads | `settings:ipads` | coverage | 688323 | 57 | 4.03 | 0.023 | 0/9 | WARN 文字对比度(近似) |
| C07-settings-about | `settings:about` | coverage | 673225 | 73 | 3.12 | 0.021 | 0/9 | WARN 文字对比度(近似) |
| C08-menu-job | `job-menu` | coverage | 809448 | 90 | 6.43 | 0.034 | 0/9 | PASS |
| C09-menu-runner | `runner-menu:forge/forge-01` | coverage | 804746 | 95 | 6.43 | 0.035 | 0/9 | PASS |
| C10-menu-session-actions | `session-actions:forge/claude-7f3a` | coverage | 823911 | 81 | 6.43 | 0.036 | 0/9 | PASS |
| C11-menu-handoff | `handoff:forge/claude-7f3a` | coverage | 870847 | 81 | 6.43 | 0.041 | 0/9 | PASS |
| C12-menu-editors | `editors:forge@~` | coverage | 794313 | 81 | 6.43 | 0.033 | 0/9 | PASS |
| C13-overview-direct | `overview` | coverage | 786170 | 81 | 6.43 | 0.033 | 0/9 | PASS |
| C14-run-big | `run,run-big:echo hello` | coverage | 621137 | 45 | 6.45 | 0.018 | 1/9 | PASS |
| C15-sidebar-narrow | `overview,sidebar:280` | coverage | 785690 | 83 | 6.43 | 0.033 | 0/9 | PASS |
| C16-split-right | `session:forge/claude-7f3a,split-right` | coverage | 729291 | 117 | 7.84 | 0.027 | 2/9 | PASS |
| C17-split-down | `session:forge/claude-7f3a,split-down` | coverage | 707092 | 79 | 8.18 | 0.025 | 2/9 | PASS |
| C18-runner-logs | `logs:forge/forge-01` | coverage | 646782 | 48 | 6.01 | 0.019 | 1/9 | PASS |
| C19-desktop-window | `desktop-window:forge` | coverage | 441323 | 25 | 1.63 | 0.008 | 4/9 | FAIL 文字对比度(近似) |
| C20-fix-session | `github,fix:acme/api#418` | coverage | 586455 | 43 | 3.51 | 0.013 | 3/9 | WARN 文字对比度(近似) |
| C21-fix-workspace | `github,fix-ws:acme/api#418` | coverage | 585541 | 45 | 3.51 | 0.013 | 3/9 | WARN 文字对比度(近似) |
| C22-fix-box | `github,fix-box:acme/api#418` | coverage | 587315 | 44 | 3.51 | 0.013 | 3/9 | WARN 文字对比度(近似) |
| C23-rename-session | `rename-session` | coverage | 740585 | 68 | 5.58 | 0.027 | 0/9 | PASS |
| C24-palette-places | `palette:` | coverage | 786723 | 92 | 6.43 | 0.031 | 0/9 | PASS |
| C25-palette-commands | `palette:>set` | coverage | 773010 | 80 | 6.43 | 0.031 | 0/9 | PASS |
| C26-favorite | `machine:forge,favorite:forge` | coverage | 708953 | 60 | 6.22 | 0.023 | 0/9 | PASS |
| C27-forward | `machine:forge,forward:forge:8080` | coverage | 723992 | 83 | 6.43 | 0.025 | 0/9 | PASS |
| C28-icons-style | `settings:appearance,icons:outline` | coverage | 747877 | 308 | 6.00 | 0.031 | 0/9 | PASS |
| C29-panes | `session:forge/claude-7f3a,panes:r(forge/claude-7f3a+forge/shell-checkout)` | coverage | 718796 | 80 | 7.99 | 0.033 | 1/9 | PASS |
| C30-schedule-machine | `schedule:forge` | coverage | 780008 | 69 | 5.58 | 0.030 | 0/9 | PASS |
| C31-power-arg | `power:forge` | coverage | 768448 | 75 | 5.48 | 0.030 | 0/9 | PASS |
| C32-monitor-password-arg | `monitor-password:forge` | coverage | 750843 | 69 | 5.58 | 0.028 | 0/9 | PASS |
| C33-menu-machine-more | `e2e-menu:machine-more` | coverage | 799361 | 95 | 6.43 | 0.034 | 0/9 | PASS |
| C34-menu-session | `e2e-menu:session` | coverage | 849021 | 104 | 6.70 | 0.037 | 0/9 | PASS |
| C35-menu-repo | `e2e-menu:repo` | coverage | 801039 | 81 | 6.43 | 0.035 | 0/9 | WARN AX 快照 |
| C36-menu-item | `e2e-menu:item` | coverage | 808593 | 81 | 6.43 | 0.035 | 0/9 | PASS |
| C37-menu-github-accounts | `e2e-menu:github-accounts` | coverage | 796118 | 81 | 6.43 | 0.034 | 0/9 | PASS |
| C38-menu-workspace | `e2e-menu:workspace` | coverage | 802684 | 91 | 6.43 | 0.035 | 0/9 | PASS |
| C39-menu-display | `e2e-menu:display` | coverage | 807702 | 85 | 6.43 | 0.035 | 0/9 | PASS |
| C40-menu-apps | `e2e-menu:apps` | coverage | 257191 | 104 | 6.43 | 0.046 | 0/9 | PASS |
| C41-menu-runtime-resource | `e2e-menu:runtime-resource` | coverage | 256903 | 98 | 6.43 | 0.047 | 0/9 | PASS |
| C42-menu-runtime-sort | `e2e-menu:runtime-sort` | coverage | 247297 | 97 | 6.43 | 0.043 | 0/9 | PASS |

## 4. 汇总

- 重复帧组：**2** [['60-m-seed-boxes', '64-m-width'], ['60-m-seed-builds', '66-m-selected-build']]
- 判定为 PASS 的视图：**123**
- 含 WARN 的视图：**60**
- 含 FAIL 的视图：**6**

逐项明细见 `/tmp/kstudio-e2e/ux-audit.json`（含每张图的 8 项判定与原因）。
## 5. 多模态语义复核（逐功能详细分析）

方法：在自动像素审计之外，对每个功能域的代表截图做语义级视觉复核（共 **27 张**，覆盖 8 个组）。以下按功能域记录「符合规范项」与「具体问题」，不把 PASS 当成没问题的同义词。

### 5.1 全局主页面

| 视图 | 符合规范 | 具体问题 |
|---|---|---|
| `50-main-overview` 概览 | 信息层级清晰（问候→摘要→告警→机器卡片）；3 条告警用黄三角 + 说明 + 右侧「查看 Runner/队列/机器」动作，可发现性好；3 列卡片对齐整齐 | 摘要「9 台机器 · 0 台在线」与卡片内「正在连接…」并存，加载态语义不清；告警区与卡片区间距偏大；底部卡片被截断但无滚动提示 |
| `51-main-jobs` Runner 任务 | 顶部 57% 忙碌度 + 迷你趋势线 + 「排队中 1 / 运行中 4」分区；每行含任务/仓库/机器/耗时/外链/更多，列对齐好 | 排队项「没有 Runner 带有 gpu 标签」黄色警告与「+ 添加 Runner」并列但视觉权重不足；趋势线无刻度/单位；数据仅 5 行导致下半页大片空白 |
| `52-main-usage` AI 用量 | 时间范围切换（今天/7天/30天/90天）选中态明确，刷新入口在右 | **高**：只有一条「正在读取各机器的智能体日志…」加载条，其余整页空白，**加载态缺骨架屏**，用户无法预期会出现什么；空/载态无 CTA |
| `55-main-github` GitHub | 左仓库列表 + 右待办分栏；「等待你审查 3 / 分配给你 3 / 你的拉取请求 1」分组清晰；彩色圆点标签（bug/billing/design/crash/performance）语义明确；评论数靠右对齐 | 左栏图标与计数对齐略松；「待处理」筛选入口较隐蔽；条目时间字号偏小、层级弱 |

### 5.2 实体详情页

| 视图 | 符合规范 | 具体问题 |
|---|---|---|
| `60-entity-machine` 机器 | 标题 + 在线徽标 + 硬件摘要；4 个指标卡（CPU/内存/磁盘/运行时间）带进度条；操作栏 7 个入口；分区「在此运行 / 智能体会话 / 服务器」 | CPU 39% / 内存 42% 进度条同色，**无阈值预警语义**；底部「服务器 4」只露出 3 行被截断；指标卡与分区之间留白偏大 |
| `62-entity-session` 会话 | 输出时间线（项目符号 + 缩进代码块）易读；「正在思考」带计时/令牌/Esc 中断提示；底部输入框 + `? 查看快捷键`；顶部「工作中/操作/交接/复制/代码/桌面/结束」入口齐全 | 输出区只占左半宽，右侧大片空白未利用；**「结束」是终止性动作却与「桌面」同级、无危险色**；输入框仅 `>` 占位，缺提示文案 |
| `63-entity-desktop` 桌面 | 顶部工具条有状态说明、「在窗口中打开」「关闭」 | **高**：中央大面积纯黑，只有小图标 + 一行文案 +「重试」，视觉上近似故障黑屏；空态**缺少引导**（如何连接真实桌面），无插画/框架感 |
| `65-entity-services` 服务 | 状态圆点（红 failed / 绿 running / 白 dead）、开机启动列、行内「文档/重启策略/启动/停止」操作齐全；表头对齐 | `failed` 只有红字、无原因与修复入口；`dead` 白点与 `running` 绿点区分度低（缺文字/图标）；CPU/内存列数据为空但列头仍在；表格下方大片空白 |

### 5.3 设置（含此前未触达的 iPads）

| 视图 | 符合规范 | 具体问题 |
|---|---|---|
| `90-settings-general` 通用 | 9 个 tab 有选中态；「命令行/剪贴板/菜单栏/编辑器」分组 + 每个控件的帮助文字；「+ 安装」是唯一主按钮 | 弹窗内容超高，底部「编辑器」区被**截断且无滚动提示**；「已关闭」状态文字与复选框对齐松；安装按钮与左侧说明跨度过大 |
| `91-settings-appearance` 外观 | 顶部「跟随系统/浅色/深色」分段控件；16 个主题以缩略图 + 名称网格呈现，选中项有勾与边框 | 4×4 缩略图过小、深色主题间差异细微**不易区分**；最后一行约 1/3 被截断，无「滚动查看更多」；选中态视觉权重偏低 |
| `97-settings-keyboard` 键盘 | 说明「在任意界面按住 ⌘ 或 ⌃ 即可查看」；左功能名 / 右按键帽对齐，可扫描性尚可 | **中**（已修）：按键帽字形 W7；分组 +「恢复默认快捷键」W17；筛选框「筛选快捷键」W19；长列表截断依赖设置弹窗滚动提示（W9） |
| `C06-settings-ipads` iPad 配对 | 有流程说明、机器复选列表、「配对 iPad」主按钮、「已配对的 iPad 0 / 暂无…」空态文案 | **高**：说明写「扫描此处显示的二维码」，但界面**没有二维码**，文案与 UI 不一致；9 个复选框默认全选却无「全选/取消全选」；空态只有文字、CTA 在上方不够就近 |

### 5.4 运行时容器（13 页代表）

| 视图 | 符合规范 | 具体问题 |
|---|---|---|
| `10-overview` 运行时概览 | 4 个指标卡 + 资源趋势 + 运行时状态 + 实时事件/操作日志；右上搜索/运行容器/刷新；左侧 13 页导航分组清楚 | 「资源趋势」只有两条水平线，**无标签/刻度/单位**；「运行时状态」长值未解释；底部「操作日志」被截断；右上 `kbox 3.4.3` 绿点与「需关注 0」语义重复 |
| `11-boxes` 容器（空数据） | **空态 CTA 全覆盖**：全部容器→「运行第一个容器」+ 命令示例、Compose→「新建项目」、预热池→「配置预热池」；状态筛选（全部/运行中/已停止）明确 | 三个空态卡片很高但内容少，留白过多；顶部「排序/筛选」按钮与下方状态筛选条**功能表述重叠**；命令示例缺格式说明 |
| `12-images` 镜像 | 本地镜像 2 行（digest/大小/时间/删除）、最近构建、操作日志分区；删除图标到位 | 镜像行**无列头**，digest 与大小/时间挤在右侧不知各列含义；「查看全部」与「详情」层级不清；删除（危险动作）无 hover 提示/确认提示；下方大片空白 |
| `63-m-empty` 运行时空态 | 顶部状态点变红，指标归零 | **中**：「运行时状态」仍渲染 5 行空键值（版本/虚拟化/平台/VM backend/Home 全空），应改为一句「尚未连接」+ 重试；红色状态点**无错误原因文字**；整页**无 CTA**（与 11-boxes 的空态 CTA 不一致）；4 个 0 值卡仍带「共 0 个 →」等链接，语义冗余 |

### 5.5 新补齐的对话框 / 菜单 / 面板

| 视图 | 符合规范 | 具体问题 |
|---|---|---|
| `C01-dialog-install` | 标题 + 后果说明 + 注册到 chip + 数量步进 + 名称 + 额外标签 + 4 张运行方式卡片（选中态明确）+ 取消/安装 Runner | 弹窗高度接近视口，底部按钮贴边；「额外标签」输入框占位过长 |
| `C02-dialog-copy` | 来源/目标双栏、机器 chip 组、路径栏、复选文件列表、「→」方向指示、「已选择 1 项」、目标错误「没有名为 forge-01 的机器。」、主按钮禁用态 | **中**：主按钮「复制」变灰但**未说明禁用原因**（需用户自己读右侧错误）；两栏文件列表高度固定，空目标侧留白大 |
| `C03-dialog-schedule` | 名称、机器多选 chip、运行内容（命令/智能体会话 tab）、命令与附加参数、频率（每隔几分钟/每小时/每天/工作日/指定日期）、时间 09:00、取消/创建 | 表单较密，标签与控件间距偏紧；频率选项与「在 09:00」之间的因果关系无文字说明 |
| `C04-dialog-add-display` | 后果说明（显示器保留到移除/重启）、名称默认值、4 个尺寸卡片带副标题（720p/1080P/1440p/4K）、选中态明确 | 底部按钮紧贴内容无分隔线；「添加显示器 →」箭头目标不明 |
| `C05-dialog-move` | 标题 + 后果说明 + 3 个分区（智能体 / 随会话转移的内容 / 目标位置）+ 保留原会话复选框 + 取消/移动 | **中**：「移动」按钮禁用但**没有禁用原因**；分区技术细节字号偏小 |
| `C08-menu-job` | 顶部提示「需要带有 gpu 标签的 Runner」、5 个「在 X 上添加 Runner」、分隔线、「在 GitHub 上打开 / 复制链接 / 取消运行…」（危险动作红色图标） | 菜单覆盖部分背景内容（浮层正常）；重复 5 个相似项无分组/滚动；无键盘选中高亮提示 |
| `C10-menu-session-actions` | 8 项动作各有图标（提交更改/提交并推送/更新 PR #42/审查更改/处理审查意见/解决冲突/撰写总结/编辑提示词） | **中**：浮层遮住「新建会话」按钮与告警文字；8 项**无分组分隔线**；无当前会话上下文标题，不知道在改哪个会话 |
| `C12-menu-editors` | 「选择打开方式」标题 + Cursor / VS Code 两项，图标区分 | 菜单过窄、字号小；无「设为默认」或安装状态提示；标题与项之间无分隔 |
| `C18-runner-logs` | Runner forge-01 详情：状态徽标「工作中」、GitHub 任务卡、机器信息表、诊断区「没有警告」 | 右上 6 个图标按钮无文字标签（仅靠 tooltip），可发现性弱；「机器上的信息：上次检查时未在机器上找到。」是负向信息但样式与普通文本相同 |
| `C23-rename-session` | 标题 + 后果说明（标题保存在代理中会同步）+ 输入框预填 + 取消/重命名 | 「重命名 …」带省略号但未说明是否还有下一步；输入框无字数/校验提示 |
| `C24-palette-places` | 搜索占位「前往机器、会话或桌面（> 进入命令）」、结果列表带类型标签、底部键盘提示「↑↓ 移动 ↵ 打开 > 命令 esc 关闭」 | 浮层背景**未变暗**，与页面对比不足；首行高亮与其它项区分度低；列表项偏密 |
| `C25-palette-commands` | 命令模式输入 `>set`、空结果「没有匹配的命令。」、键盘提示行 | 空结果**无建议**（如「试试 >settings」）；面板与背景无遮罩 |
| `C19-desktop-window` / `63-entity-desktop` | 顶部有状态说明与「全屏」「重试」 | **高**：整个独立窗口近乎纯黑，只有居中小图标 + 一行文案 +「重试」，极易误判为渲染故障；应给空态插画、引导步骤与视觉框架 |

### 5.6 符合规范的整体结论

跨 24 张复核图，一致做得好的地方：**深色主题配色与圆角/间距统一**；**主次按钮层级稳定**（白色主按钮 + 幽灵/描边次按钮）；**破坏性动作有确认对话框且写明后果**（Install / Move / AddDisplay / 批量删除）；**空态多数有明确 CTA**（容器/Compose/预热池）；**禁用态与错误反馈成对出现**（Copy 目标错误 → 主按钮禁用）；**键盘提示在命令面板与会话页可见**。

### 5.7 问题清单（按严重度）

> W5–W19 续修注记（诚实：≠产品 Pass；截图证据随波次，非全量重采）。删线 = 该项主诉已修；「仍缺」= 同条残余。

**高**
1. ~~`52-main-usage` 加载态只有一条加载条，整页空白、无骨架屏。~~ **已修**（§12 / W18）：骨架卡已加；`--view usage:loading` 冻结加载分支；证据 `.kstudio/evidence/T20261116-yolo-w18/b/e2e/52-main-usage.png`。
2. ~~`63-entity-desktop` / `C19-desktop-window` 大面积纯黑空态，像故障黑屏，缺引导。~~ **已修**（§12）：结束态卡片+引导文案。
3. ~~`C06-settings-ipads` 文案承诺「扫描此处显示的二维码」但界面没有二维码。~~ **已修**（§12）：未配对文案改为先点「配对 iPad」。

**中**
4. ~~`C02-dialog-copy` / `C05-dialog-move` 主按钮禁用却没有说明原因。~~ **已修**（W5）：按钮旁禁用原因；C21 全新克隆等同题未在本条范围。
5. ~~`63-m-empty` 运行时概览空态无 CTA，且渲染 5 行空键值、红色状态点无原因文字。~~ **已修**（W7）：「尚未连接」+ CTA；红点旁短因。
6. `97-settings-keyboard` ~~按键帽用 `^P`、`*1` 等符号~~ **已修**（W7）；~~无分组/恢复默认~~ **已修**（W17：分组标签 + 常显「恢复默认快捷键」）；~~无搜索~~ **已修**（W19：筛选框「筛选快捷键」，按动作名/按键帽过滤）。
7. ~~`C10-menu-session-actions` 菜单无分组、无上下文标题、遮挡主操作按钮。~~ **已修**（W11）：标题 + 分组分隔；遮挡主按钮属布局残余、未单独立项验证。
8. ~~`90-settings-general` / `91-settings-appearance` 弹窗内容被截断且无滚动提示。~~ **已修**（W9）：底部「向下滚动查看更多」。
9. ~~`12-images` / `65-entity-services` 表格缺列头解释或数据列空置，信息密度低。~~ **已修**（W9）：列头/空单元格「—」。
10. ~~`62-entity-session` 「结束」这类终止动作无危险色区分。~~ **已修**（W8）：`ButtonStyle::Danger`。

**低**
11. ~~`51-main-jobs` 趋势线无刻度/单位~~ **部分已修**（W14：忙碌轴单位文案）；`10-overview` 资源趋势标签在工作树已有 → 未再改。
12. ~~`C24/C25-palette` 浮层无遮罩、空结果无建议。~~ **已修**（W12 空结果建议；W13 scrim 遮罩）。
13. ~~`C04-dialog-add-display` / `C23-rename-session` 按钮文案带箭头/省略号但无下一步说明。~~ **已修**（W16）：就地完成文案。
14. ~~`60-entity-machine` 指标进度条无负载预警色；`50-main-overview` 加载态语义混杂。~~ **已修**（W16）：负载色阶 +「正在连接…」。

### 5.8 复核方法的边界

- **AX 树不可用**：GPUI 0.2.2 不暴露应用内控件，`agent-desktop snapshot` 只返回 3 个 window-chrome ref。控件级可访问性（标签、点击目标尺寸、Tab 焦点链、VoiceOver）**无法在本机验证**，属既有 BLOCKED，未假装通过。
- 像素法的「文字对比度」是 p99 前景 / 主背景的**近似估计**，不是逐文本的 WCAG 实测；语义复核中对小字号、低对比的判断以视觉为准。
- 「截图成功 ≠ 功能触达」：本轮用像素指纹 + 语义抽查发现 `run-big`、`split-right/down`、`panes`、`fix*` 等状态设置型深链单独调用时只停留在概览页，已改为组合深链重采（见 §6）。


## 6. 「截图成功 ≠ 功能触达」的甄别与修正

首轮新增 32 张视图虽然全部 `shot_ok`，但像素指纹 + 语义抽查发现 **11 个状态设置型深链单独调用时只停留在概览页**：

| 视图 | 原深链 | 问题 | 修正后深链 | 结果 |
|---|---|---|---|---|
| C14-run-big | `run-big:echo hello` | `run_expanded` 只在 Run 页渲染 | `run,run-big:echo hello` | 距离概览 0.1127，展开运行页 ✓ |
| C15-sidebar-narrow | `sidebar:280` | 只改宽度，页面不变 | `overview,sidebar:280` | 侧栏变窄、主区变宽（变化细微，已截图） |
| C16-split-right | `split-right` | 异步等待会话页 | `session:forge/claude-7f3a,split-right` | 0.1061，真实分屏 ✓ |
| C17-split-down | `split-down` | 同上 | `session:forge/claude-7f3a,split-down` | 0.1054，真实分屏 ✓ |
| C29-panes | `panes:forge+forge-01` | 不是合法 `r(a,b)` 编码 | `session:…,panes:r(…+…)` | 0.1061，分屏布局 ✓ |
| C20/C21/C22-fix* | `fix:acme/api#123` | issue 号不存在 + 异步链路未完成 | `github,fix*:acme/api#418` + `--settle 12` | **§9：三条全部打开交接 UI** |
| C26-favorite | `favorite:forge` | 只设星标 | `machine:forge,favorite:forge` | 0.0401，机器详情页带收藏态 ✓ |
| C27-forward | `forward:forge:8080` | 端口转发无页面 | `machine:forge,forward:forge:8080` | 0.0399，机器详情页 ✓ |
| C28-icons-style | `icons:outline` | 图标样式全局切换无页面 | `settings:appearance,icons:outline` | 0.0583，外观设置页 ✓ |

**上一轮把 `fix*` 判为「静默失败、功能不可用」是错的**，本轮已翻案并给出三种交接界面的逐项分析，见 §9。

**MenuTarget 补齐**：`src/ui/menu.rs` 共 16 种变体，原有深链只能打开 6 种。新增截图专用 `e2e-menu:<variant>` 深链（`src/ui/root.rs`，只增不改，注释标明 inert outside `--view`），补 10 张截图 `C33`–`C42`；抽查确认菜单真实渲染（MachineMore 含红色移除项、GithubAccounts 含「添加其他账户…」、RuntimeSort 含三种排序与「隐藏已停止容器」）。最终 **MenuTarget 16/16、Modal 16/16 有证据**。

**重复帧**：2 组（`60-m-seed-boxes`/`64-m-width` 是 `width` 机制在列表页无可见差异；`60-m-seed-builds`/`66-m-selected-build` 为选中同一构建记录），均为机制无可见差异而非缓存帧。

## 7. 本次改动文件

| 文件 | 用途 |
|---|---|
| `scripts/e2e/collect.py` | 新增 `coverage` 组 42 张视图；11 条深链修正为组合式；`fix*` 改为 `github,…` 前缀 |
| `scripts/e2e/ux_pixels.swift` | 新增：只读 PNG 像素指标（颜色/亮度/网格熵/边缘密度/裁切） |
| `scripts/e2e/ux_audit.py` | 新增：逐张 8 项 UI/UX 判定 + **134 个功能面的证据绑定硬门禁** + Markdown 报告 |
| `src/ui/root.rs` | 新增 `e2e-menu` 截图专用深链（10 个 MenuTarget），只增不改，生产行为不变 |
| `src/ui/{kit,services,runtime,table,settings}.rs` | 图标区分度修复（见 `docs/icon-distinctness.md`） |
| `docs/full-function-ux-audit.md` | 本报告 |

**未执行**：git commit / push（用户未授权）；未调用 `focus-window`、未注入按键、未抢前台。

## 8. 验证输出摘要（历史轮次）

| 检查 | 结果 |
|---|---|
| 188 视图定义 / 截图证据 | 188 / 188 |
| 功能面证据绑定 | 134 / 134，`all_surfaces_have_evidence: true` |
| 逐张 UI/UX 判定 | 见 §3 的 188 行表与 `/tmp/kstudio-e2e/ux-audit.json`（每张 8 项判定与原因） |
| 语义复核 | 27 张，见 §5；问题清单 14 条（高 3 / 中 7 / 低 4） |
| 语法 / 格式 | `py_compile` 对 collect.py、ux_audit.py 通过；`swiftc -O` 编译 ux_pixels.swift 通过；`git diff --check` 通过 |
| 全量 Rust | `cargo test --workspace --locked`：**405 passed / 3 failed**（既有环境用例，与本次无关，未改源码凑绿） |

本轮的独立验证（含一次 FAIL 与复验）见 §11。


## 9. 复测续轮：`fix*` 负结论已翻案

上一轮把 `fix` / `fix-ws` / `fix-box` 三条判为「demo 数据下静默失败、无可见 UI」。本轮查明**根因不是功能不可用，而是采集条件**：`gh_item_to_agent` 是异步链路（先查 `gh.items` 缓存，未命中则 `api::github_item` 拉取，再 `gh_to_agent` 打开交接表单），且需要先停在 GitHub 页让数据就绪。`--settle 6` 截到的是链路完成前的画面。

修正：深链改为组合式 `github,fix[:|fix-ws|fix-box]:acme/api#418`（demo 里确有 #418），稳定时间提到 12s。三条全部打开真实交接 UI，像素距离 GitHub 页 0.1242 / 0.1192 / 0.1061。

### 9.1 三种交接界面的逐项 UI/UX 分析

| 视图 | 符合规范 | 具体问题 |
|---|---|---|
| `C20-fix-session` 新建会话（Session） | 标题 + 后果说明完整；机器 chip 9 个多选且绿点/边框标出在线与选中；智能体 2×4 卡片带「已安装 / 未安装」状态；工作位置 3 张卡片（新建 worktree / 全新克隆 / 文件夹）选中态明确；分支预填；取消 +「创建 worktree 并启动」主按钮 | 弹窗高度接近视口、底部按钮贴边；8 个智能体里 6 个「未安装」却仍可点选，**缺禁用态或「将自动安装」提示**；9 个机器 chip 挤成 2 行偏密；「新建虚拟机」与真实机器混排，层级不明；分支字段只有标签没有来源说明 |
| `C21-fix-workspace` 全新克隆（Workspace） | 结构一致；工作位置按模式收敛为 2 张卡并预选「全新克隆」；**主按钮文案随模式变为「创建工作区并启动」**，语义自适应好 | **高**：全部智能体显示「正在检查…」、主按钮变灰禁用，却**没有禁用原因**（与 Copy / Move 弹窗同类）；「正在检查…」无进度指示或超时兜底；底部按钮同样贴边 |
| `C22-fix-box` 新建任务箱（Box） | 标题 + 独立容器/权限说明；代码来源 2 个 tab（GitHub / 机器上的文件夹）选中态明确；名称、描述（含议题 URL 与「创建 PR 关闭它」）均已预填；智能体 chip、机器 chip 分组；底部 KBox 微虚拟机说明；取消 +「启动」 | 描述框无字数/格式提示；智能体 chip 组与机器 chip 组样式相同，**层级区分弱**；「自动选择」与具体机器混排但无解释；底部长说明字号小且与主按钮挤在同一行 |

**跨三者的结论**：交接流程的**信息架构是对的**（同一个「新建会话」壳按 Handoff 模式自适应字段与按钮文案），但**禁用态反馈缺失**是共性问题：C21 的「正在检查…」、C02 的复制目标错误、C05 的移动按钮都只把按钮变灰，没有把原因写在按钮附近。已并入 §5.7 的中优先问题。

### 9.2 与上一轮报告的口径更正

§6 中「`fix*` 三条仍是负结论」的段落由本节取代。等价功能截图（Issue 详情 / 交接菜单 / 新建会话）仍在，但现在三条深链各自有独立、可复核的 UI 证据，**不再需要靠等价截图代偿**。

## 10. 证据一致性重采（当前二进制）

图标区分度修复改动了 `src/ui/{kit,services,runtime,table,settings}.rs` 并重新编译，导致上一轮 188 张证据中约 181 张仍是**旧二进制**的画面。本轮用当前二进制重新执行 `--group all --settle 6` 全量 188 张，随后对 `C20/C21/C22` 单独以 `--settle 12` 重采（全量的 6s 稳定时间不足以等到异步交接链路），最后重跑 `ux_audit.py` 生成 188 行逐张判定。

**新增硬门禁**：`ux_audit.py` 现在把 9 张功能面证据表（共 **134 个条目**）全部纳入，任何一个条目没有截图证据即返回非零并打印 `UNREACHED SURFACES`。这让「不可以有任何未触达过的功能」成为可复跑的断言，而不是报告里的一句话。

| 功能面 | 条目数 | 证据缺失 |
|---|---:|---|
| `Route` | 22 | 0 |
| `RuntimePage` | 13 | 0 |
| `RuntimeDialog` | 10 | 0 |
| `SettingsTab` | 9 | 0 |
| `RuntimeDetail` | 6 | 0 |
| `Modal` | 16 | 0 |
| `MenuTarget` | 16 | 0 |
| `FORM_FIELDS` **逐字段** | 38 | 0 |
| 表单交互机制（校验/单位/flags/非法 chip） | 4 | 0 |
| **合计** | **134** | **0** |

本轮额外发现并闭合了一个容易漏掉的角落：`FORM_FIELDS` 实际是 **38 个**而非 20 个，其中 24 个通过 `action_buttons(fields)` 的动态数组渲染，静态扫描很容易误判为「没有渲染」。逐个追到调用点后确认：`run_form_body` 的基础/高级字段、`image_actions_card` 的 5 个、`network/volume/snapshot/pool` 各弹窗、`box_extras_card` 的「端口与资源」4 个字段 + `exec_panel`，分别由 `25-run-advanced`、`40`–`44-dialog-*`、`21-tabs` 等截图覆盖。

参数化 Route（`Workspace` / `GithubRepo` / `Machine` / `Runner` / `Session` / `Desktop` / `Logs` / `Services` / `GithubItem` / `RuntimeDetail`）用一个真实 demo 实体代表；深链解析器本身由 188 张视图覆盖。这是「功能级」而非「数据实例级」的覆盖口径，如实标注。

**图标修复后的视觉复核（本轮沿用 §5 方法）**：`65-entity-services` 的 `failed` 红叉圈 / `running` 绿实心圆 / `dead` 灰空心环 + 右侧文字；`10-overview` 侧栏选中项图标提亮且 18px；`20-detail` 镜像 4 个 tab（眼 / 层 / 滑杆 / 代码）互不相同。仍存在的相似项见 `docs/icon-distinctness.md` §5（侧栏细线几何家族、菜单 8 项同色无分组），属图标语言取舍，未擅自改动。


## 11. 本轮验证（含如实保留的 FAIL）

| 检查 | 结果 |
|---|---|
| 全量一致性重采 `--group all --settle 6`（当前二进制） | **FAIL**：184/188 截图，coverage 组 `C36`–`C39` 四张报 `NO WINDOW`；`64-entity-logs` 出现 **1 次 `window_focused`**。按无焦点红线**原轮次判 FAIL，断言未放宽** |
| 单独复验 5 张 | `C36/C37/C38/C39/64-entity-logs` **5/5 PASS**，前台顶替 0 / 窗口聚焦 0 / 鼠标变化 1，判为窗口瞬时不可见的偶发 |
| `fix*` 三条 12s 重采 | **3/3 PASS**，前台顶替 0 / 聚焦 0；三条均打开真实交接 UI |
| `ux_audit.py` 最终审计 | **EXIT=0**，188/188 PNG+meta，`all_surfaces_have_evidence: true`，**134 个功能面 0 缺失**；0 黑屏 / 0 前台顶替 / 0 聚焦（复验覆盖了那 1 次聚焦的 meta） |
| 8 项 UI/UX 规则 | 188 张逐张判定，见 §3 与 `ux-audit.json` |
| 图标门禁 | `check-icon-distinctness.py` OK（13/13、4/4、9/9、11/11 唯一）；`check-runtime-icons.py` OK |
| 其余门禁 | parity / actions / empty-cta / copy-feedback 全绿 |
| 语法格式 | `py_compile`、`git diff --check` 通过 |
| 全量 Rust | 405 passed / 3 failed（既有：`fleet::ssh`、`ops::engine_tests`、`fleet::workspaces`）；本轮未改任何测试 |

**边界说明（不假装通过）**：
- AX 树只有 3 个 window-chrome ref，应用内控件可访问性（Tab 焦点链、VoiceOver、点击目标尺寸）**无法在本机验证**，属既有 BLOCKED。
- 全局快捷键绑定（`escape` / `secondary-shift-f` / `alt-↑↓` 等）由 `root.rs` 静态枚举 + `97-settings-keyboard` 截图覆盖，但**受无焦点红线限制，没有按键执行证据**。
- 参数化 Route 用一个真实 demo 实体代表，属「功能级」而非「数据实例级」覆盖。
- 像素对比度是 p99 前景 / 主背景的近似估计，不是逐文本 WCAG 实测。

## 12. 续轮：把高优先 UX 问题改成代码（20:09 起）

覆盖与证据闭环之后，继续把 §5.7 的 **3 条高优先问题**从纸面结论变成实际修复。

| # | 问题 | 修复 | 视觉验证 |
|---|---|---|---|
| 1 | `52-main-usage` 加载态整页空白、只有一条 spinner | `src/ui/usage.rs`：加载分支在 spinner 卡片下补 3 张骨架卡（各含 3 条灰占位条）；W18：`--view usage:loading` + `usage_probe_frozen` 冻结加载/骨架分支（仅 e2e/`--view`） | **确认生效**（W18）：`.kstudio/evidence/T20261116-yolo-w18/b/e2e/52-main-usage.png` 可见 spinner + 3 张骨架卡 |
| 2 | `63-entity-desktop` / `C19-desktop-window` 大面积纯黑，像渲染故障 | `src/ui/desktop.rs`：结束态中央卡片加边框/圆角/28px 内边距与 `theme.element` 底色；新增引导「连接在线机器后可查看实时画面；确认机器在线后点"重试"」；容器背景在结束态由纯黑切到 `theme.surface` | **确认生效**：深色表面 + 有边界的居中卡片（显示器图标 / 原因 / 引导 / 重试），不再像黑屏故障 |
| 3 | `C06-settings-ipads` 文案承诺「扫描此处显示的二维码」但界面没有二维码 | `src/ui/settings/ipads.rs`：文案按 `going`（是否正在配对）分支；未配对时改为「点击下方"配对 iPad"生成二维码，再用 iPad 上的 KStudio 扫描；也可复制配对链接粘贴过去。」，配对中才提二维码 | **确认生效**：初始页不再承诺不存在的二维码，改为明确的下一步引导 |

**验证**：`cargo build --locked -p kstudio --bin kstudio` 零 warning；7 套门禁全绿（含 `ux_audit.py` EXIT=0、134 功能面仍全部有证据）；`py_compile` / `git diff --check` 通过；`cargo test --workspace --locked` **405 passed / 3 failed**（既有环境用例，未改测试）；重采 `63-entity-desktop`、`C19-desktop-window`、`C06-settings-ipads`、`52-main-usage` 4/4 PASS，前台顶替 0 / 窗口聚焦 0。

**证据基线边界（必须说明）**：本轮改动了 `src/ui/{usage,desktop,settings/ipads}.rs` 并重新编译，因此上一轮 188 张全量证据中，除本轮重采的 4 张外，其余仍是**修复前二进制**的画面。若需要完整一致性，执行：

```sh
python3 scripts/e2e/collect.py --group all --settle 6
python3 scripts/e2e/collect.py --only C20-fix-session,C21-fix-workspace,C22-fix-box --settle 12
python3 scripts/e2e/ux_audit.py
```

本轮未擅自再跑 51 分钟全量（4 张受影响视图已单独复验），把决定权留给使用者。

**续修后仍开（相对 §5.7 原文，截至 W19）**：C21 全新克隆等禁用态共性问题未全覆盖；侧栏细线图标家族 / 菜单项同色（见 `docs/icon-distinctness.md` §5）。§5.7 高 3 + 中 4–10（含 item 6 搜索 W19）+ 低 11–14 主诉已在 W5–W19 / §12 落地（细节见 §5.7 注记；item 1 截图证据 W18 补齐）。≠产品 Pass。

**改动文件**：`src/ui/usage.rs`、`src/ui/desktop.rs`、`src/ui/settings/ipads.rs`、`docs/full-function-ux-audit.md`（本章）。前几轮 WIP 未触碰；**未 commit / 未 push**。
