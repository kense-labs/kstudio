#!/usr/bin/env python3
"""Exercise the automation bridge headlessly or require a real macOS AX window."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import random
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request
import zipfile

import check_association_gallery as associations
from check_font_theme import stage_seti
from run_isolated import ROOT, isolated_env

APP_BIN = ROOT / "build" / "KStudio.app" / "Contents" / "MacOS" / "KStudio"
NAV = {"nav_explorer": 0, "nav_search": 1, "nav_scm": 2, "nav_debug": 3, "nav_extensions": 4}
TOGGLES = {"toggle_sidebar": "sidebarOpen", "toggle_bottom": "bottomOpen",
           "toggle_theme": "dark", "toggle_split": "splitEditor"}


def available_port() -> int:
    # Preflight explicit ports as well, so a running app cannot satisfy this test.
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", int(os.environ.get("KSTUDIO_AUTO_PORT", "0"))))
        return sock.getsockname()[1]


def http_json(port: int, path: str) -> dict:
    req = urllib.request.Request(f"http://127.0.0.1:{port}{path}", headers={"Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=4) as resp:
        return json.loads(resp.read())


def wait_for_state(proc: subprocess.Popen, port: int, matches, timeout: float, step: str) -> dict:
    deadline = time.monotonic() + timeout
    state = None
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f"KStudio exited during {step} with status {proc.returncode}")
        try:
            state = http_json(port, "/state")
        except OSError:
            time.sleep(0.1)
            continue
        if matches(state):
            return state
        time.sleep(0.04)
    raise RuntimeError(f"Timed out during {step}, last state {state}")


def ax_data(command: str, *args: str):
    probe = subprocess.run(
        ["agent-desktop", command, "--app", "KStudio", *args],
        capture_output=True, text=True, timeout=12,
    )
    if probe.returncode:
        raise RuntimeError(f"{command} failed ({probe.returncode}) {probe.stderr or probe.stdout}")
    reply = json.loads(probe.stdout)
    if not reply.get("ok"):
        raise RuntimeError(f"{command} failed {reply.get('error')}")
    return reply["data"]


def check_window(pid: int) -> str:
    windows = ax_data("list-windows")
    window = next((w for w in windows if w["pid"] == pid and w["visible"] and
                   not w["minimized"] and w["accessible"]), None)
    if not window:
        raise RuntimeError(f"No visible, accessible KStudio window for PID {pid}")
    snap = ax_data("snapshot", "--window-id", window["id"], "--max-depth", "1", "--include-bounds")
    tree = snap["tree"]
    bounds = tree["bounds"]
    if (snap["window"]["id"] != window["id"] or tree["role"] != "window" or
            bounds["width"] <= 0 or bounds["height"] <= 0):
        raise RuntimeError(f"Invalid AX window for PID {pid}")
    print(f"AX window PID {pid}, {bounds['width']} × {bounds['height']}")
    return str(window["id"])


def action(proc: subprocess.Popen, port: int, cmd: str, before: dict) -> dict:
    if cmd in NAV:
        expected = {"ideNav": NAV[cmd], "mode": "ide", "sidebarOpen": True}
    elif cmd in TOGGLES:
        key = TOGGLES[cmd]
        expected = {key: not before[key]}
    elif cmd == "switch_mode":
        expected = {"mode": "agents" if before["mode"] == "ide" else "ide"}
    elif cmd == "open_settings":
        expected = {"settingsMode": 0 if before["settingsMode"] else 2}
    elif cmd in ("open_palette", "dismiss_overlays"):
        expected = {"quickOpen": cmd == "open_palette"}
    else:
        raise ValueError(f"Missing expectation for {cmd}")
    if not http_json(port, f"/action?cmd={cmd}").get("ok"):
        raise RuntimeError(f"Bridge rejected {cmd}")
    return wait_for_state(proc, port, lambda s: s["frame"] > before["frame"] and
                          all(s[k] == value for k, value in expected.items()), 4, cmd)


def exercise(proc: subprocess.Popen, port: int, target: Path, visible: bool) -> None:
    state = wait_for_state(proc, port, lambda s: s["frame"] > 0 and s["activeFile"] == target.name,
                           12, "opening the test workspace")
    if visible:
        check_window(proc.pid)
    action(proc, port, "nav_extensions", state)
    state = wait_for_state(proc, port, lambda s: s["ideNav"] == 4 and s["extGalleryCount"] > 0,
                           25, "loading the live Open VSX gallery")
    rng = random.Random(20261226)
    commands = [*NAV, *TOGGLES, "open_palette", "dismiss_overlays", "open_settings", "switch_mode"]
    first_frame = state["frame"]
    for cmd in commands + rng.choices(commands, k=40 - len(commands)):
        state = action(proc, port, cmd, state)
        if (state["mode"] not in ("ide", "agents") or not 160 <= state["sidebarW"] <= 640 or
                not 100 <= state["bottomH"] <= 640 or state["extInstalledCount"] < 5):
            raise RuntimeError(f"Invalid workspace after {cmd} {state}")
    if visible:
        check_window(proc.pid)
    if proc.poll() is not None or state["frame"] - first_frame < 40:
        raise RuntimeError("KStudio did not finish 40 frames")
    mode = "visible window + AX" if visible else "headless bridge"
    print(f"PASS [KStudio {mode}] 40 actions, {state['frame']} frames, "
          f"{state['extGalleryCount']} Open VSX results")


def icon_workspace(home: Path, effects: bool = False, artwork: bool = False, seti: bool = False) -> Path:
    folder = home / "studio-demo"
    folder.mkdir()
    if seti:
        directories = ("assets", "docs", "src")
        # app.js and app.test.js share an outline but differ in color.
        # TODO.md inherits foreground and main.k uses the default file glyph.
        files = (".gitignore", "Cargo.toml", "Dockerfile", "Makefile", "README.md", "TODO.md", "View.cs",
                 "app.js", "app.test.js", "data.csv", "doc.pdf", "index.html", "index.php", "karma.conf.js",
                 "lib.rs", "logo.svg", "main.rb", "model.swift", "package.json", "server.ts", "style.css",
                 "tool.py", "assets/icon.svg", "docs/intro.md", "src/index.ts")
    elif artwork:
        directories = ("auth", "schema", "wit")
        files = (".bazelignore", ".bazelversion", ".yo-rc.json", "Cargo.toml", "data.csv",
                 "diagram.fprg", "doc.pdf", "main.p6", "app.mxml", "route.eskip", "sample.ua",
                 "spec.wit", "tsdown.config.ts", "warp.md")
    elif effects:
        directories = (".gemini", ".mvn", ".nuget", "azure-pipelines", "cargo", "docs", "kotlin",
                       "kubernetes", "ravendb", "src")
        files = (".golangci.yml", "api.dal", "azure-pipelines.yml", "dbt_project.yml", "GEMINI.md",
                 "icon.kra", "nitro.config.ts", "opencode.json", "poetry.lock", "server.test.ts",
                 "vite.config.ts", "vitest.config.ts")
    else:
        directories = (".github", ".vscode", "assets", "config", "docs", "examples", "packages",
                       "scripts", "src", "tests", "工具")
        files = (".gitignore", "Cargo.toml", "Dockerfile", "Makefile", "app.tsx", "index.html",
                 "k.lock", "lib.rs", "notes.md", "package.json", "settings.json", "style.css", "tools.py")
    for name in directories:
        (folder / name).mkdir()
    for name in files:
        (folder / name).touch()
    (folder / "main.k").write_text('fn main() {\n    print("Hello, KStudio!");\n}\n', encoding="utf-8")
    return folder


def stage_vscode_icons(vsix: Path, home: Path) -> Path:
    """Stage only the pinned VSCode Icons 13.0.0 manifest, theme and artwork."""
    digest = "89aa767f87f09dc966efe2e70bed20321d5cb5b2f43fd413598fb6913a9f99c5"
    if hashlib.sha256(vsix.read_bytes()).hexdigest() != digest:
        raise ValueError("Expected the Open VSX vscode-icons-team.vscode-icons 13.0.0 package")
    ext = home / "extensions" / "vscode-icons-team.vscode-icons-13.0.0"
    with zipfile.ZipFile(vsix) as archive:
        for name in archive.namelist():
            if name in ("extension/package.json", "extension/dist/src/vsicons-icon-theme.json"):
                target = ext / name.removeprefix("extension/")
            elif Path(name).parent == Path("extension/icons") and name.endswith(".svg"):
                target = ext / "icons" / Path(name).name
            else:
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(archive.read(name))
    (home / "desktop.json").write_text(json.dumps({"version": 1, "workbench.iconTheme": "vscode-icons"}))
    return ext / "icons"


def capture_icons(proc: subprocess.Popen, port: int, workspace: Path, theme: str, trusted: bool) -> None:
    """Capture the test window for visual review. The K UI test checks the actual icon pixels."""
    state = wait_for_state(proc, port, lambda s: s["frame"] > 4 and s["mode"] == "ide" and
                           s["activeFile"] == "main.k", 30, "opening the icon sample")
    if state["ideNav"] != NAV["nav_explorer"] or not state["sidebarOpen"]:
        state = action(proc, port, "nav_explorer", state)
    output = ROOT / "build" / "audit"
    output.mkdir(parents=True, exist_ok=True)
    for appearance in ("light", "dark"):
        dark = appearance == "dark"
        if state["dark"] != dark:
            state = action(proc, port, "toggle_theme", state)
        first = state["frame"]
        # The artwork sample has 3 folder icons and 14 named file icons.
        # Switching to dark also loads the other variant of warp.md.
        minimum = 17 + int(dark) if theme == "vscode-artwork" else 12
        # Each of the 23 root files has its own definition. Only TODO.md is
        # shared across appearances. The folder variant adds the open root
        # and one closed folder image per appearance.
        if theme in ("vs-seti", "vs-seti-folder"):
            minimum = 45 if dark else 23
            if theme == "vs-seti-folder":
                minimum += 3 if dark else 2
        if theme == "associations":
            # One definition per distinct fixture result, plus main.k's dark variant.
            minimum = len(set(associations.expected(trusted).values())) + int(dark)
        state = wait_for_state(proc, port, lambda s: s["frame"] >= first + 4 and s["dark"] == dark and
                               s["sidebarOpen"] and s["ideNav"] == NAV["nav_explorer"] and
                               s["activeFile"] == "main.k" and not s["iconsPending"] and
                               (s["iconsCached"] == 0 if theme == "material" else s["iconsCached"] >= minimum),
                               10, f"rendering {appearance} icons")
        print(f"{theme} {appearance}: {state['iconsCached']} cached extension icons, no pending loads")
        window = check_window(proc.pid).removeprefix("w-")
        if not window.isdigit() or int(window) == 0:
            raise RuntimeError("Expected a native test window ID")
        # Use a fresh path so a stale screenshot cannot mask a failed capture.
        prefix = f"{theme}-trusted" if trusted else theme
        shot = workspace.parent / f"{prefix}-{appearance}.png"
        subprocess.run(["screencapture", "-x", "-o", f"-l{window}", str(shot)], check=True, timeout=10)
        if not shot.is_file() or shot.stat().st_size < 10000:
            raise RuntimeError(f"Missing or empty screenshot for {appearance}")
        (output / shot.name).write_bytes(shot.read_bytes())
        print(f"Captured {output / shot.name}")
        if theme == "associations":
            associations.verify(shot, dark, trusted)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--headless", action="store_true", help="Run only the bridge checks (default)")
    mode.add_argument("--visible-ax", action="store_true", help="Open a window and require agent-desktop AX checks")
    mode.add_argument("--icon-gallery", action="store_true", help="Capture both appearances in an isolated sample project")
    mode.add_argument("--first-line", action="store_true", help="Verify native language status for first-line detection")
    gallery = parser.add_mutually_exclusive_group()
    gallery.add_argument("--icon-effects", action="store_true", help="Show VSCode Icons masks and gradients")
    gallery.add_argument("--icon-artwork", action="store_true", help="Show VSCode Icons labels, strokes and filters")
    pack = parser.add_mutually_exclusive_group()
    pack.add_argument("--vscode-icons-vsix", type=Path, help="Use the VSCode Icons 13.0.0 VSIX with --icon-gallery")
    pack.add_argument("--seti-vsix", type=Path, help="Use the Seti 1.95.3 or Seti folder 1.3.0 VSIX with --icon-gallery")
    pack.add_argument("--associations", action="store_true",
                      help="Verify language icons and both trust badges with --icon-gallery (requires Pillow)")
    args = parser.parse_args()
    if args.vscode_icons_vsix and not args.icon_gallery:
        parser.error("--vscode-icons-vsix requires --icon-gallery")
    if args.seti_vsix and not args.icon_gallery:
        parser.error("--seti-vsix requires --icon-gallery")
    if args.associations and not args.icon_gallery:
        parser.error("--associations requires --icon-gallery")
    if (args.icon_effects or args.icon_artwork) and not args.vscode_icons_vsix:
        parser.error("The selected gallery requires --icon-gallery and --vscode-icons-vsix")
    if not APP_BIN.is_file():
        parser.error("Missing KStudio.app. Run make app first.")
    if args.first_line:
        for sample in (
            ("run", "#!/usr/bin/env python3\nprint(42)\n", "python", "Python"),
            ("launch", "#!/usr/bin/env node\nconsole.log(42)\n", "javascript", "JavaScript"),
            ("deploy", "\ufeffJOB deploy\n", "job", "Job Script"),
            ("note.txt", "#!/bin/bash\n", "plaintext", "Plain Text"),
        ):
            run_sample(args, trusted=False, sample=sample)
        return 0
    run_sample(args, trusted=False)
    if args.associations:
        run_sample(args, trusted=True)
    return 0


def run_sample(args: argparse.Namespace, trusted: bool,
               sample: tuple[str, str, str, str] | None = None) -> None:
    with tempfile.TemporaryDirectory(prefix="kstudio-desktop-") as home:
        env = isolated_env(Path(home))
        port = available_port()
        cmd = [str(APP_BIN), "--automation-port", str(port), "--zh"]
        if sample:
            name, source, language, label = sample
            env.pop("KSTUDIO_HOME_OVERRIDE")
            extension = Path(env["KSTUDIO_DATA_DIR"]) / "extensions" / "sample.labels"
            extension.mkdir(parents=True)
            (extension / "package.json").write_text(json.dumps({
                "publisher": "sample", "name": "labels", "version": "1.0.0",
                "engines": {"vscode": "*"}, "contributes": {"languages": [
                    {"id": "job", "aliases": ["Job Script"], "firstLine": r"^JOB\s+\w+$"}
                ]}}), encoding="utf-8")
            target = Path(home) / "workspace" / name
            target.parent.mkdir()
            target.write_text(source, encoding="utf-8")
            cmd.extend(["--ide", "--light", "--skip-splash"])
        elif args.icon_gallery:
            if args.vscode_icons_vsix or args.seti_vsix or args.associations:
                env.pop("KSTUDIO_HOME_OVERRIDE")
            if args.associations:
                target = associations.stage(Path(home), Path(env["KSTUDIO_DATA_DIR"]), trusted)
                theme = "associations"
            else:
                target = icon_workspace(Path(home), args.icon_effects, args.icon_artwork, bool(args.seti_vsix))
                theme = "material"
            if args.seti_vsix:
                theme = stage_seti(args.seti_vsix, Path(env["KSTUDIO_DATA_DIR"]))
            elif args.vscode_icons_vsix:
                stage_vscode_icons(args.vscode_icons_vsix, Path(env["KSTUDIO_DATA_DIR"]))
                theme = "vscode-icons"
            cmd.extend(["--ide", "--light", "--skip-splash"])
        else:
            target = Path(home) / "workspace" / f"case_{port}.k"
            target.parent.mkdir()
            target.write_text("fn main() {}\n", encoding="utf-8")
            if not args.visible_ax:
                cmd.append("--automation-headless")
        proc = subprocess.Popen([*cmd, str(target)], cwd=ROOT, env=env, stdout=subprocess.DEVNULL)
        try:
            if sample:
                state = wait_for_state(proc, port, lambda s: s["frame"] > 4 and s["mode"] == "ide" and
                                       s["activeFile"] == name and s["languageId"] == language and
                                       s["languageName"] == label, 15, f"detecting {name} as {language}")
                window = check_window(proc.pid).removeprefix("w-")
                if not window.isdigit() or int(window) == 0:
                    raise RuntimeError("Expected a native test window ID")
                shot = Path(home) / f"first-line-{language}.png"
                subprocess.run(["screencapture", "-x", "-o", f"-l{window}", str(shot)], check=True, timeout=10)
                if not shot.is_file() or shot.stat().st_size < 10000:
                    raise RuntimeError(f"Missing screenshot for {language}")
                output = ROOT / "build" / "audit"
                output.mkdir(parents=True, exist_ok=True)
                (output / shot.name).write_bytes(shot.read_bytes())
                print(f"PASS {state['activeFile']} {state['languageId']} {state['languageName']} {shot.name}")
            elif args.icon_gallery:
                if args.icon_effects:
                    theme = "vscode-effects"
                if args.icon_artwork:
                    theme = "vscode-artwork"
                capture_icons(proc, port, target, theme, trusted)
            else:
                exercise(proc, port, target, args.visible_ax)
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=4)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (RuntimeError, OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"FAIL {error}", file=sys.stderr)
        raise SystemExit(1)
