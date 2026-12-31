#!/usr/bin/env python3
"""Install a genuinely signed KAP Wayland package and launch a real GUI ELF.

The package is assembled in a temporary profile, signed with ephemeral
Ed25519 keys, admitted by the Kense OS CLI, and launched through the real guest
app channel. No source checkout, trust directory, or installed profile is
modified.
"""

from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import time
from kense_os_frame import SIGNED_FRAME, digest as file_digest, primary_epoch, read_frame, workbench_features


KSTUDIO = Path(__file__).resolve().parents[1]
OS_ROOT = KSTUDIO.parent / "kense" / "os"
CLI = OS_ROOT / "build" / "kense"
WAYLAND_ROOT = OS_ROOT / "build" / "wayland" / "root"
GRAPHICS_ENTRY_LIMIT = 16 * 1024 * 1024


def run_cli(env: dict[str, str], *args: str) -> dict:
    result = subprocess.run([str(CLI), *args, "--json"], cwd=OS_ROOT,
                            env=env, capture_output=True, text=True)
    if result.returncode:
        raise RuntimeError(f"Kense CLI failed: {result.stdout} {result.stderr}")
    if result.stderr:
        raise RuntimeError(result.stderr)
    return json.loads(result.stdout)


def key(home: Path, name: str) -> tuple[Path, str]:
    private = home / name
    subprocess.run(["openssl", "genpkey", "-algorithm", "ED25519", "-out", private],
                   check=True, stdout=subprocess.DEVNULL)
    public = subprocess.check_output(
        ["openssl", "pkey", "-in", private, "-pubout", "-outform", "DER"])
    return private, public[-32:].hex()


def sign(private: Path, source: Path, destination: Path) -> None:
    subprocess.run(["openssl", "pkeyutl", "-sign", "-rawin", "-inkey", private,
                    "-in", source, "-out", destination], check=True,
                   stdout=subprocess.DEVNULL)


def graphics_entry(home: Path) -> tuple[Path, str]:
    requested = os.environ.get("KENSE_OS_SIGNED_KAP_BINARY", "")
    if requested:
        source = Path(requested)
        if not source.is_file():
            raise RuntimeError(f"signed graphics binary is missing: {source}")
        if source.read_bytes()[:4] != b"\x7fELF":
            raise RuntimeError(f"signed graphics binary is not an ELF guest executable: {source}")
        binary = home / "kense-signed-graphics.kelf"
        if source.stat().st_size > 8 * 1024 * 1024:
            strip = os.environ.get("KENSE_OS_ELF_STRIP", "")
            if not strip:
                candidate = Path("/opt/homebrew/Cellar/llvm@21/21.1.8_1/bin/llvm-objcopy")
                strip = str(candidate) if candidate.is_file() else "llvm-objcopy"
            subprocess.run([strip, "--strip-debug", "--strip-unneeded", str(source), str(binary)], check=True)
        else:
            shutil.copyfile(source, binary)
        if binary.read_bytes()[:4] != b"\x7fELF":
            raise RuntimeError(f"materialized signed graphics binary is not ELF: {binary}")
        if binary.stat().st_size > GRAPHICS_ENTRY_LIMIT:
            raise RuntimeError(
                f"materialized signed graphics binary exceeds {GRAPHICS_ENTRY_LIMIT} bytes: {binary.stat().st_size}"
            )
        return binary, "kstudio"

    import importlib.util
    import sys
    sys.path.insert(0, str(OS_ROOT / "src" / "infrastructure"))
    spec = importlib.util.spec_from_file_location(
        "linux_platform_e2e", OS_ROOT / "verification" / "linux_platform_e2e.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    source = home / "kense-signed-graphics.c"
    binary = home / "kense-signed-graphics.kelf"
    source.write_text(module.GUI_APP_SOURCE, encoding="utf-8")
    module.compile_gui_app(WAYLAND_ROOT, source, binary)
    return binary, "fixture"


def package(home: Path, env: dict[str, str]) -> tuple[Path, str, Path, str]:
    project = home / "KStudio graphics project"
    shutil.copytree(OS_ROOT / "examples" / "kap", project)
    for name in ("bin", "integrity", "certification"):
        (project / name).mkdir()
    entry = "bin/linux-arm64"
    entry_binary, entry_kind = graphics_entry(home)
    shutil.copyfile(entry_binary, project / entry)
    manifest = json.loads((project / "manifest.json").read_text())
    publisher_key, publisher = key(home, "publisher.key")
    issuer_key, issuer = key(home, "issuer.key")
    manifest.update(
        id="kstudio-signed",
        publisher=publisher,
        entry=entry,
        surface="wayland",
        graphicsProtocol="kense-os.graphics.v1",
    )
    (project / "manifest.json").write_text(json.dumps(manifest, separators=(",", ":")))
    digest_report = run_cli(env, "package", "digest", str(project))
    sums = project / "integrity" / "SHA256SUMS"
    sums.write_text(digest_report["checksums"])
    sign(publisher_key, sums, project / "integrity" / "publisher.sig")
    now = int(time.time())
    certificate = {
        "schema": "kense-os.cert.v1",
        "issuer": issuer,
        "id": "kstudio-signed",
        "version": digest_report["version"],
        "publisher": publisher,
        "contentSha256": digest_report["contentSha256"],
        "evidenceSha256": hashlib.sha256(
            (project / "tests" / "conformance.json").read_bytes()).hexdigest(),
        "reviewedFeatures": digest_report["features"],
        "passedCases": digest_report["cases"],
        "issuedAt": now - 10,
        "expiresAt": now + 600,
    }
    certificate_path = project / "certification" / "certificate.json"
    certificate_path.write_text(json.dumps(certificate, separators=(",", ":")))
    sign(issuer_key, certificate_path, project / "certification" / "certificate.sig")
    archive = home / "kstudio-signed.kapp"
    built = run_cli(env, "package", "build", str(project), str(archive))
    if built["id"] != "kstudio-signed":
        raise RuntimeError("signed graphics package identity mismatch")
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    issuer_dir = home / ".kense-os" / "trust" / "issuers"
    approvals = home / ".kense-os" / "trust" / "approvals"
    revoked = home / ".kense-os" / "trust" / "revoked"
    for directory in (issuer_dir, approvals, revoked):
        directory.mkdir(parents=True)
    (issuer_dir / issuer).write_text(str(now + 600))
    (approvals / digest).write_text(f"install kstudio-signed {digest}\n")
    return archive, digest, project, entry_kind


def launch_signed_graphics(home: Path, env: dict[str, str]) -> dict[str, object]:
    apps = home / "apps"
    files = home / "files"
    config = home / "config"
    state = home / "state"
    apps.mkdir()
    (files / "Linux").mkdir(parents=True)
    config.mkdir()
    state.mkdir()
    env.update(
        KENSE_OS_APPS_DIR=str(apps),
        KENSE_OS_FILES_DIR=str(files),
        KENSE_OS_CONFIG_DIR=str(config),
        KENSE_OS_WAYLAND_ROOT=str(WAYLAND_ROOT),
    )
    archive, digest, project, entry_kind = package(home, env)
    installed = run_cli(env, "app", "install", str(archive))
    if not installed.get("ok") or installed.get("sha256") != digest:
        raise RuntimeError(f"signed KAP graphics install failed: {installed}")
    binary = apps / "kense-kstudio-signed.kelf"
    sidecar = apps / "kense-kstudio-signed.kapp.json"
    if not binary.is_file() or not sidecar.is_file():
        raise RuntimeError("verified graphics package did not materialize a launcher sidecar")
    if file_digest(binary) != file_digest(project / "bin/linux-arm64"):
        raise RuntimeError("installed binary differs from the packaged entry")
    manifest = json.loads(sidecar.read_text())
    if (manifest.get("graphicsProtocol") != "kense-os.graphics.v1" or
            manifest.get("packageSha256") != digest or
            manifest.get("memory_mb") != 1024 or
            manifest.get("env", {}).get("SDL_VIDEODRIVER") != "wayland" or
            manifest.get("env", {}).get("SDL_GPU_DRIVER") != "vulkan"):
        raise RuntimeError("materialized sidecar is not bound to the signed package")
    guest = subprocess.Popen(
        [sys.executable, "-B", str(OS_ROOT / "src" / "infrastructure" / "guest.py"),
         str(state), str(os.getpid()), str(files / "Linux")],
        env=env,
    )
    window = title = frame = False
    guest_exit = None
    features = {}
    frame_hash = ""
    elapsed_s = None
    image = None
    try:
        deadline = time.monotonic() + 30
        while not (state / "status").exists() and time.monotonic() < deadline:
            if guest.poll() is not None:
                raise RuntimeError("signed graphics guest exited before startup")
            time.sleep(0.05)
        if not (state / "status").exists():
            raise RuntimeError("signed graphics guest startup timed out")
        start = time.monotonic()
        (state / "app0.task").write_text("1\nkstudio-signed\n")
        for step in range(120):
            time.sleep(0.5)
            surfaces = list(state.glob("app-surface-*"))
            if not surfaces:
                continue
            surface = surfaces[0]
            try:
                window = primary_epoch((surface / "windows").read_bytes()) == 1
                title = entry_kind == "fixture" or (surface / "title-0-1").read_bytes() == b"KStudio"
                if not (window and title):
                    continue
                path = surface / "frame"
                payload = path.read_bytes()
                path.unlink()
                image = read_frame(payload, image)
                features = workbench_features(image)
                frame = image.size == (960, 640) and (entry_kind == "fixture" or features["drawn"])
                print("SIGNED_KAP_FRAME", step, image.size, features, flush=True)
                if frame and entry_kind == "kstudio":
                    elapsed_s = round(time.monotonic() - start, 3)
                    SIGNED_FRAME.write_bytes(b"960 640\n" + image.tobytes("raw", "BGRA"))
                    image.save(SIGNED_FRAME.with_suffix(".png"))
                    frame_hash = file_digest(SIGNED_FRAME)
            except FileNotFoundError:
                continue
            if window and title and frame:
                break
    finally:
        (state / "stop").touch()
        try:
            guest_exit = guest.wait(timeout=30)
        except subprocess.TimeoutExpired:
            guest.kill()
            guest_exit = -9
    result = {
        "installed": True,
        "package_sha256": digest,
        "materialized_binary": str(binary),
        "materialized_manifest": str(sidecar),
        "window": window,
        "title": title,
        "frame": frame,
        "frame_sha256": frame_hash,
        "first_drawn_s": elapsed_s,
        "poll_interval_s": 0.5,
        "features": features,
        "guest_exit": guest_exit,
        "entry_kind": entry_kind,
        "entry_bytes": binary.stat().st_size,
        "entry_source": os.environ.get("KENSE_OS_SIGNED_KAP_BINARY", "fixture"),
        "entry_sha256": file_digest(binary),
        "entry_source_sha256": file_digest(Path(env["KENSE_OS_SIGNED_KAP_BINARY"])) if entry_kind == "kstudio" else "",
        "scope": "signed installation, primary window, title and first drawn workbench, excluding resize",
        "materialized_memory_mb": manifest.get("memory_mb"),
        "materialized_env": manifest.get("env", {}),
    }
    if not (window and title and frame and guest_exit == 0):
        raise RuntimeError(f"signed KAP graphics launch failed: {result}")
    if entry_kind == "kstudio":
        # Retain the actual signed archive for inspection. Trust, approvals
        # and the ephemeral private keys never leave the disposable profile.
        packages = SIGNED_FRAME.parent / "signed-kap"
        packages.mkdir(exist_ok=True)
        saved = packages / f"{digest}.kapp"
        if not saved.exists():
            shutil.copyfile(archive, saved)
        if file_digest(saved) != digest:
            raise RuntimeError("archived signed KAP differs from installed package")
        result["audit_package"] = str(saved.relative_to(KSTUDIO))
        result["trust_scope"] = "disposable test profile and ephemeral issuer only"
    return result


def main() -> int:
    if not CLI.is_file() or not WAYLAND_ROOT.is_dir():
        raise SystemExit("signed KAP graphics prerequisites are missing")
    with tempfile.TemporaryDirectory(prefix="kense-signed-kap-graphics-") as directory:
        home = Path(directory)
        env = dict(os.environ, HOME=directory, USERPROFILE=directory,
                   KENSE_OS_GRAPHICS_PROTOCOL="kense-os.graphics.v1")
        report = KSTUDIO / "build" / "audit" / "kense-os-signed-kap-graphics-e2e.json"
        report.write_text(json.dumps({"installed": False, "status": "blocked"}))
        result = launch_signed_graphics(home, env)
        report.write_text(json.dumps(result, indent=2, ensure_ascii=False) + "\n")
        print(f"PASS signed KAP graphics package installed, materialized and rendered {result['entry_kind']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
