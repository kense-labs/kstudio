"""Exercise the desktop harness without launching applications or sending input."""
import os
from pathlib import Path
import runpy
import unittest
from unittest.mock import Mock, patch

harness = runpy.run_path(str(Path(__file__).with_name("studio-desktop-check.py")))


class BackgroundChecks(unittest.TestCase):
    @patch("subprocess.run")
    def test_no_physical_or_unscoped_input(self, run):
        for args in [("press", "return"), ("press", "--app", "KStudio", "return"), ("focus-window", "--window-id", "w-1"),
                     ("press", "--window-id", "w-1", "--headed", "return"),
                     ("mouse-click", "1", "2"), ("focus", "ref"),
                     ("screenshot", "--window-id", "w-1", "out.png"),
                     ("snapshot", "--app", "KStudio", "--window-id", "w-1")]:
            with self.assertRaises(ValueError):
                harness["desktop"](*args)
        run.assert_not_called()

    @patch("subprocess.run")
    def test_failure_never_falls_back_to_foreground(self, run):
        run.return_value.stdout = '{"ok":false,"error":{"code":"ACTION_FAILED"}}'
        with self.assertRaises(RuntimeError):
            harness["desktop"]("press", "--app", harness["APP_NAME"], "return")
        run.assert_called_once()
        self.assertEqual(run.call_args.args[0], [
            "agent-desktop", "--session", f"kstudio-{os.getpid()}", "press",
            "--app", harness["APP_NAME"], "return",
        ])

    @patch("subprocess.run")
    def test_shared_name_or_missing_window_stops_before_input(self, run):
        app = Mock(pid=123)
        app.poll.return_value = None
        for windows in ['[]', '[{"pid":123,"id":"other"}]',
                        '[{"pid":123,"id":"w-2"},{"pid":456,"id":"w-3"}]']:
            run.reset_mock()
            run.return_value.stdout = '{"ok":true,"data":' + windows + '}'
            with self.assertRaises(RuntimeError):
                harness["press_in_process"](app, "w-2", "return")
            run.assert_called_once()
            self.assertIn("list-windows", run.call_args.args[0])

    def test_editor_check_rejects_stale_text_or_wrong_tab(self):
        tree = {"name": "notes.txt — project", "role": "window", "children": [
            {"role": "textfield", "value": "123\n456"},
            {"role": "statictext", "value": "456"},
        ]}
        check = harness["verify_editor"]
        check(tree, "notes.txt", "123\n456")
        with self.assertRaises(AssertionError):
            check(tree, "notes.txt", "456")
        with self.assertRaises(AssertionError):
            check(tree, "other.txt", "123\n456")

    @patch.dict(os.environ)
    @patch("subprocess.run")
    def test_old_build_is_rejected_before_launch(self, run):
        run.return_value.stdout = "1.0.0"
        with self.assertRaises(RuntimeError):
            harness["require_background_support"]()
        run.assert_called_once()
        self.assertEqual(run.call_args.args[0], [harness["APP"], "--version"])
        self.assertEqual(os.environ["KSTUDIO_BACKGROUND_DESKTOP_CHECK"], "1")


if __name__ == "__main__":
    unittest.main()
