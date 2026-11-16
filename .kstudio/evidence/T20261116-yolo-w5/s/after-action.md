# S 短报 · T20261116-yolo-w5

## 结论
W5 切片落地：0.2.2 无公证 DMG + 绑定 start + Copy/Move 禁用原因代码。≠产品 Pass；总体未达标。

## 事实
- DMG：`dist/kstudio-0.2.2-macos-{arm64,x86_64}.dmg`；已 ditto `/Applications` 0.2.2 Developer ID。
- 绑定 start：refresh 后 `workflow start` 启动 `…/cursor-83ff`，已 stop。
- UX：`files.rs` / `move_dialog.rs` 主按钮旁禁用原因；e2e C02 有对话框截图。
- Review：`wiki-regression`、`skill-activation-invariants` 红（12 技能计数 / share wiki 字节不一致）→ 下刀 W6。

## 教训
机器 unchecked 时 start 会 skip；先 `status --refresh`。公证硬阻≠战役停；无公证 DMG 仍抬冷路径货币化。

## 代价
约 `$unknown USD tokens`

## 限制
未公证；未 commit/push；review 未全绿。
