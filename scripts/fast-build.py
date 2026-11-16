#!/usr/bin/env python3
"""Opt-in fast local build for KStudio.

    python3 scripts/fast-build.py                       # skip when unchanged
    KSTUDIO_FAST_BUILD=always python3 scripts/fast-build.py   # force rebuild

Nothing in the default chain changes: Cargo.toml, justfile, build.rs, the
release profile and the packaging scripts are untouched. The dev profile is
overridden through Cargo's documented CARGO_PROFILE_DEV_* environment
variables, and output goes to target/fast-build/debug/ instead of
target/debug/. A real [profile.fast] section was tried and rejected: adding
it changed Cargo's fingerprint and forced a relink of the DEFAULT target,
which violates the byte-for-byte contract.

The fast artifact is NOT a release artifact: no debug info, unoptimized.
Run the default build again before packaging or debugging.

Two-level input fingerprint: level 1 compares mtime_ns + size with os.stat
only (never opens a file); level 2 (content sha256) runs only when level 1
differs. Some hosts proxy file reads and make them ~16 ms each, so the skip
path must stay on level 1. Heavy imports happen only on the build path.
"""

import hashlib
import json
import os
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGET = ROOT / "target" / "fast-build"
MODE_NAME = "fast"
BINARY = TARGET / "debug" / "kstudio"
FINGERPRINT = TARGET / ".fast-build-fingerprint.json"
MODE = os.environ.get("KSTUDIO_FAST_BUILD", "auto").lower()

# Documented Cargo overrides; no manifest edit. Dropping debug info removes
# most of the 212 MB debug sections and shortens the link step.
PROFILE_ENV = {
    "CARGO_PROFILE_DEV_DEBUG": "0",
    "CARGO_PROFILE_DEV_SPLIT_DEBUGINFO": "off",
}

# Every file that can change the artifact: sources, manifests, lockfile,
# build script, embedded assets, and this script itself. Output dirs excluded.
GLOBS = (
    "src/**/*.rs",
    "agent/**/*.rs",
    "Cargo.toml",
    "Cargo.lock",
    "build.rs",
    "assets/**/*",
    "scripts/fast-build.py",
)


def input_files():
    found = set()
    for pattern in GLOBS:
        for path in ROOT.glob(pattern):
            if path.is_file() and "target" not in path.relative_to(ROOT).parts:
                found.add(path)
    return sorted(found)


def level1(files):
    """Stat only. ~200 files in ~1 ms; no file is opened."""
    out = {}
    for path in files:
        st = path.stat()
        out[str(path.relative_to(ROOT))] = [st.st_mtime_ns, st.st_size]
    return out


def level2(files):
    """Content hashes, only when level 1 changed."""
    out = {}
    for path in files:
        out[str(path.relative_to(ROOT))] = hashlib.sha256(path.read_bytes()).hexdigest()
    return out


def artifact_ok():
    return BINARY.is_file() and BINARY.stat().st_size > 0 and os.access(BINARY, os.X_OK)


def load_fingerprint():
    try:
        return json.loads(FINGERPRINT.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def build():
    import subprocess
    import time

    TARGET.mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, CARGO_TARGET_DIR=str(TARGET), **PROFILE_ENV)
    cmd = ["cargo", "build", "--locked", "-p", "kstudio", "--bin", "kstudio"]
    start = time.perf_counter()
    result = subprocess.run(cmd, cwd=ROOT, env=env)
    elapsed = time.perf_counter() - start
    if result.returncode != 0:
        print(f"fast-build: cargo failed ({result.returncode})", file=sys.stderr)
        return result.returncode
    if not artifact_ok():
        print("fast-build: artifact missing after build", file=sys.stderr)
        return 1
    files = input_files()
    FINGERPRINT.write_text(json.dumps({
        "mode": MODE_NAME,
        "command": " ".join(cmd),
        "profile_env": PROFILE_ENV,
        "level1": level1(files),
        "level2": level2(files),
        "bytes": BINARY.stat().st_size,
    }, sort_keys=True), encoding="utf-8")
    print(f"fast-build: built in {elapsed:.2f}s -> {BINARY} "
          f"({BINARY.stat().st_size} bytes)")
    return 0


def main():
    if MODE not in ("auto", "always"):
        print("KSTUDIO_FAST_BUILD must be 'auto' (default) or 'always'",
              file=sys.stderr)
        return 2
    files = input_files()
    current = level1(files)
    saved = load_fingerprint()

    if MODE == "auto" and artifact_ok() and saved and saved.get("mode") == MODE_NAME:
        if saved.get("level1") == current:
            # Fast path: stat only, zero file reads. Level 2 is never touched.
            print(f"fast-build: unchanged ({len(files)} inputs, "
                  f"level-1 stat only) -> {BINARY}")
            return 0
        # Level 1 changed: decide whether content really changed. This is the
        # only path that opens files (e.g. a touch that only moved mtime).
        if saved.get("level2") == level2(files):
            saved["level1"] = current
            FINGERPRINT.write_text(json.dumps(saved, sort_keys=True),
                                   encoding="utf-8")
            print("fast-build: only mtime changed, skipping")
            return 0
        print("fast-build: inputs changed, rebuilding")
    elif MODE == "always":
        print("fast-build: KSTUDIO_FAST_BUILD=always, forcing rebuild")
    elif not artifact_ok():
        print("fast-build: artifact missing or incomplete, building")
    return build()


if __name__ == "__main__":
    sys.exit(main())
