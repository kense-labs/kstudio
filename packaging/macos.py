#!/usr/bin/env python3
"""Package KStudio.app on macOS with KStudio's official icon (Assets.car + KStudio.icns)."""

from pathlib import Path
import plistlib
import shutil
import subprocess

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
ASSETS = ROOT / "assets"
APP = BUILD / "KStudio.app"
CONTENTS = APP / "Contents"
MACOS = CONTENTS / "MacOS"
RESOURCES = CONTENTS / "Resources"


def build_icon(resources: Path) -> dict:
    # KWork's compiled catalog exposes KCode as its internal AppIcon name.
    # Keeping its ICNS fallback also preserves the small, hand-trimmed sizes.
    for name in ("Assets.car", "KStudio.icns", "KStudioTemplate.png", "KStudioTemplate@2x.png"):
        shutil.copy2(ROOT / "packaging/macos" / name, resources / name)
    return {"CFBundleIconFile": "KStudio.icns", "CFBundleIconName": "KCode"}


def main() -> None:
    binary = BUILD / "kstudio"
    if not binary.is_file():
        raise SystemExit(f"Missing binary: {binary}. Run `make build` first.")

    MACOS.mkdir(parents=True, exist_ok=True)
    RESOURCES.mkdir(parents=True, exist_ok=True)

    target_bin = MACOS / "KStudio"
    tmp_bin = MACOS / "KStudio.new"
    shutil.copy2(binary, tmp_bin)
    tmp_bin.chmod(0o755)
    tmp_bin.replace(target_bin)

    icon_plist = build_icon(RESOURCES)

    # The images and lookup tables are embedded in the executable.
    notices = RESOURCES / "licenses" / "material-icons"
    notices.mkdir(parents=True, exist_ok=True)
    for name in ("NOTICE.txt", "LICENSE-klang.txt", "SOURCES.md"):
        shutil.copy2(ASSETS / "material-icons" / name, notices / name)

    # Bundle Pure-K On-Demand JS Extension Host script into Contents/Resources/exthost/
    exthost_src = ASSETS / "exthost" / "kstudio_exthost.mjs"
    if exthost_src.is_file():
        exthost_dst_dir = RESOURCES / "exthost"
        exthost_dst_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy2(exthost_src, exthost_dst_dir / "kstudio_exthost.mjs")

    info = {
        "CFBundleName": "KStudio",
        "CFBundleDisplayName": "KStudio",
        "CFBundleExecutable": "KStudio",
        "CFBundleIdentifier": "com.kense.kstudio",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "0.3.35",
        "CFBundleVersion": "1.150.5",
        "LSMinimumSystemVersion": "13.0",
        "NSHighResolutionCapable": True,
        "NSRequiresAquaSystemAppearance": False,
        "NSSupportsAutomaticGraphicsSwitching": True,
    }
    info.update(icon_plist)
    (CONTENTS / "Info.plist").write_bytes(plistlib.dumps(info))

    subprocess.run(["codesign", "--force", "--sign", "-", str(APP)], check=True)
    APP.touch()
    print(f"Packaged {APP} cleanly (icon={icon_plist.get('CFBundleIconFile')}, Assets.car={(RESOURCES / 'Assets.car').is_file()})")


if __name__ == "__main__":
    main()
