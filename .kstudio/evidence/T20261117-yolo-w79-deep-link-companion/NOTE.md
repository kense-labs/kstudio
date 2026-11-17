# T20261117-yolo-w79-deep-link-companion

**Wave:** YOLO W79 · **At:** 2026-11-17 · **Branch:** `main`  
**Slice:** Prefer companion browser for console deep links (docs/GitHub menu + ports).

## Done

1. `ops::browser::open_prefer_companion` — companion when resolved, else system `open`/`xdg-open`.
2. Wired: Help OpenDocs / Release notes / Report / Ask / OpenGitHub; machine **ports** forward open.
3. Launcher status copy mentions `Resources/browser`.
4. HG3 spot-check: `share/kstudio-skills` ↔ `.kstudio/skills` SKILL.md hashes **identical** (README-only drift in workflow tools).

## Verify

| Check | Result |
| --- | --- |
| `cargo test --bin kstudio browser` | 6/6 |
| `cargo check --bin kstudio` | ok |

## Not Pass

Overall unmet. Notarize/push parked. Mailto / cloud consoles stay on system browser.
