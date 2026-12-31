"""Capture the isolated IDE and compare every pixel against Rust v0.3.32."""
from __future__ import annotations

import argparse
from datetime import datetime, timezone
import json
import os
import platform
from pathlib import Path
import shutil
import subprocess
import tempfile

from PIL import Image, ImageChops

from kense_os_frame import AUDIT, PROJECT, digest, source_digest
from run_isolated import isolated_env
from visual_regression import compare_image, load_srgb_rgba

RUST_SHA256 = "1740fd452fe55d73121bfc52aa59c8e8bbf018bdb869747d32e1d1a0491a6654"
BASELINE = AUDIT / "rust-reference-window-v0.3.32-node-dark-clean.png"
CANDIDATE = AUDIT / "rust-gpu-boundary-current/reference.png"
REPORT = AUDIT / "visual-rust-vs-k-current.json"

ALLOWLIST = PROJECT / "parity/macos_titlebar_pixels.json"
ALLOWLIST_SHA256 = "d22b96cb55efe9efc8d1f5808d37d92cf6995d6bb96c9ce834884241574e257a"
# Bounds constrain the manifest. They are never used to mask a comparison.
TITLEBAR_CONTROLS = {
    "primary_left": (174, 23, 202, 47, 251),
    "compact_layout_actions": (1832, 23, 2016, 51, 1484),
}

# Half-open diagnostic bounds in physical pixels. All counts, including
# intentional product differences, feed the same full-frame comparison.
SECTIONS = {"title_bar": (0, 0, 2048, 70), "rail": (0, 70, 104, 1480),
            "tabs": (104, 70, 2048, 136), "editor": (104, 136, 2048, 1480),
            "status": (0, 1480, 2048, 1536)}
DETAIL = {
    "left_controls": (0, 0, 550, 70), "history": (550, 0, 680, 70),
    "search": (680, 0, 1480, 70), "layout_controls": (1480, 0, 2048, 70),
    "rail": SECTIONS["rail"], "tabs": SECTIONS["tabs"],
    "heading": (104, 136, 2048, 460), "start": (104, 460, 1080, 790),
    "recent": (104, 790, 1080, 1050), "walkthroughs": (1080, 460, 2048, 1050),
    "lower_editor": (104, 1050, 2048, 1360), "startup": (104, 1360, 2048, 1480),
    "status": SECTIONS["status"],
}


def rgba_difference(first: Image.Image, second: Image.Image) -> Image.Image:
    """Maximum absolute byte difference across RGBA, including alpha-only changes."""
    red, green, blue, alpha = ImageChops.difference(first, second).split()
    return ImageChops.lighter(ImageChops.lighter(red, green), ImageChops.lighter(blue, alpha))


def section_counts(delta: Image.Image, boxes: dict) -> dict[str, int]:
    counts = {}
    for name, (x, y, right, bottom) in boxes.items():
        zeros = delta.crop((x, y, right, bottom)).histogram()[0]
        counts[name] = (right - x) * (bottom - y) - zeros
    if sum(counts.values()) != delta.width * delta.height - delta.histogram()[0]:
        raise ValueError("region counts do not account for the whole image")
    return counts


def regions(reference: Path, candidate: Path) -> dict[str, int]:
    with load_srgb_rgba(reference) as first, load_srgb_rgba(candidate) as second:
        if first.size != second.size or first.size != (2048, 1536):
            return {}
        return section_counts(rgba_difference(first, second), SECTIONS)


def record_delta(reference: Path, candidate: Path, directory: Path, result: dict) -> dict:
    if not result["geometry"]:
        return {}
    with load_srgb_rgba(reference) as first, load_srgb_rgba(candidate) as second:
        delta = rgba_difference(first, second)
    diff = directory / "delta-rgba-max.png"
    delta.save(diff)
    with Image.open(reference) as first, Image.open(candidate) as second:
        raw = rgba_difference(first.convert("RGBA"), second.convert("RGBA"))
    raw_count = result["pixels"] - raw.histogram()[0]
    detail = section_counts(delta, DETAIL) if delta.size == (2048, 1536) else {}
    if detail and sum(detail.values()) != result["pixel_mismatches"]:
        raise ValueError("independent RGBA mismatch totals disagree")
    return {"difference": str(diff.relative_to(PROJECT)), "difference_sha256": digest(diff),
            "difference_unit": "max abs RGBA byte delta, sRGB, unscaled, 0 means identical",
            "pixel_match_percent": 100 * (1 - result["pixel_mismatches"] / result["pixels"]),
            "raw_rgba_mismatches": raw_count, "mismatches_by_detail": detail,
            "detail_bounds_px": DETAIL if detail else {}}


def product_reference(baseline: Path) -> Image.Image:
    """Apply only approved horizontal RGBA runs to a private copy of the pinned original."""
    if digest(baseline) != RUST_SHA256 or digest(ALLOWLIST) != ALLOWLIST_SHA256:
        raise ValueError("Unexpected macOS reference or titlebar allowlist")
    manifest = json.loads(ALLOWLIST.read_text())
    if manifest["baseline_sha256"] != RUST_SHA256 or manifest["controls"].keys() != TITLEBAR_CONTROLS.keys():
        raise ValueError("Unexpected titlebar controls or baseline")
    with Image.open(baseline) as original:
        expected = original.convert("RGBA")
    for name, (left, top, right, bottom, count) in TITLEBAR_CONTROLS.items():
        seen = set()
        for x, y, encoded in manifest["controls"][name]:
            data = bytes.fromhex(encoded)
            if not data or len(data) % 4 or not (top <= y < bottom and left <= x < x + len(data) // 4 <= right):
                raise ValueError(f"Invalid pixel run in {name}")
            for offset in range(0, len(data), 4):
                xy = (x + offset // 4, y)
                color = tuple(data[offset:offset + 4])
                old = expected.getpixel(xy)
                if xy in seen or old == color or old[3] != color[3]:
                    raise ValueError(f"Invalid titlebar change at {xy}")
                seen.add(xy)
                expected.putpixel(xy, color)
        if len(seen) != count:
            raise ValueError(f"Unexpected pixel count for {name}")
    return expected


def product_comparison(expected: Image.Image, candidate: Path) -> dict:
    with Image.open(candidate) as image, load_srgb_rgba(candidate) as srgb:
        if image.size != expected.size:
            return {"ok": False, "geometry": False}
        deviations = ImageChops.lighter(rgba_difference(expected, image.convert("RGBA")),
                                        rgba_difference(expected, srgb))
        count = expected.width * expected.height - deviations.histogram()[0]
        return {"ok": count == 0, "geometry": True, "unexpected_pixels": count,
                "unexpected_by_region": section_counts(deviations, SECTIONS)}


def evaluate_gate(baseline: Path, candidate: Path, repeat: Path, strict: bool, strict_ok: bool,
                  stable: bool) -> dict:
    if strict or platform.system() != "Darwin" or digest(baseline) != RUST_SHA256:
        return {"policy": "strict", "ok": strict_ok}
    with product_reference(baseline) as expected:
        first = product_comparison(expected, candidate)
        second = product_comparison(expected, repeat)
    return {"policy": "macos_titlebar_v2", "ok": stable and first["ok"] and second["ok"],
            "allowlist": str(ALLOWLIST.relative_to(PROJECT)), "allowlist_sha256": ALLOWLIST_SHA256,
            "approved_pixels": sum(row[4] for row in TITLEBAR_CONTROLS.values()),
            "approved_by_control": {k: v[4] for k, v in TITLEBAR_CONTROLS.items()},
            "candidate": first, "repeat": second}


def capture_ide(binary: Path, target: Path) -> None:
    with tempfile.TemporaryDirectory(prefix="kstudio-pixels-") as profile:
        home = Path(profile)
        env = isolated_env(home)
        capture = home / "ide.png"
        env.update(KSTUDIO_SCREENSHOT_PATH=str(capture), KSTUDIO_SCREENSHOT_WIDTH="1024",
                   KSTUDIO_SCREENSHOT_HEIGHT="768")
        subprocess.run([binary, "--zh", "--dark", "--ide"], env=env, cwd=PROJECT, check=True, timeout=60)
        target.write_bytes(capture.read_bytes())


def write_history(runs: Path, baseline: Path, baseline_sha256: str) -> None:
    rows = []
    for path in runs.glob("*/comparison.json"):
        row = json.loads(path.read_text())
        if row.get("baseline_sha256") == baseline_sha256 and row.get("captured_utc"):
            rows.append((row["captured_utc"], path.parent, row))
    lines = ["# Rust v0.3.32 与 KStudio 全图比较", "",
             f"[原始参考图]({baseline.name}) 的 SHA256 为 `{baseline_sha256}`。",
             "比较中文深色欢迎页，逻辑尺寸 1024×768，2×。全帧先按 ICC 转换到 sRGB，"
             "同时保留解码后未经色彩转换的 RGBA 差异。精确门禁要求两者均无差异，并且重复采集稳定。",
             "每个操作系统必须使用本机 Rust 参考图和本机 K 渲染采集。"
             "macOS 产品门禁另行逐像素核验两个样本，原版全图计数保留所有差异。详情见[清单](../../parity/product_differences.md)。", "",
             "在项目目录设置 `export CMAKE_BUILD_PARALLEL_LEVEL=1`。依次运行 "
             "`nice -n 19 make -j1 app` 和 `nice -n 19 make -j1 rust-visual-gate`。", ""]
    previous = None
    for stamp, directory, row in sorted(rows):
        link = directory.relative_to(AUDIT).as_posix()
        result = row["images"]["reference.png"]
        diff_link = f"[绝对差异]({link}/delta-rgba-max.png) · " if result["geometry"] else ""
        lines.extend([f"## {stamp}", "", f"源码 `{row['source_sha256']}`，程序 `{row['binary_sha256']}`。",
                      f"[采集]({link}/candidate.png) · [复采]({link}/repeat.png) · "
                      f"{diff_link}[完整数据]({link}/comparison.json)", ""])
        if not result["geometry"]:
            lines.extend(["几何尺寸不一致，门禁失败。", ""])
            continue
        before = str(previous["images"]["reference.png"]["pixel_mismatches"]) if previous else "无"
        verdict = "通过" if row.get("strict_ok", row["ok"]) else "未通过"
        if row.get("gate", {}).get("policy") == "macos_titlebar_v2":
            lines.append("macOS 产品门禁" + ("通过。" if row["ok"] else "未通过。"))
        lines.extend([f"上轮差异 {before}，本轮差异 {result['pixel_mismatches']} / {result['pixels']}，"
                      f"一致率 {row['pixel_match_percent']:.8f}%，原始 RGBA 差异 {row['raw_rgba_mismatches']}，"
                      f"Alpha 差异 {result['alpha_mismatches']}。平均 ΔE00 {result['mean_deltae00']}，"
                      f"最大 ΔE00 {result['max_deltae00']}。严格门禁{verdict}。", "",
                      "|区域|上轮|本轮|", "|---|---:|---:|"])
        for name, count in row["mismatches_by_detail"].items():
            old = previous["mismatches_by_detail"].get(name, "无") if previous else "无"
            lines.append(f"|{name}|{old}|{count}|")
        previous = row
        lines.append("")
    (AUDIT / "pixel-convergence.md").write_text("\n".join(lines) + "\n", encoding="utf8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--strict", action="store_true", help="Require zero original Rust differences")
    args = parser.parse_args()
    binary = Path(os.environ.get("KSTUDIO_BINARY", str(PROJECT / "build/kstudio")))
    baseline = Path(os.environ.get("KSTUDIO_RUST_BASELINE", str(BASELINE)))
    baseline_sha256 = os.environ.get("KSTUDIO_RUST_BASELINE_SHA256", RUST_SHA256)
    CANDIDATE.parent.mkdir(parents=True, exist_ok=True)
    REPORT.write_text(json.dumps({"ok": False, "status": "blocked"}))
    if digest(baseline) != baseline_sha256:
        raise SystemExit("Unexpected reference hash for Rust v0.3.32")
    repeat = AUDIT / "shared-ide" / "repeat.png"
    repeat.parent.mkdir(parents=True, exist_ok=True)
    binary_sha, source_sha = digest(binary), source_digest()
    capture_ide(binary, CANDIDATE)
    capture_ide(binary, repeat)
    if (binary_sha, source_sha) != (digest(binary), source_digest()):
        raise SystemExit("KStudio binary or source changed while capturing")
    stability = compare_image(CANDIDATE, repeat, 2.0)
    result = compare_image(baseline, CANDIDATE, 2.0)
    counts = regions(baseline, CANDIDATE)
    if counts and sum(counts.values()) != result["pixel_mismatches"]:
        raise RuntimeError("region counts do not account for the whole image")
    runs = AUDIT / "rust-comparisons"
    runs.mkdir(exist_ok=True)
    run = Path(tempfile.mkdtemp(dir=runs, prefix=source_sha[:12] + "-")).resolve()
    candidate = run / "candidate.png"
    shutil.copyfile(CANDIDATE, candidate)
    shutil.copyfile(repeat, run / "repeat.png")
    if digest(baseline) != baseline_sha256:
        raise SystemExit("Rust reference changed during comparison")
    delta = record_delta(baseline, candidate, run, result)
    strict_ok = bool(counts) and result["exact"] and stability["exact"] and delta.get("raw_rgba_mismatches") == 0
    gate = evaluate_gate(baseline, candidate, run / "repeat.png", args.strict, strict_ok, stability["exact"])
    report = {"ok": gate["ok"], "gate": gate, "strict_ok": strict_ok,
              "exact_requested": gate["policy"] == "strict",
              "archive": str(run.relative_to(PROJECT)), **delta,
              "captured_utc": datetime.now(timezone.utc).isoformat(),
              "comparison_script_sha256": digest(Path(__file__)),
              "color_metric_script_sha256": digest(Path(__file__).with_name("visual_regression.py")),
              "repeat": str(repeat.relative_to(PROJECT)), "repeat_sha256": digest(repeat),
              "repeat_comparison": stability,
              "scope": "Host GPU, isolated Chinese Dark Modern IDE welcome, 1024x768 at 2x",
              "host": {"platform": platform.system().lower(), "release": platform.release(),
                       "machine": platform.machine(), "gpu_driver": os.environ.get("SDL_GPU_DRIVER", "auto"),
                       "display_scale": os.environ.get("KSTUDIO_DISPLAY_SCALE", "2.0")},
              "rust_commit": "6716baf4f7178f09ed7db9d5c880a48320399af2",
              "source_sha256": source_sha, "binary_sha256": binary_sha,
              "baseline_sha256": baseline_sha256, "candidate_sha256": digest(CANDIDATE),
              "baseline": str(baseline.relative_to(PROJECT)), "candidate": str(CANDIDATE.relative_to(PROJECT)),
              "images": {"reference.png": result}, "mismatches_by_region": counts}
    archived = dict(report, candidate=str(candidate.relative_to(PROJECT)),
                    repeat=str((run / "repeat.png").relative_to(PROJECT)))
    (run / "comparison.json").write_text(json.dumps(archived, ensure_ascii=False, indent=2) + "\n")
    REPORT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    write_history(runs, baseline, baseline_sha256)
    print(json.dumps(report))
    return 0 if report["ok"] else 2


if __name__ == "__main__":
    raise SystemExit(main())
