#!/usr/bin/env python3
"""Every runtime empty state must either offer a next action or say why not.

A bare "暂无数据" with no button is a dead end. Call sites must be paired with
`empty_cta(...)` / `empty_state_with_cta` / an action `Button`, or carry an
explicit `// no-cta: <reason>` for component-level and naturally empty states
(generic kv lists, event feeds, operation logs, ...).
"""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGET = ROOT / "src" / "ui" / "runtime.rs"
WINDOW = 24
CTA_HINTS = ("empty_cta(", "empty_state_with_cta", "Button::new(", "build-copy-command")


def main() -> int:
    lines = TARGET.read_text(encoding="utf-8").splitlines()
    missing = []
    checked = cta = explained = 0
    for i, line in enumerate(lines, 1):
        if "kit::empty_state(" not in line:
            continue
        checked += 1
        window = "\n".join(lines[max(0, i - WINDOW): i + WINDOW])
        if any(hint in window for hint in CTA_HINTS):
            cta += 1
        elif "// no-cta:" in window:
            explained += 1
        else:
            missing.append(f"{TARGET.relative_to(ROOT)}:{i}: {line.strip()[:80]}")
    if missing:
        print("empty-state CTA: FAILED (dead-end empty state without an action or reason)")
        for item in missing:
            print("  " + item)
        return 1
    print(f"empty-state CTA: OK ({checked} empty states: "
          f"{cta} with CTA, {explained} with an explicit reason)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
