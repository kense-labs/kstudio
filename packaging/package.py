#!/usr/bin/env python3
"""Dispatch KStudio packaging to the current host platform.

The application binary and UI logic remain pure K. These wrappers only create
the native distribution format expected by each host.
"""

from __future__ import annotations

import platform
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def host_name() -> str:
    if sys.platform == "darwin":
        return "macos"
    if sys.platform == "win32":
        return "windows"
    if sys.platform.startswith("linux"):
        return "linux"
    return platform.system().lower()


def main() -> int:
    name = host_name()
    scripts = {
        "macos": ROOT / "packaging" / "macos.py",
        "linux": ROOT / "packaging" / "linux.py",
        "windows": ROOT / "packaging" / "windows.py",
    }
    script = scripts.get(name)
    if script is None:
        print(f"KStudio packaging does not support host platform {name!r}", file=sys.stderr)
        return 2
    return subprocess.call([sys.executable, str(script), *sys.argv[1:]], cwd=ROOT)


if __name__ == "__main__":
    raise SystemExit(main())
