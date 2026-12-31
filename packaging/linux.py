#!/usr/bin/env python3
"""Create a relocatable Linux KStudio tarball."""

from __future__ import annotations

import platform
import os
import shutil
import tarfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
BINARY_CANDIDATES = (BUILD / "kstudio", BUILD / "kstudio.exe")


def main() -> int:
    requested_binary = os.environ.get("KSTUDIO_BINARY", "").strip()
    binary = Path(requested_binary) if requested_binary else None
    if binary is not None and not binary.is_file():
        raise SystemExit(f"KSTUDIO_BINARY does not point to a file: {binary}")
    binary = binary or next((path for path in BINARY_CANDIDATES if path.is_file()), None)
    if binary is None:
        raise SystemExit("Missing build/kstudio. Run `make build` first.")
    arch = platform.machine().lower() or "unknown"
    bundle = BUILD / f"KStudio-linux-{arch}"
    if bundle.exists():
        shutil.rmtree(bundle)
    (bundle / "bin").mkdir(parents=True)
    shutil.copy2(binary, bundle / "bin" / "kstudio")
    (bundle / "bin" / "kstudio").chmod(0o755)
    applications = bundle / "share" / "applications"
    applications.mkdir(parents=True)
    (applications / "kstudio.desktop").write_text(
        "[Desktop Entry]\n"
        "Type=Application\n"
        "Name=KStudio\n"
        "Comment=Pure-K code editor\n"
        "Exec=kstudio %F\n"
        "Icon=kstudio\n"
        "Terminal=false\n"
        "Categories=Development;TextEditor;\n",
        encoding="utf-8",
    )
    icon = ROOT / "assets" / "kstudio.png"
    if icon.is_file():
        icon_dir = bundle / "share" / "icons" / "hicolor" / "1024x1024" / "apps"
        icon_dir.mkdir(parents=True)
        shutil.copy2(icon, icon_dir / "kstudio.png")
    (bundle / "README.txt").write_text(
        "KStudio Pure-K code editor\n\n"
        "Run bin/kstudio. A Vulkan-capable SDL3 backend and GPU driver are\n"
        "required for the Linux graphics path. Provide X11 or Wayland plus\n"
        "xkbcommon development/runtime support on the host.\n"
        "The bundle does not vendor system graphics libraries.\n",
        encoding="utf-8",
    )
    archive = BUILD / f"KStudio-linux-{arch}.tar.gz"
    if archive.exists():
        archive.unlink()
    with tarfile.open(archive, "w:gz") as output:
        output.add(bundle, arcname=bundle.name)
    print(f"Packaged {archive}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
