"""Launch the packaged IDE at every zoom preset and verify the real GPU viewport."""
import json
import re
import subprocess
import tempfile
from pathlib import Path

from run_isolated import ROOT, isolated_env

APP = ROOT / "build/KStudio.app/Contents/MacOS/KStudio"


def check_zoom(percent: int) -> None:
    with tempfile.TemporaryDirectory(prefix="kstudio-zoom-") as directory:
        home = Path(directory)
        env = isolated_env(home)
        prefs = Path(env["KSTUDIO_DATA_DIR"]) / "desktop.json"
        prefs.write_text(json.dumps({"version": 1, "window.zoomPercent": percent}))
        capture = home / "workbench.png"
        env.update(KSTUDIO_SCREENSHOT_PATH=str(capture), KSTUDIO_SCREENSHOT_WIDTH="1024",
                   KSTUDIO_SCREENSHOT_HEIGHT="768", KSTUDIO_TRACE_STARTUP="1")
        result = subprocess.run([APP, "--ide", "--zh", "--skip-splash"], cwd=ROOT,
                                env=env, capture_output=True, text=True, timeout=45)
        sizes = re.findall(r"KStudio logical size (\d+)x(\d+)", result.stderr)
        if result.returncode or not sizes or not capture.is_file():
            raise RuntimeError(f"Startup failed at {percent}%\n{result.stderr[-1000:]}")
        width, height = map(int, sizes[-1])
        if abs(width - 102400 / percent) > 1 or abs(height - 76800 / percent) > 1:
            raise RuntimeError(f"Incorrect viewport at {percent}% ({width}×{height})")
        with capture.open("rb") as png:
            if png.read(8) != b"\x89PNG\r\n\x1a\n":
                raise RuntimeError(f"Invalid GPU screenshot at {percent}%")
        print(f"PASS {percent}% at {width}×{height} logical pixels")


if __name__ == "__main__":
    for level in range(80, 151, 10):
        check_zoom(level)
