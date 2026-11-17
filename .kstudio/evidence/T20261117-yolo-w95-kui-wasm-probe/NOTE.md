# T20261117-yolo-w95-kui-wasm-probe

**YOLO named scope:** KUI browser UI/UX · Phase C start

- `scripts/build-browser-kui.sh` → wasm-bindgen → `browser/src/mainview/kui-pkg/`
- Electrobun `copy` includes kui-pkg js/wasm
- mainview probes `kuiChromeVersion()` and status-lines on success
- HTML KUI token shell remains the visible chrome until GPUI window host lands

Verify: Hutch electrobun build ok; companion launch smoke.

≠Pass. Named scope still open (full KUI-rendered chrome not yet driving webview).
