#!/usr/bin/env python3
"""Guard against icon silhouettes becoming indistinguishable again.

Three rules, all from real screenshots:
  1. A status must not be encoded by colour alone. Service tables use
     kit::status_glyph (crossed circle / hollow ring / solid dot) plus text.
  2. Each icon-mapping function must give distinct silhouettes to distinct
     semantic keys inside the same surface (page rail, tabs, table headers).
  3. The selected sidebar page's icon must be brighter than the others, so a
     16 px thin-line icon is still distinguishable from its neighbours.

    python3 scripts/check-icon-distinctness.py
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UI = ROOT / "src" / "ui"


def mapping(file, fn):
    """Return [(semantic-key, icon)] for a small string->string match fn."""
    text = (UI / file).read_text(encoding="utf-8")
    m = re.search(r"fn\s+" + fn + r"\s*\([^)]*\)\s*->\s*[^{]*\{(.*?)\n\}", text, re.S)
    if not m:
        return []
    pairs = []
    for arm in re.finditer(r"([A-Za-z_\"|][^\n=>]*?)\s*=>\s*\"([a-z][a-z0-9\-]*)\"", m.group(1)):
        key = arm.group(1).strip().strip("|").strip()
        pairs.append((key, arm.group(2)))
    return pairs


def main():
    problems = []

    # 1. Status is not colour-only.
    kit = (UI / "kit.rs").read_text(encoding="utf-8")
    if "pub fn status_glyph" not in kit:
        problems.append("kit.rs: status_glyph missing")
    else:
        for token in ("circle-x", "rounded_full()", "border_1()", "dot(theme.success"):
            if token not in kit:
                problems.append(f"kit.rs: status_glyph lost its '{token}' shape")
    services = (UI / "services.rs").read_text(encoding="utf-8")
    plain = len(re.findall(r"kit::dot\(dot,", services))
    shaped = len(re.findall(r"kit::status_glyph\(", services))
    if plain:
        problems.append(f"services.rs: {plain} bare status dot(s) still rendered")
    if shaped < 2:
        problems.append(f"services.rs: expected >=2 status_glyph uses, found {shaped}")
    if 'clipped(format!("svc-state-' not in services:
        problems.append("services.rs: state text label missing (colour-only risk)")

    # 2. Distinct silhouettes per surface. Keys that are aliases of the same
    # concept (e.g. "快照" | "全部快照") share one arm and are fine.
    surfaces = [
        ("runtime.rs", "icon", 13),
        ("runtime.rs", "image_detail_tab_icon", 4),
        ("table.rs", "table_icon", 11),
        ("settings.rs", "icon", 9),
    ]
    counts = {}
    for file, fn, expected in surfaces:
        pairs = mapping(file, fn)
        icons = [icon for _, icon in pairs]
        counts[f"{file}::{fn}"] = (len(pairs), len(set(icons)))
        dupes = sorted({i for i in icons if icons.count(i) > 1})
        if dupes:
            problems.append(f"{file}::{fn}: repeated icon(s) {dupes}")
        if len(pairs) < expected:
            problems.append(f"{file}::{fn}: only {len(pairs)} arms (expected {expected})")

    # Cross-surface semantic collisions that were fixed: the notice/info icon
    # must not also stand for an image tab, the About tab or None dialog.
    runtime = (UI / "runtime.rs").read_text(encoding="utf-8")
    table = (UI / "table.rs").read_text(encoding="utf-8")
    settings = (UI / "settings.rs").read_text(encoding="utf-8")
    checks = [
        ('ImageDetailTab::Overview => "eye"', runtime, "image Overview tab"),
        ('"操作日志" => "book-open"', table, "operation log header"),
        ('"进程" | "容器用量" => "activity"', table, "process table header"),
        ('SettingsTab::About => "book-open"', settings, "About tab"),
        ('"事件" | "实时事件" => "scroll-text"', table, "event feed header"),
    ]
    for needle, haystack, label in checks:
        if needle not in haystack:
            problems.append(f"regressed icon assignment: {label} ({needle})")

    # 3. Selected sidebar icon is brighter.
    if "if selected { theme.text } else { theme.text_muted }" not in runtime:
        problems.append("runtime.rs: sidebar icons no longer brighten when selected")

    if problems:
        print("icon distinctness: FAILED")
        for p in problems:
            print("  " + p)
        return 1
    print("icon distinctness: OK")
    for name, (arms, unique) in sorted(counts.items()):
        print(f"  {name:38s} {arms} arms / {unique} distinct silhouettes")
    print(f"  services.rs: {shaped} shaped status markers, 0 bare dots")
    return 0


if __name__ == "__main__":
    sys.exit(main())
