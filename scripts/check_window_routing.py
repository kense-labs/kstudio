"""Check window routing with isolated homes, real processes and local IDE state."""
from contextlib import contextmanager
import json
from pathlib import Path
import socket
import os
import subprocess
import sys
import tempfile
import time
import urllib.request

from run_isolated import ROOT, isolated_env

APP = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "build/KStudio.app/Contents/MacOS/KStudio"
CLIENT = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def command(*targets):
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        port = listener.getsockname()[1]
    return [str(APP), "--automation-port", str(port), "--automation-headless", *targets], port


def expect(port, name, count, line=1, column=1):
    deadline = time.monotonic() + 20
    actual = None
    while time.monotonic() < deadline:
        try:
            with CLIENT.open(f"http://127.0.0.1:{port}/state", timeout=2) as response:
                state = json.load(response)
            actual = tuple(state[k] for k in ("mode", "activeFile", "openFilesCount", "editorLine", "editorByteColumn"))
            if state["frame"] >= 3 and actual == ("ide", name, count, line, column):
                return
        except OSError:
            pass
        time.sleep(.1)
    raise AssertionError((actual, name, count, line, column))


@contextmanager
def window(env, root, *targets):
    cmd, port = command(*targets)
    with subprocess.Popen(cmd, env=env, cwd=root, stdout=subprocess.DEVNULL) as proc:
        try:
            yield port
            assert proc.poll() is None
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    proc.kill()


def reuse(env, root, *targets):
    cmd, _ = command(*targets)
    result = subprocess.run(cmd, cwd=root, env=env, capture_output=True, timeout=12)
    assert result.returncode == 0 and not result.stderr, (result.returncode, result.stderr[-500:])


def claimed_timeout(env, root, profile, target):
    # Emulate an owner that consumed a request and stopped before acknowledging.
    # This fixture only advertises this harness process in its disposable home.
    registry = root / ".kstudio-windows"
    registry.mkdir(mode=0o700, exist_ok=True)
    slot = registry / "dddddddddddddddd"
    slot.mkdir(mode=0o700)
    (slot / "pid").write_text(str(os.getpid()))
    (slot / "profile").write_text(str(profile.resolve()))
    (slot / "folder").write_text(str(target.parent))
    cmd, _ = command("--en", "-r", str(target))
    with subprocess.Popen(cmd, env=env, cwd=root, stderr=subprocess.PIPE) as sender:
        try:
            deadline = time.monotonic() + 4
            while time.monotonic() < deadline:
                pending = next(slot.glob("in-*"), None)
                if pending:
                    pending.rename(slot / "claimed")
                    break
                time.sleep(.02)
            else:
                raise AssertionError("No pending request")
            _, error = sender.communicate(timeout=10)
            assert b"acknowledge" in error and not list(slot.glob("in-*")), error
            print("PASS consumed request without confirmation does not open a duplicate", flush=True)
        finally:
            if sender.poll() is None:
                sender.kill()


def restore_projects():
    with tempfile.TemporaryDirectory(prefix="ks-window-state-") as data:
        root = Path(data).resolve()
        env = isolated_env(root)
        env["PWD"] = str(root)
        profile = Path(env["KSTUDIO_DATA_DIR"])
        for name in ("one", "two"):
            project = root / name / "shared"
            project.mkdir(parents=True)
            (project / "main.k").write_text("default")
            (project / "keep.txt").write_text("zero\nabcdefghij\n")
            (project / "tail.txt").write_text("last")
        with window(env, root, "one/shared", "one/shared/tail.txt", "one/shared/keep.txt:2:4") as a:
            expect(a, "keep.txt", 2, 2, 4)
            with window(env, root, "two/shared", "two/shared/keep.txt:2:8") as b:
                expect(b, "keep.txt", 1, 2, 8)
                expect(a, "keep.txt", 2, 2, 4)
                snapshots = list((profile / "window-state").glob("*/workspace_state.json"))
                owners = {json.loads(path.read_text())["window_folder"] for path in snapshots}
                assert owners == {str(root / group / "shared") for group in ("one", "two")}, owners
        with window(env, root, "one/shared") as a:
            expect(a, "keep.txt", 2, 2, 4)
        with window(env, root, "two/shared") as b:
            expect(b, "keep.txt", 1, 2, 8)
        print("PASS simultaneous same-name folders restored their own tabs and positions", flush=True)
        with window(env, root, "--new-window", "one/shared") as fresh:
            expect(fresh, "main.k", 1)
        print("PASS explicit new window skips prior tabs", flush=True)


def main():
    restore_projects()
    with tempfile.TemporaryDirectory(prefix="ks-routing-") as data:
        root = Path(data).resolve()
        env = isolated_env(root)
        env["PWD"] = str(root)
        profile = Path(env["KSTUDIO_DATA_DIR"])
        first = root / "first"
        second = root / "second"
        first.mkdir()
        second.mkdir()
        ref = first / "ref.txt"
        ref.write_text("one\n中😀a\n")
        (first / "a.txt").write_text("original\n")
        (second / "b.txt").write_text("another\n")
        (second / "c.txt").write_text("third\n")
        (profile / "desktop.json").write_text(json.dumps(dict(version=1, last_folder=str(second))))
        (profile / "workspace_state.json").write_text(json.dumps(dict(
            version=1, active_file_idx=0, tabs=[dict(path=str(second / "b.txt"), name="b.txt")])))

        with window(env, root, "--new-window", "first/a.txt") as a:
            expect(a, "a.txt", 1)
            reuse(env, root, "-r", ref.as_uri() + "#L2,4")
            expect(a, "ref.txt", 2, 2, 8)
            result = subprocess.run([str(APP), "first/a.txt"], cwd=root, env=env,
                                    capture_output=True, timeout=12)
            assert result.returncode == 0 and not result.stderr, result.stderr[-500:]
            expect(a, "a.txt", 2)
            print("PASS default CLI without routing flags selects matching project", flush=True)
            reuse(env, root, "--reuse-window", ref.as_uri() + "#L2,4")
            reuse(env, root, "--reuse-window")
            expect(a, "ref.txt", 2, 2, 8)
            print("PASS fresh window, forwarded file and focus-only request", flush=True)
            with window(env, root, "-n", "second/b.txt") as b:
                expect(b, "b.txt", 1)
                reuse(env, root, "-r", "first/a.txt")
                expect(a, "a.txt", 2)
                expect(b, "b.txt", 1)
                reuse(env, root, "--reuse-window", "second/c.txt")
                expect(b, "c.txt", 2)
                expect(a, "a.txt", 2)
                print("PASS two live processes, exact project wins, other window unchanged", flush=True)
            reuse(env, root, "-r", "second", "second/c.txt:1:3")
            expect(a, "c.txt", 1, 1, 3)
            print("PASS dead owner skipped, remaining window switched projects", flush=True)
            named = profile / "profiles" / "0123456789abcdef"
            named.mkdir(parents=True)
            (named / "name").write_text("Other")
            (named.parent / "current").write_text(named.name)
            with window(env, root, "-r", "second/b.txt") as other:
                expect(other, "b.txt", 1)
                expect(a, "c.txt", 1, 1, 3)
            print("PASS selected profile isolated from running window", flush=True)
        (named.parent / "current").write_text("default")
        claimed_timeout(env, root, profile, ref)


if __name__ == "__main__":
    main()

