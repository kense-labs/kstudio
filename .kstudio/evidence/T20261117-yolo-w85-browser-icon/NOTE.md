# T20261117-yolo-w85-browser-icon

**Slice:** Add `browser/icon.iconset` from `assets/brand/icon-1024.png` so Hutch/electrobun build no longer warns missing macOS icon.

## Verify

`./scripts/build-browser.sh` → `electrobun build complete` without “icon source not found”.

## Not Pass

Overall unmet. Brand icon reuse for companion ≠ product Pass.
