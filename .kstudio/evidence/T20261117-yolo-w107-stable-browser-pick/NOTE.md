# T20261117-yolo-w107-stable-browser-pick

## Landed

- Built companion with `KSTUDIO_BROWSER_ENV=stable` → `browser/build/stable-macos-arm64/KStudio Browser.app`
- `scripts/bundle-macos.sh` now prefers `KStudio Browser.app` over `*-dev.app` (lexicographic `-` < `.` bug)
- Repacked `dist/KStudio.app` + `--no-notarize` DMG nesting **KStudio Browser.app** (not -dev)
- kui wasm still present in stable companion

## Verify

- `ls dist/…/Resources/browser/` → `KStudio Browser.app`
- L3 PASS · `main` · **≠Pass** (notarize still parked)

## First-launch extract

Stable Electrobun packs `Resources/*.tar.zst`; launcher unpacks to `Resources/app/` on open. Smoke: nested stable app launched; `kui-pkg/*.wasm` present after extract.
