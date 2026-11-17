# T20261117-yolo-w103-dist-kui-repack

**Overall knife:** refresh local `dist/KStudio.app` with KUI companion (HG1 engineering path)

## Landed

- `./scripts/bundle-macos.sh --skip-browser --skip-agents` → `dist/KStudio.app` 0.2.2
- Nested companion includes `kui-chrome.html` + `kui-pkg/*.wasm`
- Smoke: `kstudio --help` OK; absolute `open -a …/Resources/browser/KStudio Browser-dev.app --args --url https://example.com` → launcher+bun
- `cargo test browser::` 6 ok; L3 PASS

## Not

- Notarized Gatekeeper daily default (parked W67)
- Push / commit
- **≠ overall Pass**
