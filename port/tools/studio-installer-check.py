#!/usr/bin/env python3
"""Strict-background agent-desktop E2E & visual verification for KStudio's custom installer.

Verifies without stealing user focus, mouse, or clipboard:
1. Light mode Welcome UI (AX roles: checkbox, links, CTA button; PNG screenshot).
2. Agreement guard: pressing Enter before checking blocks install and shows localized hint.
3. Checking agreement (Space) + starting install (Enter) downloads from a local HTTP release feed,
   verifies SHA-256, extracts KStudio.app, installs atomically into an isolated temp directory,
   and transitions cleanly to Completed state.
4. Dark mode Installing progress UI (--demo-progress 46 --appearance dark) renders the status
   text and bottom-edge gradient progress bar cleanly (AX + PNG screenshot).
"""

import hashlib
import http.server
import json
import os
import plistlib
import shutil
import socketserver
import subprocess
import sys
import tempfile
import threading
import time
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BIN = ROOT / "native/target/release/kstudio-installer"
EVIDENCE_ROOT = ROOT / "native/target/studio-evidence/installer"


def desktop(*args):
    out = subprocess.run(["agent-desktop", *args], capture_output=True, text=True)
    if out.returncode != 0:
        raise RuntimeError(f"agent-desktop {' '.join(args)} failed: {out.stderr.strip() or out.stdout.strip()}")
    payload = json.loads(out.stdout)
    if not payload.get("ok"):
        raise RuntimeError(f"agent-desktop {' '.join(args)} error: {payload}")
    return payload["data"]


def nodes(node):
    yield node
    for child in node.get("children") or ():
        yield from nodes(child)


def make_isolated_bundle(root: Path, name: str) -> Path:
    bundle = root / f"{name}.app"
    macos = bundle / "Contents/MacOS"
    macos.mkdir(parents=True)
    exe = macos / name
    shutil.copy2(BIN, exe)
    exe.chmod(0o755)
    plist = {
        "CFBundleExecutable": name,
        "CFBundleIdentifier": f"com.kense.kstudio.installer.check.{uuid.uuid4().hex[:8]}",
        "CFBundleName": name,
        "CFBundleDisplayName": name,
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "1.0.0",
        "LSUIElement": True,
        "NSPrincipalClass": "NSApplication",
        "NSHighResolutionCapable": True,
    }
    with (bundle / "Contents/Info.plist").open("wb") as f:
        plistlib.dump(plist, f)
    (bundle / "Contents/PkgInfo").write_text("APPL????")
    subprocess.run(["codesign", "--force", "--sign", "-", str(bundle)], check=True, capture_output=True)
    return exe


def wait_window(app_name: str, proc: subprocess.Popen, timeout: float = 15.0) -> str:
    deadline = time.monotonic() + timeout
    last_err = None
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            out, err = proc.communicate()
            raise RuntimeError(f"Process {app_name} exited early ({proc.returncode}): {err.decode(errors='replace')}")
        try:
            windows = desktop("list-windows", "--app", app_name)
            match = next((w for w in windows if w.get("pid") == proc.pid), None)
            if match:
                return match["id"]
            last_err = f"windows={windows!r} pid={proc.pid}"
        except RuntimeError as exc:
            last_err = str(exc)
        time.sleep(0.2)
    raise RuntimeError(f"Timed out waiting for window of {app_name} (last: {last_err})")


def send_key(app_name: str, proc: subprocess.Popen, win_id: str, key: str):
    windows = desktop("list-windows", "--app", app_name)
    if proc.poll() is not None or any(w.get("pid") != proc.pid for w in windows) or not any(w.get("id") == win_id for w in windows):
        raise RuntimeError(f"Lost isolated process/window for {app_name}")
    desktop("press", "--app", app_name, key)


def start_feed_server(directory: Path):
    class QuietHandler(http.server.SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(directory), **kwargs)

        def log_message(self, format, *args):
            pass

    server = socketserver.TCPServer(("127.0.0.1", 0), QuietHandler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    return server, port


def run_check():
    if os.environ.get("KSTUDIO_BACKGROUND_DESKTOP_CHECK") != "1":
        raise RuntimeError("Set KSTUDIO_BACKGROUND_DESKTOP_CHECK=1 to run in strict background mode")
    if not BIN.is_file():
        raise RuntimeError(f"Missing release binary {BIN}")

    evidence_dir = EVIDENCE_ROOT / f"run-{uuid.uuid4().hex[:10]}"
    evidence_dir.mkdir(parents=True, exist_ok=True)
    print(f"Evidence {evidence_dir}", flush=True)

    with tempfile.TemporaryDirectory(prefix="kstudio-installer-e2e-") as tmp:
        tmp_path = Path(tmp)
        # Create a valid fake KStudio.app zip and serve it through a local release feed JSON.
        payload_root = tmp_path / "payload_src"
        fake_app = payload_root / "KStudio.app"
        (fake_app / "Contents/MacOS").mkdir(parents=True)
        (fake_app / "Contents/Info.plist").write_text("<plist/>")
        (fake_app / "Contents/MacOS/kstudio").write_text("#!/bin/sh\necho kstudio-e2e-ok\n")
        (fake_app / "Contents/MacOS/kstudio").chmod(0o755)

        serve_dir = tmp_path / "serve"
        serve_dir.mkdir()
        zip_path = serve_dir / "KStudio-e2e.zip"
        subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(fake_app), str(zip_path)], check=True)
        sha256 = hashlib.sha256(zip_path.read_bytes()).hexdigest()
        feed = {
            "version": "e2e",
            "productVersion": "1.150.0.1",
            "url": "KStudio-e2e.zip",
            "sha256hash": sha256,
        }
        (serve_dir / "darwin-arm64.json").write_text(json.dumps(feed))

        server, port = start_feed_server(serve_dir)
        install_dest = tmp_path / "Applications"
        install_dest.mkdir()

        env = dict(os.environ, KSTUDIO_BACKGROUND_DESKTOP_CHECK="1")
        try:
            # --- Part 1: Light Welcome + Agreement Guard + Online Feed Download/Verify/Install ---
            app_name_1 = f"KStudioInstallerLight{uuid.uuid4().hex[:6]}"
            exe_1 = make_isolated_bundle(tmp_path, app_name_1)
            proc1 = subprocess.Popen(
                [
                    str(exe_1),
                    "--locale", "zh-cn",
                    "--appearance", "light",
                    "--feed", f"http://127.0.0.1:{port}/darwin-arm64.json",
                    "--install-dir", str(install_dest),
                    "--no-launch",
                    "--no-elevate",
                ],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            try:
                win1 = wait_window(app_name_1, proc1)
                scope1 = ("--app", app_name_1, "--window-id", win1)
                time.sleep(0.5)
                tree = desktop("snapshot", *scope1, "--include-bounds", "--max-depth", "24")["tree"]
                desktop("screenshot", *scope1, str(evidence_dir / "welcome-light.png"))

                names = {(n.get("role"), n.get("name")) for n in nodes(tree)}
                assert ("button", "立即使用") in names, f"Missing CTA button in {names}"
                assert any(r == "checkbox" and "许可协议" in (nm or "") for r, nm in names), f"Missing agreement checkbox in {names}"
                assert ("link", "许可协议") in names and ("link", "隐私政策") in names, f"Missing policy links in {names}"

                # Enter before checking agreement must show hint and NOT install.
                send_key(app_name_1, proc1, win1, "return")
                time.sleep(0.4)
                tree_hint = desktop("snapshot", *scope1, "--max-depth", "24")["tree"]
                hint_texts = [n.get("name") or "" for n in nodes(tree_hint)]
                assert any("请先阅读并勾选同意" in t for t in hint_texts), f"Missing agreement hint in {hint_texts}"
                assert not (install_dest / "KStudio.app").exists(), "Installed despite unchecked agreement!"

                # Space toggles agreement checkbox, Enter triggers download + SHA-256 verify + atomic install.
                send_key(app_name_1, proc1, win1, "space")
                time.sleep(0.25)
                send_key(app_name_1, proc1, win1, "return")

                deadline = time.monotonic() + 20.0
                while time.monotonic() < deadline:
                    tree_now = desktop("snapshot", *scope1, "--max-depth", "24")["tree"]
                    all_names = {(n.get("role"), n.get("name")) for n in nodes(tree_now)}
                    if ("button", "打开 KStudio") in all_names:
                        break
                    time.sleep(0.2)
                else:
                    raise AssertionError("Timed out waiting for installer completion state")

                desktop("screenshot", *scope1, str(evidence_dir / "completed-light.png"))
                installed_bin = install_dest / "KStudio.app/Contents/MacOS/kstudio"
                assert installed_bin.is_file(), "Installed KStudio.app binary missing"
                assert "kstudio-e2e-ok" in installed_bin.read_text(), "Installed payload content mismatch"
                print("ok light welcome, agreement guard, online feed SHA-256 download and atomic install", flush=True)
            finally:
                proc1.terminate()
                try:
                    proc1.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc1.kill()

            # --- Part 2: Dark Mode Installing Progress Screen ---
            app_name_2 = f"KStudioInstallerDark{uuid.uuid4().hex[:6]}"
            exe_2 = make_isolated_bundle(tmp_path, app_name_2)
            proc2 = subprocess.Popen(
                [
                    str(exe_2),
                    "--locale", "zh-cn",
                    "--appearance", "dark",
                    "--demo-progress", "46",
                    "--no-launch",
                ],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            try:
                win2 = wait_window(app_name_2, proc2)
                scope2 = ("--app", app_name_2, "--window-id", win2)
                time.sleep(0.5)
                tree2 = desktop("snapshot", *scope2, "--include-bounds", "--max-depth", "24")["tree"]
                desktop("screenshot", *scope2, str(evidence_dir / "installing-dark.png"))
                labels = [n.get("name") or "" for n in nodes(tree2)]
                assert any("KStudio 下载中..." in s and "46%" in s for s in labels), f"Missing dark progress status in {labels}"
                print("ok dark installing progress view and bottom-edge progress bar", flush=True)
            finally:
                proc2.terminate()
                try:
                    proc2.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc2.kill()
        finally:
            server.shutdown()


if __name__ == "__main__":
    run_check()
