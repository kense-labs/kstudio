# Runtime parity with OrbStack

Living checklist for the runtime container. Evidence for the OrbStack side is
`OrbStack-UIUX-analysis.md` (an 11-page, AX-tree + screenshot walkthrough on the
author's machine, 2026-11-09). This file is guarded by
`scripts/check-runtime-parity.py`, which runs in CI alongside the brand-icon
contract.

Legend: ✅ aligned · ⚠️ equivalent but different shape · ❌ not done · ⛔ engine
layer, explicitly out of scope (kbox cannot provide it; a GUI cannot fake it).

## L2 — resource management

| Capability | OrbStack | KStudio | State |
|---|---|---|---|
| One engine-independent inventory | AppKit view over its engine | `src/runtime/model.rs::Inventory` + `RuntimeBackend` | ✅ |
| Multiple engines | Docker + containerd, one VM | `KboxBackend` + `DockerBackend` (`docker --format json`), switch in runtime settings | ✅ |
| Structured data instead of stdout scraping | native API | JSON templates; kbox text parsing isolated inside `KboxBackend` | ✅ |
| Container list / inspect / actions | yes | existing container page + unified inventory | ✅ |
| Image / volume / network list | yes | existing pages + unified inventory | ✅ |
| Build history that survives a restart | engine build cache | `~/.config/kstudio/build-history.json`, 200-record cap, 0600 atomic writes | ✅ |
| Real stats sampling | 1/2/5 s | `DockerBackend::stats()` on each core tick, same 64-sample chart | ✅ |
| Live logs | stream | `spawn_log_follow` picks `kbox logs -f` or `docker logs -f` by backend | ✅ |
| Runtime event stream | engine events | `kbox events --json` / `docker events --format "{{json .}}"` parsed into the same event list | ✅ |
| Container terminal | Debug Shell (Pro) | Terminal tab, one-shot `docker exec` diagnostics; full PTY stays in session terminals | ⚠️ |
| Container file browser | Files tab | Files tab, `ls -la` navigation + path copy | ✅ |
| Volume file browser | Files tab (default) | volume detail card, short-lived `alpine` helper container mounts and lists the volume | ✅ |
| CLI for humans and agents | `docker` / `orb` | `kstudio runtime [--json] [--backend ...]` | ✅ |
| MCP tool coverage | none | `runtime_inventory` / `runtime_summary` / `runtime_capabilities` / `runtime_build_history` | ✅ |
| Image import / export | Import from File / Export | Import from File in dialogs; image detail copies a ready `docker|kbox save` command (no unconfirmed writes into the user's folders) | ⚠️ |
| Kubernetes pods / services | yes | — | ⛔ |
| Local Linux VM (Machines) | yes | kbox MicroVMs are external; KStudio's VM feature runs containers on remote hosts | ⚠️ |
| USB device passthrough | yes | — | ⛔ |
| containerd image store file browsing | explicitly unavailable | same explained empty state | ✅ |

## L1 — experience

| Capability | OrbStack | KStudio | State |
|---|---|---|---|
| Three columns (domains / list / detail) | 160 / 352 / ~1080 pt | root sidebar + docked resource list + detail pane | ✅ |
| Selecting a row keeps the list | yes | `runtime_detail_list()` + `render_runtime_detail_page()` dock | ✅ |
| Full-window detail as a zoom | yes | same route; dock is the default | ✅ |
| Statistical subtitle | `50 total`, `17.87 GB total` | `page_subtitle()` uses Chinese units + image bytes, plus a `最后更新 HH:MM:SS` line; backend name on System | ✅ |
| Tabs by capability | 5 / 3 / 2 / 0 | `tabs_for()` drives container tabs; unsupported ones stay visible with a reason | ✅ |
| Sort / filter menu | Sort & Filter | toolbar Sort & Filter menu (per-column sort, "show stopped containers") plus column-header sorting and event kind chips | ✅ |
| Collapsing search | 39 → 242 pt | magnifier → 190 pt inline field; ⌘⇧F cross-resource search | ✅ |
| Empty states | data / feature-off / unavailable | empty builds (copyable command), kbox-missing, explained terminal/files states | ✅ |
| Forms: intro, CLI flags, defaults, Help/Cancel/primary | yes | shared dialog shell, intro, `--rm/-d/-i/--restart`, defaults | ✅ |
| One-click copy | everywhere | CLI, commands page, build command, file paths | ✅ |
| Commands reference page | yes | 运维 › 命令, 14 commands in 3 groups, strictly kbox + KStudio CLI with no other engine's commands; subtitle `14 条命令 · kbox` | ✅ |
| Row-level delete, right-click actions | yes | inline Trash; docked rows open a right-click menu (copy name / inspect / logs command) | ✅ |
| Draggable splitters between all three panes | two splitters | sidebar sash + dock divider (220–560 pt, double-click resets to 300) | ✅ |
| Unified table component | native NSTable | `src/ui/table.rs` owns column geometry, header/data cells, row shells and title rows; `table_card_impl` adds sorting, paging and actions on top, shared by every resource table | ✅ |
| Dark three-tier palette | yes | E2E screenshots confirm KStudio's default GPUI theme is dark as well; accent colours and density differ by design | ✅ |
| Accessibility tree | full AppKit AX | ⛔ GPUI 0.2.2 has no accessibility/a11y/aria API in its source, and self-drawn views have no AX elements to expose; needs upstream support. Compensated by `kstudio runtime --json`, the 4 MCP tools, keyboard shortcuts and the parity contract | ⛔ |
| Licensing / paywall | Personal use only, Upgrade to Pro | Apache-2.0, no account or paywall (deliberate) | ⚠️ |

## Verification

- `cargo check --workspace --locked` — no warnings.
- `cargo test --workspace --locked` — the `runtime::` (22 tests) and `mcp::`
  unit tests cover parsing, capabilities, persistence, stats, Docker events,
  volume listings and tool schemas; 383 passed (2 fixture-only tests removed
  with the demo data). Four environment-dependent
  tests fail on this host (DNS, ssh timeout, runner state, Option-Backspace);
  a clean-HEAD worktree reproduces them, so they are pre-existing.
- `python3 scripts/check-runtime-parity.py` — 12 files / 71 cross-layer
  contracts, runs in CI.
- Real engine smoke test: `kstudio runtime --backend docker --json` and
  `kstudio runtime --backend kbox`.

## Deliberate non-goals

OrbStack is a local Linux VM + container engine + Kubernetes distribution.
KStudio is a console for many machines, agent sessions and runners; its runtime
container is a management UI over an external engine. Replacing the engine
(Linux VMs, Kubernetes, USB passthrough, a Docker daemon) is a different
project, not a GUI change. Those capabilities are reported as unavailable with
a reason rather than simulated.
