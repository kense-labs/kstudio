#!/usr/bin/env python3
"""Audit the Kense OS graphical host without changing the machine state.

The audit distinguishes a pure-K window model from a real host launch. It does
not start a desktop process because that would be an interactive external
operation and would leave the low-load serial workflow.
"""

from __future__ import annotations

from datetime import datetime, timezone
import json
import os
import re
import shutil
import sys
from pathlib import Path

from kense_os_frame import (BINARY, BUILD, FRAME, MANIFEST, RESIZED, RUN, SIGNED_FRAME, digest, primary_epoch,
                            read_frame, source_digest, workbench_features)


def window_evidence() -> tuple[bool, bool, bool, bool, bool]:
    try:
        run = json.loads(RUN.read_text())
        build = json.loads(BUILD.read_text())
        if not isinstance(run, dict) or not isinstance(build, dict):
            raise ValueError("malformed receipt")
        epoch = primary_epoch((run.get("windows", "") + "\n").encode())
        created = epoch > 0 and run.get("epoch") == epoch
        titled = created and run.get("title") == "KStudio"
        current = (build.get("binary_sha256") == run.get("binary_sha256") == digest(BINARY)
                   and build.get("source_sha256") == run.get("source_sha256") == source_digest()
                   and run.get("manifest_sha256") == digest(MANIFEST))
        presented = titled and run.get("frames", 0) > 0
        if not presented or not current or not run.get("frame_sha256"):
            return created, titled, presented, current, False
        image = read_frame(FRAME.read_bytes())
        if not run.get("resized_sha256"):
            return created, titled, presented, current, False
        resized = read_frame(RESIZED.read_bytes())
        passed = (run.get("status") == "pass" and run.get("guest_exit") == 0 and run["frames"] >= 2
                  and run["frame_sha256"] == digest(FRAME)
                  and run["resized_sha256"] == digest(RESIZED)
                  and image.size == (960, 640) and resized.size == (1024, 768)
                  and list(image.size) == run.get("initial_size") and list(resized.size) == run.get("size")
                  and workbench_features(image)["drawn"] and workbench_features(resized)["drawn"])
        return created, titled, presented, current, passed
    except (OSError, ValueError, TypeError, AttributeError):
        return False, False, False, False, False


def signed_workbench(report: dict) -> bool:
    try:
        if report.get("entry_kind") != "kstudio" or report.get("frame_sha256") != digest(SIGNED_FRAME):
            return False
        image = read_frame(SIGNED_FRAME.read_bytes())
        return image.size == (960, 640) and workbench_features(image)["drawn"]
    except (OSError, ValueError, TypeError, AttributeError):
        return False


def signed_package(report: dict) -> bool:
    """Recheck the exact archive retained by the disposable installer."""
    sha = report.get("package_sha256")
    if not isinstance(sha, str) or not re.fullmatch("[0-9a-f]{64}", sha):
        return False
    package = SIGNED_FRAME.parent / "signed-kap" / f"{sha}.kapp"
    try:
        return (report.get("audit_package") == f"build/audit/signed-kap/{sha}.kapp"
                and not package.is_symlink() and package.is_file()
                and package.stat().st_size > 0 and digest(package) == sha)
    except OSError:
        return False


def graphics_ready(runtime: bool, desktop: bool, signed: bool, sidecar: bool,
                   wayland: bool, resized_window: bool) -> bool:
    """A sidecar alone cannot certify installation of the signed application."""
    return all((runtime, desktop, signed, sidecar, wayland, resized_window))


def record_evidence(target: Path, result: dict, signed: Path, capability: Path) -> None:
    inputs = (BUILD, RUN, BINARY, MANIFEST, FRAME, RESIZED, SIGNED_FRAME, signed, capability)
    evidence = {
        "schema": "kstudio.kense_os.native_graphics_evidence.v5",
        "generated_at_utc": datetime.now(timezone.utc).isoformat(),
        "target": "Kense OS", "mode": "pure-ide",
        "status": result["status"], "blocker": result["blocker"],
        "source_sha256": source_digest(),
        "files_sha256": {p.name: digest(p) if p.is_file() else None for p in (*inputs, target)},
        "scope": ["KStudio ARM64 PIE", "Wayland window and redraw", "signed KAP install and first frame"],
        "separate_gates": ["interaction and restart", "performance", "Rust pixels", "ledger", "K contracts"],
    }
    for key, path in (("build", BUILD), ("window", RUN), ("signed_kap", signed)):
        try:
            evidence[key] = json.loads(path.read_text())
        except (OSError, ValueError):
            evidence[key] = None
    target.with_name("kense-os-native-graphics-evidence-current.json").write_text(
        json.dumps(evidence, ensure_ascii=False, indent=2) + "\n")


def executable(name: str) -> str | None:
    return shutil.which(name)


def main() -> int:
    project = Path(__file__).resolve().parents[1]
    workspace = project.parent
    os_root = workspace / "kense" / "os"
    os_build = os_root / "build"
    kense_cli = executable("kense") or executable("kense-os") or executable("kense-cli")
    desktop_candidates = [
        os_build / "kense-os-desktop",
        os_build / "Kense OS.app" / "Contents" / "MacOS" / "kense-os-desktop",
    ]
    desktop_binary = next((p for p in desktop_candidates if p.is_file()), None)
    package_candidates = [
        project / "build" / "KStudio.kapp",
        project / "build" / "kstudio.kapp",
    ]
    package = next((p for p in package_candidates if p.is_file()), None)
    manifest_candidates = [
        project / "packaging" / "kense-os" / "kense-kstudio.kapp.json",
        project / "build" / "kense-kstudio.kapp.json",
    ]
    manifest_path = next((p for p in manifest_candidates if p.is_file()), None)
    manifest = {}
    if manifest_path is not None:
        try:
            manifest = json.loads(manifest_path.read_text())
        except (OSError, json.JSONDecodeError):
            manifest = {}
    graphics_manifest_valid = (
        isinstance(manifest, dict)
        and manifest.get("schema") == "kense-os.app.v1"
        and manifest.get("id") == "kstudio"
        and manifest.get("surface") == "wayland"
        and manifest.get("network") == "offline"
        and manifest.get("workspace") == "rw"
        and isinstance(manifest.get("env"), dict)
        and manifest["env"].get("KSTUDIO_MODE") == "ide"
    )
    capability_report = project / "build" / "audit" / "kense-os-capabilities-current.json"
    capability = {}
    if capability_report.is_file():
        try:
            capability = json.loads(capability_report.read_text())
        except (OSError, json.JSONDecodeError):
            capability = {}

    platform_e2e_report = project / "build" / "audit" / "kense-os-wayland-platform-e2e-current.log"
    kstudio_e2e_report = RUN
    desktop_bridge_report = project / "build" / "audit" / "kense-os-kstudio-desktop-e2e.log"
    signed_kap_report = project / "build" / "audit" / "kense-os-signed-kap-graphics-e2e.json"
    wayland_build_report = project / "build" / "audit" / "kense-os-kstudio-wayland-build.log"
    adapter_source = workspace / "kense" / "os" / "guest" / "wayland.c"
    platform_e2e_pass = platform_e2e_report.is_file() and "ALL Kense OS UNIVERSAL LINUX APPLICATION PLATFORM E2E CHECKS PASSED" in platform_e2e_report.read_text(errors="replace")
    (kstudio_window_created, kstudio_title_announced, kstudio_frame_presented,
     kstudio_current, kstudio_window_e2e_pass) = window_evidence()
    desktop_bridge_text = desktop_bridge_report.read_text(errors="replace") if desktop_bridge_report.is_file() else ""
    desktop_bridge_e2e_pass = "PASS Kense OS desktop KGPUI launch and KStudio first-frame acceptance" in desktop_bridge_text
    signed_kap = {}
    if signed_kap_report.is_file():
        try:
            signed_kap = json.loads(signed_kap_report.read_text())
        except (OSError, json.JSONDecodeError):
            signed_kap = {}
    signed_kap_e2e_pass = (
        signed_kap.get("installed") is True
        and signed_kap.get("window") is True
        and signed_kap.get("title") is True
        and signed_kap.get("frame") is True
        and signed_kap.get("guest_exit") == 0
        and signed_package(signed_kap)
        and signed_workbench(signed_kap)
    )
    # A fixture can exercise the installer and compositor while hiding a
    # missing KStudio ELF. The release audit must fail closed unless the report
    # proves that the materialized entry came from the real KStudio Wayland
    # binary.
    entry_source = signed_kap.get("entry_source", "")
    entry_source_path = Path(entry_source) if isinstance(entry_source, str) else Path("")
    signed_kap_real_entry = (
        signed_kap.get("entry_kind") == "kstudio"
        and isinstance(entry_source, str)
        and len(entry_source) > 0
        and entry_source != "fixture"
        and entry_source_path.is_file()
        and entry_source_path.resolve() == BINARY.resolve()
        and signed_kap.get("entry_source_sha256") == digest(BINARY)
        and int(signed_kap.get("entry_bytes", 0) or 0) > 0
    )
    wayland_build_text = wayland_build_report.read_text(errors="replace") if wayland_build_report.is_file() else ""
    wayland_binary = project / "build" / "kense-kstudio-arm64-wayland-pie"
    wayland_binary_symbols = False
    if wayland_binary.is_file():
        with wayland_binary.open("rb") as stream:
            carry = b""
            while True:
                chunk = stream.read(1024 * 1024)
                if not chunk:
                    break
                data = carry + chunk
                if b"wl_display_connect_to_fd" in data:
                    wayland_binary_symbols = True
                    break
                carry = data[-64:]
    wayland_backend_configured = ("SDL_WAYLAND" in wayland_build_text and "SDL_VULKAN" in wayland_build_text) or wayland_binary_symbols
    seat_release_implemented = adapter_source.is_file() and ".release=destroy" in adapter_source.read_text(errors="replace")

    runtime_found = bool(kense_cli or desktop_binary)
    graphics_host_found = desktop_binary is not None
    # The capability report distinguishes query and graphics KAP support.
    # Signed graphics is accepted only after the capability and real compositor
    # E2E both pass. The KStudio sidecar remains visible as a separate protocol.
    capability_graphics = (
        "graphics" in capability.get("kinds", [])
        and capability.get("graphics", {}).get("available") is True
        and capability.get("graphics", {}).get("protocol") == "kense-os.graphics.v1"
        and capability.get("graphics", {}).get("signedKap") is True
    )
    kap_graphics_protocol = capability_graphics and signed_kap_e2e_pass and signed_kap_real_entry
    system_graphics_protocol = (
        graphics_manifest_valid
        and manifest.get("graphicsProtocol") == "kense-os.graphics.v1"
        and desktop_binary is not None
        and wayland_binary.is_file()
        and desktop_bridge_e2e_pass
    )
    app_protocol = kap_graphics_protocol or system_graphics_protocol
    # A launch protocol alone is insufficient for native graphics acceptance.
    # Require the current binary to submit a complete workbench through Wayland
    # so a host capability report cannot mask a broken presentation path.
    ready = graphics_ready(runtime_found, graphics_host_found, kap_graphics_protocol,
                           system_graphics_protocol, wayland_backend_configured, kstudio_window_e2e_pass)
    status = "pass" if ready else "blocked"
    blockers = []
    if not runtime_found or not graphics_host_found:
        blockers.append("Kense OS host binary or runtime is unavailable")
    if not kap_graphics_protocol:
        blockers.append("signed KAP graphics capability or compositor E2E is unavailable")
    if not system_graphics_protocol:
        blockers.append("system graphics manifest or desktop bridge evidence is unavailable")
    if signed_kap_e2e_pass and not signed_kap_real_entry:
        blockers.append("signed KAP report did not prove a real KStudio ELF entry")
    if not wayland_backend_configured:
        blockers.append("Wayland backend unavailable")
    if not kstudio_current:
        blockers.append("missing or stale KStudio source, executable or manifest evidence")
    if not kstudio_window_e2e_pass:
        blockers.append(
            "the Wayland guest lacks a verified titled KStudio window with drawn workbench content before and after resize"
        )
    blocker = "" if ready else "; ".join(blockers)
    result = {
        "schema": "kstudio.kense_os.native_graphics_audit.v1",
        "status": status,
        "runtime_found": runtime_found,
        "runtime_path": kense_cli,
        "desktop_host_found": graphics_host_found,
        "desktop_host_path": str(desktop_binary) if desktop_binary else "",
        "kstudio_package_found": package is not None,
        "kstudio_package_path": str(package) if package else "",
        "graphics_manifest_found": manifest_path is not None,
        "graphics_manifest_path": str(manifest_path) if manifest_path else "",
        "graphics_manifest_valid": graphics_manifest_valid,
        "graphics_launch_protocol": app_protocol,
        "kap_graphics_launch_protocol": kap_graphics_protocol,
        "system_graphics_sidecar_protocol": system_graphics_protocol,
        "system_graphics_protocol": manifest.get("graphicsProtocol", ""),
        "native_window_ready": ready,
        "capability_report": str(capability_report),
        "capability_kinds": capability.get("kinds", []),
        "capability_graphics": capability_graphics,
        "signed_kap_graphics_e2e_pass": signed_kap_e2e_pass,
        "signed_kap_real_entry": signed_kap_real_entry,
        "signed_kap_entry_kind": signed_kap.get("entry_kind", ""),
        "signed_kap_entry_source": entry_source,
        "signed_kap_graphics_e2e_report": str(signed_kap_report),
        "wayland_backend_configured": wayland_backend_configured,
        "wayland_build_report": str(wayland_build_report),
        "wayland_binary": str(wayland_binary),
        "seat_release_implemented": seat_release_implemented,
        "platform_wayland_e2e_pass": platform_e2e_pass,
        "platform_wayland_e2e_report": str(platform_e2e_report),
        "kstudio_window_created": kstudio_window_created,
        "kstudio_title_announced": kstudio_title_announced,
        "kstudio_frame_presented": kstudio_frame_presented,
        "kstudio_current_inputs": kstudio_current,
        "kstudio_window_e2e_pass": kstudio_window_e2e_pass,
        "kstudio_window_e2e_report": str(kstudio_e2e_report),
        "desktop_bridge_e2e_pass": desktop_bridge_e2e_pass,
        "desktop_bridge_e2e_report": str(desktop_bridge_report),
        "blocker": blocker,
        "launch_admission_contract": "see separate verification of tests/kense_os_launch_test.k",
        "launch_admission_ready": ready,
        "verification_scope": [
            "pure-K kense_os_window::classify_native_window_host",
            "pure-K kense_os_window::open/hide/restore/close",
            "pure-K kense_os_launch::classify_launch",
            "pure-K kense_os_launch::native_graphics_launch_ready",
        ],
    }
    output = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    print(output, end="")
    if len(sys.argv) > 1:
        target = Path(sys.argv[1])
        target.write_text(output)
        if target.name == "kense-os-native-graphics-current.json":
            record_evidence(target, result, signed_kap_report, capability_report)
    return 0 if ready else 2


if __name__ == "__main__":
    raise SystemExit(main())
