# KStudio Browser · UI/UX alignment goals

**Status:** active · **Date:** 2026-11-17 · **Evidence:** `.kstudio/evidence/T20261117-browser-ux-align/`  
**Product:** companion Electrobun app under [`browser/`](../browser/) · console documentation, GitHub and server deep links · chrome design **[KUI](https://github.com/kense-labs/KUI)** ([plan](browser-kui-chrome.md))
**Norm:** [AGENTS.md](../AGENTS.md) — may **spawn** Electrobun; must **not** embed WebView in GPUI

This document is the alignment target for KStudio Browser. It is **not** whole-product Pass. Overall goals remain [GOALS.md](../.kstudio/workflow/GOALS.md) (日常可装可用).

## 1. Role in the product

KStudio Browser is a **general-purpose web browser** opened from the console for docs, dashboards, and agent-related pages. It must feel like a normal desktop browser for daily navigation — not an AI side panel, not an extension host, and not a GPUI-embedded webview.

## 2. Mainstream UI/UX map (what “good” means)

Mainstream browsers (Chrome, Safari, Firefox, Edge) converge on this chrome:

| Cluster | User expectation |
| --- | --- |
| Navigate | Back, forward, reload/stop; address field that accepts URL or search-like input |
| Tabs | Open, close, switch; title/favicon; preferably reorder; optionally pin |
| Trust | Clear https/http handling; refuse dangerous schemes; visible load/security state |
| Page tools | Find in page, zoom, print/share (print optional), DevTools for power users |
| Memory | Bookmarks, history, downloads, session restore |
| Power | Shortcuts, context menus, private window |
| Optional / product-specific | Vertical tabs, split view, spaces, extensions, account sync, AI panels |

Side patterns (Arc spaces, Edge Copilot, Chrome Gemini omnibox) are **not** required for KStudio alignment.

## 3. Current baseline (2026-11-17)

| Surface | Have |
| --- | --- |
| Electrobun window | Back / forward / reload·stop / URL+recent suggest / Go / multi-tab (reorder, host glyph) / find / zoom / shortcuts / sandboxed webview (**P0 shell landed W66**) |
| KStudio rail | Open URL, binary status, recent list, spawn companion |
| Policy | Scheme deny-list; no GPUI embed |

Gap detail: [MATRIX.md](../.kstudio/evidence/T20261117-browser-ux-align/MATRIX.md) · P0 evidence: [T20261117-yolo-w66-browser-p0](../.kstudio/evidence/T20261117-yolo-w66-browser-p0/CHECKLIST.md).

## 4. Alignment goals (phased)

### P0 — “可用的日常浏览壳” (near-term hard slice)

1. **Navigation complete:** Stop during load; loading indicator; back/forward disabled state when unavailable.  
2. **Omnibox basics:** Keep URL coerce; show recent/history suggestions in the companion window; keep rejecting `javascript:` / `data:` / `vbscript:` / `file:`.  
3. **Tabs hygiene:** Favicon or host glyph; document title when available; drag-reorder; close last tab → new empty/NTP stub.  
4. **Page tools:** Find in page (⌘F); zoom in/out/reset.  
5. **Shortcuts:** ⌘L focus URL, ⌘T / ⌘W tab, ⌘R reload, ⌘[ / ⌘] history (platform-appropriate).  
6. **Launcher polish:** ActivityBar recent opens the same URL in companion; clear missing-binary path (already started).

**Accept (slice):** manual checklist on macOS — open URL, multi-tab, find, zoom, scheme refuse; evidence under `.kstudio/evidence/…`. ≠Pass for whole KStudio.

### P1 — “记得住、找得到”

1. Local **bookmarks** — **landed W70** (localStorage bar; no account sync).  
2. **History** — **partial W72** (recent list + clear; not full searchable archive).  
3. **Downloads** — **landed W73+W75** (status + simple shelf; open-folder polish still open).  
4. Lightweight **New Tab** — **landed W76** (about:blank NTP with bookmarks/recent).  
5. **Session restore** — **landed W74** (localStorage).  
6. **Private tab** — **landed W74** (`partition`; full private window still open).  
7. Context menus — **tab chrome landed W78**; **target=_blank → new tab W87** (`new-window-open`); rich in-page context menu still open.
8. DevTools toggle — **⌥⌘I W78/W87** (`toggleDevTools` / `openDevTools`) + View menu W86.
9. Open from KStudio docs/GitHub menu + ports via companion — **landed W79** (`open_prefer_companion`; system fallback).

### P2 — only with clear demand

- Tab pin / mute / detach window  
- Cert-error interstitial polish  
- PDF / PiP if free via system webview  
- Vertical tabs or split — only if users ask after P0/P1

## 5. Non-goals

- Embedding Electrobun / wry / Tauri WebView inside the GPUI main process  
- Chrome/Firefox extension store  
- Account sync / password vault product  
- AI chat side panel as core chrome  
- Replacing `plugin_host` system-browser path for external plugins  
- Claiming browser UX complete = KStudio overall Pass  

## 6. Design principles

1. **Companion first:** browsing chrome lives in Electrobun; KStudio rail is launch + status.  
2. **Sandbox remote content:** keep `<electrobun-webview sandbox>` for untrusted pages.  
3. **Small surface:** one toolbar job — navigate; tabs own multiplicity.  
4. **Ship evidence:** each phase leaves a reproducible checklist, not a vibe.  
5. **P17:** no private branches; user/conductor named only.

## 7. Next implement wave (when authorized)

Do **not** start from this doc alone without a `/k-task` or `/k-go` that names B. Suggested first B slice: P0 navigation + find/zoom + shortcuts on `browser/src/mainview/*` only.

## Sources

- Electrobun Creating UI / BrowserView APIs  
- Mainstream feature convergence (Chrome omnibox+tabs; Safari continuity/privacy; Firefox tools; Edge vertical/split as optional)  
- Repo: `browser/`, `browser/kui-chrome/` ([KUI](https://github.com/kense-labs/KUI)), `src/ops/browser.rs`, `src/ui/browser.rs`, AGENTS.md · plan `docs/browser-kui-chrome.md`
