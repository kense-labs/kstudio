#!/usr/bin/env python3
"""Run the Kense OS desktop launcher against the pure-K KStudio Wayland app.

This is a bounded, disposable smoke run.  It exercises the KGPUI desktop's
catalog, app-window lifecycle, guest broker, Wayland compositor and the KStudio
first-frame path in one serial process.  It does not alter the installed Kense
OS profile or trust store.
"""

from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

OS_ROOT = Path(__file__).resolve().parents[2] / "kense" / "os"
KSTUDIO = Path(__file__).resolve().parents[1]
BINARY = KSTUDIO / "build" / "kense-kstudio-arm64-wayland-pie"
MANIFEST = KSTUDIO / "packaging" / "kense-os" / "kense-kstudio.kapp.json"


STEPS = r'''
            if frame == 0 {
                assert(!m.launch);
                // Exercise the desktop's explicit Linux app window path with
                // the Kense OS graphics sidecar. Signed KAP graphics admission
                // and materialization are covered by the dedicated protocol E2E.
                assert(m.start_client("kstudio") && m.instance("kstudio") == 16);
            }
            if frame % 20 == 0 {
                let surface, _, has_surface = split_once(m.linux.clients[0].output[..], "\n");
                print(str("KSTUDIO_STATE frame=", frame, " guest=", m.guest,
                          " started=", m.linux.clients[0].started,
                          " running=", m.linux.clients[0].running,
                          " graphical=", m.linux.clients[0].graphical,
                          " surface=", m.linux.clients[0].surface_w, "x", m.linux.clients[0].surface_h,
                          " error=", m.linux.clients[0].error,
                          " windows=", has_surface && file_exists(str(surface[..], "/windows")),
                          " frame_file=", has_surface && file_exists(str(surface[..], "/frame")),
                          " output=", m.linux.clients[0].output[..m.linux.clients[0].count]));
            }
            if frame > 0 && frame < 1200 && m.linux.clients[0].started &&
               m.linux.clients[0].graphical && m.linux.clients[0].surface_w > 0 &&
               m.linux.clients[0].surface_h > 0 {
                assert(gfx::screenshot("build/kense-os-kstudio-desktop.png"));
                print(str("PASS Kense OS desktop launched KStudio Wayland surface ",
                          m.linux.clients[0].surface_w, "x", m.linux.clients[0].surface_h));
                break;
            }
            if frame == 1200 { assert(false); }
'''


def offline_environment(cache: Path) -> dict[str, str]:
    source_home = os.environ.get("K_SOURCE_HOME") or os.environ.get("K_HOME") or str(Path.home() / ".klang")
    sys.path.insert(0, str(OS_ROOT / "verification"))
    from offline_cache import prepare_offline_cache

    prepare_offline_cache(cache, source_home=source_home, source_toolchain=os.environ.get("CMAKE_TOOLCHAIN_FILE"))
    return dict(os.environ, K_HOME=str(cache), CMAKE_TOOLCHAIN_FILE=str(cache / "offline.cmake"))


def build_desktop(work: Path, cache: Path) -> Path:
    for name in ("k.kcl", "k.lock", "kense_os.k"):
        shutil.copyfile(OS_ROOT / name, work / name)
    for name in ("cmd", "src", "assets"):
        shutil.copytree(OS_ROOT / name, work / name)
    # The disposable source tree has a different path, so the Wayland adapter
    # content stamp cannot match the installed source stamp.  Point only this
    # fixture at the already-verified adapter instead of recompiling it.
    wayland_py = work / "src" / "infrastructure" / "wayland.py"
    wayland_source = wayland_py.read_text()
    needle = "    data = cached_adapter(root)\n"
    replacement = "    override = os.environ.get(\"KENSE_OS_DISPLAY_ADAPTER\", \"\")\n    if override:\n        data = Path(override).read_bytes()\n        program.write_bytes(data)\n        program.chmod(0o755)\n        return\n    data = cached_adapter(root)\n"
    if needle not in wayland_source:
        raise RuntimeError("Wayland adapter hook changed")
    wayland_py.write_text(wayland_source.replace(needle, replacement))
    entry = work / "cmd" / "desktop.k"
    source = entry.read_text()
    marker = "    let smoke = terminal_smoke || argv.len > 1 && argv[1] == \"--smoke\";\n"
    if marker not in source:
        raise RuntimeError("desktop smoke marker changed")
    source = source.replace(marker, "    var fixture_e2e: u8[>..] = [];\n" + marker + "    let kstudio_e2e = env(\"KENSE_OS_KSTUDIO_E2E\", fixture_e2e) && fixture_e2e[..] == \"1\";\n", 1)
    smoke_marker = "        if smoke {\n"
    if smoke_marker not in source:
        raise RuntimeError("desktop smoke branch changed")
    source = source.replace(smoke_marker, "        if kstudio_e2e {\n" + STEPS + "            frame++; sleep_ms(25); continue;\n        }\n" + smoke_marker, 1)
    entry.write_text(source)
    output = work / "build" / "kense-os-desktop"
    output.parent.mkdir()
    compiler = os.environ.get("KGUI") or os.environ.get("K", "k")
    command = [compiler, "build", "--locked", "--offline", "--debug", "cmd/desktop.k", "-o", str(output)]
    subprocess.run(["nice", "-n", "19", *command], cwd=work,
                   env=offline_environment(cache), check=True, timeout=600)
    # The disposable desktop resolves its guest helpers beside the executable,
    # exactly like the installed Kense OS bundle.  Reuse the already-built
    # helpers instead of starting another K compiler job.
    for name in ("kense-os-init", "kense-os-reader", "kense-os-sh"):
        source = OS_ROOT / "build" / name
        if source.is_file():
            shutil.copyfile(source, output.parent / name)
    return output


def main() -> int:
    if not BINARY.is_file() or not MANIFEST.is_file():
        raise SystemExit("KStudio Wayland binary or manifest is missing")
    with TemporaryDirectory(dir=OS_ROOT.parent, prefix=".kstudio-desktop-") as source, \
            TemporaryDirectory(prefix="kstudio-desktop-home-") as temp:
        work = Path(source)
        home = Path(temp)
        apps = home / "apps"
        files = home / "files"
        config = home / "config"
        apps.mkdir()
        files.mkdir()
        # The desktop resolves the guest workspace through its Linux library
        # entry before starting the broker.  Keep this fixture equivalent to a
        # real Kense OS profile instead of silently testing a missing mount.
        (files / "Linux").mkdir()
        config.mkdir()
        shutil.copyfile(BINARY, apps / "kense-kstudio.kelf")
        manifest = json.loads(MANIFEST.read_text())
        (apps / "kense-kstudio.kapp.json").write_text(json.dumps(manifest))
        # Reuse Kense OS's checked-in offline cache.  A fresh cache per smoke
        # run would rebuild SDL/KGPUI and defeat the low-load serial policy.
        exe = build_desktop(work, OS_ROOT / "build" / "offline-cache" / "klang")
        env = dict(os.environ,
                   KENSE_OS_APPS_DIR=str(apps),
                   KENSE_OS_FILES_DIR=str(files),
                   KENSE_OS_CONFIG_DIR=str(config),
                   KENSE_OS_PYTHON=sys.executable,
                   KENSE_OS_WAYLAND_ROOT=str(OS_ROOT / "build" / "wayland" / "root"),
                   KENSE_OS_KSTUDIO_E2E="1",
                   KENSE_OS_DISPLAY_ADAPTER=str(OS_ROOT / "build" / "wayland" / "wayland-dev" / "kense-os-display"))
        # Keep the smoke invocation to one argument so the desktop starts its
        # real guest broker.  The fixture flag switches only the injected test
        # loop and leaves the production desktop path untouched.
        subprocess.run(["nice", "-n", "19", str(exe), "--smoke"],
                       cwd=work, env=env, check=True, timeout=180)
        captured = work / "build" / "kense-os-kstudio-desktop.png"
        if not captured.is_file():
            raise RuntimeError("desktop KGPUI screenshot was not produced")
        shutil.copyfile(captured, KSTUDIO / "build" / "audit" / "kense-os-kstudio-desktop.png")
        print("PASS Kense OS desktop KGPUI launch and KStudio first-frame acceptance")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
