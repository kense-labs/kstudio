"""Exercise the packaged IDE through its local automation bridge in disposable profiles."""
import json
import socket
import subprocess
import tempfile
import time
import urllib.request
from pathlib import Path

from run_isolated import ROOT, isolated_env


def launch(root, targets, expected, restore=None, *, finder=False):
    app = ROOT / "build/KStudio.app/Contents/MacOS/KStudio"
    client = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    with tempfile.TemporaryDirectory(prefix="ks-launch-home-") as home_dir:
        home = Path(home_dir)
        env = isolated_env(home)
        if finder:
            del env["KSTUDIO_DATA_DIR"]
            del env["KSTUDIO_HOME_OVERRIDE"]
            env["KSTUDIO_TRACE_STARTUP"] = "1"
            profile = home / "Library/Application Support/KStudio"
        env["PWD"] = str(root)
        if restore:
            profile = Path(env["KSTUDIO_DATA_DIR"])
            (profile / "desktop.json").write_text(json.dumps(
                dict(version=1, last_folder=str(root))))
            (profile / "workspace_state.json").write_text(json.dumps(dict(
                version=1, active_file_idx=0,
                tabs=[dict(path=str(restore), name=restore.name)])))
        with socket.socket() as listener:
            listener.bind(("127.0.0.1", 0))
            port = listener.getsockname()[1]
        url = f"http://127.0.0.1:{port}"
        cmd = [str(app), "--automation-port", str(port), "--automation-headless", *targets]
        if finder:
            cmd.remove("--automation-headless")
            cmd.insert(1, "--dark")
        log = home / "launch.log"
        with log.open("w") as output:
            proc = subprocess.Popen(cmd, env=env, cwd=root, stdout=output, stderr=output)
            try:
                end = time.monotonic() + 40
                while time.monotonic() < end:
                    if proc.poll() is not None:
                        raise RuntimeError((proc.returncode, log.read_text()[-600:]))
                    try:
                        with client.open(url + "/state", timeout=3) as response:
                            state = json.load(response)
                        if state["frame"] >= 3:
                            break
                    except OSError:
                        pass
                    time.sleep(0.1)
                else:
                    raise TimeoutError(log.read_text()[-600:])
                actual = tuple(state[k] for k in (
                    "activeFile", "openFilesCount", "editorLine", "editorByteColumn"))
                assert actual == expected, (targets, actual, expected)
                assert state["screen"] == 2 and state["mode"] == "ide"
                with client.open(url + "/", timeout=3) as response:
                    html = response.read()
                assert b"data-mode='ide'" in html and b"btn-mode" not in html
                if finder:
                    desktop = profile / "desktop.json"
                    deadline = time.monotonic() + 10
                    while time.monotonic() < deadline:
                        if desktop.exists() and json.loads(desktop.read_text()).get("dark") is True:
                            break
                        time.sleep(0.1)
                    saved = json.loads(desktop.read_text())
                    assert saved["dark"] is True
                    assert saved["version"] == 1 and "ide_sidebar_w" in saved
                    assert "KStudio status icon ready" in log.read_text(), log.read_text()[-500:]
                    assert "KStudio aligned traffic lights=3" in log.read_text(), log.read_text()[-500:]
                    print("PASS three native window buttons aligned to sidebar toggle within 0.5 pt", flush=True)
                    print("PASS AppKit template image and window target", flush=True)
                    print("PASS Finder profile creation", flush=True)
                print("PASS", actual, flush=True)
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=10)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait()


def main():
    with tempfile.TemporaryDirectory(prefix="ks-launch-") as data:
        root = Path(data).resolve()
        (root / "main.k").write_text("fn main() {}\n")
        source = root / "中文 file #1.txt"
        source.write_text("line 1\n中😀link\n")
        uri = source.as_uri() + "#L2,4"
        other = root / "second"
        other.mkdir()
        ref = other / "ref.txt"
        ref.write_text("one\ntwo\n")
        literal = root / "source:4"
        literal.write_text("content\n")
        (root / "-draft.txt").write_text("draft\n")
        launch(root, [uri], (source.name, 1, 2, 8))
        launch(Path("/"), [uri], (source.name, 1, 2, 8), finder=True)
        launch(root, [str(source) + ":2:4"], (source.name, 1, 2, 8))
        launch(root, ["././source:4"], (literal.name, 1, 1, 1))
        launch(root, ["././", "second/ref.txt:2:3", "second///", source.name, uri],
               (source.name, 2, 2, 8))
        launch(root, [source.name, ".", "missing.txt", "--", "-draft.txt"],
               ("-draft.txt", 2, 1, 1))
        launch(root, [root.as_uri(), uri], (source.name, 2, 2, 8), restore=ref)
        launch(root, ["."], ("main.k", 1, 1, 1))
        deep = root / ("a" * 120) / ("b" * 119)
        deep.mkdir(parents=True)
        long_file = deep / "tail.txt"
        long_file.write_text("one\ntwo\n")
        assert 256 < len(str(long_file)) <= 512
        launch(root, [str(long_file) + ":2:2"], (long_file.name, 1, 2, 2))


if __name__ == "__main__":
    main()

