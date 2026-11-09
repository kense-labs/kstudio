#!/usr/bin/env python3
"""Verify KStudio's app-icon contract without any third-party dependency.

`make-brand-icons.py` is the single source of truth for the artwork, but it
needs Pillow and macOS `iconutil` to *regenerate* anything. Those tools are
not always available on a developer machine (or in CI), which is exactly when
a silent icon regression slips through. This script checks the committed
assets instead, using only the Python standard library:

    python3 scripts/check-brand-icons.py

It asserts the two numbers the upstream script forbids changing (BADGE=824,
TARGET_RATIO=0.602), the opaque rounded-square bounds of `dock-1024.png`
(824x824 inside the 1024 canvas, 100px transparent on every side), the K
mark's measured share of the badge, and that all generated variants exist and
the .icns carries every icon slot. It never writes or regenerates anything.

Exit status is 0 on success, 1 with a precise message on any drift.
"""
from __future__ import annotations

import ast
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BRAND = ROOT / "assets" / "brand"
GENERATOR = ROOT / "scripts" / "make-brand-icons.py"

EXPECTED_BADGE = 824
EXPECTED_RATIO = 0.602
EXPECTED_CANVAS = 1024
# Measured tolerance: rounding the resized glyph to whole pixels lands at
# 496/824 = 0.6019 rather than exactly 0.602.
RATIO_TOLERANCE = 0.01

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
        fail("dock-1024.png is not a PNG")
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


def decode_rgba_rows(path: Path):
    """Minimal PNG decoder for 8-bit RGBA, non-interlaced (stdlib only)."""
    data = path.read_bytes()
    header = None
    idat: list[bytes] = []
    for kind, payload in chunks(data):
        if kind == b"IHDR":
            header = struct.unpack(">IIBBBBB", payload)
        elif kind == b"IDAT":
            idat.append(payload)
    if header is None:
        fail("dock-1024.png has no IHDR")
    width, height, depth, color_type, _, _, interlace = header
    if (depth, color_type, interlace) != (8, 6, 0):
        fail(
            "expected 8-bit RGBA, non-interlaced PNG; "
            f"got depth={depth} color={color_type} interlace={interlace}"
        )
    if (width, height) != (EXPECTED_CANVAS, EXPECTED_CANVAS):
        fail(f"dock-1024.png is {width}x{height}, expected {EXPECTED_CANVAS}px square")
    raw = zlib.decompress(b"".join(idat))
    stride = width * 4
    previous = bytearray(stride)
    pos = 0
    for _ in range(height):
        filter_kind = raw[pos]
        row = bytearray(raw[pos + 1 : pos + 1 + stride])
        pos += 1 + stride
        if filter_kind == 1:
            for i in range(4, stride):
                row[i] = (row[i] + row[i - 4]) & 255
        elif filter_kind == 2:
            for i in range(stride):
                row[i] = (row[i] + previous[i]) & 255
        elif filter_kind == 3:
            for i in range(stride):
                left = row[i - 4] if i >= 4 else 0
                row[i] = (row[i] + ((left + previous[i]) >> 1)) & 255
        elif filter_kind == 4:
            for i in range(stride):
                left = row[i - 4] if i >= 4 else 0
                up_left = previous[i - 4] if i >= 4 else 0
                row[i] = (row[i] + paeth(left, previous[i], up_left)) & 255
        elif filter_kind != 0:
            fail(f"unsupported PNG row filter {filter_kind}")
        previous = row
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


def icns_slots(path: Path) -> list[str]:
    data = path.read_bytes()
    if data[:4] != b"icns":
        fail("kstudio.icns has no icns magic")
    declared = struct.unpack(">I", data[4:8])[0]
    if declared != len(data):
        fail(f"kstudio.icns declares {declared} bytes but is {len(data)}")
    slots: list[str] = []
    off = 8
    while off + 8 <= len(data):
        kind = data[off : off + 4].decode("latin-1")
        length = struct.unpack(">I", data[off + 4 : off + 8])[0]
        if length < 8 or off + length > len(data):
            fail(f"invalid icns chunk {kind!r} at offset {off}")
        if kind != "info":
            slots.append(kind)
        off += length
    return slots


def main() -> None:
    badge, ratio, iconset = generator_constants()
    if badge != EXPECTED_BADGE:
        fail(f"BADGE changed to {badge}; the macOS icon grid requires {EXPECTED_BADGE}")
    if abs(ratio - EXPECTED_RATIO) > 1e-9:
        fail(
            f"TARGET_RATIO changed to {ratio}; KBuddy stable parity requires "
            f"{EXPECTED_RATIO} (see the warning at the top of make-brand-icons.py)"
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

    print(
        "OK: BADGE=824, TARGET_RATIO=0.602, opaque badge "
        f"{opaque[0]}x{opaque[1]} @({ox0},{oy0}), "
        f"K mark {mark_width}px ({measured * 100:.2f}% of badge), "
        f"{len(slots)} icns slots, {len(GENERATED)} generated assets present"
    )


if __name__ == "__main__":
    main()
