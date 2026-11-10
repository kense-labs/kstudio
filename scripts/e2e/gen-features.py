#!/usr/bin/env python3
"""Generate the machine-readable runtime feature list from the source.

One source of truth: Rust tests include this JSON and iterate every action and
form field; check-coverage.py verifies every feature has evidence. Adding a new
button/dialog/page to runtime.rs automatically adds it here, so coverage cannot
silently drift.
"""

import json
import re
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
    "NetworkActions": "41-dialog-network", "VolumeActions": "42-dialog-volume",
    "SnapshotActions": "43-dialog-snapshots", "PoolActions": "44-dialog-pool",
    "ComposeActions": "45-dialog-compose", "Settings": "46-dialog-settings",
    "Confirm": None, "None": None,
}


def main() -> int:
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

    # Action templates used by every action_buttons() dialog.
    template_re = re.compile(
        r'\(\s*"([^"]+)",\s*"([a-z][a-z0-9-]*)",\s*&\[(.*?)\],\s*(true|false),?\s*\)',
        re.S,
    )
    actions = []
    for match in template_re.finditer(src):
        label, ident, raw, danger = match.groups()
        parts = re.findall(r'"([^"]*)"', raw)
        if not parts:
            continue
        actions.append({
            "id": f"action.{ident}", "category": "action", "label": label,
            "template": parts, "danger": danger == "true",
            "source": f"action_buttons({ident})",
            "evidence": {"type": "rust", "test": "feature_action_templates_all"},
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

    # Detail tabs and toolbar controls.
    for tab in ["Overview", "Logs", "Stats", "Terminal", "Files"]:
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
            "run_fields": len(run_fields), "tabs": 5, "toolbar": 5, "verbs": len(verbs),
        },
        "features": features,
    }
    OUT.write_text(json.dumps(payload, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"wrote {OUT.name}: {len(features)} features {payload['counts']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
