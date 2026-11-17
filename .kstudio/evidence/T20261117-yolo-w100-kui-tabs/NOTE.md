# T20261117-yolo-w100-kui-tabs

**Named scope:** KUI browser UI/UX · tab strip on KUI chrome

- `tab_strip` with KUI Buttons; `setChromeState` syncs URL/nav/tabs from mainview
- Hide HTML `.tabs` when `kui-chrome-live`; iframe height 112px
- Bridge: selectTab / closeTab / bookmark

Verify: `cargo test --features test-support` 2/2; Hutch rebuild; companion launch.

≠Pass. Bookmarks bar still HTML.
