#!/usr/bin/env python3
"""Generate the machine-readable runtime feature list from the source.

One source of truth: Rust tests include this JSON and iterate every action and
form field; check-coverage.py verifies every feature has evidence. Adding a new
button/dialog/page to runtime.rs automatically adds it here, so coverage cannot
silently drift.

    python3 scripts/e2e/gen-features.py            # (re)write the manifest
    python3 scripts/e2e/gen-features.py --check    # verify it is up to date

--check regenerates in memory and compares with the checked-in
runtime-features.json. It never writes, is pure stdlib, and exits non-zero with
a diff when the manifest has drifted from source (handy for CI).
"""

import argparse
import difflib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "src" / "ui" / "runtime.rs"
KBOX = ROOT / "src" / "ops" / "kbox.rs"
OUT = Path(__file__).with_name("runtime-features.json")

PAGE_SHOTS = {
    "Overview": "10-overview", "Boxes": "11-boxes", "Images": "12-images",
    "Volume": "13-volume", "Network": "14-network", "Builds": "15-builds",
    "Activity": "16-activity", "Events": "17-events", "System": "18-system",
    "Commands": "19-commands", "Compose": "32-page-compose",
    "Pool": "33-page-pool", "Snapshots": "34-page-snapshots",
}
DIALOG_SHOTS = {
    "Run": "27-run", "ImageActions": "40-dialog-images",
    "NetworkActions": "70-task-net-create", "VolumeActions": "70-task-vol-create",
    "SnapshotActions": "70-task-snap-create", "PoolActions": "70-task-pool-start",
    "ComposeActions": "70-task-compose-up", "Settings": "46-dialog-settings",
    "Confirm": None, "None": None,
}


def render(payload: dict) -> str:
    return json.dumps(payload, ensure_ascii=False, indent=1) + "\n"


def check(payload: dict) -> int:
    """Compare a freshly generated payload with the checked-in manifest.

    Read-only (never writes): regenerate-in-memory vs the checked-in
    runtime-features.json. Exits non-zero and prints a readable diff on drift.
    """
    if not OUT.exists():
        print(f"FAIL: {OUT.name} is missing; run gen-features.py to create it",
              file=sys.stderr)
        return 1
    try:
        committed = json.loads(OUT.read_text(encoding="utf-8"))
    except Exception as exc:
        print(f"FAIL: cannot parse {OUT.name}: {exc}", file=sys.stderr)
        return 1
    if payload == committed:
        print(f"OK: {OUT.name} is up to date "
              f"({len(payload['features'])} features {payload['counts']})")
        return 0
    print(f"FAIL: {OUT.name} is out of date; regenerate with gen-features.py",
          file=sys.stderr)
    committed_ids = {f.get("id") for f in committed.get("features", [])
                     if isinstance(f.get("id"), str)}
    generated_ids = {f.get("id") for f in payload["features"]
                     if isinstance(f.get("id"), str)}
    added = sorted(generated_ids - committed_ids)
    removed = sorted(committed_ids - generated_ids)
    if added:
        print(f"  only in regenerated: {added}", file=sys.stderr)
    if removed:
        print(f"  only in committed:   {removed}", file=sys.stderr)
    if not added and not removed:
        print("  (feature ids match; a field, counts, or ordering changed)",
              file=sys.stderr)
    diff = difflib.unified_diff(
        render(committed).splitlines(keepends=True),
        render(payload).splitlines(keepends=True),
        fromfile=f"{OUT.name} (committed)",
        tofile=f"{OUT.name} (regenerated from src)",
    )
    sys.stderr.writelines(diff)
    return 1


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true",
                        help="regenerate in memory and compare with the checked-in "
                             "runtime-features.json; never writes, exits non-zero "
                             "and prints a diff when out of date")
    args = parser.parse_args()
    src = SRC.read_text(encoding="utf-8")
    kbox = KBOX.read_text(encoding="utf-8")
    features = []

    # Pages, from the RuntimePage enum (skip helper variants).
    enum = re.search(r"pub enum RuntimePage \{(.*?)\n\}", src, re.S)
    pages = re.findall(r"^\s*([A-Z][A-Za-z]+),", enum.group(1), re.M) if enum else []
    for page in pages:
        shot = PAGE_SHOTS.get(page)
        features.append({
            "id": f"page.{page.lower()}", "category": "page", "label": page,
            "source": f"RuntimePage::{page}",
            "evidence": {"type": "shot", "tag": shot} if shot else {"type": "contract"},
        })

    # Dialogs, from RuntimeDialog enum.
    denum = re.search(r"pub enum RuntimeDialog \{(.*?)\n\}", src, re.S)
    dialogs = re.findall(r"^\s*([A-Z][A-Za-z]+),", denum.group(1), re.M) if denum else []
    for dialog in dialogs:
        shot = DIALOG_SHOTS.get(dialog)
        features.append({
            "id": f"dialog.{dialog.lower()}", "category": "dialog", "label": dialog,
            "source": f"RuntimeDialog::{dialog}",
            "evidence": {"type": "shot", "tag": shot} if shot else {"type": "contract"},
        })

    # Task enums own resource/image templates; container extras still use action_buttons.
    template_re = re.compile(
        r'\(\s*"([^"]+)",\s*"([a-z][a-z0-9-]*)",\s*&\[((?:\s*"(?:\\.|[^"\\])*"\s*,?)*\s*)\],\s*(true|false),?\s*\)',
        re.S,
    )
    # A three-field sort mapping must not consume a later four-field action tuple.
    sample = '("容器", "boxes", &["name"]), ("删除", "remove", &["rm", "@name"], true)'
    assert [match.group(2) for match in template_re.finditer(sample)] == ["remove"]
    actions = []
    task_ranges = {}
    for task in ("ResourceTask", "ImageTask"):
        start = src.index(f"impl {task} {{")
        task_ranges[task] = (start, src.index("\n}\n", start))
    for match in template_re.finditer(src):
        label, ident, raw, danger = match.groups()
        parts = re.findall(r'"([^"]*)"', raw)
        if not parts:
            continue
        owner = next((task for task, (start, end) in task_ranges.items()
                      if start <= match.start() <= end), None)
        actions.append({
            "id": f"action.{ident}", "category": "action", "label": label,
            "template": parts, "danger": danger == "true",
            "source": f"{owner}::action({ident})" if owner else f"action_buttons({ident})",
            "evidence": {"type": "rust", "test": "resource_tasks_only_show_fields_used_by_their_command"
                         if owner == "ResourceTask" else "feature_action_templates_all"},
        })
    # Image dialog builds its templates with vec![...] instead of &[...].
    seen_ids = {a["id"] for a in actions}
    vec_re = re.compile(
        r'\(\s*"([^"]+)",\s*"([a-z][a-z0-9-]*)",\s*vec!\[(.*?)\]\s*\)', re.S
    )
    for match in vec_re.finditer(src):
        label, ident, raw = match.groups()
        parts = re.findall(r'"([^"]*)"', raw)
        key = f"action.{ident}"
        if not parts or key in seen_ids:
            continue
        seen_ids.add(key)
        actions.append({
            "id": key, "category": "action", "label": label,
            "template": parts, "danger": "prune" in ident,
            "source": f"image_actions_card({ident})",
            "evidence": {"type": "rust", "test": "feature_action_templates_all"},
        })
    features.extend(actions)

    # Run-form fields (the ones build_run_argv actually reads).
    run_fields = [
        "image", "name", "command", "memory", "cpus", "user", "workdir",
        "network", "restart", "entrypoint", "platform", "hostname",
        "volumes", "ports", "env", "labels",
    ]
    for key in run_fields:
        features.append({
            "id": f"run_field.{key}", "category": "run_field", "label": key,
            "source": "FORM_FIELDS",
            "evidence": {"type": "rust", "test": "feature_run_form_all_fields"},
        })

    # Detail tabs and toolbar controls. The runtime has a single engine, so
    # every tab listed here is backed by kbox (no capability-gated tabs).
    detail_tabs = ["Overview", "Logs", "Stats"]
    for tab in detail_tabs:
        features.append({
            "id": f"tab.{tab.lower()}", "category": "tab", "label": tab,
            "source": f"DetailTab::{tab}",
            "evidence": {"type": "shot", "tag": "21-tabs"},
        })
    for control in ["search", "sort", "refresh", "primary_action", "command_preview"]:
        features.append({
            "id": f"toolbar.{control}", "category": "toolbar", "label": control,
            "source": "render_runtime_page toolbar",
            "evidence": {"type": "shot", "tag": "19-commands"},
        })

    # Command safety surface.
    roots = re.search(r"const ALLOWED_ROOTS: &\[&str\] = &\[(.*?)\];", kbox, re.S)
    verbs = re.findall(r'"([a-z][a-z0-9-]*)"', roots.group(1)) if roots else []
    for verb in verbs:
        features.append({
            "id": f"verb.{verb}", "category": "verb", "label": verb,
            "source": "ALLOWED_ROOTS",
            "evidence": {"type": "rust", "test": "feature_action_validation_allowlist"},
        })

    payload = {
        "generated_by": "scripts/e2e/gen-features.py",
        "counts": {
            "pages": len(pages), "dialogs": len(dialogs), "actions": len(actions),
            "run_fields": len(run_fields), "tabs": len(detail_tabs),
            "toolbar": 5, "verbs": len(verbs),
        },
        "features": features,
    }
    if args.check:
        return check(payload)
    OUT.write_text(render(payload), encoding="utf-8")
    print(f"wrote {OUT.name}: {len(features)} features {payload['counts']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
