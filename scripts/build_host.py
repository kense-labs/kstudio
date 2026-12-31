#!/usr/bin/env python3
"""Build the KStudio entrypoint without requiring a POSIX make shell."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import platform
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def host_name() -> str:
    if sys.platform == "darwin":
        return "macos"
    if sys.platform == "win32":
        return "windows"
    if sys.platform.startswith("linux"):
        return "linux"
    return platform.system().lower()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", type=Path)
    parser.add_argument("--opt-level", default="O2")
    args = parser.parse_args()
    name = host_name()
    output = args.output or ROOT / "build" / ("kstudio.exe" if name == "windows" else "kstudio")
    output = output if output.is_absolute() else ROOT / output
    output.parent.mkdir(parents=True, exist_ok=True)
    compiler = os.environ.get("K", "k")
    command = [compiler, "build", "--locked", "main.k", f"-{args.opt_level}", "-o", str(output)]
    started = datetime.now(timezone.utc).isoformat()
    result = subprocess.run(command, cwd=ROOT)
    report = {
        "schema": "kstudio.host_build.v1",
        "started_utc": started,
        "host": {"platform": name, "system": platform.system(), "machine": platform.machine()},
        "compiler": compiler,
        "command": command,
        "exit_code": result.returncode,
        "output": str(output.relative_to(ROOT)) if output.is_relative_to(ROOT) else str(output),
    }
    if result.returncode == 0 and output.is_file():
        report["binary_sha256"] = sha256(output)
        report["binary_bytes"] = output.stat().st_size
    audit = ROOT / "build" / "audit" / "host-build-current.json"
    audit.parent.mkdir(parents=True, exist_ok=True)
    audit.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return result.returncode


if __name__ == "__main__":
    raise SystemExit(main())
