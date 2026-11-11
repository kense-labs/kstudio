#!/usr/bin/env python3
"""Every user-facing clipboard action must give visible feedback.

A copy button whose only effect is on the system clipboard leaves the user
wondering whether the click registered. Call sites must be followed (within
the same handler) by `notify_user` / `notify_hint` / `set_notice` or the
shared `toast::toast` bridge.

Exempt:
  * native text-field cut/copy (`src/ui/input.rs`) and terminal copy/paste
    (`src/ui/terminal/mod.rs`) -- the OS-level interaction is self-evident;
  * the clipboard *sync* in `root.rs`, which is not a button at all (detected
    by `clipboard_seen` / `share_clipboard` in the surrounding handler).
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UI = ROOT / "src" / "ui"

NATIVE = {"input.rs", "mod.rs"}  # mod.rs only under src/ui/terminal/
FEEDBACK = re.compile(r"notify_user|notify_hint|set_notice|toast::toast")


def exempt(path: Path, window: str) -> bool:
    rel = path.relative_to(ROOT / "src" / "ui").as_posix()
    if rel == "input.rs" or rel == "terminal/mod.rs":
        return True
    if rel == "root.rs" and ("clipboard_seen" in window or "share_clipboard" in window):
        return True
    return False


def main() -> int:
    missing = []
    checked = 0
    for path in sorted(UI.rglob("*.rs")):
        lines = path.read_text(encoding="utf-8").splitlines()
        for i, line in enumerate(lines, 1):
            if "write_to_clipboard" not in line:
                continue
            window = "\n".join(lines[max(0, i - 10): i + 7])
            if exempt(path, window):
                continue
            checked += 1
            if not FEEDBACK.search(window):
                missing.append(f"{path.relative_to(ROOT)}:{i}: {line.strip()[:80]}")
    if missing:
        print("copy feedback: FAILED (clipboard action without a toast)")
        for item in missing:
            print("  " + item)
        return 1
    print(f"copy feedback: OK ({checked} user-facing clipboard actions, "
          f"every one reports back)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
