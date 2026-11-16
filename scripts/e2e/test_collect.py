#!/usr/bin/env python3
"""Keep native evidence bound to the process launched by the collector."""
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import collect


class CaptureWindowTests(unittest.TestCase):
    def test_selects_own_pid_even_when_the_test_bundle_has_a_different_name(self):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            (work / "current-pid").write_text("42\n")
            own = {"id": "own", "pid": 42, "app_name": "KStudioRunner",
                   "visible": True, "bounds": {"height": 880}}
            other = {**own, "id": "other", "pid": 99, "app_name": "KStudio"}
            with patch.object(collect, "AGENT_DESKTOP", True), patch.object(
                collect, "run", return_value=json.dumps({"data": [other, own]})
            ):
                self.assertEqual(collect.main_windows("winid", work), [own])
            with patch.object(collect, "AGENT_DESKTOP", False), patch.object(
                collect, "run", return_value="123"
            ) as run:
                self.assertEqual(collect.main_windows("winid", work)[0]["id"], 123)
                run.assert_called_once_with("winid", 42)
            (work / "current-pid").write_text("invalid")
            self.assertEqual(collect.main_windows("winid", work), [])


if __name__ == "__main__":
    unittest.main()
