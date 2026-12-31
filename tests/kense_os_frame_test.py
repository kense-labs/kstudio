"""Protocol and admission checks for the native compositor capture."""
from pathlib import Path
import json
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import check_kense_os_native_graphics as audit
from kense_os_frame import digest, primary_epoch, read_frame, workbench_features


class WindowEvidence(unittest.TestCase):
    def test_graphics_needs_both_signed_install_and_sidecar_window(self):
        for bits in range(64):
            conditions = [bool(bits & (1 << index)) for index in range(6)]
            self.assertEqual(audit.graphics_ready(*conditions), bits == 63, conditions)

    def test_package_receipt_rejects_stale_or_missing_archive(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(audit, "SIGNED_FRAME", Path(tmp) / "frame"):
            packages = Path(tmp) / "signed-kap"
            packages.mkdir()
            source = packages / "example"
            source.write_bytes(b"archive bytes for digest test")
            sha = digest(source)
            receipt = dict(package_sha256=sha, audit_package=f"build/audit/signed-kap/{sha}.kapp")
            self.assertFalse(audit.signed_package(receipt))
            staged = source.rename(packages / f"{sha}.kapp")
            self.assertTrue(audit.signed_package(receipt))
            self.assertFalse(audit.signed_package(dict(receipt, audit_package="elsewhere")))
            self.assertFalse(audit.signed_package(dict(receipt, package_sha256="../example")))
            staged.write_bytes(b"changed")
            self.assertFalse(audit.signed_package(receipt))

    def test_snapshot_tracks_reused_primary(self):
        self.assertEqual(primary_epoch(b"-3 0 0 0 0\n"), 3)
        self.assertEqual(primary_epoch(b"0 4 0 0 0\n"), 0)
        self.assertEqual(primary_epoch(b"1 0 0\n"), 0)

    def test_damage_updates_only_described_region(self):
        first = read_frame(b"2 2\n" + bytes([24, 18, 14, 255]) * 4)
        changed = read_frame(b"2 2 1 0 1 1\n" + bytes([90, 20, 10, 255]), first)
        self.assertEqual(first.getpixel((1, 0)), (14, 18, 24, 255))
        self.assertEqual(changed.getpixel((1, 0)), (10, 20, 90, 255))
        self.assertEqual(changed.getpixel((0, 1)), first.getpixel((0, 1)))

    def test_reject_invalid_surfaces(self):
        for data in (b"", b"2 2\nshort", b"1 1 0 0 2 1\n" + bytes(8),
                     b"1 1 0 0 1 1\n" + bytes(4), b"2 2 2\n", b"0 0\n", b"4097 10\n"):
            with self.subTest(data=data), self.assertRaises(ValueError):
                read_frame(data)

    def test_flat_startup_and_center_only_are_insufficient(self):
        clear = read_frame(b"960 640\n" + bytes([24, 18, 14, 255]) * (960 * 640))
        self.assertFalse(workbench_features(clear)["drawn"])
        center = read_frame(b"960 640 400 200 120 100\n" + b"\xff" * 48000, clear)
        self.assertFalse(workbench_features(center)["drawn"])

    def test_signed_install_requires_real_drawn_content(self):
        with tempfile.TemporaryDirectory() as tmp, patch.object(audit, "SIGNED_FRAME", Path(tmp) / "frame"):
            frame = audit.SIGNED_FRAME
            frame.write_bytes(b"960 640\n" + bytes([24, 18, 14, 255]) * (960 * 640))
            self.assertFalse(audit.signed_workbench(dict(frame_sha256=digest(frame), entry_kind="kstudio")))
            frame.write_bytes(b"960 640\n" + (bytes([24, 18, 14, 255]) + bytes([255]*4)) * (960*640//2))
            receipt = dict(frame_sha256=digest(frame), entry_kind="kstudio")
            self.assertTrue(audit.signed_workbench(receipt))
            self.assertFalse(audit.signed_workbench(dict(receipt, entry_kind="fixture")))
            self.assertFalse(audit.signed_workbench(dict(receipt, frame_sha256="stale")))

    def test_gate_revalidates_content_and_receipts(self):
        with tempfile.TemporaryDirectory() as tmp:
            names = {n: Path(tmp) / n for n in ("BINARY", "BUILD", "MANIFEST", "FRAME", "RESIZED", "RUN")}
            with patch.multiple(audit, **names), patch.object(audit, "source_digest", return_value="current"):
                audit.BINARY.write_bytes(b"elf")
                audit.MANIFEST.write_bytes(b"manifest")
                pixels = (b"\0\0\0\xff" + b"\xff" * 4) * (960 * 640 // 2)
                audit.FRAME.write_bytes(b"960 640\n" + pixels)
                audit.RESIZED.write_bytes(b"1024 768\n" + pixels + pixels[:(1024*768-960*640)*4])
                build = dict(source_sha256="current", binary_sha256=digest(audit.BINARY))
                audit.BUILD.write_text(json.dumps(build))
                report = dict(**build, status="pass", frames=2, epoch=1, windows="1 0 0 0 0", title="KStudio",
                              initial_size=[960, 640], size=[1024, 768], resized_sha256=digest(audit.RESIZED),
                              guest_exit=0, manifest_sha256=digest(audit.MANIFEST),
                              frame_sha256=digest(audit.FRAME))
                audit.RUN.write_text(json.dumps(report))
                self.assertTrue(audit.window_evidence()[-1])
                for key, invalid in (("title", ""), ("frames", 1), ("epoch", 2), ("source_sha256", "old"),
                                     ("manifest_sha256", "old"), ("binary_sha256", "old"),
                                     ("guest_exit", 1), ("frame_sha256", "other"), ("resized_sha256", "other")):
                    audit.RUN.write_text(json.dumps({**report, key: invalid}))
                    self.assertFalse(audit.window_evidence()[-1], key)
                audit.FRAME.write_bytes(b"960 640\n" + bytes(len(pixels)))
                audit.RUN.write_text(json.dumps({**report, "frame_sha256": digest(audit.FRAME)}))
                self.assertFalse(audit.window_evidence()[-1])


if __name__ == "__main__":
    unittest.main()
