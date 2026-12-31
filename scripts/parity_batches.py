#!/usr/bin/env python3
"""Build an executable phase/domain plan from the Rust parity ledger.

This report is deliberately read-only. It never changes a ledger status and
never treats an implementation placeholder as acceptance evidence.
"""
from __future__ import annotations

import argparse
import csv
import json
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PHASES = tuple(f"P{i}" for i in range(15))
DONE = {"verified", "not_applicable"}
APPLICABLE = set(DONE) | {"missing", "partial", "implemented", "blocked"}


def read_rows(path: Path) -> list[dict[str, str]]:
    with path.open(encoding="utf-8", newline="") as handle:
        rows = list(csv.DictReader(handle))
    required = {"id", "status", "phase", "dependencies", "gap", "test", "evidence"}
    if len(rows) != 598 or len({row.get("id") for row in rows}) != 598:
        raise SystemExit("Expected 598 distinct parity units")
    if any(not required.issubset(row) for row in rows):
        raise SystemExit("Parity ledger is missing required batch fields")
    if any(row["status"] not in APPLICABLE for row in rows):
        raise SystemExit("Parity ledger contains an unknown status")
    if any(row["phase"] not in PHASES for row in rows):
        raise SystemExit("Parity ledger contains an unknown phase")
    return rows


def domain(unit_id: str) -> str:
    return unit_id.split("/", 1)[0]


def phase_complete(rows: list[dict[str, str]], phase: str) -> bool:
    return all(row["status"] in DONE for row in rows if row["phase"] == phase)


def build_report(rows: list[dict[str, str]]) -> dict:
    by_phase: dict[str, list[dict[str, str]]] = defaultdict(list)
    for row in rows:
        by_phase[row["phase"]].append(row)

    phases: list[dict] = []
    for phase in PHASES:
        members = by_phase[phase]
        applicable = [row for row in members if row["status"] != "not_applicable"]
        outstanding = [row for row in applicable if row["status"] != "verified"]
        dependencies = sorted({dep for row in members for dep in row["dependencies"].split(",") if dep != "无"})
        blocked_by = [dep for dep in dependencies if not phase_complete(rows, dep)]
        verified_evidence = sorted({row["evidence"] for row in members if row["status"] == "verified"})
        missing_evidence = sorted({row["id"] for row in outstanding if row["evidence"].startswith(("待", "无", "未", "不适用"))})
        phase_domains: dict[str, list[dict[str, str]]] = defaultdict(list)
        for row in outstanding:
            phase_domains[domain(row["id"])].append(row)
        domains = []
        for name in sorted(phase_domains):
            items = phase_domains[name]
            domains.append({
                "domain": name,
                "outstanding": len(items),
                "ids": sorted(row["id"] for row in items),
                "next_action": next((row["gap"] for row in items if row["gap"]), "Add behavior, test and evidence"),
            })
        counts = Counter(row["status"] for row in members)
        phases.append({
            "phase": phase,
            "total": len(members),
            "applicable": len(applicable),
            "counts": {status: counts[status] for status in sorted(APPLICABLE)},
            "outstanding": len(outstanding),
            "dependencies": dependencies,
            "blocked_by": blocked_by,
            "ready": bool(outstanding) and not blocked_by,
            "outstanding_ids": sorted(row["id"] for row in outstanding),
            "domains": domains,
            "verified_evidence": verified_evidence,
            "missing_evidence_ids": missing_evidence,
        })

    next_phase = next((item for item in phases if item["ready"]), None)
    domain_counts: dict[str, Counter] = defaultdict(Counter)
    domain_ids: dict[str, list[str]] = defaultdict(list)
    for row in rows:
        name = domain(row["id"])
        domain_counts[name][row["status"]] += 1
        if row["status"] not in DONE:
            domain_ids[name].append(row["id"])
    domains = []
    for name in sorted(domain_counts):
        counts = domain_counts[name]
        domains.append({
            "domain": name,
            "counts": {status: counts[status] for status in sorted(APPLICABLE)},
            "outstanding": len(domain_ids[name]),
            "outstanding_ids": sorted(domain_ids[name]),
        })

    applicable = [row for row in rows if row["status"] != "not_applicable"]
    return {
        "schema": 1,
        "baseline": "Rust v0.3.32",
        "units": len(rows),
        "applicable": len(applicable),
        "verified": sum(row["status"] == "verified" for row in applicable),
        "outstanding": sum(row["status"] != "verified" for row in applicable),
        "phases": phases,
        "domains": domains,
        "next_batch": None if next_phase is None else {
            "phase": next_phase["phase"],
            "outstanding": next_phase["outstanding"],
            "ids": next_phase["outstanding_ids"],
            "domains": next_phase["domains"],
        },
    }


def markdown(report: dict) -> str:
    lines = [
        "# KStudio parity batch report",
        "",
        f"Baseline {report['baseline']}",
        f"Units {report['units']} · applicable {report['applicable']} · verified {report['verified']} · outstanding {report['outstanding']}",
        "",
        "## Next batch",
        "",
    ]
    batch = report["next_batch"]
    if batch is None:
        lines.append("All applicable units are verified.")
    else:
        lines.append(f"Implement **{batch['phase']}** first with {batch['outstanding']} outstanding units.")
        for item in batch["domains"]:
            lines.append(f"- `{item['domain']}` · {item['outstanding']} · {item['next_action']}")
    lines.extend(["", "## Phase status", "", "| Phase | Applicable | Verified | Outstanding | Evidence gaps | Dependencies | State |", "| --- | ---: | ---: | ---: | ---: | --- | --- |"])
    for phase in report["phases"]:
        state = "ready" if phase["ready"] else ("blocked" if phase["outstanding"] else "complete")
        deps = ", ".join(phase["blocked_by"]) if phase["blocked_by"] else "-"
        lines.append(f"| {phase['phase']} | {phase['applicable']} | {phase['counts'].get('verified', 0)} | {phase['outstanding']} | {len(phase['missing_evidence_ids'])} | {deps} | {state} |")
    lines.extend(["", "## Dependency blockers", ""])
    blockers = [phase for phase in report["phases"] if phase["blocked_by"] and phase["outstanding"]]
    if not blockers:
        lines.append("None.")
    else:
        for phase in blockers:
            lines.append(f"- `{phase['phase']}` waits for {', '.join(phase['blocked_by'])}")
    return "\n".join(lines) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--ledger", type=Path, default=ROOT / "parity/units.csv")
    parser.add_argument("--report", type=Path, default=ROOT / "build/audit/parity-batches.json")
    parser.add_argument("--markdown", type=Path, default=ROOT / "build/audit/parity-batches.md")
    args = parser.parse_args()
    report = build_report(read_rows(args.ledger))
    for path, content in ((args.report, json.dumps(report, ensure_ascii=False, indent=2) + "\n"), (args.markdown, markdown(report))):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content, encoding="utf-8")
    batch = report["next_batch"]
    if batch:
        print(f"NEXT {batch['phase']} outstanding={batch['outstanding']} domains={len(batch['domains'])}")
    else:
        print("NEXT complete")
    for phase in report["phases"]:
        if phase["outstanding"]:
            blocked = ",".join(phase["blocked_by"]) or "ready"
            print(f"{phase['phase']} outstanding={phase['outstanding']} blocked_by={blocked}")
    print(f"REPORT {args.report}")
    print(f"MARKDOWN {args.markdown}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
