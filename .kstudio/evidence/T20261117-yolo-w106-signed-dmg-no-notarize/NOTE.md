# T20261117-yolo-w106-signed-dmg-no-notarize

**Overall knife (HG1):** Developer ID–signed local DMG **without** Apple notarize

## Landed

- `bundle-macos.sh --skip-browser --skip-agents` → `dist/KStudio.app` (KUI companion nested)
- `notarize-macos.sh --no-notarize` → `dist/kstudio-0.2.2-macos-arm64.dmg` (87M)
- Authority: Developer ID Application: Lijin Zhu (5L9P7TS6DM)
- verification.json: `notarized: false`, `assessment: unverified-test-build`
- sha256: `6249ce4987ee53b44b3897304eb39bdb2ad6ef423c6226c63277f54ef91d5b50`

## Verify

- `codesign -dv` on app + dmg OK
- kui wasm present under Resources/browser
- L3 PASS · branch `main`

## Not

- Notarized / stapled Gatekeeper-clean release (**still parked** — needs notary credentials + explicit intent)
- Push / commit
- **≠ overall Pass** (RELEASING: --no-notarize ≠ notarized Pass)

## Mount smoke

- `hdiutil attach -readonly` → `/Volumes/KStudio`
- `KStudio.app/Contents/MacOS/kstudio --help` OK
- nested kui wasm present
- detached clean
