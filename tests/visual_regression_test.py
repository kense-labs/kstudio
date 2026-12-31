"""Exact comparisons include alpha, tiny color changes and missing inputs."""
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
import visual_regression as visual
import check_rust_pixels as rust
from check_rust_pixels import DETAIL, RUST_SHA256, record_delta, regions, write_history


class ExactPixels(unittest.TestCase):
    def test_workbench_boundary_pixels_are_counted_once(self):
        with tempfile.TemporaryDirectory() as directory:
            a, b = Path(directory) / "ref.png", Path(directory) / "actual.png"
            image = Image.new("RGBA", (2048, 1536), (32, 32, 32, 255))
            image.save(a)
            for xy in [(0, 0), (2047, 69), (103, 70), (104, 70), (2047, 135),
                       (104, 136), (2047, 1479), (0, 1480), (2047, 1535)]:
                image.putpixel(xy, (32, 32, 32, 254))
            image.save(b)
            counts = regions(a, b)
            self.assertEqual(counts, dict(title_bar=2, rail=1, tabs=2, editor=2, status=2))
            result = visual.compare_image(a, b, 2.0)
            self.assertEqual(sum(counts.values()), result["pixel_mismatches"])
            with patch("check_rust_pixels.PROJECT", Path(directory)):
                details = record_delta(a, b, Path(directory), result)
            self.assertEqual(details["raw_rgba_mismatches"], 9)
            self.assertEqual(details["pixel_match_percent"], 100 * (1 - 9 / (2048 * 1536)))
            self.assertEqual(sum(details["mismatches_by_detail"].values()), 9)
            self.assertEqual(details["mismatches_by_detail"]["layout_controls"], 1)
            with Image.open(Path(directory) / details["difference"]) as diff:
                self.assertEqual(diff.size, (2048, 1536))
                self.assertEqual(diff.histogram()[1], 9)
                self.assertEqual(diff.histogram()[0], 2048 * 1536 - 9)

    def test_detail_partition_has_no_gaps_or_overlaps(self):
        area = 0
        for name, (x, y, right, bottom) in DETAIL.items():
            self.assertTrue(0 <= x < right <= 2048 and 0 <= y < bottom <= 1536)
            area += (right - x) * (bottom - y)
            for other, (x2, y2, right2, bottom2) in DETAIL.items():
                if name != other:
                    self.assertTrue(right <= x2 or right2 <= x or bottom <= y2 or bottom2 <= y)
        self.assertEqual(area, 2048 * 1536)

    def test_history_keeps_the_original_reference_separate(self):
        with tempfile.TemporaryDirectory() as directory, patch("check_rust_pixels.AUDIT", Path(directory)):
            runs = Path(directory) / "runs"
            for stamp, changed, reference in [("02", 1, RUST_SHA256), ("01", 3, RUST_SHA256),
                                              ("03", 0, "another reference")]:
                folder = runs / stamp
                folder.mkdir(parents=True)
                metrics = dict(geometry=True, pixel_mismatches=changed, pixels=4, alpha_mismatches=changed,
                               mean_deltae00=0, max_deltae00=0)
                report = dict(baseline_sha256=reference, captured_utc=stamp, source_sha256="source",
                              binary_sha256="binary", images={"reference.png": metrics}, ok=not changed,
                              mismatches_by_detail={"rail": changed}, raw_rgba_mismatches=changed,
                              pixel_match_percent=(4 - changed) * 25)
                (folder / "comparison.json").write_text(json.dumps(report))
            write_history(runs, rust.BASELINE, RUST_SHA256)
            text = (Path(directory) / "pixel-convergence.md").read_text(encoding="utf8")
            self.assertIn("|rail|3|1|", text)
            self.assertIn("75.00000000%", text)
            self.assertEqual(text.count("严格门禁未通过"), 2)
            self.assertNotIn("runs/03", text)

    def test_macos_titlebar_allowlist(self):
        # Keep tests runnable without the external Rust screenshot. Only the
        # baseline digest is substituted, the production manifest stays pinned.
        with tempfile.TemporaryDirectory() as directory, patch.object(rust.platform, "system", return_value="Darwin"):
            baseline = Path(directory) / "base.png"
            actual = Path(directory) / "actual.png"
            repeat = Path(directory) / "repeat.png"
            Image.new("RGBA", (2048, 1536), (1, 2, 3, 255)).save(baseline)
            digest = rust.digest
            with patch.object(rust, "digest", side_effect=lambda p: RUST_SHA256 if p == baseline else digest(p)):
                expected = rust.product_reference(baseline)
                expected.save(actual)
                expected.save(repeat)

                def gate(strict=False, stable=True):
                    return rust.evaluate_gate(baseline, actual, repeat, strict, False, stable)

                result = gate()
                self.assertTrue(result["ok"])
                self.assertEqual(result["approved_pixels"], 1735)
                self.assertEqual(result["candidate"]["unexpected_pixels"], 0)
                self.assertFalse(gate(strict=True)["ok"])
                self.assertFalse(gate(stable=False)["ok"])
                with patch.object(rust.platform, "system", return_value="Linux"):
                    self.assertFalse(gate()["ok"])
                with patch.object(rust, "ALLOWLIST_SHA256", "invalid"):
                    with self.assertRaises(ValueError):
                        gate()

                # Approved ink, untouched space in its box, and distant content.
                for point, channel in [((178, 23), 0), ((174, 23), 1), ((1000, 500), 3)]:
                    changed = expected.copy()
                    color = list(changed.getpixel(point))
                    color[channel] ^= 1
                    changed.putpixel(point, tuple(color))
                    changed.save(actual)
                    rejected = gate()
                    self.assertFalse(rejected["ok"])
                    self.assertEqual(rejected["candidate"]["unexpected_pixels"], 1)
                expected.save(actual)
                moved = expected.copy()
                moved.putpixel((174, 23), expected.getpixel((178, 23)))
                moved.putpixel((178, 23), (1, 2, 3, 255))
                moved.save(repeat)
                rejected = gate()
                self.assertFalse(rejected["ok"])
                self.assertEqual(rejected["repeat"]["unexpected_pixels"], 2)
                Image.new("RGBA", (1, 1)).save(repeat)
                self.assertFalse(gate()["ok"])
            self.assertEqual(gate()["policy"], "strict")

    def test_no_images_and_one_missing_image_fail(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            baseline, candidate = root / "baseline", root / "candidate"
            baseline.mkdir()
            candidate.mkdir()
            report = root / "report.json"
            argv = ["compare", "--baseline", str(baseline), "--candidate", str(candidate),
                    "--report", str(report), "--exact"]
            with patch.object(sys, "argv", argv):
                self.assertEqual(visual.main(), 2)
                image = Image.new("RGBA", (2, 1), (31, 31, 31, 255))
                image.save(baseline / "welcome.png")
                self.assertEqual(visual.main(), 2)
                image.save(candidate / "welcome.png")
                self.assertEqual(visual.main(), 0)
                image.putpixel((0, 0), (31, 31, 31, 254))
                image.putpixel((1, 0), (31, 31, 32, 255))
                image.save(candidate / "welcome.png")
                self.assertEqual(visual.main(), 2)
                comparison = json.loads(report.read_text())["images"]["welcome.png"]
                self.assertEqual(comparison["pixels"], 2)
                self.assertEqual(comparison["pixel_mismatches"], 2)
                self.assertEqual(comparison["alpha_mismatches"], 1)
                self.assertEqual(comparison["pixels_over_threshold"], 0)
                Image.new("RGBA", (1, 2)).save(candidate / "welcome.png")
                self.assertEqual(visual.main(), 2)
                self.assertFalse(json.loads(report.read_text())["images"]["welcome.png"]["geometry"])


if __name__ == "__main__":
    unittest.main()
