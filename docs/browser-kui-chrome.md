# KStudio Browser chrome × KUI

**Status:** active · **Date:** 2026-11-17 · **YOLO scope:** use [KUI](https://github.com/kense-labs/KUI) for companion browser UI/UX  
**Boundary:** Electrobun companion process only (AGENTS: spawn OK · embed WebView in GPUI forbidden)

## Decision

1. **Design system** = KUI [`DESIGN.md`](https://github.com/kense-labs/KUI/blob/main/DESIGN.md): pure black/white, 8px radius, system UI font, no emoji in chrome, sentence case.
2. **Runtime chrome** migrates toward a **KUI WASM** host (`browser/kui-chrome`, `kense-kui` + `gpui-pre =0.3.10`) drawn above the Electrobun `<electrobun-webview>` page surface.
3. Until WASM chrome is wired end-to-end, the HTML/CSS shell in `browser/src/mainview/` **must match KUI tokens** so UX already reads as KUI.

## Why not GPUI-in-KStudio

KStudio’s main process must not embed a WebView. Page content stays in Electrobun. KUI (GPUI 0.3.10) cannot share the app’s GPUI 0.2.2 graph — chrome is a **separate** wasm/cdylib next to the companion.

## Phases

| Phase | Acceptance | Status |
| --- | --- | --- |
| A · Token shell | mainview CSS/HTML matches KUI roles; rebuild companion | **W93 landed** |
| B · `kui-chrome` crate | `cargo test` + wasm32 check with KUI `Button` toolbar | **W94 landed** |
| C · Host | WASM `startBrowserChrome` + `kui-chrome.html` preview | **W95–W96 landed** (Electrobun page chrome still HTML shell) |
| D · Bridge stubs | `ChromeActions` → `window.__kstudioBrowser` | **W98 landed** |
| D2 · Shell swap | iframe GPUI KUI chrome; hide HTML toolbar on ready | **W99 landed** (tabs/bookmarks strip still HTML) |
| E0 · Tabs on KUI | Tab strip in BrowserChrome + setChromeState | **W100 landed** |
| E1 · Bookmarks on KUI | Bookmark strip + wire | **W101 landed** |
| E2 · Omnibox edit | URL chip → `focusOmnibox` / `kui-edit-url` HTML field | **W102 landed** |
| E3 · Native omnibox | KUI `SearchField` in BrowserChrome (`with_omnibox`) | **W109 landed** |
| E4 · Find entry | KUI Find button → HTML find bar | **W110 landed** |
| E · Parity | P0/P1 from `docs/browser-ux-alignment.md` on KUI chrome | **practical Done** (find body stays HTML) |

## Non-goals

- Embedding Electrobun/WebView in the KStudio GPUI process  
- Claiming browser KUI chrome = overall product Pass  
- Mixing `gpui 0.2` (KStudio) and `gpui-pre 0.3.10` (KUI) in one crate graph  
