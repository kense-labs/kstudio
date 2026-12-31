"""Bombadil external protocol for real KUI events, with disposable preferences."""
import json
import io
import subprocess
import sys
import tempfile
from pathlib import Path

from run_isolated import ROOT, isolated_env


def emit(**fields):
    print(json.dumps(fields), flush=True)


def serve(proc):
    pages = 0
    emit(type="initialized", name="KStudio KUI", protocol=0, stall_timeout_ms=30000)
    for line in proc.stdout:
        if not line.startswith("KUI_STEP "):
            print(line, end="", file=sys.stderr)
            continue
        _, passed, failed, label = line.rstrip().split(" ", 3)
        if label.startswith("page "):
            pages += 1
        done = label == "complete"
        if done and proc.wait(timeout=15) != 0:
            raise RuntimeError("KUI process failed during shutdown")
        emit(type="state", state=dict(next=label, checks=int(passed), failed=int(failed), done=done, pages=pages))
        request = json.loads(sys.stdin.readline())
        if request["type"] == "terminate":
            return
        if done or request != dict(type="apply_action", action=label):
            raise ValueError(f"Expected {label}, got {request}")
        proc.stdin.write(b"1")
        proc.stdin.flush()
    raise RuntimeError(f"Unexpected KUI exit {proc.wait()}")


def main():
    with tempfile.TemporaryDirectory(prefix="kstudio-bombadil-") as folder:
        env = isolated_env(Path(folder))
        env["KSTUDIO_BOMBADIL"] = "1"
        with subprocess.Popen([ROOT / "build/ui_e2e_every_component_test"], cwd=ROOT, env=env,
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
            try:
                process.stdout = io.TextIOWrapper(process.stdout, encoding="utf-8")
                serve(process)
            finally:
                if process.poll() is None:
                    process.terminate()


if __name__ == "__main__":
    main()
