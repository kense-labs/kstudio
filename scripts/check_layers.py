#!/usr/bin/env python3
"""Enforce Pure-K + strict DDD layer boundaries in KStudio."""

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "src"

IMPORT_RE = re.compile(r"^\s*import\s+([A-Za-z0-9_.]+)\s*;", re.M)

FORBIDDEN_NATIVE_EXTS = {".c", ".h", ".cc", ".cpp", ".m", ".mm", ".rs", ".go", ".js", ".ts"}

DOMAIN_FORBIDDEN = ("src.application", "src.infrastructure", "src.interfaces", "os", "http", "net", "gfx", "kui", "kgpui")
INFRA_FORBIDDEN = ("src.application", "src.interfaces")
APP_FORBIDDEN = ("src.interfaces",)


def main() -> int:
    errors: list[str] = []

    # 1. Pure-K check: zero C/ObjC/Rust/Go/JS files in apps/kense/src or root
    for p in ROOT.rglob("*"):
        if not p.is_file():
            continue
        rel = p.relative_to(ROOT)
        if rel.parts[0] in ("build", "assets"):
            continue
        if p.suffix.lower() in FORBIDDEN_NATIVE_EXTS:
            errors.append(f"Non-K source file forbidden in pure-K app: {rel}")

    # 2. DDD inward dependency check
    for kfile in sorted(SRC.rglob("*.k")):
        rel = kfile.relative_to(SRC)
        layer = rel.parts[0]
        imports = IMPORT_RE.findall(kfile.read_text(encoding="utf-8"))
        for imp in imports:
            if layer == "domain":
                if any(imp == f or imp.startswith(f + ".") for f in DOMAIN_FORBIDDEN):
                    errors.append(f"domain/{rel.name} must not import {imp}")
            elif layer == "infrastructure":
                if any(imp == f or imp.startswith(f + ".") for f in INFRA_FORBIDDEN):
                    errors.append(f"infrastructure/{rel.name} must not import {imp}")
            elif layer == "application":
                if any(imp == f or imp.startswith(f + ".") for f in APP_FORBIDDEN):
                    errors.append(f"application/{rel.name} must not import {imp}")

    # 3. Direct welcome check: ensure welcome_view.k exists and contains no login/password forms
    welcome_src = (SRC / "interfaces" / "welcome_view.k").read_text(encoding="utf-8").lower()
    for banned in ("password_field", "in_password", "oauth", "sign in with"):
        if banned in welcome_src:
            errors.append(f"welcome_view.k must not contain login/auth UI (found '{banned}')")

    if errors:
        for e in errors:
            print(f"FAIL: {e}", file=sys.stderr)
        return 1

    print("PASS: Pure-K + DDD layer boundaries + direct welcome invariants verified")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
