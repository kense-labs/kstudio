#!/usr/bin/env python3
"""Create a relocatable Windows KStudio zip bundle."""

from __future__ import annotations

import platform
import os
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"


def main() -> int:
    requested_binary = os.environ.get("KSTUDIO_BINARY", "").strip()
    binary = Path(requested_binary) if requested_binary else None
    if binary is not None and not binary.is_file():
        raise SystemExit(f"KSTUDIO_BINARY does not point to a file: {binary}")
    candidates = (BUILD / "kstudio.exe", BUILD / "kstudio")
    binary = binary or next((path for path in candidates if path.is_file()), None)
    if binary is None:
        raise SystemExit("Missing build/kstudio.exe or build/kstudio. Run `make build` first.")
    arch = platform.machine().lower() or "unknown"
    bundle = BUILD / f"KStudio-windows-{arch}"
    if bundle.exists():
        shutil.rmtree(bundle)
    bundle.mkdir(parents=True)
    shutil.copy2(binary, bundle / "KStudio.exe")
    with (bundle / "README.txt").open("w", encoding="utf-8", newline="\r\n") as readme:
        readme.write("KStudio Pure-K code editor\r\n\r\nRun KStudio.exe.\r\n")
    archive = BUILD / f"KStudio-windows-{arch}"
    archive_path = shutil.make_archive(str(archive), "zip", root_dir=bundle.parent, base_dir=bundle.name)
    print(f"Packaged {archive_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
