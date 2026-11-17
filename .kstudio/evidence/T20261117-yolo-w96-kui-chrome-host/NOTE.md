# T20261117-yolo-w96-kui-chrome-host

**Named scope:** KUI browser UI/UX · Phase C host

- `BrowserChrome` GPUI `Render` + KUI `Button` toolbar
- WASM export `startBrowserChrome(url, dark)` via `gpui_platform::web_init`
- Host test + wasm32 release + bindgen exports present
- Electrobun still paints HTML KUI-token shell; GPUI host available for next bridge

≠Pass. Wire `startBrowserChrome` into a dedicated chrome surface above webview next.
