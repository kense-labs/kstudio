#!/usr/bin/env python3
"""Record reproducible host-platform build and rendering prerequisites.

This audit reports facts and missing tools. It does not claim that a foreign
OS passed a gate when that OS was not actually run.
"""

from __future__ import annotations

import argparse
import json
import os
import platform
import shutil
import subprocess
import sys
from pathlib import Path


def command_version(command: str) -> str | None:
    path = shutil.which(command)
    if path is None:
        return None
    if command == "codesign":
        return path
    try:
        result = subprocess.run([path, "--version"], capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.SubprocessError):
        return path
    lines = (result.stdout or result.stderr).splitlines()
    return lines[0].strip() if lines else path


def command_available(command: str) -> bool:
    if shutil.which(command) is not None:
        return True
    if command in ("metal", "actool"):
        xcrun = shutil.which("xcrun")
        if xcrun is None:
            return False
        try:
            return subprocess.run([xcrun, "--find", command], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5).returncode == 0
        except (OSError, subprocess.SubprocessError):
            return False
    return False


def pkg_config_probe(packages: list[str]) -> dict[str, object]:
    pkg_config = shutil.which("pkg-config")
    if pkg_config is None:
        return {"tool": None, "available": False, "packages": {package: False for package in packages}}
    result: dict[str, bool] = {}
    for package in packages:
        try:
            probe = subprocess.run([pkg_config, "--exists", package], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
            result[package] = probe.returncode == 0
        except (OSError, subprocess.SubprocessError):
            result[package] = False
    return {"tool": pkg_config, "available": True, "packages": result}


def graphics_preflight(name: str) -> dict[str, object]:
    if name == "linux":
        packages = pkg_config_probe(["x11", "wayland-client", "xkbcommon", "vulkan"])
        return {
            "backend": "vulkan",
            "pkg_config": packages,
            "commands": {command: command_available(command) for command in ("cmake", "ninja", "glslangValidator", "spirv-val", "vulkaninfo")},
            "display_environment": {"DISPLAY": bool(os.environ.get("DISPLAY")), "WAYLAND_DISPLAY": bool(os.environ.get("WAYLAND_DISPLAY"))},
        }
    if name == "windows":
        return {"backend": "direct3d12-or-vulkan", "commands": {command: command_available(command) for command in ("cmake", "ninja", "glslangValidator", "spirv-val")}}
    if name == "macos":
        return {"backend": "metal", "commands": {command: command_available(command) for command in ("xcrun", "metal", "actool", "codesign")}}
    return {"backend": "unknown", "commands": {}}


def windows_process_backend(project_root: Path) -> dict[str, object]:
    """Report whether the source contains the required native Win32 transport.

    The KStudio subprocess and LSP paths require a bidirectional process
    transport.  A POSIX-only `pipe`/`posix_spawn` implementation cannot be
    counted as Windows runtime support, even when the compiler and packaging
    tools are installed.  Keep this check source-based so it remains useful
    from a macOS or Linux audit host.
    """

    source = project_root / "src" / "infrastructure" / "stdio_proc.k"
    text = source.read_text(encoding="utf-8") if source.is_file() else ""
    required_symbols = [
        "kernel32.dll",
        "CreatePipe",
        "SetHandleInformation",
        "ReadFile",
        "WriteFile",
        "PeekNamedPipe",
        "WaitForSingleObject",
        "GetExitCodeProcess",
        "CloseHandle",
        "TerminateProcess",
    ]
    present = {symbol: symbol in text for symbol in required_symbols}
    present["CreateProcessA"] = "CreateProcessA" in text
    present["CreateProcessW"] = "CreateProcessW" in text
    present["CreateProcess"] = present["CreateProcessA"] or present["CreateProcessW"]
    available = all(present[symbol] for symbol in required_symbols) and present["CreateProcess"]
    return {
        "status": "available" if available else "blocked",
        "available": available,
        "source": str(source),
        "required_symbols": present,
        "blocking_reason": None if available else "stdio_proc.k has no complete kernel32 process/pipe transport",
    }


def windows_terminal_backend(project_root: Path) -> dict[str, object]:
    """Report whether the integrated terminal has a native Windows path."""

    source = project_root / "src" / "infrastructure" / "terminal_pty.k"
    text = source.read_text(encoding="utf-8") if source.is_file() else ""
    posix_symbols = ["openpty", "posix_spawn", "TIOCSWINSZ"]
    has_posix_path = all(symbol in text for symbol in posix_symbols)
    windows_symbols = [
        "spawn_windows_shell",
        "stdio_proc::spawn",
        "stdio_proc::read_stdout_nonblock",
        "stdio_proc::write_all",
        "stdio_proc::terminate",
    ]
    present = {symbol: symbol in text for symbol in windows_symbols}
    available = all(present.values())
    return {
        "status": "available" if available else "blocked",
        "available": available,
        "source": str(source),
        "windows_symbols": present,
        "transport": "redirected_win32_pipes" if available else None,
        "conpty": False,
        "posix_path_detected": has_posix_path,
        "blocking_reason": None if available else (
            "terminal_pty.k currently exposes only POSIX openpty/posix_spawn"
            if has_posix_path else "terminal_pty.k has no complete Windows terminal transport"
        ),
    }


def missing_graphics_dependencies(preflight: dict[str, object]) -> list[str]:
    missing: list[str] = []
    pkg_config = preflight.get("pkg_config")
    if isinstance(pkg_config, dict):
        packages = pkg_config.get("packages")
        if isinstance(packages, dict):
            missing.extend(package for package, available in packages.items() if not available)
        elif not pkg_config.get("available", False):
            missing.append("pkg-config")
    commands = preflight.get("commands")
    if isinstance(commands, dict):
        missing.extend(command for command, available in commands.items() if not available)
    return missing


def host_platform() -> str:
    if sys.platform == "darwin":
        return "macos"
    if sys.platform == "win32":
        return "windows"
    if sys.platform.startswith("linux"):
        return "linux"
    return platform.system().lower()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", type=Path, default=Path.cwd())
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    name = host_platform()
    expected_backend = {
        "macos": "metal",
        "windows": "direct3d12-or-vulkan",
        "linux": "vulkan",
    }.get(name, "unknown")
    required = {
        "macos": ["k", "python3", "xcrun", "codesign"],
        "linux": ["k", "python3", "cmake", "tar"],
        "windows": ["k", "python", "cmake", "powershell"],
    }.get(name, ["k", "python3"])
    tools = {tool: command_version(tool) for tool in required}
    graphics = graphics_preflight(name)
    missing_graphics = missing_graphics_dependencies(graphics)
    windows_backend = windows_process_backend(args.project_root)
    windows_terminal = windows_terminal_backend(args.project_root)
    display_available = bool(
        isinstance(graphics.get("display_environment"), dict)
        and any(bool(value) for value in graphics["display_environment"].values())
    )
    if any(version is None for version in tools.values()):
        status = "missing_host_tools"
    elif name == "windows" and (not windows_backend["available"] or not windows_terminal["available"]):
        status = "implementation_blocked"
    elif missing_graphics and name == "linux":
        status = "missing_graphics_dependencies"
    elif name == "linux" and not display_available:
        status = "headless_no_display"
    else:
        status = "ready_for_host_execution"
    report = {
        "schema": "kstudio.platform_matrix.v1",
        "project_root": str(args.project_root.resolve()),
        "host": {
            "platform": name,
            "system": platform.system(),
            "release": platform.release(),
            "machine": platform.machine(),
            "python": platform.python_version(),
        },
        "expected_gpu_backend": expected_backend,
        "tools": tools,
        "missing_tools": [tool for tool, version in tools.items() if version is None],
        "graphics_preflight": graphics,
        "missing_graphics_dependencies": missing_graphics,
        "runtime_capabilities": {
            "windows_process_backend": windows_backend,
            "windows_terminal_backend": windows_terminal,
            "linux_display_available": display_available if name == "linux" else None,
            "host_runtime_claim": status == "ready_for_host_execution",
        },
        "artifacts": {
            "binary": str((args.project_root / "build" / ("kstudio.exe" if name == "windows" else "kstudio")).resolve()),
            "package_target": {
                "macos": "KStudio.app",
                "linux": "KStudio-linux-<arch>.tar.gz",
                "windows": "KStudio-windows-<arch>.zip",
            }.get(name),
        },
        "gates": {
            "source_check": "k check --locked --offline main.k",
            "formal_verification": "k verify main.k --solver builtin --stats",
            "host_visual": "make rust-visual-gate",
            "foreign_os_evidence": "required before claiming that OS passed",
        },
        "status": status,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
