#!/usr/bin/env python3
"""Audit the pure-K Windows transport wiring without claiming runtime support.

This is a source-structure check. It deliberately does not replace `k check`,
formal verification, or a Windows desktop run.
"""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def check_group(text: str, name: str, symbols: list[str]) -> dict[str, object]:
    present = {symbol: symbol in text for symbol in symbols}
    return {"name": name, "passed": all(present.values()), "symbols": present}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", type=Path, default=Path.cwd())
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    root = args.project_root.resolve()
    stdio_path = root / "src" / "infrastructure" / "stdio_proc.k"
    terminal_path = root / "src" / "infrastructure" / "terminal_pty.k"
    stdio = stdio_path.read_text(encoding="utf-8") if stdio_path.is_file() else ""
    terminal = terminal_path.read_text(encoding="utf-8") if terminal_path.is_file() else ""

    groups = [
        check_group(stdio, "win32_process_and_pipe", [
            "kernel32.dll", "CreatePipe", "SetHandleInformation", "CreateProcessW",
            "CreateProcessA", "ReadFile", "WriteFile", "PeekNamedPipe",
            "WaitForSingleObject", "GetExitCodeProcess", "CloseHandle",
            "TerminateProcess",
        ]),
        check_group(stdio, "unicode_and_argument_boundary", [
            "utf8_to_utf16le", "WIN_STARTF_USESTDHANDLES", "win_append_arg",
            "backslashes * 2 + 1",
        ]),
        check_group(terminal, "redirected_terminal_lifecycle", [
            "spawn_windows_shell", "stdio_proc::spawn", "stdio_proc::write_all",
            "stdio_proc::read_stdout_nonblock", "stdio_proc::read_stderr_nonblock",
            "stdio_proc::capture_status", "stdio_proc::terminate",
            "stdio_proc::close_windows_pipes",
        ]),
        check_group(terminal, "terminal_tail_drain_and_shell_detection", [
            "base_lower", "to_lower(base_lower[..])", "out_n <= 0 && err_n <= 0",
            "Full-screen",
        ]),
    ]
    report = {
        "schema": "kstudio.win32_backend_source_audit.v1",
        "project_root": str(root),
        "source_check_required": True,
        "runtime_claim": False,
        "conpty_claim": False,
        "sources": {
            "stdio_proc.k": {"path": str(stdio_path), "sha256": sha256(stdio_path) if stdio_path.is_file() else None},
            "terminal_pty.k": {"path": str(terminal_path), "sha256": sha256(terminal_path) if terminal_path.is_file() else None},
        },
        "groups": groups,
        "passed": all(bool(group["passed"]) for group in groups),
        "limitations": [
            "This report does not prove k check or formal verification.",
            "Redirected pipes do not provide ConPTY console-device semantics.",
            "A real Windows host is required for graphics, input, Unicode path and runtime evidence.",
        ],
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
