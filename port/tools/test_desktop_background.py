"""Exercise the desktop harness without launching applications or sending input."""
import json
import os
import tempfile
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

    def test_close_conflict_setup_scopes_edits_to_temporary_profile(self):
        check = harness["check"]
        locales = json.loads((harness["ROOT"] / "native/crates/app/src/nls/settings.json").read_text())
        for locale in locales:
            with self.subTest(locale=locale), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                with patch.dict(check.__globals__, {"launch": Mock()}) as globals_:
                    check(locale, root, closing=True)
                    args, kwargs = globals_["launch"].call_args
                source = kwargs["close_case"]
                self.assertEqual(source.parent, root / "home")
                self.assertEqual(source.read_text(), "first\nsecond")
                self.assertEqual(len(args[4]), 2)
                for message in args[4]:
                    self.assertIn(source.name, message)
                self.assertEqual(args[2][-1], source)
                user = root / "profile/User"
                settings = json.loads((user / "settings.json").read_text())
                self.assertEqual(settings["window.dialogStyle"], "custom")
                self.assertEqual(settings["files.autoSave"], "off")
                bindings = json.loads((user / "keybindings.json").read_text())
                self.assertEqual([b["key"] for b in bindings], ["f2", "f3"])

    def test_close_conflict_wont_confirm_an_unrecognized_dialog(self):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "close-check.txt"
            source.write_text("first\nsecond")
            keys = []

            def capture(page):
                value = source.read_text() if page == "close-original" else "second"
                return {"name": source.name, "children": [{"role": "textfield", "value": value}]}

            with self.assertRaisesRegex(AssertionError, "Missing localized"):
                harness["check_close_conflict"](source, keys.append, capture, lambda: False, lambda: False)
            self.assertEqual(keys, ["f2", "f3"])

    def test_walkthroughs_use_localized_steps_in_a_disposable_profile(self):
        check = harness["check"]
        locales = json.loads((harness["ROOT"] / "native/crates/app/src/nls/settings.json").read_text())
        for locale in locales:
            with self.subTest(locale=locale), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                with patch.dict(check.__globals__, {"launch": Mock()}) as globals_:
                    check(locale, root, walkthroughs=True)
                    args, kwargs = globals_["launch"].call_args
                self.assertTrue(kwargs["walkthroughs"])
                bindings = json.loads((root / "profile/User/keybindings.json").read_text())
                self.assertEqual([b["key"] for b in bindings], ["f2", "f3", "f4"])
                video, theme, back = args[4]
                self.assertEqual(video[2:], back[2:])
                self.assertNotEqual(video[2], theme[2])
                for _, _, button, status in args[4]:
                    self.assertNotIn("{0}", status)
                    tree = {"children": [{"name": button}, {"name": status}]}
                    harness["verify_walkthrough"](tree, button, status)
                    with self.assertRaises(AssertionError):
                        harness["verify_walkthrough"](tree, "wrong button", status)
                    with self.assertRaises(AssertionError):
                        harness["verify_walkthrough"](tree, button, "wrong status")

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
