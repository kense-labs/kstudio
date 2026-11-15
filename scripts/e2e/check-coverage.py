#!/usr/bin/env python3
"""Assert 100% runtime feature coverage.

    python3 scripts/e2e/gen-features.py      # manifest from source (also run here)
    python3 scripts/e2e/collect.py --all    # agent-desktop visual evidence
    python3 scripts/e2e/check-coverage.py   # bind every feature to evidence

A feature is covered only when its declared evidence is real:
  rust      -> that named test actually printed `... ok` in cargo test
  shot      -> the PNG exists and its meta.json says shot_ok
  contract  -> check-runtime-parity.py exits successfully

Exit code is non-zero if any feature is uncovered. The manifest is generated
from src/ui/runtime.rs, so a new page/action/field cannot silently escape.
"""

import argparse
import json
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
MANIFEST = HERE / "runtime-features.json"


def collect_test_names() -> set[str]:
    result = subprocess.run(
        ["cargo", "test", "--locked", "-p", "kstudio", "--bin", "kstudio"],
        cwd=ROOT, capture_output=True, text=True, timeout=600,
    )
    output = result.stdout + result.stderr
    if result.returncode != 0:
        raise RuntimeError(f"cargo test failed ({result.returncode}); partial test successes are not coverage evidence\n{output[-4000:]}")
    names = set()
    for line in output.splitlines():
        parts = line.split()
        if len(parts) >= 4 and parts[0] == "test" and parts[-1] == "ok":
            names.add(parts[1])
    return names


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", default="/tmp/kstudio-e2e",
                        help="directory holding collect.py PNG/meta evidence")
    parser.add_argument("--skip-tests", action="store_true",
                        help="reuse a previous cargo test run (evidence file)")
    args = parser.parse_args()

    subprocess.run([sys.executable, str(HERE / "gen-features.py")], cwd=ROOT, check=True)
    features = json.loads(MANIFEST.read_text(encoding="utf-8"))["features"]

    if args.skip_tests:
        cached = Path(args.out) / "cargo-test.txt"
        test_names = set()
        if cached.exists():
            test_names = {
                line.split()[1]
                for line in cached.read_text().splitlines()
                if len(line.split()) >= 4 and line.split()[0] == "test"
                and line.split()[-1] == "ok"
            }
    else:
        test_names = collect_test_names()

    parity = subprocess.run(
        [sys.executable, str(ROOT / "scripts" / "check-runtime-parity.py")],
        cwd=ROOT, capture_output=True, text=True, timeout=120,
    )
    contract_ok = parity.returncode == 0

    out = Path(args.out)
    results = []
    for feature in features:
        evidence = feature.get("evidence", {})
        kind = evidence.get("type")
        covered = False
        detail = ""
        if kind == "rust":
            short = evidence["test"]
            covered = any(name.endswith("::" + short) for name in test_names)
            detail = short
        elif kind == "shot":
            tag = evidence.get("tag")
            png = out / f"{tag}.png" if tag else None
            meta = out / f"{tag}.meta.json" if tag else None
            meta_ok = False
            if meta and meta.exists():
                try:
                    info = json.loads(meta.read_text())
                    # A PNG alone is not proof: require a settled capture so the
                    # page is not still showing the "正在读取运行时" spinner.
                    meta_ok = bool(info.get("shot_ok")) and float(info.get("settle", 0)) >= 5.0
                except Exception:
                    meta_ok = False
            covered = bool(png and png.exists() and png.stat().st_size > 10000 and meta_ok)
            detail = f"shot:{tag}"
        elif kind == "contract":
            covered = contract_ok
            detail = "runtime parity contract"
        results.append((feature["id"], feature["category"], covered, detail))

    covered = sum(1 for _, _, ok, _ in results if ok)
    total = len(results)
    report = {
        "total": total,
        "covered": covered,
        "percent": round(100.0 * covered / total, 2) if total else 0.0,
        "contract_ok": contract_ok,
        "rust_tests_seen": len(test_names),
        "uncovered": [
            {"id": fid, "category": cat, "evidence": detail}
            for fid, cat, ok, detail in results if not ok
        ],
    }
    out.mkdir(parents=True, exist_ok=True)
    (out / "coverage.json").write_text(
        json.dumps(report, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")

    print(f"runtime feature coverage: {covered}/{total} ({report['percent']:.2f}%)")
    from collections import Counter
    by_cat = Counter(cat for _, cat, ok, _ in results if not ok)
    if by_cat:
        print("uncovered by category:", dict(by_cat))
    for item in report["uncovered"][:20]:
        print(f"  MISSING {item['id']} ({item['evidence']})")
    if report["uncovered"]:
        print("FAIL: coverage is not 100%")
        return 1
    print("PASS: every runtime feature has verified evidence")
    return 0


if __name__ == "__main__":
    sys.exit(main())
