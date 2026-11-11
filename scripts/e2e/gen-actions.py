#!/usr/bin/env python3
"""Generate the machine-readable action manifest from the Rust value table.

The Rust `ACTIONS` table in src/ops/action_contract.rs is the single source of
truth. A Rust test includes this JSON and iterates every action, so a new
action automatically becomes a test case; --check makes forgetting to
regenerate fail CI. Pure stdlib, read-only in --check mode.

    python3 scripts/e2e/gen-actions.py
    python3 scripts/e2e/gen-actions.py --check
"""

import argparse
import difflib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "src" / "ops" / "action_contract.rs"
OUT = Path(__file__).with_name("action-contract.json")

FIELDS = ("id", "page", "engine_call", "needs_confirm", "verb",
          "success_notice", "icon", "irreversible")

# A registered action is only "wired" when production UI code actually routes
# through it. Two shapes count: a literal id in a click handler, or a
# format!("<prefix>.{...}") assembly that covers every action in that group.
# Listing an action without wiring it is useful as a contract, but it must not
# be reported as covered behaviour.
def ui_source() -> str:
    return "".join(
        path.read_text(encoding="utf-8")
        for path in sorted((ROOT / "src" / "ui").glob("*.rs"))
    )


def wiring_evidence(action_id: str, ui: str):
    if f'"{action_id}"' in ui:
        return "literal id in handler"
    prefix = action_id.split(".", 1)[0]
    if re.search(r'format!\("' + re.escape(prefix) + r'\.\{', ui):
        return f'format!("{prefix}.{{...}}") in handler'
    return None


def render(payload: dict) -> str:
    return json.dumps(payload, ensure_ascii=False, indent=1) + "\n"


def generate() -> dict:
    src = SRC.read_text(encoding="utf-8")
    block = re.search(r"pub const ACTIONS: &\[ActionSpec\] = &\[(.*?)\n\];",
                      src, re.S)
    if not block:
        raise SystemExit(f"FAIL: cannot find ACTIONS table in {SRC}")
    ui = ui_source()
    actions = []
    for body in re.findall(r"ActionSpec::new\(([^)]*)\)", block.group(1)):
        parts = []
        for text, flag in re.findall(r'"([^"]*)"|\b(true|false)\b', body):
            parts.append(flag == "true" if flag else text)
        if len(parts) != len(FIELDS):
            raise SystemExit(f"FAIL: expected {len(FIELDS)} fields, got {parts!r}")
        row = dict(zip(FIELDS, parts))
        evidence = wiring_evidence(row["id"], ui)
        row["wired"] = evidence is not None
        row["wiring"] = evidence
        actions.append(row)
    ids = [a["id"] for a in actions]
    if len(ids) != len(set(ids)):
        raise SystemExit("FAIL: duplicate action ids in ACTIONS")
    wired = sum(1 for a in actions if a["wired"])
    return {
        "generated_by": "scripts/e2e/gen-actions.py",
        "source": "src/ops/action_contract.rs::ACTIONS",
        "counts": {
            "actions": len(actions),
            "need_confirm": sum(1 for a in actions if a["needs_confirm"]),
            "wired": wired,
            "unwired": len(actions) - wired,
        },
        "actions": actions,
    }


def check(payload: dict) -> int:
    if not OUT.exists():
        print(f"FAIL: {OUT.name} is missing; run gen-actions.py", file=sys.stderr)
        return 1
    committed = json.loads(OUT.read_text(encoding="utf-8"))
    if payload == committed:
        print(f"OK: {OUT.name} is up to date "
              f"({payload['counts']['actions']} contracts, "
              f"{payload['counts']['wired']} wired into UI, "
              f"{payload['counts']['need_confirm']} need confirmation)")
        return 0
    print(f"FAIL: {OUT.name} is out of date; regenerate with gen-actions.py",
          file=sys.stderr)
    sys.stderr.writelines(difflib.unified_diff(
        render(committed).splitlines(keepends=True),
        render(payload).splitlines(keepends=True),
        fromfile=f"{OUT.name} (committed)",
        tofile="regenerated from ACTIONS",
    ))
    return 1


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true",
                        help="regenerate in memory and diff; never writes")
    args = parser.parse_args()
    payload = generate()
    if args.check:
        return check(payload)
    OUT.write_text(render(payload), encoding="utf-8")
    print(f"wrote {OUT.name}: {payload['counts']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
