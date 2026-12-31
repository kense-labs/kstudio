#!/usr/bin/env python3
"""Check the Rust v0.3.32 to KStudio desktop migration inventory offline."""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import re
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COLUMNS = (
    "id", "rust_status", "rust_ledger", "rust_source", "rust_test",
    "k_source", "workflow", "platforms", "status", "gap", "test",
    "evidence", "phase", "dependencies",
)
STATUSES = {"missing", "partial", "implemented", "verified", "blocked", "not_applicable"}
APPLICABLE_STATUSES = STATUSES - {"not_applicable"}
PHASES = tuple(f"P{i}" for i in range(15))
BASELINE_DIGEST = "08cd19e16def89b1f6c37927af231c0f4952d4d79eb22ddab6fa8aac2a3b00f1"
PLACEHOLDER_PREFIXES = ("待", "无", "未", "不适用", "上游")
# The platform seam was renamed while the Rust ledger still points at the
# original macOS-specific module. Keep the ledger anchor stable and resolve
# this one intentional source migration when checking the K tree.
SOURCE_ALIASES = {
    "src/infrastructure/macos_bridge.k": "src/infrastructure/platform_adapter.k",
}


def baseline(tree: Path):
    """Read only ledger metadata from a separate checkout of the Rust reference."""
    folder = tree / "port/ledger/units"
    for source in sorted(folder.glob("*.md")):
        for n, line in enumerate(source.read_text(encoding="utf-8").splitlines(), 1):
            if line.startswith("| ") and not line.startswith("| id "):
                fields = [x.strip() for x in line.split("|")]
                yield fields[1], fields[4], f"{source.relative_to(tree)}#L{n}"


def digest(records):
    payload = "".join("\t".join(row) + "\n" for row in sorted(records))
    return hashlib.sha256(payload.encode()).hexdigest()


def is_placeholder(value: str) -> bool:
    return not value.strip() or value.strip().startswith(PLACEHOLDER_PREFIXES)


def resolve_source(base: Path, file: str) -> tuple[Path, str]:
    path = base / file
    if path.is_file() or base != ROOT:
        return path, file
    alias = SOURCE_ALIASES.get(file)
    if alias:
        candidate = base / alias
        if candidate.is_file():
            return candidate, alias
    return path, file


def report_payload(rows):
    counts = Counter(row["status"] for row in rows)
    applicable = [row for row in rows if row["status"] != "not_applicable"]
    return {
        "schema": 1,
        "baseline": "Rust v0.3.32",
        "units": len(rows),
        "applicable": len(applicable),
        "counts": {state: counts[state] for state in sorted(STATUSES)},
        "outstanding": sum(row["status"] != "verified" for row in applicable),
        "verified": sum(row["status"] == "verified" for row in applicable),
        "not_applicable": sum(row["status"] == "not_applicable" for row in rows),
        "ids": {
            state: [row["id"] for row in rows if row["status"] == state]
            for state in sorted(STATUSES)
        },
    }


def check(args):
    with args.ledger.open(encoding="utf-8", newline="") as handle:
        reader = csv.DictReader(handle)
        if tuple(reader.fieldnames or ()) != COLUMNS:
            raise SystemExit("Unexpected parity ledger schema")
        rows = list(reader)
    if len(rows) != 598 or len({row["id"] for row in rows}) != 598:
        raise SystemExit("Expected 598 distinct baseline units")
    keys = [(row["id"], row["rust_status"], row["rust_ledger"]) for row in rows]
    if digest(keys) != BASELINE_DIGEST:
        raise SystemExit("The Rust ID, status or source anchor differs from v0.3.32")
    if args.rust_root and sorted(keys) != sorted(baseline(args.rust_root)):
        raise SystemExit("The reference checkout does not match the ledger")
    errors = []
    for row in rows:
        key = row["id"]
        if None in row or not all(value and value.strip() for value in row.values()):
            errors.append(f"{key}: missing or extra field")
            continue
        status = row["status"]
        if status not in STATUSES:
            errors.append(f"{key}: unknown status {status}")
        excluded = row["rust_status"] in {"removed", "n/a"}
        if (status == "not_applicable") != excluded:
            errors.append(f"{key}: changed baseline scope")
        if status == "not_applicable":
            if row["gap"] in {"", "不适用"}:
                errors.append(f"{key}: not_applicable requires an exclusion reason")
            for field in ("k_source", "test", "evidence"):
                if row[field] != "不适用":
                    errors.append(f"{key}: not_applicable requires {field}=不适用")
            if row["workflow"] not in {"不适用", "基线排除，保留范围记录"}:
                errors.append(f"{key}: not_applicable requires an exclusion workflow")
        elif excluded:
            errors.append(f"{key}: excluded Rust unit must remain not_applicable")
        phase = row["phase"]
        if phase not in PHASES:
            errors.append(f"{key}: unknown phase {phase}")
        else:
            dependencies = row["dependencies"].split(",")
            previous = PHASES[:PHASES.index(phase)]
            if not previous:
                if dependencies != ["无"]:
                    errors.append(f"{key}: P0 must have no dependencies")
            elif len(set(dependencies)) != len(dependencies) or any(d not in previous for d in dependencies):
                errors.append(f"{key}: invalid or forward dependency")
        if status == "verified":
            for field in ("k_source", "test", "evidence"):
                if is_placeholder(row[field]):
                    errors.append(f"{key}: verified without {field}")
            evidence_files = [entry.split("#", 1)[0] for entry in row["evidence"].split(";")]
            if not any((ROOT / entry).is_file() for entry in evidence_files):
                errors.append(f"{key}: verified without a local evidence file")
        for field, base in (("k_source", ROOT), ("test", ROOT), ("evidence", ROOT), ("rust_source", args.rust_root), ("rust_test", args.rust_root)):
            if not base:
                continue
            for entry in row[field].split(";"):
                if entry.startswith(("待", "无", "未", "不适用", "上游")):
                    continue
                file, _, symbol = entry.partition("#")
                path, resolved_file = resolve_source(base, file)
                if not path.is_file() or not path.resolve().is_relative_to(base.resolve()):
                    errors.append(f"{key}: invalid {field} {entry}")
                elif field == "evidence" and path.stat().st_size == 0:
                    errors.append(f"{key}: empty evidence file {entry}")
                elif symbol and re.fullmatch(r"L[1-9][0-9]*", symbol):
                    if int(symbol[1:]) > len(path.read_text(encoding="utf-8").splitlines()):
                        errors.append(f"{key}: out-of-range line {entry}")
                elif symbol:
                    if not re.search(r"\b" + re.escape(symbol) + r"\b", path.read_text(encoding="utf-8")):
                        errors.append(f"{key}: unknown anchor {entry}")
    if errors:
        if args.report:
            args.report.parent.mkdir(parents=True, exist_ok=True)
            args.report.write_text(json.dumps(report_payload(rows), ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        raise SystemExit("\n".join(errors))
    counts = Counter(row["status"] for row in rows)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report_payload(rows), ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print("PASS Rust v0.3.32 ledger, 598 distinct units")
    print(" ".join(f"{state}={counts[state]}" for state in sorted(STATUSES)))
    if args.require_complete:
        outstanding = sum(row["status"] != "verified" for row in rows if row["status"] != "not_applicable")
        if outstanding:
            report = args.report if args.report else Path("parity-report.json")
            raise SystemExit(f"Stable migration blocked: {outstanding} applicable units lack verified acceptance evidence. See {report}")
    unresolved = sum(row["rust_test"].startswith("待") for row in rows)
    print(f"Pending Rust test locations: {unresolved}. Status counts are provisional, not an acceptance score.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ledger", type=Path, default=ROOT / "parity/units.csv")
    parser.add_argument("--rust-root", type=Path, help="Optional v0.3.32 checkout for cross-checking reference paths")
    parser.add_argument("--require-complete", action="store_true", help="Block a stable switch until the entire applicable reference scope is verified")
    parser.add_argument("--report", type=Path, help="Write a JSON status report, including outstanding unit IDs")
    check(parser.parse_args())
