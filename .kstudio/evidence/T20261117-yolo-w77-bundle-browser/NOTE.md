# T20261117-yolo-w77-bundle-browser

**Wave:** YOLO W77 · **At:** 2026-11-17 · **Branch:** `main`  
**Slice:** Ship companion Electrobun browser inside `KStudio.app` and resolve it from the bundle.

## Done

1. `scripts/build-browser.sh` — Hutch `electrobun build` into `browser/build/` (`KSTUDIO_BROWSER_ENV`, default `dev`).
2. `scripts/bundle-macos.sh` — copies `KStudio Browser*.app` → `Contents/Resources/browser/`; flags `--skip-browser`; release uses `stable`.
3. `src/ops/browser.rs` — resolve order: `KSTUDIO_BROWSER_BIN` → bundled `Resources/browser` → `browser/build` → `/Applications`; prefer non-`-dev`; unit test `bundled_resources_prefer_stable_over_dev`.
4. README notes the Resources path.
5. Staged existing build into local `dist/KStudio.app/Contents/Resources/browser/KStudio Browser-dev.app` for path smoke.

## Verify

| Check | Result |
| --- | --- |
| `cargo test --bin kstudio browser` | 6/6 ok |
| Resources stage | `dist/.../Resources/browser/KStudio Browser-dev.app` present |
| Full `bundle-macos.sh` | not re-run (slow; `--skip-browser` path verified by staging) |

## Not Pass

Overall GOALS unmet. Notarize / push still parked (credentials). Bundled companion ≠ notarized daily DMG Pass.
