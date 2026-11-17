# Mainstream browser UI/UX → KStudio Browser gap

**Task:** T20261117-browser-ux-align · **Role:** I · **At:** 2026-11-17  
**Refs:** Chrome / Safari / Firefox / Edge common chrome; Arc/Edge side patterns (vertical tabs, split, spaces)  
**Update:** W66 P0 shell; W70–W92 P1 memory/tools; W93–W105 KUI iframe chrome (toolbar/tabs/bookmarks + omnibox edit overlay).  
**Boundary:** companion Electrobun process only; no GPUI embed (AGENTS.md)

## Legend

| Mark | Meaning |
| --- | --- |
| now | Present in `browser/` or ActivityBar launcher |
| P0 | Near-term align target |
| P1 | Next wave |
| P2 | Later / optional |
| out | Non-goal for KStudio Browser |

## Matrix

| Area | Mainstream pattern | KStudio now | Align |
| --- | --- | --- | --- |
| Navigation | Back / Forward / Reload / Stop | Back / Forward / Reload / Stop (W66) | P0 done |
| Omnibox | URL + search + suggest + security glyph | URL + suggest + scheme lock; KUI chip→HTML edit (W102/W105) | P0 suggest; P1 lock **W83**; out AI omnibox |
| Tabs | New / close / switch / reorder / pin / mute / detach | New / close / switch / reorder + KUI strip (W100) | P0 reorder done; P1 pin; P2 mute/detach |
| Window | New window / profiles / private | Spawn new window via launcher | P0 focus-or-new policy; P1 private partition; out multi-profile sync |
| Bookmarks | Bar + manager + folders | Local bar + KUI strip (W70/W101) | P1 manager; out cloud sync |
| History | Searchable history / clear | Session history + clear (W72) | P1 polish; out account sync |
| Downloads | Shelf / pause / open folder | Hook + shelf (W73/W75) | P1 pause polish |
| Find in page | ⌘F | HTML find bar (W66; stays HTML under KUI) | P0 done |
| Zoom | ⌘+/- / reset | W66 | P0 done |
| Shortcuts | Full chrome shortcuts | Core set + ⌘L under KUI (W66/W105) | P0 done |
| Context menus | Link / image / tab | — | P1 |
| New Tab page | Shortcuts / restore | Blank example.com tab | P1 lightweight NTP |
| Session restore | Crash restore | — | P1 |
| Permissions | Camera/mic/notify prompts | OS/webview default | P1 surface status; out custom prompt redesign |
| HTTPS / warnings | Interstitial | Scheme reject only | P0 harden schemes; P1 cert fail UI |
| DevTools | Inspect | — | P1 toggle (API exists) |
| Extensions | Store / sidebar | — | out |
| Password / autofill | System / browser vault | — | out (OS/Keychain later if needed) |
| Reader / translate | Safari/Chrome | — | out |
| PDF / PiP / cast | Built-in | — | out / P2 if Electrobun free |
| Vertical tabs / split / spaces | Edge / Arc | — | out unless strong user pull |
| Sync | Account sync | — | out |
| AI chat side panel | Edge Copilot / Chrome Gemini | — | out |
| KStudio rail | — | Launch URL / status / recent | P0 polish; P1 deep-link open from sessions |

## Sources (product facts)

- `browser/src/mainview/*` — toolbar + tabs + sandboxed webview  
- `src/ops/browser.rs` — spawn, scheme gate, recent  
- `src/ui/browser.rs` — ActivityBar launcher page  
- AGENTS: spawn OK · embed forbidden  

## Verdict

Ship as **engineering companion browser**, not Chrome clone. Align on navigation reliability, tabs hygiene, find/zoom/shortcuts, downloads/history/bookmarks next — leave sync/extensions/AI chrome out.
