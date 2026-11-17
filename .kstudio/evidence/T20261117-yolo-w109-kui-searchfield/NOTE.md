# T20261117-yolo-w109-kui-searchfield

**Named scope:** native KUI SearchField omnibox

## Landed

- `BrowserChrome::with_omnibox` builds `kui::SearchField`
- Enter/submit → `on_go`; Go reads field value
- `setChromeState` syncs field when not focused
- Host tests 2 ok; WASM + stable companion rebuilt

## Not

- Find-in-page still HTML
- Notarize / push
- **≠Pass**
