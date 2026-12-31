#!/usr/bin/env python3
"""Compare KStudio screenshot directories against a checked-in baseline.

The gate deliberately fails when a baseline or candidate image is missing. It
checks image geometry first, then computes CIEDE2000 on visible RGB pixels and
reports alpha differences separately. This keeps visual evidence explicit and
prevents a missing capture from being treated as a passing comparison.
"""
from __future__ import annotations

import argparse
import io
import json
import math
from pathlib import Path
from typing import Iterable

try:
    from PIL import Image, ImageCms
except ImportError as exc:  # pragma: no cover - environment diagnostic
    raise SystemExit("visual regression requires Pillow") from exc


def srgb_to_lab(rgb: tuple[int, int, int] | bytes) -> tuple[float, float, float]:
    values = []
    for channel in rgb:
        value = channel / 255.0
        values.append(value / 12.92 if value <= 0.04045 else ((value + 0.055) / 1.055) ** 2.4)
    r, g, b = values
    x = (r * 0.4124564 + g * 0.3575761 + b * 0.1804375) / 0.95047
    y = (r * 0.2126729 + g * 0.7151522 + b * 0.0721750)
    z = (r * 0.0193339 + g * 0.1191920 + b * 0.9503041) / 1.08883

    def pivot(value: float) -> float:
        return value ** (1.0 / 3.0) if value > 0.008856 else 7.787 * value + 16.0 / 116.0

    fx, fy, fz = pivot(x), pivot(y), pivot(z)
    return 116.0 * fy - 16.0, 500.0 * (fx - fy), 200.0 * (fy - fz)


def delta_e_2000(first: tuple[float, float, float], second: tuple[float, float, float]) -> float:
    l1, a1, b1 = first
    l2, a2, b2 = second
    c1 = math.hypot(a1, b1)
    c2 = math.hypot(a2, b2)
    c_bar = (c1 + c2) / 2.0
    g = 0.5 * (1.0 - math.sqrt((c_bar**7) / (c_bar**7 + 25.0**7)))
    ap1 = (1.0 + g) * a1
    ap2 = (1.0 + g) * a2
    cp1 = math.hypot(ap1, b1)
    cp2 = math.hypot(ap2, b2)

    def hue(ap: float, b: float, chroma: float) -> float:
        if chroma == 0.0:
            return 0.0
        value = math.degrees(math.atan2(b, ap))
        return value + 360.0 if value < 0.0 else value

    hp1 = hue(ap1, b1, cp1)
    hp2 = hue(ap2, b2, cp2)
    dl = l2 - l1
    dc = cp2 - cp1
    if cp1 * cp2 == 0.0:
        dhp = 0.0
    elif abs(hp2 - hp1) <= 180.0:
        dhp = hp2 - hp1
    elif hp2 <= hp1:
        dhp = hp2 - hp1 + 360.0
    else:
        dhp = hp2 - hp1 - 360.0
    dh = 2.0 * math.sqrt(cp1 * cp2) * math.sin(math.radians(dhp / 2.0))
    lb = (l1 + l2) / 2.0
    cb = (cp1 + cp2) / 2.0
    if cp1 * cp2 == 0.0:
        hb = hp1 + hp2
    elif abs(hp1 - hp2) <= 180.0:
        hb = (hp1 + hp2) / 2.0
    elif hp1 + hp2 < 360.0:
        hb = (hp1 + hp2 + 360.0) / 2.0
    else:
        hb = (hp1 + hp2 - 360.0) / 2.0
    t = 1.0 - 0.17 * math.cos(math.radians(hb - 30.0)) + 0.24 * math.cos(math.radians(2.0 * hb))
    t += 0.32 * math.cos(math.radians(3.0 * hb + 6.0)) - 0.20 * math.cos(math.radians(4.0 * hb - 63.0))
    sl = 1.0 + 0.015 * (lb - 50.0) ** 2 / math.sqrt(20.0 + (lb - 50.0) ** 2)
    sc = 1.0 + 0.045 * cb
    sh = 1.0 + 0.015 * cb * t
    rt = -2.0 * math.sqrt((cb**7) / (cb**7 + 25.0**7)) * math.sin(math.radians(60.0 * math.exp(-((hb - 275.0) / 25.0) ** 2)))
    return math.sqrt(
        (dl / sl) ** 2
        + (dc / sc) ** 2
        + (dh / sh) ** 2
        + rt * (dc / sc) * (dh / sh)
    )


def pngs(root: Path) -> dict[str, Path]:
    return {str(path.relative_to(root)): path for path in root.rglob("*.png")}


def load_srgb_rgba(path: Path) -> Image.Image:
    """Load a PNG as RGBA after honoring any embedded ICC profile.

    macOS screenshots can carry a Display P3 profile while headless Rust
    captures are commonly untagged sRGB. Comparing their stored bytes would
    report a color-space conversion as an IDE rendering defect. Convert tagged
    captures into sRGB before computing the visual metric and retain alpha for
    the separate alpha check.
    """
    image = Image.open(path)
    profile = image.info.get("icc_profile")
    if profile:
        source = ImageCms.ImageCmsProfile(io.BytesIO(profile))
        destination = ImageCms.createProfile("sRGB")
        return ImageCms.profileToProfile(image, source, destination, outputMode="RGBA")
    return image.convert("RGBA")


def compare_image(baseline: Path, candidate: Path, threshold: float) -> dict[str, object]:
    with load_srgb_rgba(baseline) as first, load_srgb_rgba(candidate) as second:
        if first.size != second.size:
            return {
                "geometry": False,
                "baseline": first.size,
                "candidate": second.size,
                "pixel_mismatches": None,
                "exact": False,
                "failed": True,
            }
        # Read only 4 bytes per pixel instead of materializing two lists of
        # millions of RGBA tuples. The image contexts can close before scoring.
        pixels_a = first.tobytes()
        pixels_b = second.tobytes()
    max_delta = 0.0
    total_delta = 0.0
    exceed = 0
    alpha_exceed = 0
    pixel_mismatches = 0
    cache: dict[bytes, tuple[float, float, float]] = {}
    for offset in range(0, len(pixels_a), 4):
        left = pixels_a[offset:offset + 4]
        right = pixels_b[offset:offset + 4]
        if left == right:
            continue
        pixel_mismatches += 1
        if left[3] != right[3]:
            alpha_exceed += 1
        left_rgb, right_rgb = left[:3], right[:3]
        lab_left = cache.get(left_rgb)
        if lab_left is None:
            lab_left = srgb_to_lab(left_rgb)
            cache[left_rgb] = lab_left
        lab_right = cache.get(right_rgb)
        if lab_right is None:
            lab_right = srgb_to_lab(right_rgb)
            cache[right_rgb] = lab_right
        delta = delta_e_2000(lab_left, lab_right)
        max_delta = max(max_delta, delta)
        total_delta += delta
        if delta > threshold:
            exceed += 1
    count = len(pixels_a) // 4
    return {
        "geometry": True,
        "width": first.size[0],
        "height": first.size[1],
        "pixels": count,
        "max_deltae00": round(max_delta, 5),
        "mean_deltae00": round(total_delta / count if count else 0.0, 5),
        "pixels_over_threshold": exceed,
        "pixel_fraction_over_threshold": exceed / count if count else 0.0,
        "alpha_mismatches": alpha_exceed,
        "pixel_mismatches": pixel_mismatches,
        "exact": pixel_mismatches == 0,
        "failed": max_delta > threshold,
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline", type=Path, required=True)
    parser.add_argument("--candidate", type=Path, required=True)
    parser.add_argument("--report", type=Path, required=True)
    parser.add_argument("--max-deltae", type=float, default=2.0)
    parser.add_argument("--exact", action="store_true", help="Require every RGBA pixel to match exactly")
    args = parser.parse_args()
    base = pngs(args.baseline)
    cand = pngs(args.candidate)
    missing = sorted(set(base) - set(cand))
    extra = sorted(set(cand) - set(base))
    images = {name: compare_image(base[name], cand[name], args.max_deltae) for name in sorted(set(base) & set(cand))}
    failed_images = [
        name for name, result in images.items()
        if result["failed"] or args.exact and not result["exact"]
    ]
    pixel_exact = bool(images) and not missing and not extra and all(result["exact"] for result in images.values())
    report = {
        "baseline": str(args.baseline),
        "candidate": str(args.candidate),
        "max_deltae00": args.max_deltae,
        "missing": missing,
        "extra": extra,
        "images": images,
        "failed_images": failed_images,
        "exact": pixel_exact,
        "exact_requested": args.exact,
        "ok": bool(images) and not missing and not extra and not failed_images,
    }
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n")
    print(f"VISUAL images={len(images)} missing={len(missing)} extra={len(extra)} failed={len(failed_images)}")
    return 0 if report["ok"] else 2


if __name__ == "__main__":
    raise SystemExit(main())
