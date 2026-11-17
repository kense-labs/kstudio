# T20261117-yolo-w99-kui-d2-iframe

**Named scope:** KUI browser UI/UX · Phase D2

- Mainview embeds `#kui-chrome-frame` → `kui-chrome.html` (GPUI/`kense-kui`)
- On `bridgeReady`, body gets `kui-chrome-live` and HTML toolbar is hidden
- Bridge uses `window.parent.__kstudioBrowser`
- Fallback: if host fails within 4s, HTML KUI-token shell stays

Verify: cargo test 1/1; Hutch rebuild; companion launch smoke.

≠ overall Pass. Named scope much closer; tabs/bookmarks still HTML strip below chrome.
