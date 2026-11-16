# W5 验收条（D · ≠Pass）

Updated: 2026-11-16 · T20261116-yolo-w5

对齐 GOALS 总体目标刀口：本机冷路径可装货币化 + 席位绑定启动可证 + 日常可用中优先 UX。

## 必过

1. **0.2.2 本地可装包**：`dist/kstudio-0.2.2-macos-arm64.dmg`（或等价）存在；Info/版本与 `Cargo.toml` 一致；可用 `--no-notarize`（Gatekeeper 警告可接受）。公证仍停放。
2. **绑定 start**：至少一个角色完整绑定（repo_root + agent + environment + prompt）后 `workflow start` 产生 `started`（非全 skip）；证据 JSON 可复跑。
3. **禁用原因可见**：Copy / Move 主按钮禁用时，按钮附近有可读原因（非仅变灰）。

## 不算达标

- 仅 L3 PASS
- 仅未公证口令推送
- 总体 Pass / 产品 Pass

## 证据根

`.kstudio/evidence/T20261116-yolo-w5/`
