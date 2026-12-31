#!/usr/bin/env python3
"""Give each test binary a disposable user profile and temporary workspace."""
from __future__ import annotations

import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def isolated_env(home: Path) -> dict[str, str]:
    """Preserve executable discovery while excluding credentials and user preferences."""
    keep = ("PATH", "USER", "LOGNAME", "LANG", "LC_ALL", "DEVELOPER_DIR", "SDKROOT",
            "KSTUDIO_LIVE_OPENVSX", "KSTUDIO_EXTENSION_INTERACTION", "SYSTEMROOT", "WINDIR", "COMSPEC", "PATHEXT")
    env = {key: os.environ[key] for key in keep if key in os.environ}
    tmp = home / "tmp"
    tmp.mkdir()
    profile = home / "kstudio"
    profile.mkdir()
    marketplace = home / "marketplace"
    marketplace.mkdir()
    env.update(
        HOME=str(home), USERPROFILE=str(home), TMPDIR=str(tmp), TEMP=str(tmp), TMP=str(tmp),
        PWD=str(ROOT), KSTUDIO_DATA_DIR=str(profile), KSTUDIO_HOME_OVERRIDE=str(marketplace),
        KSTUDIO_DISABLE_AUTO_UPDATE="1", GIT_CONFIG_NOSYSTEM="1", GIT_TERMINAL_PROMPT="0",
    )
    return env


def main() -> int:
    if len(sys.argv) < 2:
        raise SystemExit("Usage: run_isolated.py TEST_BINARY [ARGS...]")
    with tempfile.TemporaryDirectory(prefix="kstudio-run-") as home:
        return subprocess.run(sys.argv[1:], cwd=ROOT, env=isolated_env(Path(home))).returncode


if __name__ == "__main__":
    raise SystemExit(main())
