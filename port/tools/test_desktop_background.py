"""Exercise the desktop harness without launching applications or sending input."""
import json
import os
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path
import runpy
import unittest
from unittest.mock import Mock, patch

harness = runpy.run_path(str(Path(__file__).with_name("studio-desktop-check.py")))


def chinese_labels():
    pack = harness["ROOT"] / "port/extensions/vscode-language-pack-zh-hans/translations/main.i18n.json"
    return harness["workbench_labels"](json.loads(pack.read_text())["contents"])


class BackgroundChecks(unittest.TestCase):
    def test_center_dismiss_reopen_and_clear_do_not_repeat_the_action(self):
        press = Mock()
        capture = Mock(side_effect=[{}, {}, {}, {}, {"name": "center"}, {}])
        harness["check_alert_center"](press, capture, "sample", ["center"])
        self.assertEqual([c.args[0] for c in press.call_args_list], ["f12", "escape", "f12", "f10", "f12", "escape"])
        self.assertEqual([c.kwargs.get("mode") for c in capture.call_args_list],
                         ["compact-center", None, "compact-center", None, None, None])
        retained = {"name": "center", "children": [{"name": "sample"}]}
        with self.assertRaisesRegex(AssertionError, "returned on reopen"):
            harness["check_alert_center"](Mock(), Mock(side_effect=[{}, {}, {}, {}, retained]), "sample", ["center"])
        press.reset_mock()
        with self.assertRaisesRegex(AssertionError, "still visible"):
            harness["check_alert_center"](press, Mock(return_value={"name": "sample"}), "sample", ["center"])
        self.assertEqual([c.args[0] for c in press.call_args_list], ["f12", "escape"])

    def test_recommendation_center_needs_its_own_controls_and_message(self):
        check = harness["check"]
        locales = json.loads((harness["ROOT"] / "native/crates/app/src/nls/settings.json").read_text())
        for locale in locales:
            with tempfile.TemporaryDirectory() as directory:
                with patch.dict(check.__globals__, {"launch": Mock()}) as globals_:
                    check(locale, Path(directory), recommendations=True)
                    options = globals_["launch"].call_args.kwargs
                title, *actions = options["center"]
                self.assertEqual(len(set(actions)), 4)
                if locale == "zh-tw":
                    self.assertEqual(options["required"][-2:], ["此存放庫", "查看建議"])
                message = options["required"][-2]
                toast = {"name": message}
                center = {"name": title, "children": [{"role": "button", "name": name} for name in actions]}
                with self.assertRaises(harness["FramePending"]):
                    harness["verify_center"](toast, options["center"], True)
                with self.assertRaises(harness["FramePending"]):
                    harness["verify_center"](center, options["center"], False)
                read = harness["visible_message"]
                tree = {"children": [toast, center]}
                with patch.dict(read.__globals__, {"desktop": Mock(return_value={"tree": tree})}):
                    with self.assertRaises(harness["FramePending"]):
                        read([], message, options["center"], True)
                    center["children"].append(toast)
                    self.assertIs(read([], message, options["center"], True), tree)
                    center["children"].pop(0)
                    with self.assertRaises(harness["FramePending"]):
                        read([], message, options["center"], True)

    def test_terminal_picker_labels_and_cancel_in_all_languages(self):
        check = harness["check"]
        labels = json.loads((harness["ROOT"] / "native/crates/app/src/nls/settings.json").read_text())
        for locale in labels:
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                with patch.dict(check.__globals__, {"launch": Mock()}) as globals_:
                    check(locale, root, terminal=True)
                    args, kwargs = globals_["launch"].call_args
                self.assertTrue(kwargs["terminal"])
                keys = json.loads((root / "profile/User/keybindings.json").read_text())
                self.assertEqual([item["command"] for item in keys],
                                 ["workbench.action.terminal.selectDefaultShell", "workbench.action.terminal.newWithProfile"])
                default, create = args[4]
                self.assertTrue(default and create and default != create)
                bounds = {"x": 0, "y": 0, "width": 320, "height": 100}
                def picker(name):
                    return {"bounds": bounds, "children": [{"role": "group", "name": name, "bounds": bounds}]}
                press = Mock()
                capture = Mock(side_effect=[picker(default), {}, picker(create), {}])
                harness["check_terminal_pickers"](args[4], press, capture)
                self.assertEqual([c.args[0] for c in press.call_args_list], ["f2", "escape", "f3", "escape"])
                with self.assertRaises(AssertionError):
                    harness["check_terminal_pickers"](args[4], Mock(), Mock(return_value=picker("Select your default terminal profile")))
                with self.assertRaisesRegex(AssertionError, "stayed open"):
                    harness["check_terminal_pickers"](args[4], Mock(), Mock(return_value=picker(default)))


    def test_indent_launches_one_isolated_file_at_its_caret(self):
        check = harness["check"]
        for name in harness["INDENT_CASES"]:
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                with patch.dict(check.__globals__, {"launch": Mock()}) as globals_:
                    check("zh-cn", root, indent=name)
                    args, kwargs = globals_["launch"].call_args
                source = kwargs["indent"]
                self.assertEqual(source, root / "home" / name)
                self.assertEqual(args[2][-2], "--goto")
                self.assertEqual(args[2][-1].rsplit(":", 2)[0], str(source))
                self.assertEqual(args[3]["HOME"], str(root / "home"))
                settings = json.loads((root / "profile/User/settings.json").read_text())
                self.assertFalse(settings["editor.detectIndentation"])
                self.assertFalse(settings["files.trimTrailingWhitespace"])
                self.assertEqual(settings["editor.tabSize"], 4)

    def test_indent_fixtures_and_saved_versions(self):
        with tempfile.TemporaryDirectory() as directory:
            for name, (marked, expected) in harness["INDENT_CASES"].items():
                source = Path(directory) / name
                target = harness["indent_input"](source)
                path, row, column = target.rsplit(":", 2)
                self.assertEqual(path, str(source))
                original = source.read_text()
                lines = original.split("\n")
                offset = sum(len(line) + 1 for line in lines[:int(row) - 1]) + int(column) - 1
                self.assertEqual(original[:offset] + "|" + original[offset:], marked)
                events = []
                versions = iter([expected, original, expected])

                def press(key):
                    events.append(key)
                    if key == "cmd+s":
                        source.write_text(next(versions))

                def capture(page):
                    events.append(page)
                    value = original if page.endswith(("-original", "-undo")) else expected
                    return {"name": name, "children": [{"role": "textfield", "value": value}]}

                harness["check_indent"](source, press, capture)
                self.assertEqual(events, [f"indent-{name}-original",
                                          "return", f"indent-{name}-enter", "cmd+s",
                                          "cmd+z", f"indent-{name}-undo", "cmd+s",
                                          "cmd+shift+z", f"indent-{name}-redo", "cmd+s"])

    @patch("time.sleep")
    def test_indent_rejects_missing_whitespace_without_repeating_input(self, sleep):
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "body.cpp"
            harness["indent_input"](source)
            press = Mock()
            def tree(value):
                return {"name": source.name, "children": [{"role": "textfield", "value": value}]}

            original = tree(source.read_text())
            result = harness["INDENT_CASES"][source.name][1]
            missing = tree(result.replace("\n    \n", "\n\n"))
            with self.assertRaisesRegex(AssertionError, "in the editor"):
                harness["check_indent"](source, press, Mock(side_effect=[original, missing]))
            press.assert_called_once_with("return")
            press.reset_mock()
            with self.assertRaisesRegex(AssertionError, "body.cpp enter"):
                harness["check_indent"](source, press, Mock(side_effect=[original, tree(result)]))
            self.assertEqual(press.call_count, 2)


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
    def test_controls_require_current_private_snapshot(self, run):
        desktop = harness["desktop"]
        scope = ("--app", harness["APP_NAME"], "--window-id", "w-1")
        def snapshot(ref):
            tree = {"children": [{"ref_id": ref}]}
            run.return_value.stdout = json.dumps({"ok": True, "data": {"tree": tree}})
            desktop("snapshot", *scope)

        snapshot("@first:e1")
        desktop("set-value", "@first:e1", "copy")
        desktop("click", "@first:e1")
        snapshot("@second:e1")
        with self.assertRaises(ValueError):
            desktop("click", "@first:e1")
        with self.assertRaises(ValueError):
            desktop("set-value", "@foreign:e1", "copy")
        run.return_value.stdout = '{"ok":false,"error":{"code":"ACTION_NOT_SUPPORTED"}}'
        with self.assertRaises(RuntimeError):
            desktop("snapshot", *scope)
        with self.assertRaises(ValueError):
            desktop("click", "@second:e1")
        self.assertEqual(run.call_count, 5)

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

    def test_close_conflict_requires_the_external_bytes_despite_equal_metadata(self):
        for overwrite in (False, True):
            with self.subTest(overwrite=overwrite), tempfile.TemporaryDirectory() as directory:
                source = Path(directory) / "close-check.txt"
                source.write_text("first\nsecond")
                initial = source.stat()
                dialog = False

                def press(key):
                    nonlocal dialog
                    dialog = key == "f3"
                    if key == "return":
                        changed = source.stat()
                        self.assertEqual(changed.st_mtime_ns, initial.st_mtime_ns)
                        self.assertEqual(changed.st_size, initial.st_size)
                        self.assertEqual(source.read_text(), "other\nupdate")
                        if overwrite:
                            source.write_text("second")

                def capture(page):
                    value = source.read_text() if page == "close-original" else "second"
                    return {"name": source.name, "children": [{"role": "textfield", "value": value}]}

                args = (source, press, capture, lambda: dialog, lambda: True)
                if overwrite:
                    with self.assertRaisesRegex(AssertionError, "preserve both versions"):
                        harness["check_close_conflict"](*args)
                else:
                    harness["check_close_conflict"](*args)
                    self.assertEqual(source.read_text(), "other\nupdate")

    def test_search_suite_has_independent_localized_status_and_action_checks(self):
        check = harness["check"]
        locales = json.loads((harness["ROOT"] / "native/crates/app/src/nls/settings.json").read_text())
        for locale in locales:
            with self.subTest(locale=locale), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                with patch.dict(check.__globals__, {"launch": Mock()}) as globals_:
                    check(locale, root, search=True)
                    args, kwargs = globals_["launch"].call_args
                self.assertTrue(kwargs["search"])
                self.assertEqual(args[2][-1], root / "project")
                self.assertEqual((root / "project/notes.txt").read_text(), "😀 beta\n")
                found, empty, failure = args[4]
                self.assertIn("{0}", failure)
                self.assertNotIn("{1}", failure)
                target = root / "project/notes.txt"
                before = target.stat().st_mode

                def blocked(key):
                    self.assertEqual(key, "f4")
                    self.assertEqual(target.stat().st_mode & 0o222, 0)

                tree = {"children": [{"role": "statictext", "name": found[0]},
                                     {"role": "link", "name": found[1]},
                                     {"role": "statictext", "name": failure.replace("{0}", str(target))}]}
                capture = Mock(return_value=tree)
                harness["check_readonly_search"](target, blocked, capture, found, failure)
                self.assertEqual(target.stat().st_mode, before)
                tree["children"].pop()
                with self.assertRaisesRegex(AssertionError, "localized read-only"):
                    harness["check_readonly_search"](target, blocked, capture, found, failure)
                self.assertEqual(target.stat().st_mode, before)
                self.assertNotEqual(found, empty)
                for label, link in (found, empty):
                    tree = {"children": [{"role": "statictext", "value": label}, {"role": "link", "name": link}]}
                    harness["verify_search"](tree, label, link)
                    for wrong in (("?", link), (label, "?")):
                        with self.assertRaises(AssertionError):
                            harness["verify_search"](tree, *wrong)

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

    def test_shortcut_receipt_must_be_fresh_unique_and_match_the_command(self):
        with tempfile.TemporaryDirectory() as directory:
            profile = Path(directory)
            log = profile / "logs/run/window1/renderer.log"
            log.parent.mkdir(parents=True)
            prefix = "[info] [KeybindingService]: "
            command = "workbench.action.files.saveAll"
            invoked = f"{prefix}+ Invoking command {command}.\n"
            received = f"{prefix}/ Received  keydown event - modifiers: [meta]\n"
            for added, failure in [
                ("", "no key receipt"),
                (received, "key received but no command"),
                (invoked.replace("saveAll", "save"), "expected one"),
                (invoked * 2, "expected one"),
                (received + invoked, None),
            ]:
                with self.subTest(failure=failure):
                    log.write_text(invoked)
                    def deliver(key):
                        with log.open("a") as stream:
                            stream.write(added)
                    press = Mock(side_effect=deliver)
                    def check():
                        harness["confirmed_shortcut"](profile, press, "cmd+s", command, timeout=0)
                    if failure:
                        with self.assertRaisesRegex(AssertionError, failure):
                            check()
                    else:
                        check()
                    press.assert_called_once_with("cmd+s")

    def test_dispatch_receipt_uses_idea_and_normal_save_commands(self):
        for disabled in (False, True):
            with self.subTest(disabled=disabled), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                log = root / "profile/logs/run/window1/renderer.log"
                log.parent.mkdir(parents=True)
                expected = {
                    "f10": "workbench.action.closePanel",
                    "f5": "workbench.action.focusActiveEditorGroup",
                    "cmd+s": "workbench.action.files.save" if disabled else "workbench.action.files.saveAll",
                    "cmd+backspace": "deleteAllLeft" if disabled else "editor.action.deleteLines",
                }
                def deliver(key):
                    if key != "f9":
                        with log.open("a") as stream:
                            stream.write(f"[info] [KeybindingService]: + Invoking command {expected[key]}.\n")
                press = Mock(side_effect=deliver)
                checked = harness["editing_input"](root, press, disabled)
                checked("cmd+backspace")
                checked("cmd+s")
                self.assertEqual([call.args[0] for call in press.call_args_list],
                                 ["f9", "f10", "f5", "cmd+backspace", "cmd+s"])

    def test_navigation_requires_the_requested_accessible_surface(self):
        verify = harness["verify_page"]
        labels = {k: v for k, v in chinese_labels().items() if k in harness["PAGES"]}
        self.assertEqual(set(labels), set(harness["PAGES"]))
        window = {"x": -1150, "y": 100, "width": 1024, "height": 768}
        bounds = {"x": -1100, "y": 120, "width": 200, "height": 32}

        def snapshot(role, name, rect=bounds):
            return {"role": "window", "bounds": window,
                    "children": [{"role": role, "name": name, "bounds": rect}]}

        for page, label in labels.items():
            role = {"palette": "group", "shortcuts": "window", "settings": "dialog"}.get(page, "heading")
            verify(snapshot(role, label), page, label)
            other = labels["debug" if page == "search" else "search"]
            for bad in (snapshot("button", label), snapshot(role, "Welcome"), snapshot(role, other),
                        snapshot(role, label, {}), snapshot(role, label, dict(bounds, width=0)),
                        snapshot(role, label, dict(bounds, x=-126)), snapshot(role, label, dict(bounds, y=868))):
                with self.assertRaises(AssertionError):
                    verify(bad, page, label)
        verify(snapshot("heading", "扩展: 已安装"), "extensions", labels["extensions"])
        verify(snapshot("unknown", "扩展: 已安装"), "extensions", labels["extensions"])

    def test_zoom_requires_both_axes_to_change_after_save_and_restart(self):
        measure = harness["zoom_dimensions"]
        def button(w, h):
            return {"role": "button", "name": "管理", "bounds": {"width": w, "height": h}}
        baseline = measure(button(36, 36), "管理")
        self.assertEqual(measure(button(43, 44), "管理", baseline), (43, 44))
        for bad in ({}, button(0, 0), button(36, 36), button(36, 43), button(52, 52),
                    {"children": [button(43, 43), button(43, 43)]}):
            with self.assertRaises(AssertionError):
                measure(bad, "管理", baseline)

    def test_progress_rejects_mixed_or_missing_translations(self):
        verify = harness["verify_progress"]
        localized = {"role": "progressbar", "name": "已完成 1 个步骤，共 4 个步骤"}
        english = {"role": "progressbar", "name": "1 of 4 steps complete"}
        labels = chinese_labels()
        verify(localized, labels)
        verify({"role": "progressbar", "name": "所有 4 个步骤均已完成!"}, labels)
        for tree in ({}, english, {"children": [localized, english]}):
            with self.assertRaises(AssertionError):
                verify(tree, labels)

    def test_all_packs_check_settings_on_both_launches(self):
        check = harness["check"]
        languages = json.loads((harness["ROOT"] / "native/crates/app/src/nls/settings.json").read_text())
        self.assertGreaterEqual(len(languages), 13)
        for locale in languages:
            launch = Mock(return_value=(36, 36))
            with self.subTest(locale=locale), tempfile.TemporaryDirectory() as folder, patch.dict(check.__globals__, {"launch": launch}):
                check(locale, Path(folder))
                first, second = launch.call_args_list
                self.assertFalse(first.kwargs["reopen"])
                self.assertEqual(second.kwargs, {"reopen": True, "baseline": (36, 36)})
                self.assertEqual(first.args, second.args)
                labels = first.args[4]
                for key in harness["PAGES"]:
                    self.assertTrue(labels[key].strip())
                for template, values in [("some", (1, 4)), ("all", (4,))]:
                    harness["verify_progress"]({"role": "progressbar", "name": labels[template].format(*values)}, labels)
                with self.assertRaises(AssertionError):
                    harness["verify_progress"]({"role": "progressbar", "name": labels["some"].format(5, 4)}, labels)
                rect = {"x": 10, "y": 10, "width": 400, "height": 300}
                button = {"role": "button", "name": labels["manage"], "bounds": {"width": 36, "height": 36}}
                dialog = {"role": "dialog", "name": labels["settings"], "bounds": rect, "value": labels["zoom"]}
                tree = {"bounds": rect, "children": [button, dialog]}
                settings = Path(folder) / "profile/User/settings.json"
                baseline = harness["verify_zoom"](tree, labels, settings)
                saved = {**json.loads(settings.read_text()), "window.zoomLevel": 1}
                settings.write_text(json.dumps(saved))
                with self.assertRaises(AssertionError):
                    harness["verify_zoom"](tree, labels, settings, baseline)
                button["bounds"] = {"width": 43, "height": 43}
                harness["verify_zoom"](tree, labels, settings, baseline)
                for change in [{"window.zoomLevel": True}, {"window.zoomLevel": 0}, {"update.mode": "default"}]:
                    settings.write_text(json.dumps({**saved, **change}))
                    with self.assertRaises(AssertionError):
                        harness["verify_zoom"](tree, labels, settings, baseline)

    @unittest.skipUnless(sys.platform == "darwin", "ImageIO checks run on macOS")
    def test_decoded_frame_and_notification_must_match_both_snapshots(self):
        # Synthetic PNG fixtures have the same header and trailer. Only one
        # has visible strokes in the toast body above the status bar.
        def chunk(name, data):
            return struct.pack(">I", len(data)) + name + data + struct.pack(">I", zlib.crc32(name + data))

        def fixture(position, toolbar=None):
            width, height = 1024, 768
            header = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
            row = bytearray(b"\0" + bytes((20, 20, 20, 255)) * width)
            pixels = row * height
            if position:
                for y in range(position, position + 10):
                    for x in range(630, 730, 4):
                        i = y * len(row) + 1 + x * 4
                        pixels[i:i+3] = b"\xee" * 3
            if toolbar:
                for y in range(toolbar, toolbar + 10):
                    for x in range(590, 1012, 4):
                        i = y * len(row) + 1 + x * 4
                        pixels[i:i+3] = b"\xee" * 3
            return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
                    + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))

        with tempfile.TemporaryDirectory() as directory:
            checker = Path(directory) / "frame"
            subprocess.run(["swiftc", Path(__file__).with_name("studio-frame.swift"), "-o", checker], check=True)
            target = Path(directory) / "toast.png"
            message = "没有可显示的任务结果"
            visible = {"tree": {"name": message, "bounds": {"width": 1024, "height": 768}}}
            absent = {"tree": {"name": "other"}}
            capture = harness["capture_window"]
            good = fixture(708)
            for mode, header in (("compact-center", 674), ("center", 640)):
                sample = Path(directory) / "sample.png"
                for frame, expected in [(good, 1), (fixture(708, header), 0)]:
                    sample.write_bytes(frame)
                    actual = subprocess.run([checker, mode, "1024", sample], capture_output=True)
                    self.assertEqual(actual.returncode, expected, actual.stdout)

            seen = {}
            def observe(data, before=visible, after=visible, toast=True, label=message):
                snapshots = iter((before, after))
                def desktop(action, *args):
                    if action == "snapshot":
                        return next(snapshots)
                    self.assertEqual(action, "screenshot")
                    Path(args[-1]).write_bytes(data)
                with patch.dict(capture.__globals__, {"desktop": desktop, "FRAME_CHECK": checker}):
                    return capture([], target, label if toast else None, seen)

            self.assertEqual(observe(good), visible["tree"])
            other = {"tree": {"name": "different message", "bounds": visible["tree"]["bounds"]}}
            with self.assertRaisesRegex(harness["FramePending"], "repeats"):
                observe(good, before=other, after=other, label="different message")
            for invalid in (lambda: observe(fixture(None), toast=False),
                            lambda: observe(fixture(748)), lambda: observe(good, before=absent),
                            lambda: observe(good, after=absent),
                            lambda: observe(good[:33] + good[-12:])):
                with self.assertRaises(harness["FramePending"]):
                    invalid()
                self.assertEqual(target.read_bytes(), good)

    def test_screenshot_cannot_reuse_an_old_frame_or_promote_a_partial_capture(self):
        capture = harness["capture_window"]
        with tempfile.TemporaryDirectory() as directory:
            target = Path(directory) / "page.png"
            target.write_bytes(b"previous capture")
            for data in (None, b"partial", bytes(80)):
                def incomplete(*args):
                    if data is not None:
                        Path(args[-1]).write_bytes(data)
                with patch.dict(capture.__globals__, {"desktop": incomplete}):
                    with self.assertRaises(AssertionError):
                        capture([], target)
                self.assertEqual(target.read_bytes(), b"previous capture")
                self.assertEqual(list(Path(directory).iterdir()), [target])

    @patch("time.sleep")
    def test_save_as_retries_retryable_sheet_snapshot_errors_only(self, sleep):
        check_save_as = harness["check_save_as"]
        pack = harness["ROOT"] / "port/extensions/vscode-language-pack-zh-hans/translations/main.i18n.json"
        messages = json.loads(pack.read_text())["contents"]
        retryable = RuntimeError({
            "code": "APP_UNRESPONSIVE",
            "recovery": {"retryable": True},
            "disposition": {"delivery": "not_delivered", "retry": "safe"},
        })
        fatal = RuntimeError({"code": "ACTION_NOT_SUPPORTED", "recovery": {"retryable": False}})
        with tempfile.TemporaryDirectory() as directory:
            source = Path(directory) / "probe"
            source.write_text("hello")
            calls = 0

            def flaky_desktop(*args):
                nonlocal calls
                calls += 1
                if calls == 1:
                    raise retryable
                raise fatal

            with patch.dict(check_save_as.__globals__, {"desktop": flaky_desktop}):
                with self.assertRaises(RuntimeError) as ctx:
                    check_save_as("zh-cn", source, messages, Mock(), Mock(), ("--app", harness["APP_NAME"], "--window-id", "w-1"))
            self.assertIs(ctx.exception, fatal)
            self.assertEqual(calls, 2)

    @patch("time.sleep")
    def test_save_as_handles_offscreen_unknown_popup_only_when_visible_and_actionable(self, sleep):
        check_save_as = harness["check_save_as"]
        pack = harness["ROOT"] / "port/extensions/vscode-language-pack-zh-hans/translations/main.i18n.json"
        messages = json.loads(pack.read_text())["contents"]
        offscreen_err = RuntimeError({
            "code": "TIMEOUT",
            "details": {
                "kind": "actionability_timeout",
                "last_report": {"report": {"checks": [
                    {"check": "visible", "status": "unknown", "reason": "live offscreen state unavailable"},
                    {"check": "enabled", "status": "pass"},
                    {"check": "supported_action", "status": "pass"},
                    {"check": "policy", "status": "pass"},
                ]}},
            },
        })
        other_err = RuntimeError({
            "code": "TIMEOUT",
            "details": {
                "kind": "actionability_timeout",
                "last_report": {"report": {"checks": [
                    {"check": "visible", "status": "fail", "reason": "offscreen"},
                ]}},
            },
        })
        with tempfile.TemporaryDirectory() as directory:
            sub = Path(directory) / "sub"
            sub.mkdir()
            source = sub / "probe"
            source.write_text("hello")
            field_val = ["probe"]

            def sheet_tree():
                return {"tree": {"role": "window", "children": [{"role": "sheet", "children": [
                    {"role": "statictext", "value": "格式：", "bounds": {"x": 100, "width": 35}},
                    {"role": "combobox", "name": "格式：", "value": "所有文件", "ref_id": "@s:popup",
                     "bounds": {"x": 143, "width": 180}, "available_actions": ["Click", "Expand"]},
                    {"role": "textfield", "native_id": {"value": "saveAsNameTextField"}, "value": field_val[0], "ref_id": "@s:field"},
                    {"role": "combobox", "native_id": {"value": "where popup"}, "value": "sub", "ref_id": "@s:where"},
                    {"role": "button", "native_id": {"value": "OKButton"}, "ref_id": "@s:ok"},
                ]}]}}

            def fake_desktop(*args):
                if args[0] == "snapshot":
                    return sheet_tree()
                if args[0] == "set-value":
                    field_val[0] = args[2]
                    return {}
                if args[0] == "click" and args[1] == "@s:popup":
                    raise offscreen_err
                if args[0] == "is" and args[1] == "@s:popup":
                    return {"result": True}
                if args[0] == "click" and args[1] == "@s:ok":
                    (sub / field_val[0]).write_bytes(source.read_bytes())
                    return {}
                raise AssertionError(f"unexpected desktop call {args}")

            with patch.dict(check_save_as.__globals__, {"desktop": fake_desktop}):
                check_save_as("zh-cn", source, messages, Mock(), Mock(), ("--app", harness["APP_NAME"], "--window-id", "w-1"))
            self.assertEqual((sub / "copy").read_text(), "hello")

            # Any non-offscreen-unknown click error must still propagate.
            field_val[0] = "probe"
            (sub / "copy").unlink()
            def failing_desktop(*args):
                if args[0] == "click" and args[1] == "@s:popup":
                    raise other_err
                return fake_desktop(*args)
            with patch.dict(check_save_as.__globals__, {"desktop": failing_desktop}):
                with self.assertRaises(RuntimeError) as ctx:
                    check_save_as("zh-cn", source, messages, Mock(), Mock(), ("--app", harness["APP_NAME"], "--window-id", "w-1"))
            self.assertIs(ctx.exception, other_err)

    def test_verify_find_klang_and_scm_helpers(self):
        verify_find = harness["verify_find_dialog"]
        find_tree = {
            "role": "window",
            "children": [{
                "role": "dialog",
                "name": "查找/替换",
                "children": [
                    {"role": "statictext", "name": "第 1 项，共 2 项"},
                    {"role": "button", "name": "全部替换"},
                ],
            }],
        }
        verify_find(find_tree, "查找/替换", "第 1 项，共 2 项", "全部替换")
        with self.assertRaises(AssertionError):
            verify_find(find_tree, "查找/替换", "无结果")
        with self.assertRaises(AssertionError):
            verify_find({"role": "window", "children": [{"role": "dialog", "name": "查找/替换", "children": [{"role": "statictext", "name": "No results"}]}]}, "查找/替换", "无结果")
        verify_find({"role": "window", "children": []}, "查找/替换", "无结果", open_expected=False)

        verify_klang = harness["verify_klang_status"]
        verify_klang({"role": "window", "children": [{"role": "button", "name": "K"}]})
        with self.assertRaises(AssertionError):
            verify_klang({"role": "window", "children": [{"role": "button", "name": "Plain Text"}]})

        verify_scm = harness["verify_scm_changes"]
        window = {"x": 0, "y": 0, "width": 1024, "height": 768}
        scm_tree = {
            "role": "window",
            "bounds": window,
            "children": [
                {"role": "unknown", "name": "源代码管理", "bounds": {"x": 10, "y": 10, "width": 120, "height": 24}},
                {"role": "outline", "name": "源代码管理", "children": [
                    {"role": "treeitem", "name": "app.txt, Modified"},
                ]},
            ],
        }
        verify_scm(scm_tree, "源代码管理", "源代码管理", "app.txt")
        with self.assertRaises(AssertionError):
            verify_scm(scm_tree, "源代码管理", "源代码管理", "other.txt")

        verify_term = harness["verify_terminal_output"]
        verify_term({"role": "window", "children": [{"role": "textfield", "value": "out KSTUDIO_TERM_OK_42"}]}, "KSTUDIO_TERM_OK_42")
        with self.assertRaises(AssertionError):
            verify_term({"role": "window", "children": [{"role": "textfield", "value": "empty"}]}, "KSTUDIO_TERM_OK_42")

        verify_diff = harness["verify_diff_sides"]
        sbs_tree = {"role": "window", "children": [{"role": "textfield", "value": "orig"}, {"role": "textfield", "value": "mod"}]}
        inline_tree = {"role": "window", "children": [{"role": "textfield", "value": "mod"}]}
        verify_diff(sbs_tree, "orig", "mod", side_by_side=True)
        verify_diff(inline_tree, "orig", "mod", side_by_side=False)
        with self.assertRaises(AssertionError):
            verify_diff(inline_tree, "orig", "mod", side_by_side=True)
        with self.assertRaises(AssertionError):
            verify_diff(sbs_tree, "orig", "mod", side_by_side=False)

        verify_dbg = harness["verify_debug_breakpoints"]
        dbg_tree = {
            "role": "window",
            "bounds": window,
            "children": [
                {"role": "unknown", "name": "运行和调试", "bounds": {"x": 10, "y": 10, "width": 120, "height": 24}},
                {"role": "outline", "name": "断点", "children": [{"role": "treeitem", "name": "app.k:2"}]},
            ],
        }
        verify_dbg(dbg_tree, "运行和调试", "断点", "app.k:2", present=True)
        with self.assertRaises(AssertionError):
            verify_dbg(dbg_tree, "运行和调试", "断点", "app.k:2", present=False)
        empty_dbg_tree = {
            "role": "window",
            "bounds": window,
            "children": [
                {"role": "unknown", "name": "运行和调试", "bounds": {"x": 10, "y": 10, "width": 120, "height": 24}},
                {"role": "outline", "name": "断点", "children": []},
            ],
        }
        verify_dbg(empty_dbg_tree, "运行和调试", "断点", "app.k:2", present=False)
        simple_dbg_tree = {
            "role": "window",
            "bounds": window,
            "children": [
                {"role": "unknown", "name": "运行和调试", "bounds": {"x": 10, "y": 10, "width": 120, "height": 24}},
            ],
        }
        verify_dbg(simple_dbg_tree, "运行和调试", "断点", "app.k:2", present=False)
        with self.assertRaises(AssertionError):
            verify_dbg(simple_dbg_tree, "运行和调试", "断点", "app.k:2", present=True)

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
