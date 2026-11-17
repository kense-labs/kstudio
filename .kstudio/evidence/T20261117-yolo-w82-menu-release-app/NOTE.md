# T20261117-yolo-w82-menu-release-app

**Slice:** Context-menu `OpenUrl` → companion prefer; refresh local `dist/KStudio.app` with release `kstudio` + staged browser.

## Verify

| Check | Result |
| --- | --- |
| `cargo build --release --locked --bin kstudio` | Finished |
| Copy → `dist/KStudio.app/Contents/MacOS/kstudio` | ok |
| Resources/browser | `KStudio Browser-dev.app` present |
| `kstudio --help` from app MacOS | ok |

## Not Pass

Overall unmet. Notarize parked. Local app refresh ≠ Gatekeeper-notarized daily Pass.
