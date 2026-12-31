#!/usr/bin/env python3
"""Launch the packaged KStudio desktop application with full macOS bundle identity."""

import os
from pathlib import Path
import subprocess
import sys

BUILD = Path(__file__).resolve().parents[1] / "build"


def main() -> int:
    args = sys.argv[1:]
    if sys.platform == "darwin":
        exe = BUILD / "KStudio.app/Contents/MacOS/KStudio"
        if exe.is_file():
            os.execv(str(exe), [str(exe), *args])
    candidates = (
        (BUILD / "kstudio.exe", BUILD / "kstudio")
        if sys.platform == "win32"
        else (BUILD / "kstudio", BUILD / "kstudio.exe")
    )
    exe = next((candidate for candidate in candidates if candidate.is_file()), None)
    if exe is None:
        raise SystemExit("Missing KStudio binary. Run `make build` first.")
    return subprocess.call([str(exe), *args])


if __name__ == "__main__":
    raise SystemExit(main())
