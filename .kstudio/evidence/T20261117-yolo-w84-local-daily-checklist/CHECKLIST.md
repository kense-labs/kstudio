# HG1 local daily path checklist (evidence only · ≠Pass)

**At:** 2026-11-17 · **Branch:** `main` · **Notarize:** parked · **Refresh:** W106

| Step | Expected | Observed |
| --- | --- | --- |
| `dist/KStudio.app/Contents/MacOS/kstudio --help` | prints usage | PASS |
| Developer ID sign on app | Team 5L9P7TS6DM | PASS (W106) |
| `dist/kstudio-0.2.2-macos-arm64.dmg` | signed DMG | PASS (`--no-notarize`) |
| nested KUI wasm in Resources/browser | present | PASS |
| companion absolute `open -a` | launcher+bun | PASS (W103) |
| Notarized / stapled | Gatekeeper clean | **FAIL / parked** (needs notary intent) |

**Verdict:** Local signed engineering install path refreshed. **Not** notarized daily default. **≠ overall Pass.**
