"""Build a KStudio PIE with K's locked package cache and the Kense OS Wayland ABI."""
from __future__ import annotations

import json
import os
from pathlib import Path
import shlex
import subprocess
import tempfile

from kense_os_frame import AUDIT, BINARY, BUILD, PROJECT, digest, source_digest


def wayland_libraries() -> list[Path]:
    # Only accept a native package built by K for the locked gfx revision.
    k_home = Path(os.environ.get("K_HOME", Path.home() / ".klang"))
    revision = next(line.split("\t")[4] for line in (PROJECT / "k.lock").read_text().splitlines()
                    if line.startswith("git\tgfx\t"))
    source = k_home / "pkg/github.com/kense-labs/k-gfx" / revision[:12]
    requirements = {"CMAKE_SYSTEM_NAME:STRING=Linux", "CMAKE_SYSTEM_PROCESSOR:STRING=aarch64",
                    "SDL_WAYLAND:BOOL=ON", "SDL_VULKAN:BOOL=ON",
                    f"k_gfx_package_SOURCE_DIR:STATIC={source}"}
    for output in sorted((k_home / "build/native").glob("v1-*/output")):
        cache = output / "cmake/CMakeCache.txt"
        if not cache.is_file() or not requirements.issubset(cache.read_text().splitlines()):
            continue
        pkg = output / "cmake/pkg"
        archives = [pkg / name for name in ("libk_gfx.a", "libk_audio.a", "SDL/libSDL3.a", "libk_ui.a")]
        if all(p.is_file() for p in archives):
            return archives
    raise SystemExit(f"Missing K ARM64 Wayland/Vulkan native build of gfx {revision}")


def main() -> None:
    os_root = PROJECT.parent / "kense/os/build/wayland/root/lib/aarch64-linux-gnu"
    libs = wayland_libraries()
    libs += [os_root / name for name in ("libwayland-egl.so.1", "libwayland-cursor.so.0",
                                          "libwayland-client.so.0", "libxkbcommon.so.0")]
    inputs = source_digest()
    AUDIT.mkdir(exist_ok=True, parents=True)
    with tempfile.TemporaryDirectory(dir=BINARY.parent, prefix="kense-build-") as temporary:
        output = Path(temporary)
        program = output / "main.c"
        executable = output / "kstudio"
        commands = [
            ["k", "--locked", "--offline", "--standalone", "-O2", "-o", str(program), "main.k"],
            ["zig", "cc", "-target", "aarch64-linux-gnu.2.36", "-O2", "-g0", "-fPIE", "-pie",
             "-Wno-parentheses-equality", "-ffunction-sections", "-fdata-sections", "-fno-lto", str(program), *map(str, libs),
             "-lm", "-pthread", "-o", str(executable)],
        ]
        for cmd in commands:
            print(shlex.join(cmd), flush=True)
            subprocess.run(cmd, cwd=PROJECT, check=True)
        with executable.open("rb") as stream:
            header = stream.read(20)
        if header[:6] != b"\x7fELF\x02\x01" or header[16:20] != b"\x03\x00\xb7\x00":
            raise SystemExit("Expected AArch64 little-endian ELF64 PIE")
        if inputs != source_digest():
            raise SystemExit("KStudio inputs changed during compilation")
        receipt = {"source_sha256": inputs, "binary_sha256": digest(executable),
                   "libraries": {str(path): digest(path) for path in libs},
                   "k": subprocess.check_output(["k", "version"], text=True).strip(),
                   "zig": subprocess.check_output(["zig", "version"], text=True).strip()}
        executable.replace(BINARY)
        BUILD.write_text(json.dumps(receipt, indent=2) + "\n")
        print("built", BINARY, receipt["binary_sha256"])


if __name__ == "__main__":
    main()
