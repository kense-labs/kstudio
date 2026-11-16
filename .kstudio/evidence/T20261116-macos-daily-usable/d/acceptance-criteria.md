# macOS 日常可装可用 — 验收条（D · ≠Pass）

Updated: 2026-11-15T19:29:10.020127+00:00

对齐 GOALS 近端硬目标 #1。门禁绿必要但不充分。

## 必过（有证据可复跑）

1. **版本对齐**：`KStudio.app` 的 `--version` / Info.plist 与仓内 `Cargo.toml` version 一致。
2. **可安装**：本机可从构建产物安装或替换到用户可启动位置（`/Applications/KStudio.app` 或等价）；安装后路径可定位。
3. **可启动**：冷启动后进程存活；`--version` 成功；GUI 窗口可出现（或 e2e 无焦点捕获成功）。
4. **核心控制台路径**：至少覆盖 status/总览 与 workflow（或当前 HEAD 波次主入口）之一组可观察路径；有截图或 probe JSON。

## 不算达标

- 仅 `verify-ai-eng.py --level L3` PASS
- 仅 dist 旧包（版本落后 Cargo）能开
- 口头「能用」无证据

## 本轮证据根

`.kstudio/evidence/T20261116-macos-daily-usable/`
