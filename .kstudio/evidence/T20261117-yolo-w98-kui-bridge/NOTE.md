# T20261117-yolo-w98-kui-bridge

**Named scope:** KUI browser UI/UX · Phase D bridge stubs

- `ChromeActions` + button `on_click` → `window.__kstudioBrowser.*`
- mainview installs `__kstudioBrowser` { go, back, forward, reload, stop, newTab }
- `kui-chrome.html` host can drive the same companion navigation APIs

HTML KUI-token shell remains the default visible chrome in the main Electrobun window.
Full replacement of that shell by the GPUI canvas is still open.

≠Pass.
