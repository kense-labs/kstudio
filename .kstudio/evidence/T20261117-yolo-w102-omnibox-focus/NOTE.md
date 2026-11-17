# T20261117-yolo-w102-omnibox-focus

**Named scope:** KUI browser UI/UX · omnibox edit path from KUI URL chip

## Landed

- KUI URL chip click → `bridgeFocusOmnibox` → parent `focusOmnibox`
- `kui-edit-url` shows HTML toolbar omnibox while KUI iframe hides; clears on blur/navigate
- `build-browser.sh` soft-runs `build-browser-kui.sh` before Hutch

## Verify

- `cargo test` in `browser/kui-chrome`: 2 ok
- `./scripts/build-browser-kui.sh` + `KSTUDIO_BROWSER_ENV=dev ./scripts/build-browser.sh`
- `verify-ai-eng.py --level L3` PASS
- branch: `main`

## Not

- Native KUI `SearchField`/`Input` inside WASM chrome (still chip + HTML edit overlay)
- Find-in-page still HTML
- Overall GOALS / notarize / push — parked or unmet
- **≠Pass**
