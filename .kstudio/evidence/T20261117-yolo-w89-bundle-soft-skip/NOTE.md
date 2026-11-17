# T20261117-yolo-w89-bundle-soft-skip

**Slice:** Keep macOS release/CI green without Hutch: `bundle-macos.sh` soft-skips missing companion; `release.yml` passes `--skip-browser`.

## Why

W77 made browser required → would fail CI/release on runners without Hutch. Soft-skip restores pack path; local Hutch builds still ship companion.

## Not Pass

Overall unmet. CI DMG without companion ≠ daily App with companion.
