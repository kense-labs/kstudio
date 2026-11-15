#!/usr/bin/env python3
"""k-clean helper (M): inventory / remove stale AI-eng junk. Default dry-run.

Usage:
  python3 .kstudio/workflow/clean-kstudio.py
  python3 .kstudio/workflow/clean-kstudio.py --apply
"""
from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
KS = ROOT / ".kstudio"
CURSOR = ROOT / ".cursor"
DEPRECATED_SKILLS: tuple[str, ...] = ("k-dispatch",)  # renamed → k-task; remove leftovers


def rel(p: Path) -> str:
    try:
        return str(p.relative_to(ROOT))
    except ValueError:
        return str(p)


def collect() -> dict[str, list[Path]]:
    delete: list[Path] = []
    flag: list[Path] = []
    rebuild: list[Path] = []

    # __pycache__ under .kstudio
    if KS.is_dir():
        for p in KS.rglob("__pycache__"):
            delete.append(p)
        for p in KS.rglob("*.pyc"):
            delete.append(p)

    # deprecated skill dirs in authority + cursor mirrors
    for name in DEPRECATED_SKILLS:
        for base in (KS / "skills", CURSOR / "skills"):
            d = base / name
            if d.exists():
                delete.append(d)
        cmd = CURSOR / "commands" / f"{name}.md"
        if cmd.exists():
            delete.append(cmd)

    # .cursor skills/commands that are not in .kstudio/skills (orphans)
    auth = KS / "skills"
    auth_names = set()
    if auth.is_dir():
        auth_names = {
            d.name
            for d in auth.iterdir()
            if d.is_dir() and d.name.startswith("k-") and (d / "SKILL.md").is_file()
        }
    cur_skills = CURSOR / "skills"
    if cur_skills.is_dir():
        for d in cur_skills.iterdir():
            if d.is_dir() and d.name.startswith("k-") and d.name not in auth_names:
                delete.append(d)
    cur_cmds = CURSOR / "commands"
    if cur_cmds.is_dir():
        for f in cur_cmds.glob("k-*.md"):
            if f.stem not in auth_names:
                delete.append(f)

    # editor junk at repo root / .kstudio
    for pattern in ("*.orig", "*.swp", "*~"):
        for p in ROOT.glob(pattern):
            delete.append(p)
        if KS.is_dir():
            for p in KS.rglob(pattern):
                delete.append(p)

    # closed-looking HOLD copies: flag only
    waves = KS / "workflow" / "waves"
    if waves.is_dir():
        for hold in waves.rglob("HOLD*.md"):
            text = ""
            try:
                text = hold.read_text(encoding="utf-8", errors="ignore")[:2000]
            except OSError:
                pass
            low = text.lower()
            if any(
                x in low
                for x in ("status: closed", "状态：关闭", "状态: 关闭", "done — stop", "已关闭")
            ):
                flag.append(hold)

    # duplicate local stc / conductor leftovers under .cursor
    for orphan_name in ("conductor-sitrep", "conductor-dispatch", "conductor-plan"):
        d = CURSOR / "skills" / orphan_name
        if d.exists():
            delete.append(d)

    # dedupe preserve order
    def uniq(xs: list[Path]) -> list[Path]:
        seen: set[str] = set()
        out: list[Path] = []
        for p in xs:
            k = str(p.resolve()) if p.exists() else str(p)
            if k in seen:
                continue
            seen.add(k)
            out.append(p)
        return out

    return {
        "delete": uniq(delete),
        "flag": uniq(flag),
        "rebuild": rebuild,
    }


def apply_deletes(paths: list[Path]) -> list[str]:
    done: list[str] = []
    for p in paths:
        if not p.exists():
            continue
        try:
            if p.is_dir():
                shutil.rmtree(p)
            else:
                p.unlink()
            done.append(rel(p))
        except OSError as e:
            done.append(f"{rel(p)} (FAIL: {e})")
    return done


def main() -> int:
    ap = argparse.ArgumentParser(description="k-clean dry-run / apply (M)")
    ap.add_argument(
        "--apply",
        action="store_true",
        help="actually delete safe candidates (default: dry-run)",
    )
    ap.add_argument("--root", default=None, help="repo root")
    args = ap.parse_args()
    global ROOT, KS, CURSOR
    if args.root:
        ROOT = Path(args.root).resolve()
        KS = ROOT / ".kstudio"
        CURSOR = ROOT / ".cursor"

    bags = collect()
    print("=== k-clean (M) ===")
    print(f"root: {ROOT}")
    print(f"mode: {'APPLY' if args.apply else 'DRY-RUN'}")
    print()
    print("-- delete candidates (safe) --")
    if not bags["delete"]:
        print("  (none)")
    for p in bags["delete"]:
        print(f"  DEL  {rel(p)}")
    print()
    print("-- flag only (do not auto-delete) --")
    if not bags["flag"]:
        print("  (none)")
    for p in bags["flag"]:
        print(f"  FLAG {rel(p)}")
    print()
    print("next:")
    print("  1) review list")
    print("  2) python3 .kstudio/workflow/clean-kstudio.py --apply")
    print("  3) python3 .kstudio/workflow/sync-k-skills.py")
    print("  4) python3 .kstudio/workflow/verify-ai-eng.py --level L3")
    print()

    if args.apply:
        done = apply_deletes(bags["delete"])
        print("-- applied --")
        for x in done or ["(nothing removed)"]:
            print(f"  {x}")
        print()
        print("run sync-k-skills.py to rebuild .cursor mirrors.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
