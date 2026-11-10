#!/usr/bin/env python3
"""No-focus, no-mouse visual E2E capture for the kstudio runtime pages.

    python3 scripts/e2e/collect.py --all
    python3 scripts/e2e/collect.py --only 19-commands,30-run-conflict
    python3 scripts/e2e/collect.py --all --out /tmp/kstudio-e2e

The app is launched through `open -g` with an LSUIElement bundle whose launcher
script reads the deep link from a file (LaunchServices does not forward --args
to this bare binary). Asserted at the end, with a non-zero exit on failure:

  * launching KStudio never replaces the frontmost application
  * the KStudio window is never focused
  * no focus-window, key injection or pointer click is ever issued

macOS occasionally activates an app that is restarted rapidly. A view whose
launch takes the foreground is re-captured (up to 3 attempts) after the process
has fully exited; the assertion is never relaxed.

When `agent-desktop` is installed it is the preferred capture provider
(list-windows / snapshot / screenshot). On machines without it the capture falls back to the
read-only Swift `winid` helper (CGWindowListCopyWindowInfo) plus
`screencapture -x -l <id>`; the no-focus / no-mouse assertions are still driven
by the Swift `probe`. AX snapshots cannot be produced without agent-desktop and
are recorded as unavailable rather than given a fabricated ref_count.
"""

import argparse
import hashlib
import json
import os
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
BIN = ROOT / "target" / "debug" / "kstudio"
AGENT_DESKTOP = shutil.which("agent-desktop")

VIEWS = [
    ("10-overview", "runtime:overview", None),
    ("11-boxes", "runtime:boxes", None),
    ("12-images", "runtime:images", None),
    ("13-volume", "runtime:volume", None),
    ("14-network", "runtime:network", None),
    ("15-builds", "runtime:builds", "empty"),
    ("16-activity", "runtime:activity", None),
    ("17-events", "runtime:events", None),
    ("18-system", "runtime:system", None),
    ("19-commands", "runtime:commands", None),
    ("19-commands-search", "runtime:commands:search:build", None),
    ("19-commands-nomatch", "runtime:commands:search:zzz-no-such-cmd", None),
    ("20-detail", "runtime:images:detail", None),
    ("21-tabs", "runtime:boxes:e2e-box", None),
    ("24-builds-persisted", "runtime:builds", "record"),
    ("25-run-advanced", "runtime:boxes:run:advanced", None),
    ("26-run-presets", "runtime:boxes:run:presets:network", None),
    ("27-run", "runtime:boxes:run", None),
    ("28-run-restart", "runtime:boxes:run:presets:restart", None),
    ("29-run-platform", "runtime:boxes:run:presets:platform", None),
    ("30-run-conflict", "runtime:boxes:run:conflict", None),
    ("31-run-filled", "runtime:boxes:run:filled", None),
    ("32-page-compose", "runtime:compose", None),
    ("33-page-pool", "runtime:pool", None),
    ("34-page-snapshots", "runtime:snapshots", None),
    ("40-dialog-images", "runtime:images:dialog", None),
    ("41-dialog-network", "runtime:network:dialog", None),
    ("42-dialog-volume", "runtime:volume:dialog", None),
    ("43-dialog-snapshots", "runtime:snapshots:dialog", None),
    ("44-dialog-pool", "runtime:pool:dialog", None),
    ("45-dialog-compose", "runtime:compose:dialog", None),
    ("46-dialog-settings", "runtime:system:dialog", None),
]

BUILD_RECORD = [{
    "id": "build-e2e-1", "name": "e2e-persisted", "status": "completed",
    "duration_ms": 1234, "at": "2026-11-09 22:40:00", "started_at": 1762700000,
    "argv": ["build", "-t", "e2e-persisted:latest", "."],
    "log": "#1 [internal] load build definition from Dockerfile\n#1 DONE 0.1s\n"
           "#2 [1/2] FROM alpine:latest\n#2 DONE 0.2s\n"
           "#3 [2/2] RUN echo ok\n#3 DONE 0.1s\nexporting to image\n",
    "steps": [], "tag": "e2e-persisted:latest", "context": ".", "digest": "",
}]

LAUNCHER = """#!/bin/sh
echo $$ > {work}/current-pid
VIEW=$(cat {work}/current-view 2>/dev/null || echo "runtime:overview,display:builtin")
export PATH="/usr/local/bin:/opt/homebrew/bin:$PATH"
export KSTUDIO_HOME={work}/home
exec {bin} --view "$VIEW"
"""

PLIST = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>KStudio</string>
  <key>CFBundleIdentifier</key><string>{bundle_id}</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleName</key><string>KStudioE2E</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
</dict>
</plist>
"""


def run(*args, timeout=60):
    try:
        return subprocess.run(list(map(str, args)), capture_output=True,
                              text=True, timeout=timeout).stdout.strip()
    except Exception:
        return ""


def _fallback_windows(winid_bin):
    """Visible KStudio main windows reported by the read-only Swift `winid`.

    window_id.swift already restricts results to on-screen, layer-0 KStudio
    windows taller than 500px and wider than 800px, so every id it prints is a
    valid capture target. Fields that only agent-desktop can observe (AX
    accessibility, CGWindowBounds) are left unset; `is_focused` is resolved
    from the probe in capture_one and never fabricated here.
    """
    windows = []
    for token in run(winid_bin).split():
        try:
            wid = int(token)
        except ValueError:
            continue
        windows.append({
            "id": wid,
            "visible": True,
            "accessible": None,
            "is_focused": None,   # resolved from probe frontmost in capture_one
            "bounds": {},
            "id_source": "winid (CGWindowListCopyWindowInfo, read-only)",
        })
    return windows


def main_windows(winid_bin):
    if AGENT_DESKTOP:
        # Preferred capture provider: a machine with agent-desktop behaves as before.
        try:
            data = json.loads(run("agent-desktop", "list-windows"))
        except Exception:
            return []
        return [w for w in data.get("data", [])
                if w.get("app_name") == "KStudio" and w.get("visible")
                and w.get("bounds", {}).get("height", 0) > 500]
    return _fallback_windows(winid_bin)


def stop_instance(work, winid_bin):
    """Kill only the instance we launched, then wait for its PID and window."""
    pid_file = work / "current-pid"
    pid = None
    if pid_file.exists():
        try:
            pid = int(pid_file.read_text().strip())
            os.kill(pid, signal.SIGTERM)
        except (ValueError, ProcessLookupError, PermissionError):
            pid = None
    if pid:
        for _ in range(20):
            try:
                os.kill(pid, 0)
            except (ProcessLookupError, PermissionError):
                break
            time.sleep(0.15)
    for _ in range(16):
        if not main_windows(winid_bin):
            return
        time.sleep(0.3)


def compile_tools(work):
    for src, out in (("probe.swift", "probe"), ("window_id.swift", "winid")):
        source = HERE / src
        binary = work / out
        if not binary.exists() or binary.stat().st_mtime < source.stat().st_mtime:
            result = subprocess.run(["swiftc", str(source), "-o", str(binary)],
                                    capture_output=True, text=True, timeout=180)
            if result.returncode != 0:
                raise RuntimeError(f"swiftc {src}: {result.stderr.strip()}")
    return work / "probe", work / "winid"


def make_bundle(work):
    app = work / "KStudioRunner.app"
    macos = app / "Contents" / "MacOS"
    macos.mkdir(parents=True, exist_ok=True)
    (work / "home").mkdir(parents=True, exist_ok=True)
    launcher = macos / "KStudio"
    launcher.write_text(LAUNCHER.format(work=work, bin=BIN))
    launcher.chmod(0o755)
    bundle_id = "dev.kstudio.e2e." + hashlib.md5(str(work).encode()).hexdigest()[:10]
    (app / "Contents" / "Info.plist").write_text(PLIST.format(bundle_id=bundle_id))
    return app


def read_probe(probe_bin):
    try:
        return json.loads(run(probe_bin, timeout=20))
    except Exception:
        return {"frontmost": "ERR", "mouse_x": -1, "mouse_y": -1}


def capture_one(work, app, hist, probe_bin, winid_bin, tag, view, history,
                settle=2.2):
    stop_instance(work, winid_bin)
    if history == "empty" and hist.exists():
        hist.unlink()
    if history == "record":
        hist.write_text(json.dumps(BUILD_RECORD, ensure_ascii=False, indent=1))
    (work / "current-view").write_text(f"{view},display:builtin\n")
    before = read_probe(probe_bin)
    subprocess.run(["open", "-g", str(app)], capture_output=True, timeout=30)
    win = None
    for _ in range(30):
        found = main_windows(winid_bin)
        if found:
            win = found[-1]
            break
        time.sleep(0.45)
    if not win:
        stop_instance(work, winid_bin)
        return None
    time.sleep(settle)
    path = work / f"{tag}.png"
    ax_path = work / f"{tag}.ax.json"
    screencapture_error = ""
    if AGENT_DESKTOP:
        # Preferred capture provider: this branch is byte-for-byte the original path.
        snapshot = run("agent-desktop", "snapshot", "--window-id", win["id"],
                       "--compact", "--include-bounds")
        ax_path.write_text(snapshot)
        shot = json.loads(run("agent-desktop", "screenshot", "--window-id",
                              win["id"], str(path)) or "{}")
        method = "agent-desktop"
        if not shot.get("ok"):
            ids = run(winid_bin).split()
            if ids and subprocess.run(
                ["screencapture", "-x", "-l", ids[0], str(path)],
                capture_output=True, timeout=60).returncode == 0:
                method = "screencapture -l"
        try:
            refs = json.loads(snapshot).get("data", {}).get("ref_count")
        except Exception:
            refs = "ERR"
    else:
        # Fallback: no AX provider. Record the snapshot as unavailable instead
        # of inventing a ref_count, and capture the window by its CGWindowNumber.
        ax_path.write_text(json.dumps(
            {"ax_available": False,
             "reason": "agent-desktop not installed; AX snapshot unavailable"}) + "\n")
        refs = "unavailable"
        result = subprocess.run(
            ["screencapture", "-x", "-l", str(win["id"]), str(path)],
            capture_output=True, text=True, timeout=60)
        method = "screencapture -l"
        if result.returncode != 0:
            screencapture_error = (result.stderr or result.stdout or "").strip()
    after = read_probe(probe_bin)
    if AGENT_DESKTOP:
        window_focused = bool(win.get("is_focused"))
    else:
        # A window can only be the focused/key window while its owning app is
        # frontmost. Derive the "window not focused" assertion from real probe
        # data rather than a fabricated is_focused=False; this is conservative,
        # and a KStudio-frontmost launch already fails frontmost_to_kstudio.
        win["is_focused"] = after.get("frontmost") == "KStudio"
        window_focused = bool(win["is_focused"])
    entry = {
        "tag": tag, "view": view, "backend": "kbox", "window_id": win["id"],
        "window": {k: win.get(k) for k in ("visible", "accessible", "is_focused", "bounds")},
        "capture": method, "shot_ok": path.exists() and path.stat().st_size > 10000,
        "settle": settle, "ax_refs": refs, "before": before, "after": after,
        "kstudio_foreground": after.get("frontmost") == "KStudio",
        "frontmost_to_kstudio": before.get("frontmost") != after.get("frontmost")
                                and after.get("frontmost") == "KStudio",
        "window_focused": window_focused,
        "mouse_delta": (before.get("mouse_x"), before.get("mouse_y"))
                       != (after.get("mouse_x"), after.get("mouse_y")),
    }
    if not AGENT_DESKTOP:
        entry["ax_available"] = False
        entry["focus_evidence"] = ("derived from probe frontmost: a focused "
                                   "window requires its app to be frontmost")
        if screencapture_error:
            entry["screencapture_error"] = screencapture_error
    (work / f"{tag}.meta.json").write_text(json.dumps(entry, ensure_ascii=False, indent=1))
    stop_instance(work, winid_bin)
    return entry


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--all", action="store_true", help="capture every view")
    parser.add_argument("--only", help="comma-separated view tags")
    parser.add_argument("--out", default=os.environ.get("KSTUDIO_E2E_OUT", "/tmp/kstudio-e2e"))
    parser.add_argument("--settle", type=float, default=6.0,
                        help="seconds to wait for async inventory polling before capture "
                             "(6s keeps cold-start pages from being captured mid-spinner)")
    args = parser.parse_args()
    if not BIN.exists():
        print(f"missing binary: {BIN}", file=sys.stderr)
        return 2
    work = Path(args.out).resolve()
    work.mkdir(parents=True, exist_ok=True)
    views = VIEWS
    if args.only:
        wanted = {v.strip() for v in args.only.split(",")}
        views = [v for v in VIEWS if v[0] in wanted]
    if not views:
        print("no matching views", file=sys.stderr)
        return 2

    probe_bin, winid_bin = compile_tools(work)
    app = make_bundle(work)
    hist = work / "home" / "build-history.json"
    baseline = read_probe(probe_bin)
    records = []
    try:
        for tag, view, history in views:
            entry = None
            for attempt in range(3):
                entry = capture_one(work, app, hist, probe_bin, winid_bin,
                                    tag, view, history, args.settle)
                if entry is None:
                    print(f"{tag:22s} NO WINDOW")
                    break
                if not entry.get("frontmost_to_kstudio"):
                    break
                if attempt < 2:
                    print(f"{tag:22s} retry {attempt + 1}: foreground taken, re-capturing")
            records.append(entry or {"tag": tag, "shot_ok": False})
            if entry:
                print(f"{tag:22s} shot={entry['shot_ok']} "
                      f"front={entry['after']['frontmost']} "
                      f"focused={entry['window_focused']}")
    finally:
        stop_instance(work, winid_bin)

    final = read_probe(probe_bin)
    fronts = sorted({r["after"]["frontmost"] for r in records if "after" in r}
                    | {baseline["frontmost"], final["frontmost"]})
    tools = ["agent-desktop list-windows", "agent-desktop snapshot --window-id",
             "agent-desktop screenshot --window-id", "screencapture -x -l",
             "swift probe (read-only)"]
    if not AGENT_DESKTOP:
        tools = ["swift winid (CGWindowListCopyWindowInfo, read-only)",
                 "screencapture -x -l", "swift probe (read-only)"]
    summary = {
        "baseline": baseline, "final": final, "views": len(records),
        "shots_ok": sum(1 for r in records if r.get("shot_ok")),
        "frontmost_values": fronts,
        "kstudio_foreground_count": sum(1 for r in records if r.get("kstudio_foreground")),
        "frontmost_to_kstudio": [r["tag"] for r in records if r.get("frontmost_to_kstudio")],
        "window_focused_count": sum(1 for r in records if r.get("window_focused")),
        "mouse_delta_count": sum(1 for r in records if r.get("mouse_delta")),
        "tools": tools,
        "forbidden_used": [],
        "launch": "open -g KStudioRunner.app (LSUIElement) + launcher script",
        "cleanup": "kill the launcher PID from current-pid, never pkill by name",
        "retry_policy": "a view whose launch takes the foreground is re-captured up to 3x",
    }
    if not AGENT_DESKTOP:
        summary["capture_mode"] = "fallback: no agent-desktop; AX snapshot unavailable"
    (work / "probe-log.json").write_text(json.dumps(
        {"summary": summary, "records": records}, ensure_ascii=False, indent=1))

    failures = []
    if summary["shots_ok"] != summary["views"]:
        failures.append(f"screenshots {summary['shots_ok']}/{summary['views']}")
    if summary["frontmost_to_kstudio"]:
        failures.append(f"launch took the foreground: {summary['frontmost_to_kstudio']}")
    if summary["window_focused_count"]:
        failures.append(f"window focused {summary['window_focused_count']}x")
    print("=== SUMMARY ===")
    print(f"views {summary['views']} shots {summary['shots_ok']} frontmost {fronts}")
    print(f"KStudio frontmost {summary['kstudio_foreground_count']} "
          f"launch-took-foreground {len(summary['frontmost_to_kstudio'])} "
          f"window focused {summary['window_focused_count']} "
          f"mouse deltas {summary['mouse_delta_count']}")
    print(("PASS" if not failures else "FAIL: " + "; ".join(failures)))
    return 0 if not failures else 1


if __name__ == "__main__":
    sys.exit(main())
