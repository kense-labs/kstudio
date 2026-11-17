# T20261117-yolo-w108-universal-signed-dmg

## Landed

- `bundle-macos.sh --release --skip-browser --skip-agents` → universal `dist/KStudio.app` (`x86_64 arm64`)
- Nested stable `KStudio Browser.app`
- `notarize-macos.sh --no-notarize` →
  - `dist/kstudio-0.2.2-macos-arm64.dmg` (89M)
  - `dist/kstudio-0.2.2-macos-x86_64.dmg` (91M)
- Developer ID signed; **notarized: false**

## Verify

- `lipo -archs` → `x86_64 arm64`
- L3 PASS · `main`

## Not

- Apple notarize / staple / Gatekeeper-clean default (**parked** — no notary profile)
- Push
- **≠ overall Pass**
