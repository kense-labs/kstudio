# T20261117-yolo-w94-kui-chrome-crate

**YOLO named scope:** KUI browser UI/UX · Phase B

- Crate: `browser/kui-chrome` (`kstudio-browser-kui`)
- Dep: `kense-kui` 0.1.0 + `gpui-pre =0.3.10` (isolated workspace)
- `toolbar()` builds Back/Forward/Reload|Stop/Go/Bookmark/New via KUI `Button`
- Verify: `cargo test --features test-support` 1/1 ok; `cargo check --target wasm32-unknown-unknown --no-default-features` ok

≠Pass. WASM host bridge (Phase C) still open.
