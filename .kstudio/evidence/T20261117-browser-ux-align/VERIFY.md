# VERIFY · T20261117-browser-ux-align

**Role:** M · **At:** 2026-11-17 · **Branch:** main (no private branch)

## Checks

| Check | Result |
| --- | --- |
| `docs/browser-ux-alignment.md` exists and names spawn-not-embed | ok |
| MATRIX marks match `browser/src/mainview` (nav+tabs only) | ok |
| MATRIX marks match `src/ui/browser.rs` launcher (URL/status/recent) | ok |
| Non-goals exclude GPUI embed / extensions / AI panel | ok |
| Phases P0/P1/P2 are actionable; B not required this wave | ok |
| Whole-product Pass claimed | no (correct) |

## Sample paths

- `browser/src/mainview/index.html` — toolbar + tabs  
- `src/ops/browser.rs` — scheme gate + spawn  
- `AGENTS.md` L238–239 — policy  

## Verdict

**accept** docs+matrix for alignment planning. Implementation of P0 still open (held for B).
