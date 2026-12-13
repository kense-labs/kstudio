#!/usr/bin/env python3
"""Unit tests for KStudio custom installer E2E verification helpers."""

from __future__ import annotations

import importlib.util
import tempfile
import unittest
import zlib
import struct
from pathlib import Path

SPEC = importlib.util.spec_from_file_location(
    "studio_installer_check",
    Path(__file__).resolve().parent / "studio-installer-check.py",
)
MOD = importlib.util.module_from_spec(SPEC)
assert SPEC and SPEC.loader
SPEC.loader.exec_module(MOD)


def write_solid_png(path: Path, width: int, height: int, rgb: tuple[int, int, int]):
    def chunk(ctype: bytes, payload: bytes) -> bytes:
        return struct.pack(">I", len(payload)) + ctype + payload + struct.pack(">I", zlib.crc32(ctype + payload) & 0xFFFFFFFF)

    raw = bytearray()
    row = bytes(rgb) * width
    for _ in range(height):
        raw.append(0)
        raw.extend(row)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw))) + chunk(b"IEND", b"")
    path.write_bytes(data)


class InstallerCheckHelpersTest(unittest.TestCase):
    def test_verify_control_bounds_accepts_in_window_and_rejects_overflow(self):
        tree = {
            "role": "window",
            "bounds": {"x": 100, "y": 100, "width": 760, "height": 500},
            "children": [
                {"role": "button", "name": "立即使用", "bounds": {"x": 380, "y": 380, "width": 196, "height": 42}},
                {"role": "checkbox", "name": "已阅读并同意 KStudio 许可协议", "bounds": {"x": 128, "y": 540, "width": 200, "height": 18}},
            ],
        }
        MOD.verify_control_bounds(tree, [("button", "立即使用"), ("checkbox", "许可协议")])

        overflow = {
            "role": "window",
            "bounds": {"x": 100, "y": 100, "width": 760, "height": 500},
            "children": [
                {"role": "button", "name": "立即使用", "bounds": {"x": 800, "y": 380, "width": 196, "height": 42}},
            ],
        }
        with self.assertRaisesRegex(AssertionError, "overflows window"):
            MOD.verify_control_bounds(overflow, [("button", "立即使用")])

        with self.assertRaisesRegex(AssertionError, "Missing AX control"):
            MOD.verify_control_bounds(tree, [("link", "隐私政策")])

    def test_png_verify_and_luminance_distinguish_light_and_dark(self):
        with tempfile.TemporaryDirectory() as tmp:
            light = Path(tmp) / "light.png"
            dark = Path(tmp) / "dark.png"
            write_solid_png(light, 760, 500, (245, 248, 255))
            write_solid_png(dark, 760, 500, (38, 38, 40))

            w, h, h1 = MOD.verify_png(light)
            self.assertEqual((w, h), (760, 500))
            self.assertEqual(len(h1), 64)
            self.assertGreater(MOD.png_mean_luma(light), 230)
            self.assertLess(MOD.png_mean_luma(dark), 50)


if __name__ == "__main__":
    unittest.main()
