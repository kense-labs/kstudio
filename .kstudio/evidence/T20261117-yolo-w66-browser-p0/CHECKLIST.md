# W66 · Browser P0 checklist

**At:** 2026-11-17 · **Branch:** main · **≠Pass**

## Implemented in `browser/src/mainview/`

| P0 item | Status |
| --- | --- |
| Stop / loading indicator / reload swap | done (UI + will-navigate/did-navigate/dom-ready) |
| Back/forward disabled state | done (approx; canBack set after navigate) |
| Recent suggestions in omnibox | done (localStorage) |
| Scheme refuse | done (pre-existing + status message) |
| Tab host glyph + loading title | done |
| Tab drag-reorder | done |
| Find in page (⌘F) | done (API optional) |
| Zoom ⌘+/-/0 + toolbar | done (API optional) |
| Shortcuts ⌘L/T/W/R/[ /] | done |

## Verified

| Check | Result |
| --- | --- |
| `hutch electrobun build --env=dev` | ok → `browser/build/dev-macos-arm64/` |
| `cargo check --features gui` | ok |
| `cargo test ops::browser::tests` | 4/4 ok |
| Manual GUI click-through | partial — `open -n -a …/KStudio Browser-dev.app --args --url https://example.com` spawned launcher+bun (absolute path) |

## Limits

- `canBack`/`canForward` are heuristic (no native canGoBack probe on tag yet).
- Find/zoom/stop require Electrobun webview methods when available; reload falls back to loadURL.
- Notarize / Apple push still parked (unrelated slice).
