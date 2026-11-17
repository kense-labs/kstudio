# kstudio-browser-kui

Companion browser **chrome** built with [KUI](https://github.com/kense-labs/KUI) (`kense-kui` / `gpui-pre =0.3.10`).

Not linked into the KStudio GPUI 0.2 app graph. Electrobun still owns the page webview.

## Check

```bash
cd browser/kui-chrome
cargo test --features test-support
cargo check --target wasm32-unknown-unknown --no-default-features
```

## Plan

See [`docs/browser-kui-chrome.md`](../../docs/browser-kui-chrome.md). Phase A (HTML token shell) ships in `browser/src/mainview/`. This crate is Phase B+.
