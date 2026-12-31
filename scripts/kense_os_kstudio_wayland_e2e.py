"""Launch the locked pure-K IDE in a disposable Kense OS guest, one window at a time."""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from kense_os_frame import (AUDIT, BINARY, BUILD, FRAME, MANIFEST, PROJECT, RESIZED, RUN, digest,
                            primary_epoch, read_frame, source_digest, workbench_features)

OS = PROJECT.parent / "kense/os"


def save_surface(path, image) -> str:
    path.write_bytes(f"{image.width} {image.height}\n".encode() + image.tobytes("raw", "BGRA"))
    image.save(path.with_suffix(".png"))
    return digest(path)


def observe(state: Path, guest: subprocess.Popen, report: dict) -> None:
    deadline = time.monotonic() + 30
    while not (state / "status").exists():
        if guest.poll() is not None or time.monotonic() >= deadline:
            report["error"] = "guest startup timeout or early exit"
            return
        time.sleep(0.1)
    start = time.monotonic()
    (state / "app0.task").write_text("1\nkstudio\n")
    image = None
    active = None
    while guest.poll() is None and time.monotonic() - start < 120:
        time.sleep(0.25)
        app_status = state / "app0.out"
        if app_status.exists() and app_status.read_bytes() == b"0\n":
            report["error"] = "KStudio exited before workbench acceptance"
            return
        for surface in state.glob("app-surface-*"):
            try:
                windows = (surface / "windows").read_bytes()
                epoch = primary_epoch(windows)
                if not epoch:
                    continue
                title = (surface / f"title-0-{epoch}").read_bytes()
                if title != b"KStudio":
                    continue
                if active != (surface, epoch):
                    if active is not None:
                        report["error"] = "primary surface changed during the resize test"
                        return
                    image = None
                    active = (surface, epoch)
                    report.update(epoch=epoch, title="KStudio", windows=windows.decode().strip())
                    print("KStudio window", report["windows"], flush=True)
                path = surface / ("frame" if epoch == 1 else f"frame-0-{epoch}")
                data = path.read_bytes()
                # The guest publishes the next commit only after consumption.
                path.unlink()
                image = read_frame(data, image)
                if (surface / "windows").read_bytes() != windows:
                    image = None
                    continue
            except FileNotFoundError:
                continue
            report["frames"] += 1
            features = workbench_features(image)
            report.update(size=list(image.size), features=features,
                          elapsed_s=round(time.monotonic() - start, 3))
            print("SURFACE", report["frames"], report["elapsed_s"], image.size, features, flush=True)
            if not features["drawn"]:
                continue
            if "frame_sha256" not in report and image.size == (960, 640):
                report["frame_sha256"] = save_surface(FRAME, image)
                report["initial_size"] = list(image.size)
                report["initial_elapsed_s"] = report["elapsed_s"]
                # Event 20 configures the primary window in the guest. Wait
                # for a newly rendered frame from the same Wayland role.
                staged = surface / "resize.tmp"
                staged.write_text("20 1024 768")
                staged.replace(surface / "event-0")
            elif "frame_sha256" in report and image.size == (1024, 768):
                report["resized_sha256"] = save_surface(RESIZED, image)
                return
    report["error"] = ("no redrawn 1024x768 window" if "frame_sha256" in report
                       else "no complete editor frame in 120s or guest exited")
    for path in state.glob("app0.*"):
        if path.is_file() and path.stat().st_size < 8192:
            print(path.name, path.read_bytes()[:512], flush=True)


def main() -> int:
    AUDIT.mkdir(parents=True, exist_ok=True)
    report = {"status": "blocked", "frames": 0}
    RUN.write_text(json.dumps(report))
    build = json.loads(BUILD.read_text())
    with tempfile.TemporaryDirectory(prefix="kstudio-native-wayland-") as tmp:
        root = Path(tmp)
        state, apps, linux = (root / name for name in ("state", "apps", "Linux"))
        for directory in (state, apps, linux):
            directory.mkdir()
        entry = Path(shutil.copy(BINARY, apps / "kense-kstudio.kelf"))
        manifest = Path(shutil.copy(MANIFEST, apps / MANIFEST.name))
        report.update(binary_sha256=digest(entry), source_sha256=source_digest(), manifest_sha256=digest(manifest))
        if any(report[key] != build.get(key) for key in ("binary_sha256", "source_sha256")):
            raise SystemExit("stale KStudio build, rebuild the Kense OS application")
        env = dict(os.environ, KENSE_OS_APPS_DIR=str(apps),
                   KENSE_OS_WAYLAND_ROOT=str(OS / "build/wayland/root"),
                   KENSE_OS_CONFIG_DIR=str(root / "config"))
        guest = subprocess.Popen([sys.executable, "-B", str(OS / "src/infrastructure/guest.py"),
                                  str(state), str(os.getpid()), str(linux)], env=env)
        try:
            observe(state, guest, report)
        except (ValueError, OSError) as exc:
            report["error"] = str(exc)
        finally:
            (state / "stop").touch()
            try:
                report["guest_exit"] = guest.wait(timeout=30)
            except subprocess.TimeoutExpired:
                guest.kill()
                report["guest_exit"] = guest.wait()
                report["error"] = "guest stop timeout"
        if report.get("resized_sha256") and report["guest_exit"] == 0 and "error" not in report:
            report["status"] = "pass"
        RUN.write_text(json.dumps(report, indent=2) + "\n")
    print(json.dumps(report), flush=True)
    return 0 if report["status"] == "pass" else 7


if __name__ == "__main__":
    raise SystemExit(main())
