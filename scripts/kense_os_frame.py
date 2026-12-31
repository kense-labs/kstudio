"""Read Kense OS compositor frames, including damage to an existing surface."""
from __future__ import annotations

import hashlib
import re
from pathlib import Path

from PIL import Image

PROJECT = Path(__file__).resolve().parents[1]
AUDIT = PROJECT / "build/audit"
BINARY = PROJECT / "build/kense-kstudio-arm64-wayland-pie"
MANIFEST = PROJECT / "packaging/kense-os/kense-kstudio.kapp.json"
FRAME = AUDIT / "kense-os-kstudio-workbench.bin"
SIGNED_FRAME = AUDIT / "kense-os-signed-kap-kstudio-frame.bin"
RESIZED = AUDIT / "kense-os-kstudio-workbench-resized.bin"
RUN = AUDIT / "kense-os-kstudio-wayland-window-e2e.json"
BUILD = AUDIT / "kense-os-kstudio-wayland-build.json"


def digest(path: Path) -> str:
    checksum = hashlib.sha256()
    with path.open("rb") as source:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            checksum.update(block)
    return checksum.hexdigest()


def source_digest() -> str:
    paths = [PROJECT / name for name in ("main.k", "kstudio.k", "k.kcl", "k.lock")]
    paths += list((PROJECT / "src").rglob("*.k"))
    paths += [p for p in (PROJECT / "assets").rglob("*") if p.is_file()]
    checksum = hashlib.sha256()
    for path in sorted(paths):
        checksum.update(path.relative_to(PROJECT).as_posix().encode() + b"\0")
        checksum.update(bytes.fromhex(digest(path)))
    return checksum.hexdigest()


def primary_epoch(data: bytes) -> int:
    if not re.fullmatch(rb"-?\d+( -?\d+){4}\n", data):
        return 0
    return abs(int(data.split()[0]))


def read_frame(data: bytes, previous: Image.Image | None = None) -> Image.Image:
    header, newline, pixels = data.partition(b"\n")
    if not newline or len(header) > 64 or not re.fullmatch(rb"\d+( \d+){1,5}", header):
        raise ValueError("invalid frame header")
    fields = [int(n) for n in header.split()]
    if len(fields) not in (2, 6):
        raise ValueError("invalid frame field count")
    w, h = fields[:2]
    x, y, dw, dh = fields[2:] or (0, 0, w, h)
    if not (0 < dw <= x + dw <= w <= 4096 and 0 < dh <= y + dh <= h <= 4096):
        raise ValueError("damage outside surface")
    if len(pixels) != dw * dh * 4:
        raise ValueError("unexpected pixel count")
    patch = Image.frombytes("RGBA", (dw, dh), pixels, "raw", "BGRA")
    if len(fields) == 2:
        return patch
    if previous is None or previous.size != (w, h):
        raise ValueError("damage without matching surface")
    frame = previous.copy()
    frame.paste(patch, (x, y))
    return frame


def workbench_features(image: Image.Image) -> dict:
    """Detect workbench content, not pixel parity. A splash or clear cannot suffice."""
    w, h = image.size
    if w < 400 or h < 300:
        return {"drawn": False}
    regions = {
        "toolbar": (0, 0, w, 35),
        "rail": (0, 35, 52, h - 28),
        "editor": (w // 3, 68, w - 8, h - 32),
        "status": (0, h - 28, w, h),
    }
    spans = {}
    for name, bounds in regions.items():
        gray = image.crop(bounds).convert("L")
        lo, hi = gray.getextrema()
        spans[name] = hi - lo
    return {"drawn": all(span >= 32 for span in spans.values()), "contrast": spans}
