"""Exercise a pinned VSIX offline and reject any new per-file fallback."""
from __future__ import annotations

import argparse
from pathlib import Path
import re
import subprocess
import tempfile

from agent_desktop_ax_e2e import stage_vscode_icons
from run_isolated import ROOT, isolated_env


# Test data only. The IDE has no pack-specific rendering rules.
# Even empty script/link elements remain outside the static image subset.
KNOWN_FALLBACKS = {
    f"file_type_{key}.svg" for key in (
        "affinity", "alchemy", "electron", "gimp", "nushell", "polyglot", "vvvvvv", "xaml",
    )
}


def check_report(report: str, assets: set[str]) -> None:
    failures = re.findall(r"^Fallback: (.+)$", report, re.M)
    painted = re.findall(r"^VisibleIcon: (.+)$", report, re.M)
    if len(assets) != 1664 or not KNOWN_FALLBACKS <= assets:
        raise ValueError("Incomplete or unexpected VSCode Icons 13.0.0 asset set")
    if re.search(r"^Transparent:", report, re.M):
        raise ValueError("Unexpected transparent artwork")
    if set(failures) != KNOWN_FALLBACKS:
        raise ValueError(f"Unexpected fallback change: {sorted(set(failures) ^ KNOWN_FALLBACKS)}")
    if len(failures) + len(painted) != len(assets) or set(failures + painted) != assets:
        raise ValueError("Missing, duplicate or unknown artwork in inspection report")
    visible = len(painted)
    if report.splitlines()[-2:] != [f"{key} {visible} of {len(assets)} external icons" for key in ("Decoded", "Visible")]:
        raise ValueError("Missing or inconsistent decoded or visible pixel count")
    print(f"PASS {visible} visible icons, {len(failures)} known fallbacks, no new fallbacks")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vsix", type=Path)
    args = parser.parse_args()
    vsix = args.vsix.resolve(strict=True)
    with tempfile.TemporaryDirectory(prefix="kstudio-icons-") as tmp:
        home = Path(tmp)
        # Stage only the static files, validating the VSIX digest first.
        icons = stage_vscode_icons(vsix, home)
        env = isolated_env(home)
        subprocess.run([ROOT / "build/installed_icons_test", vsix], cwd=ROOT, env=env, check=True)
        for test, flags in (("icon_artwork_test", []), ("icon_blend_test", []), ("icon_filters_test", ["--inspect"])):
            subprocess.run([ROOT / "build" / test, *flags, icons], cwd=ROOT, env=env, check=True)
        result = subprocess.run([ROOT / "build/icon_assets_test", "--inspect", icons],
                                cwd=ROOT, env=env, stdout=subprocess.PIPE, text=True, check=True)
        check_report(result.stdout, {path.name for path in icons.glob("*.svg")})
        for line in result.stdout.splitlines():
            if not line.startswith("VisibleIcon: "):
                print(line)


if __name__ == "__main__":
    main()
