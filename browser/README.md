# KStudio Browser (companion)

Electrobun app spawned from the ActivityBar **浏览器** page. **Not** embedded in the GPUI process (see `AGENTS.md`).

Chrome UI/UX targets **[KUI](https://github.com/kense-labs/KUI)** (`docs/browser-kui-chrome.md`): HTML shell already uses KUI DESIGN tokens; `browser/kui-chrome` builds real `kense-kui` toolbar WASM.

## Build

```bash
# Hutch required (HUTCH_HOME or on PATH)
./scripts/build-browser.sh          # env=dev (default)
KSTUDIO_BROWSER_ENV=stable ./scripts/build-browser.sh

# KUI WASM chrome (gpui-pre 0.3.10; separate Cargo workspace)
./scripts/build-browser-kui.sh
```

Output:

- `dev` → `browser/build/dev-*/KStudio Browser-dev.app` (unpacked Resources; fast local)
- `stable` → `browser/build/stable-*/KStudio Browser.app` (launcher extracts `*.tar.zst` on first open; includes KUI)

KUI pkg staged at `browser/src/mainview/kui-pkg/` before Hutch build.

## Bundle into KStudio.app

`scripts/bundle-macos.sh` copies a built `.app` to `dist/KStudio.app/Contents/Resources/browser/`.

It **prefers** `KStudio Browser.app` (stable) over `KStudio Browser-dev.app`. Release builds set `KSTUDIO_BROWSER_ENV=stable`. Use `--skip-browser` to reuse an existing `browser/build`. If Hutch/`browser/build` is missing, the script **warns and continues** (CI uses `--skip-browser`). Override resolve with `KSTUDIO_BROWSER_BIN`.

## Resolve order (`src/ops/browser.rs`)

1. `KSTUDIO_BROWSER_BIN`
2. Bundled `Contents/Resources/browser/`
3. `browser/build/`
4. `/Applications/KStudio Browser*.app`
