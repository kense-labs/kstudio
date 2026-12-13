#!/usr/bin/env python3
"""Strict-background agent-desktop E2E & visual verification for KStudio's custom installer.

Runs 4 comprehensive scenarios without ever stealing user focus, mouse, or clipboard:
1. zh-CN Light + Online Feed + SHA-256 Failure -> Error UI -> Retry -> Atomic Upgrade (`old-v1` -> `new-v2`).
2. en-US Dark + Bundled Offline Payload Priority (succeeds offline even with unreachable `--feed`).
3. zh-CN Dark + Installing Progress Screen (`46%`, flush bottom-edge gradient progress bar).
4. en-US Light + Installing Progress Screen (`72%`, localized English progress label).

Verifies AX tree roles, non-zero in-window bounds, PNG integrity, Light vs Dark visual distinction,
atomic upgrade with zero temporary leftovers, and writes a SHA-256 `passed.json` evidence manifest.
"""

from __future__ import annotations

import hashlib
import http.server
import json
import os
import plistlib
import shutil
import socketserver
import struct
import subprocess
import sys
import tempfile
import threading
import time
import uuid
import zlib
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


def verify_png(path: Path) -> tuple[int, int, str]:
    data = path.read_bytes()
    if len(data) < 64 or data[:8] != b"\x89PNG\r\n\x1a\n" or not data.endswith(b"\x00\x00\x00\x00IEND\xaeB`\x82"):
        raise AssertionError(f"Corrupt or incomplete PNG: {path}")
    width, height = struct.unpack(">II", data[16:24])
    if width < 700 or height < 450:
        raise AssertionError(f"Unexpected installer screenshot dimensions {width}x{height} for {path}")
    return width, height, hashlib.sha256(data).hexdigest()


def png_mean_luma(path: Path) -> float:
    """Computes approximate mean luminance from an 8-bit RGB/RGBA PNG using stdlib zlib only."""
    data = path.read_bytes()
    pos = 8
    width = height = bit_depth = color_type = 0
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        ctype = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            width, height, bit_depth, color_type = struct.unpack(">IIBB", chunk[:10])
        elif ctype == b"IDAT":
            idat.extend(chunk)
        elif ctype == b"IEND":
            break
    if bit_depth != 8 or color_type not in (2, 6):
        raise AssertionError(f"Unsupported PNG format bit_depth={bit_depth} color_type={color_type}")
    bpp = 4 if color_type == 6 else 3
    raw = zlib.decompress(bytes(idat))
    stride = width * bpp
    prev = bytearray(stride)
    total = 0.0
    samples = 0
    # Sample interior rows (20%..80%) to ignore outer drop shadow transparency.
    y_start, y_end = height // 5, (height * 4) // 5
    x_start, x_end = width // 5, (width * 4) // 5
    idx = 0
    for y in range(height):
        flt = raw[idx]
        idx += 1
        row = bytearray(raw[idx:idx + stride])
        idx += stride
        if flt == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif flt == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif flt == 3:
            for i in range(stride):
                left = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif flt == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xFF
        if y_start <= y < y_end and (y % 8 == 0):
            for x in range(x_start, x_end, 8):
                o = x * bpp
                total += 0.299 * row[o] + 0.587 * row[o + 1] + 0.114 * row[o + 2]
                samples += 1
        prev = row
    return total / max(samples, 1)


def verify_control_bounds(tree: dict, expected_controls: list[tuple[str, str]]):
    win_bounds = tree.get("bounds")
    if not win_bounds:
        raise AssertionError("Window node missing bounds")
    wx, wy, ww, wh = win_bounds["x"], win_bounds["y"], win_bounds["width"], win_bounds["height"]
    found = list(nodes(tree))
    for role, needle in expected_controls:
        matches = [n for n in found if n.get("role") == role and needle in (n.get("name") or "")]
        if not matches:
            raise AssertionError(f"Missing AX control ({role!r}, *{needle!r}*)")
        b = matches[0].get("bounds")
        if not b or b["width"] <= 0 or b["height"] <= 0:
            raise AssertionError(f"AX control ({role!r}, {needle!r}) has invalid bounds: {b}")
        if b["x"] < wx - 2 or b["y"] < wy - 2 or b["x"] + b["width"] > wx + ww + 2 or b["y"] + b["height"] > wy + wh + 2:
            raise AssertionError(f"AX control ({role!r}, {needle!r}) overflows window {win_bounds}: {b}")


def make_isolated_bundle(root: Path, name: str, embedded_payload: Path | None = None) -> Path:
    bundle = root / f"{name}.app"
    macos = bundle / "Contents/MacOS"
    resources = bundle / "Contents/Resources"
    macos.mkdir(parents=True)
    resources.mkdir(parents=True)
    exe = macos / name
    shutil.copy2(BIN, exe)
    exe.chmod(0o755)
    if embedded_payload is not None:
        target = resources / ("KStudio.app" if embedded_payload.is_dir() else "payload.zip")
        if embedded_payload.is_dir():
            shutil.copytree(embedded_payload, target)
        else:
            shutil.copy2(embedded_payload, target)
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


def make_fake_kstudio_app(parent: Path, marker: str) -> Path:
    app = parent / "KStudio.app"
    (app / "Contents/MacOS").mkdir(parents=True, exist_ok=True)
    (app / "Contents/Info.plist").write_text("<plist/>")
    exe = app / "Contents/MacOS/kstudio"
    exe.write_text(f"#!/bin/sh\necho {marker}\n")
    exe.chmod(0o755)
    return app


def wait_window(app_name: str, proc: subprocess.Popen, timeout: float = 15.0) -> str:
    deadline = time.monotonic() + timeout
    last_err = None
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            _, err = proc.communicate()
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


def wait_ax(scope: tuple, predicate, timeout: float = 20.0, desc: str = "condition") -> dict:
    deadline = time.monotonic() + timeout
    last_tree = None
    while time.monotonic() < deadline:
        last_tree = desktop("snapshot", *scope, "--include-bounds", "--max-depth", "24")["tree"]
        if predicate(last_tree):
            return last_tree
        time.sleep(0.2)
    summary = [(n.get("role"), n.get("name")) for n in nodes(last_tree or {}) if n.get("name")]
    raise AssertionError(f"Timed out waiting for {desc}; last AX nodes: {summary}")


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


def stop_proc(proc: subprocess.Popen):
    proc.terminate()
    try:
        proc.wait(timeout=5)
    except subprocess.TimeoutExpired:
        proc.kill()


def run_check():
    if os.environ.get("KSTUDIO_BACKGROUND_DESKTOP_CHECK") != "1":
        raise RuntimeError("Set KSTUDIO_BACKGROUND_DESKTOP_CHECK=1 to run in strict background mode")
    if not BIN.is_file():
        raise RuntimeError(f"Missing release binary {BIN}")

    evidence_dir = EVIDENCE_ROOT / f"run-{uuid.uuid4().hex[:10]}"
    evidence_dir.mkdir(parents=True, exist_ok=True)
    print(f"Evidence {evidence_dir}", flush=True)
    captured_frames: dict[str, str] = {}

    def snap(scope: tuple, filename: str) -> Path:
        target = evidence_dir / filename
        desktop("screenshot", *scope, str(target))
        _, _, digest = verify_png(target)
        captured_frames[filename] = digest
        return target

    with tempfile.TemporaryDirectory(prefix="kstudio-installer-e2e-") as tmp:
        tmp_path = Path(tmp)
        payload_src = tmp_path / "payload_src"
        new_app = make_fake_kstudio_app(payload_src, "kstudio-e2e-v2")
        serve_dir = tmp_path / "serve"
        serve_dir.mkdir()
        zip_path = serve_dir / "KStudio-e2e.zip"
        subprocess.run(["/usr/bin/ditto", "-c", "-k", "--keepParent", str(new_app), str(zip_path)], check=True)
        valid_sha = hashlib.sha256(zip_path.read_bytes()).hexdigest()

        # Start with a deliberately mismatched SHA-256 to exercise Error UI + Retry recovery!
        feed_file = serve_dir / "darwin-arm64.json"
        feed_file.write_text(json.dumps({
            "version": "e2e-v2",
            "productVersion": "1.150.0.2",
            "url": "KStudio-e2e.zip",
            "sha256hash": "0" * 64,
        }))

        server, port = start_feed_server(serve_dir)
        env = dict(os.environ, KSTUDIO_BACKGROUND_DESKTOP_CHECK="1")
        try:
            # --- Scenario 1: zh-CN Light + Agreement Guard + SHA-256 Failure -> Retry -> Atomic Upgrade ---
            install_dest_1 = tmp_path / "Applications1"
            install_dest_1.mkdir()
            make_fake_kstudio_app(install_dest_1, "kstudio-old-v1")

            app_1 = f"KStudioInstLight{uuid.uuid4().hex[:6]}"
            exe_1 = make_isolated_bundle(tmp_path, app_1)
            proc1 = subprocess.Popen(
                [
                    str(exe_1),
                    "--locale", "zh-cn",
                    "--appearance", "light",
                    "--feed", f"http://127.0.0.1:{port}/darwin-arm64.json",
                    "--install-dir", str(install_dest_1),
                    "--no-launch",
                    "--no-elevate",
                ],
                env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            try:
                win1 = wait_window(app_1, proc1)
                scope1 = ("--app", app_1, "--window-id", win1)
                tree1 = wait_ax(
                    scope1,
                    lambda t: any(n.get("role") == "button" and n.get("name") == "立即使用" for n in nodes(t)),
                    desc="zh-CN light welcome CTA",
                )
                verify_control_bounds(tree1, [
                    ("button", "立即使用"),
                    ("checkbox", "许可协议"),
                    ("link", "许可协议"),
                    ("link", "隐私政策"),
                ])
                light_welcome_png = snap(scope1, "welcome-light.png")

                # Agreement guard: Enter without checkbox blocks install and leaves old-v1 untouched.
                send_key(app_1, proc1, win1, "return")
                wait_ax(scope1, lambda t: any("请先阅读并勾选同意" in (n.get("name") or "") for n in nodes(t)), desc="agreement hint")
                assert "kstudio-old-v1" in (install_dest_1 / "KStudio.app/Contents/MacOS/kstudio").read_text()

                # Space checks agreement; Enter starts install against corrupted SHA-256 -> must show Failed state & keep old-v1.
                send_key(app_1, proc1, win1, "space")
                time.sleep(0.25)
                send_key(app_1, proc1, win1, "return")
                tree_fail = wait_ax(
                    scope1,
                    lambda t: any(n.get("role") == "button" and n.get("name") == "重试安装" for n in nodes(t)),
                    desc="SHA-256 failure retry button",
                )
                verify_control_bounds(tree_fail, [("button", "重试安装"), ("button", "返回")])
                assert any("SHA-256 mismatch" in (n.get("name") or "") for n in nodes(tree_fail)), "Missing SHA-256 error detail"
                assert "kstudio-old-v1" in (install_dest_1 / "KStudio.app/Contents/MacOS/kstudio").read_text(), "Corrupt download mutated existing install!"
                snap(scope1, "failed-light.png")

                # Fix feed SHA-256 on server, press Enter to retry -> atomic upgrade to v2 with zero temp leftovers.
                feed_file.write_text(json.dumps({
                    "version": "e2e-v2",
                    "productVersion": "1.150.0.2",
                    "url": "KStudio-e2e.zip",
                    "sha256hash": valid_sha,
                }))
                send_key(app_1, proc1, win1, "return")
                tree_done = wait_ax(
                    scope1,
                    lambda t: any(n.get("role") == "button" and n.get("name") == "打开 KStudio" for n in nodes(t)),
                    desc="zh-CN completed state after retry",
                )
                verify_control_bounds(tree_done, [("button", "打开 KStudio")])
                snap(scope1, "completed-light.png")

                installed_bin = install_dest_1 / "KStudio.app/Contents/MacOS/kstudio"
                assert "kstudio-e2e-v2" in installed_bin.read_text(), "Atomic upgrade did not install v2"
                leftovers = [p.name for p in install_dest_1.iterdir() if p.name != "KStudio.app"]
                assert not leftovers, f"Atomic install left temporary files behind: {leftovers}"
                print("ok scenario 1: zh-CN light welcome, agreement guard, SHA-256 failure/retry and atomic v1->v2 upgrade", flush=True)
            finally:
                stop_proc(proc1)

            # --- Scenario 2: en-US Dark + Bundled Offline Payload Priority over Unreachable Feed ---
            install_dest_2 = tmp_path / "Applications2"
            install_dest_2.mkdir()
            app_2 = f"KStudioInstDarkEn{uuid.uuid4().hex[:6]}"
            exe_2 = make_isolated_bundle(tmp_path, app_2, embedded_payload=zip_path)
            proc2 = subprocess.Popen(
                [
                    str(exe_2),
                    "--locale", "en-us",
                    "--appearance", "dark",
                    "--feed", "http://127.0.0.1:1/must-not-be-used.json",
                    "--install-dir", str(install_dest_2),
                    "--no-launch",
                    "--no-elevate",
                ],
                env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            try:
                win2 = wait_window(app_2, proc2)
                scope2 = ("--app", app_2, "--window-id", win2)
                tree2 = wait_ax(
                    scope2,
                    lambda t: any(n.get("role") == "button" and n.get("name") == "Install & Open" for n in nodes(t)),
                    desc="en-US dark welcome CTA",
                )
                verify_control_bounds(tree2, [
                    ("button", "Install & Open"),
                    ("checkbox", "License Agreement"),
                    ("link", "License Agreement"),
                    ("link", "Privacy Policy"),
                ])
                dark_welcome_png = snap(scope2, "welcome-dark-en.png")

                send_key(app_2, proc2, win2, "space")
                time.sleep(0.25)
                send_key(app_2, proc2, win2, "return")
                tree2_done = wait_ax(
                    scope2,
                    lambda t: any(n.get("role") == "button" and n.get("name") == "Open KStudio" for n in nodes(t)),
                    desc="en-US offline bundled install completion",
                )
                verify_control_bounds(tree2_done, [("button", "Open KStudio")])
                snap(scope2, "completed-dark-en.png")
                assert "kstudio-e2e-v2" in (install_dest_2 / "KStudio.app/Contents/MacOS/kstudio").read_text()
                print("ok scenario 2: en-US dark welcome and bundled offline payload priority over unreachable feed", flush=True)
            finally:
                stop_proc(proc2)

            # --- Scenario 3: zh-CN Dark Installing Progress Screen (46%) ---
            app_3 = f"KStudioInstProgDark{uuid.uuid4().hex[:6]}"
            exe_3 = make_isolated_bundle(tmp_path, app_3)
            proc3 = subprocess.Popen(
                [str(exe_3), "--locale", "zh-cn", "--appearance", "dark", "--demo-progress", "46", "--no-launch"],
                env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            try:
                win3 = wait_window(app_3, proc3)
                scope3 = ("--app", app_3, "--window-id", win3)
                tree3 = wait_ax(
                    scope3,
                    lambda t: any("KStudio 下载中..." in (n.get("name") or "") and "46%" in (n.get("name") or "") for n in nodes(t)),
                    desc="zh-CN dark progress 46%",
                )
                verify_control_bounds(tree3, [("statictext", "46%")])
                dark_progress_png = snap(scope3, "installing-dark.png")
                print("ok scenario 3: zh-CN dark installing progress view (46%)", flush=True)
            finally:
                stop_proc(proc3)

            # --- Scenario 4: en-US Light Installing Progress Screen (72%) ---
            app_4 = f"KStudioInstProgLight{uuid.uuid4().hex[:6]}"
            exe_4 = make_isolated_bundle(tmp_path, app_4)
            proc4 = subprocess.Popen(
                [str(exe_4), "--locale", "en-us", "--appearance", "light", "--demo-progress", "72", "--no-launch"],
                env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )
            try:
                win4 = wait_window(app_4, proc4)
                scope4 = ("--app", app_4, "--window-id", win4)
                tree4 = wait_ax(
                    scope4,
                    lambda t: any("Downloading KStudio..." in (n.get("name") or "") and "72%" in (n.get("name") or "") for n in nodes(t)),
                    desc="en-US light progress 72%",
                )
                verify_control_bounds(tree4, [("statictext", "72%")])
                snap(scope4, "installing-light-en.png")
                print("ok scenario 4: en-US light installing progress view (72%)", flush=True)
            finally:
                stop_proc(proc4)

            # Visual sanity check: Light mode must be significantly brighter than Dark mode.
            light_luma = png_mean_luma(light_welcome_png)
            dark_luma = png_mean_luma(dark_welcome_png)
            dark_prog_luma = png_mean_luma(dark_progress_png)
            if not (light_luma > 180 and dark_luma < 80 and dark_prog_luma < 80):
                raise AssertionError(f"Appearance luminance mismatch: light={light_luma:.1f}, dark={dark_luma:.1f}, dark_prog={dark_prog_luma:.1f}")
            print(f"ok visual luminance verified (light={light_luma:.1f}, dark={dark_luma:.1f}, dark_progress={dark_prog_luma:.1f})", flush=True)

            manifest = {
                "executable_sha256": hashlib.sha256(BIN.read_bytes()).hexdigest(),
                "frames": captured_frames,
                "luminance": {"light": round(light_luma, 1), "dark": round(dark_luma, 1), "dark_progress": round(dark_prog_luma, 1)},
            }
            (evidence_dir / "passed.json").write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
        finally:
            server.shutdown()


if __name__ == "__main__":
    run_check()
