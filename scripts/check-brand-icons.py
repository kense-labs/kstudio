#!/usr/bin/env python3
"""Verify KStudio's app-icon contract without any third-party dependency.

`make-brand-icons.py` is the single source of truth for the artwork, but it
needs Pillow and macOS `iconutil` to *regenerate* anything. Those tools are
not always available on a developer machine (or in CI), which is exactly when
a silent icon regression slips through. This script checks the committed
assets instead, using only the Python standard library:

    python3 scripts/check-brand-icons.py

It asserts the two numbers that define the artwork (BADGE=824,
TARGET_RATIO=0.604), the opaque rounded-square bounds of `dock-1024.png`
(824x824 inside the 1024 canvas, 100px transparent on every side) and the K
mark's measured share of the badge. It then decodes every shipped raster --
all five PNG variants, the PNG embedded in `icon.svg`, every `kstudio.ico`
entry and the largest PNG slot inside `kstudio.icns` -- to confirm each one
carries the same 60.4% K on the same near-black background. A stale variant
(only the master PNG regenerated) therefore fails instead of silently leaving
an old icon in the Dock. It never writes or regenerates anything.

Exit status is 0 on success, 1 with a precise message on any drift.
"""
from __future__ import annotations

import ast
import base64
import re
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BRAND = ROOT / "assets" / "brand"
GENERATOR = ROOT / "scripts" / "make-brand-icons.py"

EXPECTED_BADGE = 824
EXPECTED_RATIO = 0.604
EXPECTED_CANVAS = 1024
# The near-black badge and the white K are part of the brand, not just the
# K's size. BG_TOLERANCE absorbs LANCZOS resampling in the smaller variants.
EXPECTED_BG = (18, 24, 30)
BG_TOLERANCE = 14
# Share of near-white pixels inside the K bbox; catches a recoloured glyph.
K_BRIGHT_MIN = 0.05
# Measured tolerance: rounding the resized glyph to whole pixels lands at
# 498/824 = 0.6044 rather than exactly 0.604.
RATIO_TOLERANCE = 0.01
# Downscaled variants quantise the K's edges: a 16px .ico reads 0.625 and a
# 256px .icns slot 0.5849. Keep them loose, but tight enough to catch a stale
# asset from a different ratio (0.76 would be off by 0.15).
VARIANT_RATIO_TOLERANCE = 0.03

GENERATED = (
    "icon-1024.png",
    "icon-512.png",
    "icon-128.png",
    "dock-1024.png",
    "dock-512.png",
    "kstudio.icns",
    "kstudio.ico",
    "icon.svg",
)
MASTERS = ("k-glyph.png", "k-badge-mask.png")


def fail(message: str) -> None:
    print(f"FAIL: {message}", file=sys.stderr)
    raise SystemExit(1)


def generator_constants() -> tuple[int, float, dict[str, int]]:
    """Read the generator's literals with ast, not a fragile regex."""
    tree = ast.parse(GENERATOR.read_text(encoding="utf-8"))
    found: dict[str, object] = {}
    wanted = {"BADGE", "TARGET_RATIO", "ICONSET_SIZES"}
    for node in tree.body:
        if not isinstance(node, ast.Assign):
            continue
        for target in node.targets:
            if isinstance(target, ast.Name) and target.id in wanted:
                found[target.id] = ast.literal_eval(node.value)
    missing = wanted - found.keys()
    if missing:
        fail(f"make-brand-icons.py no longer defines {', '.join(sorted(missing))}")
    badge = found["BADGE"]
    ratio = found["TARGET_RATIO"]
    iconset = found["ICONSET_SIZES"]
    if not isinstance(badge, int) or not isinstance(ratio, (int, float)):
        fail("BADGE / TARGET_RATIO must be numeric literals")
    if not isinstance(iconset, dict):
        fail("ICONSET_SIZES must be a dict literal")
    return badge, float(ratio), iconset


def chunks(data: bytes):
    """Yield (type, payload) from a PNG byte stream."""
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        fail("not a PNG")
    off = 8
    while off + 12 <= len(data):
        length = struct.unpack(">I", data[off : off + 4])[0]
        kind = data[off + 4 : off + 8]
        payload = data[off + 8 : off + 8 + length]
        if off + 12 + length > len(data):
            fail("truncated PNG chunk")
        yield kind, payload
        off += 12 + length
        if kind == b"IEND":
            return


def paeth(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    return b if pb <= pc else c


def decode_png(data: bytes) -> tuple[int, int, list[bytearray]]:
    """Minimal PNG decoder for 8-bit RGB/RGBA, non-interlaced (stdlib only).

    Returns RGBA rows for either colour type: the dock variants are RGBA
    (squircle alpha) while icon-*.png / icon.svg are plain RGB. Every decoded
    row is kept so callers can measure any size -- the .icns and .ico slots
    range from 16px to 1024px, not just the 1024px master.
    """
    header = None
    idat: list[bytes] = []
    for kind, payload in chunks(data):
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", payload)
        elif kind == b"IDAT":
            idat.append(payload)
    if header is None:
        fail("PNG has no IHDR")
    width, height, depth, color_type, _, _, interlace = header
    if depth != 8 or color_type not in (2, 6) or interlace != 0:
        fail(
            "expected 8-bit RGB/RGBA, non-interlaced PNG; "
            f"got depth={depth} color={color_type} interlace={interlace}"
        )
    channels = 3 if color_type == 2 else 4
    raw = zlib.decompress(b"".join(idat))
    stride = width * channels
    previous = bytearray(stride)
    pos = 0
    rows: list[bytearray] = []
    for _ in range(height):
        filter_kind = raw[pos]
        row = bytearray(raw[pos + 1 : pos + 1 + stride])
        pos += 1 + stride
        if filter_kind == 1:
            for i in range(channels, stride):
                row[i] = (row[i] + row[i - channels]) & 255
        elif filter_kind == 2:
            for i in range(stride):
                row[i] = (row[i] + previous[i]) & 255
        elif filter_kind == 3:
            for i in range(stride):
                left = row[i - channels] if i >= channels else 0
                row[i] = (row[i] + ((left + previous[i]) >> 1)) & 255
        elif filter_kind == 4:
            for i in range(stride):
                left = row[i - channels] if i >= channels else 0
                up_left = previous[i - channels] if i >= channels else 0
                row[i] = (row[i] + paeth(left, previous[i], up_left)) & 255
        elif filter_kind != 0:
            fail(f"unsupported PNG row filter {filter_kind}")
        previous = row
        if channels == 3:
            rgba = bytearray(width * 4)
            for x in range(width):
                rgba[x * 4 : x * 4 + 3] = row[x * 3 : x * 3 + 3]
                rgba[x * 4 + 3] = 255
            rows.append(rgba)
        else:
            rows.append(row)
    return width, height, rows


def decode_rgba_rows(path: Path):
    """Streaming interface for the 1024px dock master, kept for measure()."""
    width, height, rows = decode_png(path.read_bytes())
    if (width, height) != (EXPECTED_CANVAS, EXPECTED_CANVAS):
        fail(f"dock-1024.png is {width}x{height}, expected {EXPECTED_CANVAS}px square")
    for row in rows:
        yield width, row


def measure(path: Path) -> tuple[int, int, int, int, int, int, int, int]:
    """(opaque bbox, K-mark bbox) for a decoded RGBA image."""
    ox0 = oy0 = 10**9
    ox1 = oy1 = -1
    kx0 = ky0 = 10**9
    kx1 = ky1 = -1
    for y, (width, row) in enumerate(decode_rgba_rows(path)):
        alpha = bytes(row[3::4])
        if alpha.strip(b"\x00"):
            left = width - len(alpha.lstrip(b"\x00"))
            right = len(alpha.rstrip(b"\x00")) - 1
            ox0, ox1 = min(ox0, left), max(ox1, right)
            oy0, oy1 = min(oy0, y), max(oy1, y)
        # Same threshold as make-brand-icons.py's glyph_bbox(): a light K on
        # the flat dark background, ignoring fully transparent pixels.
        for x in range(width):
            i = x * 4
            if row[i + 3] > 40 and (row[i] + row[i + 1] + row[i + 2]) / 3 > 110:
                kx0, kx1 = min(kx0, x), max(kx1, x)
                ky0, ky1 = min(ky0, y), max(ky1, y)
    return ox0, oy0, ox1, oy1, kx0, ky0, kx1, ky1


def analyse_png(data: bytes, label: str) -> tuple[float, tuple[int, ...], float]:
    """(K / opaque-width ratio, badge background RGB, near-white share of K).

    The denominator is the *opaque* width: 824 for the squircle dock variants,
    the full canvas for the full-bleed icon-*.png variants. Both must carry the
    same TARGET_RATIO, so a stale or hand-edited variant cannot slip through.
    """
    width, height, rows = decode_png(data)
    ox0 = oy0 = 10**9
    ox1 = oy1 = -1
    kx0 = ky0 = 10**9
    kx1 = ky1 = -1
    bright = 0
    for y, row in enumerate(rows):
        alpha = bytes(row[3::4])
        if alpha.strip(b"\x00"):
            left = width - len(alpha.lstrip(b"\x00"))
            right = len(alpha.rstrip(b"\x00")) - 1
            ox0, ox1 = min(ox0, left), max(ox1, right)
            oy0, oy1 = min(oy0, y), max(oy1, y)
        for x in range(width):
            i = x * 4
            if row[i + 3] > 40:
                lum = (row[i] + row[i + 1] + row[i + 2]) / 3
                if lum > 110:
                    kx0, kx1 = min(kx0, x), max(kx1, x)
                    ky0, ky1 = min(ky0, y), max(ky1, y)
                    if lum > 180:
                        bright += 1
    if ox1 < ox0 or kx1 < kx0:
        fail(f"{label}: no opaque badge or no light K mark")
    badge_w = ox1 - ox0 + 1
    mark_w = kx1 - kx0 + 1
    # Sample the left margin on the vertical centre line: well clear of both
    # the rounded corner (transparent) and the centred K (white).
    sx = ox0 + max(2, badge_w // 20)
    sy = (oy0 + oy1) // 2
    bg = tuple(rows[sy][sx * 4 : sx * 4 + 3])
    area = (kx1 - kx0 + 1) * (ky1 - ky0 + 1)
    return mark_w / badge_w, bg, bright / area if area else 0.0


def icns_entries(path: Path) -> list[tuple[str, bytes]]:
    data = path.read_bytes()
    if data[:4] != b"icns":
        fail("kstudio.icns has no icns magic")
    declared = struct.unpack(">I", data[4:8])[0]
    if declared != len(data):
        fail(f"kstudio.icns declares {declared} bytes but is {len(data)}")
    entries: list[tuple[str, bytes]] = []
    off = 8
    while off + 8 <= len(data):
        kind = data[off : off + 4].decode("latin-1")
        length = struct.unpack(">I", data[off + 4 : off + 8])[0]
        if length < 8 or off + length > len(data):
            fail(f"invalid icns chunk {kind!r} at offset {off}")
        if kind != "info":
            entries.append((kind, data[off + 8 : off + length]))
        off += length
    return entries


def icns_slots(path: Path) -> list[str]:
    return [kind for kind, _ in icns_entries(path)]


def ico_pngs(data: bytes) -> list[bytes]:
    """Pillow writes every .ico entry as a PNG, so each one is measurable."""
    if data[:4] != b"\x00\x00\x01\x00":
        fail("kstudio.ico has no ICO header")
    count = struct.unpack("<H", data[4:6])[0]
    out: list[bytes] = []
    for i in range(count):
        off = 6 + 16 * i
        if off + 16 > len(data):
            fail("kstudio.ico has a truncated directory")
        size, start = struct.unpack("<II", data[off + 8 : off + 16])
        blob = data[start : start + size]
        if blob.startswith(b"\x89PNG\r\n\x1a\n"):
            out.append(blob)
    return out


def svg_png(data: bytes) -> bytes:
    """icon.svg is a thin wrapper around a base64-encoded 1024px PNG."""
    match = re.search(rb"base64,([A-Za-z0-9+/=]+)", data)
    if not match:
        fail("icon.svg has no embedded base64 PNG")
    return base64.b64decode(match.group(1))


def main() -> None:
    badge, ratio, iconset = generator_constants()
    if badge != EXPECTED_BADGE:
        fail(f"BADGE changed to {badge}; the macOS icon grid requires {EXPECTED_BADGE}")
    if abs(ratio - EXPECTED_RATIO) > 1e-9:
        fail(
            f"TARGET_RATIO changed to {ratio}; the 60.4% KWork reference "
            f"requires {EXPECTED_RATIO} (see the note at the top of make-brand-icons.py)"
        )

    missing = [name for name in (*MASTERS, *GENERATED) if not (BRAND / name).is_file()]
    if missing:
        fail(f"missing brand assets: {', '.join(missing)}")

    ox0, oy0, ox1, oy1, kx0, ky0, kx1, ky1 = measure(BRAND / "dock-1024.png")
    opaque = (ox1 - ox0 + 1, oy1 - oy0 + 1)
    margin = (ox0, oy0, EXPECTED_CANVAS - 1 - ox1, EXPECTED_CANVAS - 1 - oy1)
    if opaque != (badge, badge) or margin != (100, 100, 100, 100):
        fail(
            "opaque badge is "
            f"{opaque[0]}x{opaque[1]} at ({ox0},{oy0})-({ox1},{oy1}); "
            f"expected {badge}x{badge} with 100px margins"
        )

    mark_width = kx1 - kx0 + 1
    measured = mark_width / badge
    if abs(measured - ratio) > RATIO_TOLERANCE:
        fail(
            f"K mark is {mark_width}px = {measured:.4f} of the badge; "
            f"expected ~{ratio:.3f} (tolerance {RATIO_TOLERANCE})"
        )

    slots = icns_slots(BRAND / "kstudio.icns")
    if len(slots) < len(iconset):
        fail(
            f"kstudio.icns has {len(slots)} image slots, "
            f"make-brand-icons.py defines {len(iconset)}"
        )

    # A stale variant is the failure that actually shipped once: only the
    # 1024px PNG was regenerated, so macOS kept showing an old icon from
    # kstudio.icns. Verify every raster, every .ico entry, the .svg payload
    # and the largest PNG slot embedded in the .icns.
    variants: list[tuple[str, bytes]] = [
        (name, (BRAND / name).read_bytes())
        for name in (
            "dock-1024.png",
            "dock-512.png",
            "icon-1024.png",
            "icon-512.png",
            "icon-128.png",
        )
    ]
    png_slots = [
        (kind, blob)
        for kind, blob in icns_entries(BRAND / "kstudio.icns")
        if blob.startswith(b"\x89PNG\r\n\x1a\n")
    ]
    if not png_slots:
        fail("kstudio.icns contains no PNG image slots")
    biggest = max(png_slots, key=lambda item: struct.unpack(">II", item[1][16:24])[0])
    variants.append((f"kstudio.icns:{biggest[0]}", biggest[1]))
    variants.append(("icon.svg", svg_png((BRAND / "icon.svg").read_bytes())))
    variants.extend(
        (f"kstudio.ico[{i}]", blob)
        for i, blob in enumerate(ico_pngs((BRAND / "kstudio.ico").read_bytes()))
    )

    for label, blob in variants:
        found, bg, bright = analyse_png(blob, label)
        if abs(found - ratio) > VARIANT_RATIO_TOLERANCE:
            fail(
                f"{label}: K is {found:.4f} of the opaque badge, expected "
                f"~{ratio:.3f} (+/-{VARIANT_RATIO_TOLERANCE}) -- stale asset, "
                "regenerate with scripts/make-brand-icons.py"
            )
        if any(abs(a - b) > BG_TOLERANCE for a, b in zip(bg, EXPECTED_BG)):
            fail(
                f"{label}: badge background is {bg}, expected near-black "
                f"{EXPECTED_BG}; KStudio keeps a dark badge and a white K"
            )
        if bright < K_BRIGHT_MIN:
            fail(f"{label}: the K mark is no longer predominantly white")

    print(
        f"OK: BADGE={badge}, TARGET_RATIO={ratio}, opaque badge "
        f"{opaque[0]}x{opaque[1]} @({ox0},{oy0}), "
        f"K mark {mark_width}px ({measured * 100:.2f}% of badge), "
        f"dark badge + white K verified in {len(variants)} raster variants, "
        f"{len(slots)} icns slots, {len(GENERATED)} generated assets present"
    )


if __name__ == "__main__":
    main()
