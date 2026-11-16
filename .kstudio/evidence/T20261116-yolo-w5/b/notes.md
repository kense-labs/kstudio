# T20261116-yolo-w5 · B

Branch: `main` (no private branch/worktree).

## Change

- `CopyDialog` / `MoveDialog`: disabled primary is no longer gray-only — a short zh reason sits in the footer next to the button (`cp-go-reason` / `mv-go-reason`), and the button tooltip repeats it.
- Copy reasons follow the existing `ready` gates (selection, source path, target listing, same folder). Move reason fires when the target has no discovered agent CLIs.

## Verify

`cargo build --locked -p kstudio --bin kstudio` → ok (2026-11-16).

Not Pass; not committed.
