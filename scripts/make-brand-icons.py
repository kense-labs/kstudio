#!/usr/bin/env /usr/bin/python3
"""Regenerate every KStudio app-icon variant from the two stable masters.

Why this exists
---------------
TARGET_RATIO controls only the K mark's share of the visible rounded-square
badge. BADGE (824px inside the 1024 canvas) fixes the app icon's own size and
must never change -- resizing the mark must not resize the icon itself.

TARGET_RATIO is 0.604, measured from the KWork white-background logo
(32px K inside a 53px badge = 60.4%). KStudio keeps its dark, near-black
background and white K; only the motif size matches that reference. Enlarging
the K to 0.76 -- a typical macOS motif share -- made the blue serifs nearly
touch the squircle corners, and 0.68 was tried as a middle ground; both were
rejected. BADGE stays 824/1024 (100px transparent on each side, the standard
macOS icon grid), so the app icon's own size never changes.

This script is the single source of truth. It reads masters that are never
overwritten, so running it twice produces byte-identical output:

  assets/brand/k-glyph.png        the K mark cropped from the original art,
                                  on the flat dark background (737x761)
  assets/brand/k-badge-mask.png   the macOS squircle alpha mask (1024x1024)

Regenerating needs Pillow (not bundled with every system Python):

    python3 -m pip install Pillow
    python3 scripts/make-brand-icons.py

To verify the committed assets without Pillow or iconutil, run
`python3 scripts/check-brand-icons.py` instead.
"""
from __future__ import annotations

import base64
import subprocess
import tempfile
from pathlib import Path

try:
    from PIL import Image
except ImportError as exc:
    raise SystemExit(
        "Pillow is required to regenerate icons. Install it for the Python "
        "you are running (python3 -m pip install Pillow), or verify the "
        "committed assets with scripts/check-brand-icons.py instead."
    ) from exc

ROOT = Path(__file__).resolve().parent.parent
BRAND = ROOT / "assets" / "brand"

# The K mark's width as a fraction of the visible rounded-square badge.
# 0.604 matches the KWork white-background logo (32/53 = 60.4%); KStudio's
# dark background and white K stay as-is. 0.68 / 0.76 were rejected for
# reading too large. BADGE stays 824/1024 so the icon's own size is fixed.
TARGET_RATIO = 0.604
BG = (18, 24, 30, 255)  # the flat dark canvas of the original artwork
BADGE = 824  # opaque square inside the 1024 canvas of the macOS mask

GLYPH_MASTER = BRAND / "k-glyph.png"
MASK_MASTER = BRAND / "k-badge-mask.png"

ICONSET_SIZES = {
    "icon_16x16.png": 16,
    "icon_16x16@2x.png": 32,
    "icon_32x32.png": 32,
    "icon_32x32@2x.png": 64,
    "icon_128x128.png": 128,
    "icon_128x128@2x.png": 256,
    "icon_256x256.png": 256,
    "icon_256x256@2x.png": 512,
    "icon_512x512.png": 512,
    "icon_512x512@2x.png": 1024,
}
ICO_SIZES = [(16, 16), (24, 24), (32, 32), (48, 48), (64, 64), (128, 128), (256, 256)]


def compose(glyph: Image.Image, mask: Image.Image | None, canvas: int, badge: int) -> Image.Image:
    """Dark canvas with the K centred on it, optionally clipped to the squircle."""
    out = Image.new("RGBA", (canvas, canvas), BG)
    width = round(TARGET_RATIO * badge)
    height = round(width * glyph.height / glyph.width)
    mark = glyph.resize((width, height), Image.LANCZOS)
    out.paste(mark, ((canvas - width) // 2, (canvas - height) // 2))
    if mask is not None:
        # The glyph rectangle sits well inside the badge, so restoring the
        # original alpha only affects the rounded corners.
        out.putalpha(mask if mask.size == (canvas, canvas) else mask.resize((canvas, canvas), Image.LANCZOS))
    return out


def glyph_bbox(im: Image.Image) -> tuple[int, int, int, int]:
    """Bounding box of the light K mark, ignoring transparent pixels."""
    px = im.convert("RGBA").load()
    w, h = im.size
    x0 = y0 = 10**9
    x1 = y1 = -1
    for y in range(h):
        for x in range(w):
            r, g, b, a = px[x, y]
            if a > 40 and (r + g + b) / 3 > 110:
                x0, y0 = min(x0, x), min(y0, y)
                x1, y1 = max(x1, x), max(y1, y)
    return x0, y0, x1, y1


def main() -> None:
    if not GLYPH_MASTER.is_file() or not MASK_MASTER.is_file():
        raise SystemExit("missing master artwork (k-glyph.png / k-badge-mask.png)")
    glyph = Image.open(GLYPH_MASTER).convert("RGB")
    mask = Image.open(MASK_MASTER).convert("L")

    icon1024 = compose(glyph, None, 1024, 1024)
    dock1024 = compose(glyph, mask, 1024, BADGE)

    icon1024.convert("RGB").save(BRAND / "icon-1024.png")
    dock1024.save(BRAND / "dock-1024.png")
    for size, name in ((512, "512"), (128, "128")):
        icon1024.resize((size, size), Image.LANCZOS).convert("RGB").save(BRAND / f"icon-{name}.png")
    dock1024.resize((512, 512), Image.LANCZOS).save(BRAND / "dock-512.png")

    # Windows: one multi-resolution .ico from the full-bleed square.
    icon1024.save(BRAND / "kstudio.ico", sizes=ICO_SIZES)

    # The SVG is a thin wrapper around the 1024px PNG used by docs/web.
    b64 = base64.b64encode((BRAND / "icon-1024.png").read_bytes()).decode()
    (BRAND / "icon.svg").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
        'width="1024" height="1024" viewBox="0 0 1024 1024" role="img" aria-label="KStudio">\n'
        f'  <image width="1024" height="1024" xlink:href="data:image/png;base64,{b64}"/>\n'
        "</svg>\n",
        encoding="utf-8",
    )

    # macOS .icns: every slot comes from the same rounded-square master.
    with tempfile.TemporaryDirectory() as tmp:
        iconset = Path(tmp) / "kstudio.iconset"
        iconset.mkdir()
        for name, size in ICONSET_SIZES.items():
            dock1024.resize((size, size), Image.LANCZOS).save(iconset / name)
        out = BRAND / "kstudio.icns"
        out.unlink(missing_ok=True)
        subprocess.run(["iconutil", "-c", "icns", str(iconset), "-o", str(out)], check=True)

    # Report the measured ratios so a regression is visible in build logs.
    for label, im, badge in (("icon-1024", icon1024, 1024), ("dock-1024", dock1024, BADGE)):
        x0, y0, x1, y1 = glyph_bbox(im)
        print(f"{label}: K = {x1 - x0 + 1}x{y1 - y0 + 1}px, "
              f"{(x1 - x0 + 1) / badge * 100:.1f}% of badge (target {TARGET_RATIO * 100:.1f}%)")
    print("wrote icon-1024/512/128, dock-1024/512, kstudio.icns, kstudio.ico, icon.svg")


if __name__ == "__main__":
    main()
