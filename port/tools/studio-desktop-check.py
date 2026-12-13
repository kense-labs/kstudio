"""Run with strict headless input on macOS after just dev --version. Requires agent-desktop."""
import hashlib
import json
import plistlib
import shutil
import uuid
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
APP = Path(os.environ.get("APP", ROOT / "native/target/release/KStudio.app/Contents/MacOS/KStudio"))
APP_NAME = "KStudioCheck" + uuid.uuid4().hex[:16]
OUT = ROOT / "native/target/studio-evidence/desktop" / APP_NAME
FRAME_CHECK = None
PAGES = {
    "settings": "workbench.action.openSettings2",
    "shortcuts": "workbench.action.openGlobalKeybindings",
    "search": "workbench.view.search",
    "extensions": "workbench.view.extensions",
    "debug": "workbench.view.debug",
    "scm": "workbench.view.scm",
    "palette": "workbench.action.showCommands",
}
KEYS = {page: "f" + str(i) for i, page in enumerate(PAGES, 2)}


# Only the most recent scoped accessibility tree may supply action targets.
_snapshot_refs = set()


def desktop(*args):
    if args[0] not in {"list-windows", "snapshot", "screenshot", "set-value", "click", "press", "is"} or "--headed" in args:
        raise ValueError("Only background desktop actions are permitted")
    if args[0] == "press" and (len(args) != 4 or args[1:3] != ("--app", APP_NAME)):
        raise ValueError("Keys require the private test process")
    if args[0] in {"snapshot", "screenshot"} and (
            args[1:4] != ("--app", APP_NAME, "--window-id") or len(args) < 5 or not args[4]):
        raise ValueError("Desktop action needs the private app and an isolated window")
    if args[0] in {"snapshot", "press"}:
        _snapshot_refs.clear()
    if args[0] in {"click", "set-value", "is"}:
        expected = 2 if args[0] == "click" else 3 if args[0] == "set-value" else 4
        if len(args) != expected or args[1] not in _snapshot_refs or (args[0] == "is" and args[2] != "--property"):
            raise ValueError("Action requires a control from the latest private window snapshot")
    # Inventory and tree reads can take longer on a busy desktop. Never
    # extend a key sequence by repeating an input after an unknown outcome.
    if args[0] in {"list-windows", "snapshot"}:
        args = (*args, "--timeout-ms", "10000")
    result = subprocess.run(["agent-desktop", "--session", f"kstudio-{os.getpid()}", *args], stdout=subprocess.PIPE, timeout=15)
    reply = json.loads(result.stdout)
    if not reply["ok"]:
        raise RuntimeError(reply["error"])
    if args[0] == "snapshot":
        _snapshot_refs.update({n["ref_id"] for n in nodes(reply["data"]["tree"]) if n.get("ref_id")})
    return reply["data"]


class FramePending(AssertionError):
    """Retry the observation without sending the command again."""


def center_labels(messages):
    prefix = "vs/workbench/browser/parts/notifications/"
    actions = messages[prefix + "notificationsActions"]
    return (messages[prefix + "notificationsCenter"]["notificationsCenterWidgetAriaLabel"],
            *(actions[key] for key in ("clearNotifications", "configureDoNotDisturbMode",
                                       "configureNotificationsPosition", "hideNotificationsCenter")))


def verify_center(tree, labels, opened):
    centers = [node for node in nodes(tree) if node.get("name") == labels[0]]
    if len(centers) != int(opened):
        raise FramePending(f"Expected {int(opened)} notification centers, found {len(centers)}")
    if opened:
        buttons = {n.get("name") for n in nodes(centers[0]) if n.get("role") == "button"}
        missing = set(labels[1:]) - buttons
        if missing:
            raise FramePending(f"Notification center missing controls {sorted(missing)}")
        return centers[0]
    return tree


def check_alert_center(press, capture, message, labels):
    for stage in ("open", "reopen"):
        press("f12")
        capture("alert-center-" + stage, message=message, mode="compact-center")
        # Dismissing retains the item. Clearing removes it.
        press("escape" if stage == "open" else "f10")
        tree = capture("alert-center-" + ("hidden" if stage == "open" else "cleared"), bounds=True)
        verify_center(tree, labels, False)
        if any(" ".join(message.split()) in line for line in accessible_text(tree)):
            raise AssertionError("A dismissed notification is still visible")
    # Clearing and hiding both close the panel. Reopen to distinguish them.
    press("f12")
    empty = verify_center(capture("alert-center-empty", bounds=True), labels, True)
    if any(" ".join(message.split()) in line for line in accessible_text(empty)):
        raise AssertionError("Cleared notification returned on reopen")
    press("escape")
    verify_center(capture("alert-center-closed", bounds=True), labels, False)


def visible_message(scope, message, center=None, opened=False):
    tree = desktop("snapshot", *scope, "--include-bounds", "--max-depth", "48")["tree"]
    contents = verify_center(tree, center, opened) if center else tree
    expected = " ".join(message.split())
    if not any(expected in " ".join(value.split()) for node in nodes(contents)
               for field in ("name", "value", "description", "help")
               if isinstance(value := node.get(field), str)):
        raise FramePending(f"Waiting for {message!r}")
    return tree


def capture_window(scope, target, message=None, seen=None, center=None, mode="toast"):
    opened = mode in ("center", "compact-center")
    if message:
        before = visible_message(scope, message, center, opened)

    # A timed-out capture may leave a partial file. Only promote a new PNG
    # after the capture returns successfully and the complete frame exists.
    with tempfile.TemporaryDirectory(dir=target.parent, prefix=".frame-") as directory:
        frame = Path(directory) / "frame.png"
        desktop("screenshot", *scope, str(frame))
        if not frame.is_file() or frame.stat().st_size < 45:
            raise AssertionError(f"Missing screenshot for {target.name}")
        with frame.open("rb") as stream:
            header = stream.read(24)
            stream.seek(-12, os.SEEK_END)
            end = stream.read()
        if (header[:16] != bytes.fromhex("89504e470d0a1a0a0000000d49484452")
                or end != bytes.fromhex("0000000049454e44ae426082")
                or not int.from_bytes(header[16:20], "big")
                or not int.from_bytes(header[20:24], "big")):
            raise AssertionError(f"Incomplete PNG for {target.name}")
        if FRAME_CHECK is None:
            raise RuntimeError("Missing frame decoder")
        after = visible_message(scope, message, center, opened) if message else None
        if message and before.get("bounds") != after.get("bounds"):
            raise FramePending("Window moved between snapshots")
        width = after["bounds"]["width"] if message else 1024
        result = subprocess.run([FRAME_CHECK, mode if message else "window", str(width), frame],
                                capture_output=True, text=True, timeout=10)
        if result.returncode:
            raise FramePending(f"{target.name}: {result.stdout.strip()} {result.stderr.strip()}")
        if message and seen is not None:
            digest = hashlib.sha256(frame.read_bytes()).digest()
            if digest in seen and seen[digest] != (message, mode):
                raise FramePending(f"{target.name} repeats the frame for a different notification")
            seen[digest] = (message, mode)
        frame.replace(target)
        return after


def press_in_process(app, window_id, key):
    # --window-id on press requires a foreground window. Strict headless
    # --app targets a process, so use a private name and verify every owner.
    windows = desktop("list-windows", "--app", APP_NAME)
    if (app.poll() is not None or any(item["pid"] != app.pid for item in windows)
            or not any(item["id"] == window_id for item in windows)):
        raise RuntimeError("Lost isolated process or window")
    desktop("press", "--app", APP_NAME, key)


def private_app(source, directory):
    # Give only this disposable copy a unique Launch Services identity.
    # Do not edit the original bundle, its executable, or the user's profile.
    source = source.absolute()
    bundle = source.parents[2]
    if bundle.suffix != ".app" or source.parent != bundle / "Contents/MacOS":
        raise ValueError("Desktop checks require a macOS app bundle")
    target = directory / (APP_NAME + ".app")
    shutil.copytree(bundle, target, symlinks=True)
    plist = target / "Contents/Info.plist"
    if plist.is_symlink():
        raise ValueError("Expected a regular bundle plist")
    config = plistlib.loads(plist.read_bytes())
    config.update(CFBundleName=APP_NAME, CFBundleDisplayName=APP_NAME,
                  CFBundleIdentifier="dev.kstudio." + APP_NAME,
                  CFBundleExecutable=APP_NAME, LSUIElement=True)
    plist.write_bytes(plistlib.dumps(config))
    executable = target / "Contents/MacOS" / APP_NAME
    (executable.parent / source.name).rename(executable)
    return executable


def nodes(tree):
    yield tree
    for child in tree.get("children", []):
        yield from nodes(child)


def workbench_labels(messages):
    base = "vs/workbench/contrib/"
    inputs = "vs/workbench/services/preferences/"
    progress = messages[base + "welcomeGettingStarted/browser/gettingStarted"]
    return {
        "search": messages[base + "search/browser/search.contribution"]["search"],
        "extensions": messages[base + "extensions/browser/extensions.contribution"]["extensions"],
        "debug": messages[base + "debug/browser/debug.contribution"]["run and debug"],
        "scm": messages[base + "scm/browser/scm.contribution"]["source control"],
        "palette": messages[base + "quickaccess/browser/quickAccess.contribution"]["commandsQuickAccessPlaceholder"],
        "shortcuts": messages[inputs + "browser/keybindingsEditorInput"]["keybindingsInputName"],
        "settings": messages[inputs + "common/preferencesEditorInput"]["settingsEditor2InputName"],
        "manage": messages["vs/workbench/browser/parts/globalCompositeBar"]["manage"],
        "some": progress["gettingStarted.someStepsComplete"],
        "all": progress["gettingStarted.allStepsComplete"],
        "browser": messages[base + "browserView/electron-browser/features/browserEditorZoomFeature"]["browser.pageZoom"],
        "zoom": re.split("[。.]", messages["vs/workbench/electron-browser/desktop.contribution"]["zoomLevel"], 1)[0],
    }


def verify_page(tree, page, expected):
    # macOS exposes a dialog as AXWindow with the AXDialog subrole, and
    # agent-desktop 2.6 reports AccessKit's AXHeading as "unknown".
    # Keep the full name for dialogs and allow a merged pane title on headings.
    sidebar = page in ("search", "extensions", "debug", "scm")
    roles = ("heading", "unknown") if sidebar else ("group",) if page in ("palette", "terminal-profile") else ("window", "dialog")
    viewport = tree.get("bounds") or {}
    found = []
    for node in nodes(tree):
        if node is tree or node.get("role") not in roles:
            continue
        rect = node.get("bounds") or {}
        if not all(viewport.get(size, 0) > 0 and rect.get(size, 0) > 0
                   and axis in viewport and axis in rect
                   and viewport[axis] < rect[axis] + rect[size]
                   and rect[axis] < viewport[axis] + viewport[size]
                   for axis, size in (("x", "width"), ("y", "height"))):
            continue
        name = node.get("name") or ""
        if sidebar:
            name = name.partition(": ")[0].casefold()
        if name:
            found.append(name)
    if (expected.casefold() if sidebar else expected) not in found:
        raise AssertionError(f"Expected {page} named {expected!r}, found {found}")


def zoom_dimensions(tree, manage, baseline=None):
    # A fixed-size workbench button scales with the UI, unlike the OS titlebar.
    buttons = [n.get("bounds", {}) for n in nodes(tree)
               if n.get("role") == "button" and n.get("name") == manage]
    if len(buttons) != 1:
        raise AssertionError(f"Expected one Manage button, got {buttons}")
    size = tuple(buttons[0].get(axis, 0) for axis in ("width", "height"))
    if not all(24 <= length for length in size):
        raise AssertionError(f"Missing or undersized Manage button bounds {size}")
    # Each size can be off by one point from rounding two edges.
    if baseline is not None and not all(abs(actual - 1.2 * original) <= 2.25
                                        for original, actual in zip(baseline, size)):
        raise AssertionError(f"Expected 120% UI zoom, got {baseline} -> {size}")
    return size


def verify_progress(tree, labels):
    names = [n.get("name") or "" for n in nodes(tree) if n.get("role") == "progressbar"]
    partial = re.escape(labels["some"]).replace(re.escape("{0}"), "(?P<done>[0-9]+)")
    partial = partial.replace(re.escape("{1}"), "(?P<total>[0-9]+)")
    complete = re.escape(labels["all"]).replace(re.escape("{0}"), "([0-9]+)")
    valid = False
    for name in names:
        if "steps complete" in name:
            raise AssertionError(f"English walkthrough progress {name}")
        match = re.fullmatch(partial, name)
        if match:
            if int(match["done"]) >= int(match["total"]):
                raise AssertionError(f"Invalid partial progress {name}")
            valid = True
        elif re.fullmatch(complete, name):
            valid = True
    if not valid:
        raise AssertionError(f"Missing localized walkthrough progress in {names}")


def verify_zoom(tree, labels, settings, baseline=None):
    verify_page(tree, "settings", labels["settings"])
    lines = list(accessible_text(tree))
    if any("ENOPRO" in line for line in lines) or not any(labels["zoom"] in line for line in lines):
        raise AssertionError("Missing window zoom setting or save failed")
    data = json.loads(settings.read_text())
    for key, value in DEFAULT_PROFILE.items():
        if data.get(key) != value:
            raise AssertionError(f"Changed unrelated setting {key}")
    level = data.get("window.zoomLevel", 0)
    if isinstance(level, bool) or level != (0 if baseline is None else 1):
        raise AssertionError(f"Unexpected window.zoomLevel {level!r}")
    return zoom_dimensions(tree, labels["manage"], baseline)


def verify_editor(tree, file, expected):
    values = [n.get("value") for n in nodes(tree) if n.get("role") == "textfield"]
    if tree.get("name", "").split(" — ", 1)[0].lstrip("● ") != file or expected not in values:
        raise AssertionError(f"{file} expected {expected!r} in the editor, got {values!r}")


def verify_search(tree, label, link):
    def matches(node, expected):
        return any((node.get(field) or "").strip() == expected.strip() for field in ("name", "value"))
    if not any(node.get("role") == "statictext" and matches(node, label) for node in nodes(tree)):
        raise AssertionError(f"Missing localized search status {label!r}")
    if not any(node.get("role") == "link" and matches(node, link) for node in nodes(tree)):
        raise AssertionError(f"Missing localized search link {link!r}")


def check_readonly_search(target, press, capture, labels, failure):
    # Change only the generated fixture and restore it even if capture fails.
    with target.open("rb") as source:
        mode = os.fstat(source.fileno()).st_mode & 0o777
        try:
            os.fchmod(source.fileno(), mode & ~0o222)
            press("f4")
            tree = capture("search-readonly", bounds=True)
            verify_search(tree, *labels)
            if target.read_text() != "😀 beta\n":
                raise AssertionError("Read-only search result changed on disk")
            variants = {failure.replace("{0}", str(path)) for path in (target, target.resolve())}
            if not any(" ".join(text.split()) in line for line in accessible_text(tree) for text in variants):
                raise AssertionError("Missing localized read-only error for the search target")
        finally:
            os.fchmod(source.fileno(), mode)


def verify_walkthrough(tree, button, status):
    labels = {" ".join(node.get("name", "").split()) for node in nodes(tree)
              if isinstance(node.get("name"), str)}
    for expected in (button, status):
        if " ".join(expected.split()) not in labels:
            raise AssertionError(f"Missing walkthrough label {expected!r}")
    for english in ("Browse Color Themes", "Watch Tutorial"):
        if english in labels and english != button:
            raise AssertionError(f"Unexpected English walkthrough button {english!r}")


def check_close_conflict(source, press, capture, dialog_visible, conflict_visible):
    verify_editor(capture("close-original"), source.name, "first\nsecond")
    press("f2")
    verify_editor(capture("close-dirty"), source.name, "second")

    def ask():
        press("f3")
        capture("close-confirm")
        if not dialog_visible():
            raise AssertionError("Missing localized save confirmation")

    ask()
    press("escape")
    verify_editor(capture("close-cancelled"), source.name, "second")
    if dialog_visible() or source.read_text() != "first\nsecond":
        raise AssertionError("Cancellation did not preserve both versions")
    # Exercise a sync tool rewriting bytes while retaining length and mtime.
    before = source.stat()
    source.write_text("other\nupdate")
    os.utime(source, ns=(before.st_atime_ns, before.st_mtime_ns))
    after = source.stat()
    if (before.st_size, before.st_mtime_ns) != (after.st_size, after.st_mtime_ns):
        raise AssertionError("The external rewrite must preserve file size and mtime")
    ask()
    press("return")
    verify_editor(capture("close-conflict"), source.name, "second")
    if dialog_visible() or source.read_text() != "other\nupdate":
        raise AssertionError("Save conflict did not preserve both versions")
    if not conflict_visible():
        raise AssertionError("Missing localized save conflict notification")
    # Confirm that the surviving tab is still dirty.
    ask()
    press("escape")
    verify_editor(capture("close-recovered"), source.name, "second")
    print("ok localized close prompt, cancellation and external change conflict", flush=True)


def confirmed_shortcut(profile, press, key, command, timeout=3):
    """Observe only new keybinding diagnostics in this run's disposable profile."""
    logs = profile / "logs"

    def offsets():
        return {path: path.stat().st_size for path in logs.glob("*/window1/renderer.log")}

    before = offsets()
    press(key)
    deadline = time.monotonic() + timeout
    while True:
        entries = []
        for path, size in offsets().items():
            start = before.get(path, 0)
            if size < start:
                raise AssertionError("Window log rotated during shortcut dispatch")
            if size == start:
                continue
            with path.open("rb") as stream:
                stream.seek(start)
                delta = stream.read(size - start).decode("utf-8", errors="replace")
            entries.extend(line.partition("[KeybindingService]: ")[2]
                           for line in delta.splitlines() if "[KeybindingService]: " in line)
        invocations = [entry for entry in entries if entry.startswith("+ Invoking command ")]
        if invocations == [f"+ Invoking command {command}."]:
            return
        if invocations:
            raise AssertionError(f"{key} expected one {command} invocation, got {invocations}")
        if time.monotonic() >= deadline:
            received = any(line.startswith("/ Received") for line in entries)
            state = "key received but no command resolved" if received else "no key receipt in the window log"
            raise AssertionError(f"{key} expected {command}, {state}")
        time.sleep(.05)


def editing_input(root, press, disabled):
    # Use the workbench's own diagnostics. The extension opt-out launch
    # and the normal launch share a profile, never a command receipt.
    press("f9")
    commands = {
        "f2": "workbench.action.splitEditorRight",
        "f3": "workbench.action.focusFirstEditorGroup",
        "f4": "workbench.action.showWindowLog",
        "f5": "workbench.action.focusActiveEditorGroup",
        "f6": "workbench.action.focusLastEditorGroup",
        "f7": "workbench.action.files.saveFiles",
        "f8": "workbench.action.files.newUntitledFile",
        "f10": "workbench.action.closePanel",
        "cmd+up": "cursorTop",
        "cmd+backspace": "deleteAllLeft" if disabled else "editor.action.deleteLines",
        "cmd+s": "workbench.action.files.save" if disabled else "workbench.action.files.saveAll",
        "cmd+z": "undo",
        "cmd+shift+z": "redo",
        "cmd+shift+a": "editor.action.deleteLines",
        "cmd+l": "workbench.action.gotoLine",
        "cmd+shift+o": "workbench.action.quickOpen",
        "ctrl+left": "workbench.action.previousEditor",
        "ctrl+right": "workbench.action.nextEditor",
    }

    def checked(key):
        if key in commands:
            confirmed_shortcut(root / "profile", press, key, commands[key])
        else:
            press(key)

    checked("f10")
    checked("f5")
    return checked


def check_idea(project, press, capture, explorer):
    doc = project / "notes.txt"
    other = project / "987.txt"

    def saved(expected, page, path=doc):
        before = capture("idea-" + page)
        verify_editor(before, path.name, expected)
        if path.read_text() == expected:
            raise AssertionError(f"{page} did not leave a change to save")
        press("cmd+s")
        for _ in range(40):
            if path.read_text() == expected:
                return
            time.sleep(.1)
        capture("idea-" + page + "-save-failed")
        raise AssertionError(f"{page} Save All dispatched but disk still differs from editor")

    start = capture("idea-original")
    if not any(n.get("role") == "outline" and n.get("name") == explorer for n in nodes(start)):
        raise AssertionError(f"Explorer missing localized tree label {explorer!r}")
    verify_editor(start, "notes.txt", "123\n456")
    press("cmd+up")
    # The caret starts on the first line. A normal macOS delete-to-start would do nothing.
    press("cmd+backspace")
    saved("456", "delete")
    press("cmd+z")
    saved("123\n456", "undo")
    press("cmd+shift+z")
    saved("456", "redo")
    press("cmd+z")
    saved("123\n456", "undo-again")
    # Personal binding replaces Find Action with Delete Line.
    press("cmd+shift+a")
    saved("456", "override")
    press("cmd+l")
    press("1")
    capture("idea-line")
    press("escape")
    press("cmd+shift+o")
    for digit in "987":
        press(digit)
    capture("idea-quick")
    press("return")
    tree = capture("idea-open")
    if "987.txt" not in tree.get("name", ""):
        raise AssertionError("Go to File did not switch the active editor")
    # Ctrl+Arrow is also a macOS Spaces shortcut. Target the process directly.
    for key, file, page in [
        ("ctrl+left", "notes.txt", "previous"),
        ("ctrl+right", "987.txt", "next"),
        ("ctrl+right", "notes.txt", "wrap"),
    ]:
        press(key)
        tree = capture("idea-" + page)
        if file not in tree.get("name", ""):
            raise AssertionError(f"{key} expected {file}, got {tree.get('name')}")
    if doc.read_text() != "456" or (project / "987.txt").read_text() != "789":
        raise AssertionError("Tab navigation modified a file")
    print("ok IDEA delete, undo, redo, save, user override, Go to File and tab navigation", flush=True)

    # The right group initially shares notes.txt. Keep 987.txt open there
    # so the active and last group commands have distinct edit targets.
    press("f2")
    capture("groups-split")
    press("cmd+shift+o")
    for digit in "987":
        press(digit)
    press("return")
    verify_editor(capture("groups-right"), other.name, "789")
    press("f3")
    verify_editor(capture("groups-left"), doc.name, "456")
    for key, case, target, value in [("f5", "active", doc, "456"), ("f6", "last", other, "789")]:
        press("f4")
        capture("groups-panel-" + case)
        press(key)
        verify_editor(capture("groups-" + case), target.name, value)
        press("cmd+up")
        press("8")
        saved("8" + value, "groups-" + case, target)
        if doc.read_text() != "8456" or other.read_text() != ("789" if case == "active" else "8789"):
            raise AssertionError(f"{case} changed the wrong file")
    print("ok active and last group edit separate files after output panel focus", flush=True)

    # Leave one dirty file in each group and an untitled buffer on top.
    # Save All Files must write both without opening a picker or switching tabs.
    press("cmd+up")
    press("9")
    verify_editor(capture("groups-other-dirty"), other.name, "98789")
    press("f3")
    press("cmd+up")
    press("7")
    verify_editor(capture("groups-doc-dirty"), doc.name, "78456")
    press("f8")
    press("6")
    draft = capture("groups-untitled")
    name = draft["name"].split(" — ", 1)[0].lstrip("● ")
    verify_editor(draft, name, "6")
    if not name or name in (doc.name, other.name) or (doc.read_text(), other.read_text()) != ("8456", "8789"):
        raise AssertionError("Expected an unsaved draft and two pending file edits")
    press("f7")
    for _ in range(40):
        if (doc.read_text(), other.read_text()) == ("78456", "98789"):
            break
        time.sleep(.1)
    else:
        raise AssertionError("Save All Files missed a dirty group")
    verify_editor(capture("groups-saved-files"), name, "6")
    print("ok Save All Files writes both groups and keeps the draft selected", flush=True)



def accessible_text(node):
    if isinstance(node, dict):
        for value in node.values():
            yield from accessible_text(value)
    elif isinstance(node, list):
        for value in node:
            yield from accessible_text(value)
    elif isinstance(node, str):
        yield " ".join(node.split())


def notification_cases(locale, messages):
    extras = json.loads((ROOT / "native/crates/app/src/nls/notifications.json").read_text())[locale]
    return [
        ("workspace", "workbench.action.openWorkspaceSettingsFile",
         messages["vs/workbench/services/preferences/browser/preferencesService"]["openFolderFirst"]),
        ("find", "editor.action.goToMatchFindAction",
         messages["vs/editor/contrib/find/browser/findController"]["findMatchAction.noResults"]),
        ("testing", "testing.runAll",
         messages["vs/workbench/contrib/testing/browser/testExplorerActions"]["noTestsAtCursor"]),
        ("commands", "runCommands",
         messages["vs/workbench/contrib/commands/common/commands.contribution"]["runCommands.invalidArgs"]),
        ("import", "workbench.action.importSettings",
         extras["No VS Code, Cursor or VSCodium user data was found."]),
        ("terminal", "workbench.action.terminal.runActiveFile",
         messages["vs/workbench/contrib/terminal/browser/terminalActions"]["workbench.action.terminal.runActiveFile.noFile"]),
    ]


def check_startup(locale, root):
    # windowsStateHandler.ts stores the last active folder separately. Include
    # a duplicate, plus a missing path, to catch inaccurate window counts.
    previous, active, requested = "previous-project", "active-project", "requested-project"
    for name in (previous, active, requested):
        (root / name).mkdir()
    saved = {"windowsState": {
        "lastActiveWindow": {"folder": (root / active).as_uri()},
        "openedWindows": [{"folder": (root / name).as_uri()} for name in (previous, active, "missing")],
    }}
    for mode, cli, expected in [
        (None, False, [previous, active]),
        ("none", False, []),
        ("one", False, [active]),
        ("folders", False, [previous, active]),
        ("all", True, [requested]),
        ("preserve", True, [previous, active, requested]),
    ]:
        case = mode or "default"
        base = root / case
        user = base / "profile/User"
        (user / "globalStorage").mkdir(parents=True)
        (base / "home").mkdir()
        (user / "globalStorage/storage.json").write_text(json.dumps(saved))
        settings = {"workbench.startupEditor": "none", "update.mode": "none"}
        if mode:
            settings["window.restoreWindows"] = mode
        content = "// restore test\n" + json.dumps(settings)[:-1] + ",\n}"
        (user / "settings.json").write_text(content)
        env = dict(os.environ, HOME=str(base / "home"), KSTUDIO_HOME=str(base / "config"),
                   VSCODE_CLI="1", SHELL="/bin/sh")
        env.pop("VSCODE_GPUI_EXTENSIONS", None)
        args = [APP, "--locale", locale, "--user-data-dir", user.parent,
                "--shared-data-dir", base / "shared", "--extensions-dir", base / "extensions",
                "--skip-release-notes", "--skip-welcome", "--disable-workspace-trust"]
        if cli:
            args.append(root / requested)
        with (base / "log").open("w") as log:
            app = subprocess.Popen(args, env=env, stdout=log, stderr=subprocess.STDOUT)
            try:
                def windows():
                    if app.poll() is not None:
                        raise AssertionError("KStudio exited during restore")
                    try:
                        owned = desktop("list-windows", "--app", APP_NAME)
                    except RuntimeError as error:
                        if error.args[0]["code"] != "APP_NOT_FOUND":
                            raise
                        return []
                    return [item for item in owned if item["pid"] == app.pid]

                for _ in range(40):
                    if len(windows()) >= max(1, len(expected)):
                        break
                    time.sleep(.3)
                time.sleep(1)
                opened = windows()
                if len(opened) != max(1, len(expected)):
                    raise AssertionError(f"{case} expected {expected}, got {len(opened)} windows")
                actual = []
                for item in opened:
                    scope = ["--app", APP_NAME, "--window-id", item["id"]]
                    tree = desktop("snapshot", *scope)["tree"]
                    title = tree.get("name", "")
                    matches = [name for name in (previous, active, requested) if name in title]
                    if len(matches) != int(bool(expected)) or not title:
                        raise AssertionError(f"{case} unexpected window title {title!r}")
                    actual.extend(matches)
                    suffix = matches[0] if matches else "empty"
                    capture_window(scope, OUT / f"{locale}-restore-{case}-{suffix}.png")
                if sorted(actual) != sorted(expected) or (user / "settings.json").read_text() != content:
                    raise AssertionError(f"{case} restored {actual}, expected {expected}, or settings modified")
                print("ok", locale, "restore", case, sorted(actual), flush=True)
            finally:
                if app.poll() is None:
                    app.terminate()
                    app.wait(timeout=12)


def check_save_as(locale, source, messages, capture, press, scope):
    def controls(required="combobox"):
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            try:
                tree = desktop("snapshot", *scope, "--include-bounds", "--max-depth", "30")["tree"]
            except subprocess.TimeoutExpired:
                time.sleep(.25)
                continue
            except RuntimeError as error:
                detail = error.args[0] if error.args else None
                retryable = (isinstance(detail, dict)
                             and (detail.get("code") == "TIMEOUT"
                                  or (detail.get("code") == "APP_UNRESPONSIVE"
                                      and isinstance(detail.get("recovery"), dict)
                                      and detail["recovery"].get("retryable") is True)))
                if not retryable:
                    raise
                time.sleep(.25)
                continue
            sheet = next((n for n in nodes(tree) if n["role"] == "sheet"), None)
            if sheet and any(n["role"] == required for n in nodes(sheet)):
                return list(nodes(sheet))
            time.sleep(.2)
        raise AssertionError(f"{locale} save panel did not expose {required}")

    def by_id(elements, identifier):
        return next(n for n in elements if n.get("native_id", {}).get("value") == identifier)

    extras = json.loads((ROOT / "native/crates/app/src/nls/notifications.json").read_text())[locale]
    caption = extras["Format:"]
    labels = messages["vs/workbench/services/dialogs/browser/abstractFileDialogService"]
    plain = messages["vs/editor/common/languages/modesRegistry"]["plainText.alias"]
    original = source.read_bytes()
    press("f6")
    controls()
    capture("save-as")
    panel = controls()
    label = next(n for n in panel if n["role"] == "statictext" and n.get("value") == caption)
    popup = next(n for n in panel if n["role"] == "combobox" and n.get("value") == labels["allFiles"])
    gap = popup["bounds"]["x"] - label["bounds"]["x"] - label["bounds"]["width"]
    if gap < 0 or popup.get("name") != caption:
        raise AssertionError(f"{locale} overlapping or unnamed format picker {gap}, {popup.get('name')}")
    field = by_id(panel, "saveAsNameTextField")
    if field["value"] != source.name:
        raise AssertionError("Save As did not target the isolated document")
    desktop("set-value", field["ref_id"], "copy")
    selected = panel
    target = source.with_name("copy")
    popup_skipped = False
    try:
        desktop("click", popup["ref_id"])
    except RuntimeError as error:
        detail = error.args[0] if error.args else None
        checks = (((detail or {}).get("details") or {}).get("last_report") or {}).get("report", {}).get("checks", []) if isinstance(detail, dict) else []
        offscreen_unknown = (
            isinstance(detail, dict)
            and detail.get("code") == "TIMEOUT"
            and (detail.get("details") or {}).get("kind") == "actionability_timeout"
            and any(c.get("check") == "visible" and c.get("status") == "unknown"
                    and "live offscreen state unavailable" in str(c.get("reason", "")) for c in checks)
            and all(c.get("status") == "pass" for c in checks if c.get("check") != "visible")
        )
        if not offscreen_unknown:
            raise
        # macOS out-of-process NSSavePanel AXPopUpButtons do not expose live offscreen state to
        # agent-desktop 1.3.1 headless preflight. Verify visibility and actions before saving.
        vis = desktop("is", popup["ref_id"], "--property", "visible")
        if vis.get("result") is not True or not {"Click", "Expand"} <= set(popup.get("available_actions") or ()):
            raise
        popup_skipped = True
        selected = controls()
    if not popup_skipped:
        time.sleep(.4)
        items = [n for n in controls("menuitem") if n["role"] == "menuitem"]
        options = [n["name"] for n in items]
        if options[:2] != [labels["allFiles"], plain] or options[-1] != labels["noExt"] or "JSON" not in options:
            raise AssertionError(f"{locale} missing or reordered format choices {options}")
        desktop("click", items[1]["ref_id"])
        capture("save-plain")
        selected = controls()
        if not any(n["role"] == "combobox" and n.get("value") == plain for n in selected):
            raise AssertionError(f"{locale} plain text selection did not take effect")
        target = source.with_name("copy.txt")
    if (by_id(selected, "where popup")["value"] != source.parent.name
            or by_id(selected, "saveAsNameTextField")["value"] != target.name or target.exists()):
        raise AssertionError("Unexpected destination or file extension")
    desktop("click", by_id(selected, "OKButton")["ref_id"])
    for _ in range(60):
        if target.exists() and target.read_bytes() == original:
            break
        time.sleep(.1)
    else:
        capture("save-failed")
        raise AssertionError(f"Saved files did not match: {[(p.name, p.stat().st_size) for p in source.parent.iterdir()]}")
    if source.read_bytes() != original:
        raise AssertionError("Save As modified the original")
    note = " (popup menu skipped: agent-desktop offscreen state unavailable)" if popup_skipped else ""
    print("ok", locale, "save-as", caption, labels["allFiles"], plain, labels["noExt"], gap, target.name + note, flush=True)


# A vertical bar marks the initial caret in each isolated file.
INDENT_CASES = {
    "body.cpp": ("int sum(int a,\n    int b) {|}", "int sum(int a,\n    int b) {\n    \n}"),
    "comment.cpp": ("if (true) { // note|\n}", "if (true) { // note\n    \n}"),
    "example.html": ("<pre>\n  foo //I press <Enter> at the end of this line|\n</pre>",
                     "<pre>\n  foo //I press <Enter> at the end of this line\n  \n</pre>"),
    "quoted.rb": ("method('#foo') do|", "method('#foo') do\n    "),
    "quoted.lua": ('print("asdf function asdf")|', 'print("asdf function asdf")\n'),
}


def indent_input(source):
    left, right = INDENT_CASES[source.name][0].split("|")
    source.write_text(left + right)
    line = left.count("\n") + 1
    column = len(left.rsplit("\n", 1)[-1]) + 1
    return f"{source}:{line}:{column}"


def check_terminal_pickers(labels, press, capture):
    for i, label in enumerate(labels, 2):
        press(f"f{i}")
        page = f"terminal-profile-{i}"
        verify_page(capture(page, bounds=True), "terminal-profile", label)
        press("escape")
        closed = capture(page + "-closed", bounds=True)
        if any(n.get("role") == "group" and n.get("name") in labels for n in nodes(closed)):
            raise AssertionError(f"Terminal picker stayed open after Escape for {label}")


def check_indent(source, press, capture):
    original = source.read_bytes()
    result = INDENT_CASES[source.name][1].encode()
    verify_editor(capture(f"indent-{source.name}-original"), source.name, original.decode())
    for key, stage, expected in [("return", "enter", result), ("cmd+z", "undo", original),
                                 ("cmd+shift+z", "redo", result)]:
        press(key)
        verify_editor(capture(f"indent-{source.name}-{stage}"), source.name, expected.decode())
        press("cmd+s")
        for _ in range(60):
            if source.read_bytes() == expected:
                break
            time.sleep(.1)
        actual = source.read_bytes()
        if actual != expected:
            raise AssertionError(f"{source.name} {stage} expected {expected!r}, got {actual!r}")


def verify_find_dialog(tree, dialog_label, match_label, button_label=None, open_expected=True):
    dialogs = [n for n in nodes(tree) if n.get("role") in ("dialog", "window") and n.get("name") == dialog_label]
    if bool(dialogs) != open_expected:
        raise AssertionError(f"Expected find dialog {dialog_label!r} open={open_expected}, found {len(dialogs)}")
    if not open_expected:
        return
    all_nodes = list(nodes(dialogs[0]))
    texts = {(n.get(field) or "").strip() for n in all_nodes for field in ("name", "value") if isinstance(n.get(field), str)}
    if match_label not in texts:
        raise AssertionError(f"Expected find status {match_label!r} in {sorted(t for t in texts if t)}")
    for english in ("No results", "1 of 2"):
        if english != match_label and english in texts:
            raise AssertionError(f"Unexpected English find label {english!r}")
    if button_label and not any(n.get("role") == "button" and n.get("name") == button_label for n in all_nodes):
        raise AssertionError(f"Missing localized find button {button_label!r}")


def check_find(source, labels, press, capture):
    verify_editor(capture("find-original"), source.name, "111 222\n333 111\n")
    press("f2")
    matches_1_of_2 = labels["matches"].replace("{0}", "1").replace("{1}", "2")
    verify_find_dialog(capture("find-matches", bounds=True), labels["dialog"], matches_1_of_2)
    press("f3")
    verify_find_dialog(capture("find-replace", bounds=True), labels["dialog"], matches_1_of_2, labels["replaceAll"])
    for digit in "444":
        press(digit)
    press("f4")
    replaced = capture("find-replaced", bounds=True)
    verify_find_dialog(replaced, labels["dialog"], labels["noResults"])
    verify_editor(replaced, source.name, "444 222\n333 444\n")
    press("escape")
    verify_find_dialog(capture("find-closed", bounds=True), labels["dialog"], labels["noResults"], open_expected=False)
    press("cmd+s")
    for _ in range(40):
        if source.read_text() == "444 222\n333 444\n":
            break
        time.sleep(.1)
    else:
        raise AssertionError(f"Find/replace save missed disk update: {source.read_text()!r}")
    print("ok localized in-editor find, replace all, escape close and save", flush=True)


def verify_klang_status(tree):
    if not any(n.get("role") == "button" and n.get("name") == "K" for n in nodes(tree)):
        buttons = sorted({n.get("name") for n in nodes(tree) if n.get("role") == "button" and n.get("name")})
        raise AssertionError(f"Missing K language mode status button in {buttons}")


def check_klang(source, press, capture):
    original = b"fun main() {}"
    indented = b"fun main() {\n    \n}"
    start = capture("klang-original", bounds=True)
    verify_editor(start, source.name, original.decode())
    verify_klang_status(start)
    for key, stage, expected in [("return", "enter", indented), ("cmd+z", "undo", original),
                                 ("cmd+shift+z", "redo", indented)]:
        press(key)
        tree = capture("klang-" + stage, bounds=True)
        verify_editor(tree, source.name, expected.decode())
        verify_klang_status(tree)
        press("cmd+s")
        for _ in range(60):
            if source.read_bytes() == expected:
                break
            time.sleep(.1)
        actual = source.read_bytes()
        if actual != expected:
            raise AssertionError(f"klang {stage} expected {expected!r}, got {actual!r}")
    print("ok built-in K language mode, Enter auto-indent, undo, redo and save", flush=True)


def verify_scm_changes(tree, heading, tree_label, filename):
    verify_page(tree, "scm", heading)
    outlines = [n for n in nodes(tree) if n.get("role") == "outline" and n.get("name") == tree_label]
    if not outlines:
        raise AssertionError(f"Missing localized SCM tree {tree_label!r}")
    items = [n.get("name") or "" for n in nodes(outlines[0]) if n.get("role") in ("treeitem", "row")]
    if not any(filename in item for item in items):
        raise AssertionError(f"SCM tree missing modified file {filename!r}, got {items!r}")


def check_scm(labels, filename, press, capture, scope):
    press("f2")
    deadline = time.monotonic() + 25
    while True:
        tree = desktop("snapshot", *scope, "--include-bounds", "--max-depth", "48")["tree"]
        try:
            verify_scm_changes(tree, labels["heading"], labels["tree"], filename)
            break
        except AssertionError:
            if time.monotonic() >= deadline:
                raise
            time.sleep(.4)
    verify_scm_changes(capture("scm-changes", bounds=True), labels["heading"], labels["tree"], filename)
    print("ok localized SCM view, git extension activation and modified file row", flush=True)


def verify_terminal_output(tree, marker):
    values = [n.get("value") or "" for n in nodes(tree) if n.get("role") == "textfield"]
    if not any(marker in value for value in values):
        raise AssertionError(f"Terminal accessible buffer missing {marker!r}, got {values!r}")


def check_terminal_run(marker_file, press, capture, scope):
    press("f2")
    time.sleep(1.0)
    press("f3")
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        if marker_file.exists() and marker_file.read_text() == "KSTUDIO_TERM_FILE_42":
            break
        time.sleep(.2)
    else:
        raise AssertionError(f"Shell command did not write marker file {marker_file}")
    press("f4")
    deadline = time.monotonic() + 10
    while True:
        tree = desktop("snapshot", *scope, "--include-bounds", "--max-depth", "48")["tree"]
        try:
            verify_terminal_output(tree, "KSTUDIO_TERM_OK_42")
            break
        except AssertionError:
            if time.monotonic() >= deadline:
                raise
            time.sleep(.25)
    verify_terminal_output(capture("terminal-run-output", bounds=True), "KSTUDIO_TERM_OK_42")
    press("escape")
    press("f5")
    capture("terminal-run-killed", bounds=True)
    print("ok integrated terminal PTY execution, disk side effect, accessible buffer output and kill", flush=True)


def verify_diff_sides(tree, original_text, modified_text, side_by_side=True):
    values = [n.get("value") for n in nodes(tree) if n.get("role") == "textfield"]
    if modified_text not in values:
        raise AssertionError(f"Diff modified text {modified_text!r} missing from {values!r}")
    if side_by_side and original_text not in values:
        raise AssertionError(f"Diff side-by-side original text {original_text!r} missing from {values!r}")
    if not side_by_side and original_text in values:
        raise AssertionError(f"Diff inline mode unexpectedly exposed original textfield {original_text!r}")


def check_diff(orig_file, mod_file, press, capture):
    orig_text = "line1\norig2\nline3\n"
    mod_text = "line1\nmod2\nline3\n"
    verify_diff_sides(capture("diff-side-by-side", bounds=True), orig_text, mod_text, side_by_side=True)
    press("f2")
    verify_diff_sides(capture("diff-inline", bounds=True), orig_text, mod_text, side_by_side=False)
    press("f2")
    verify_diff_sides(capture("diff-restored", bounds=True), orig_text, mod_text, side_by_side=True)
    press("f3")
    press("9")
    expected_mod = "line1\n9mod2\nline3\n"
    verify_diff_sides(capture("diff-edited", bounds=True), orig_text, expected_mod, side_by_side=True)
    press("cmd+s")
    for _ in range(40):
        if mod_file.read_text() == expected_mod:
            break
        time.sleep(.1)
    else:
        raise AssertionError(f"Diff modified save failed: {mod_file.read_text()!r}")
    if orig_file.read_text() != orig_text:
        raise AssertionError(f"Diff original file was mutated: {orig_file.read_text()!r}")
    print("ok diff editor side-by-side, inline toggle, change navigation and isolated modified save", flush=True)


def check_editor_ops(source, press, capture):
    # Stage 1: Multi-cursor edit across 3 lines, atomic undo/redo, and save.
    initial = "fun demo() {\n    let a = 1\n    let b = 2\n}\nlet tail = 3\n"
    verify_editor(capture("ops-initial"), source.name, initial)
    press("f2")
    press("f2")
    press("9")
    multi = "9fun demo() {\n9    let a = 1\n9    let b = 2\n}\nlet tail = 3\n"
    verify_editor(capture("ops-multicursor", bounds=True), source.name, multi)
    press("cmd+s")
    for _ in range(40):
        if source.read_text() == multi:
            break
        time.sleep(.1)
    else:
        raise AssertionError(f"Multi-cursor save missed disk update: {source.read_text()!r}")
    press("cmd+z")
    verify_editor(capture("ops-multicursor-undo"), source.name, initial)
    press("cmd+shift+z")
    verify_editor(capture("ops-multicursor-redo"), source.name, multi)
    press("cmd+z")
    verify_editor(capture("ops-restored"), source.name, initial)
    press("escape")
    # Stage 2: Code folding hides lines 2-3 so cursorDown jumps directly to line 4 ('}').
    press("cmd+up")
    press("f3")
    press("down")
    press("8")
    folded_edit = "fun demo() {\n    let a = 1\n    let b = 2\n8}\nlet tail = 3\n"
    verify_editor(capture("ops-folded-down", bounds=True), source.name, folded_edit)
    press("cmd+z")
    press("cmd+up")
    press("f4")
    press("down")
    press("7")
    unfolded_edit = "fun demo() {\n7    let a = 1\n    let b = 2\n}\nlet tail = 3\n"
    verify_editor(capture("ops-unfolded-down", bounds=True), source.name, unfolded_edit)
    press("cmd+s")
    for _ in range(40):
        if source.read_text() == unfolded_edit:
            break
        time.sleep(.1)
    else:
        raise AssertionError(f"Post-unfold save missed disk update: {source.read_text()!r}")
    print("ok multi-cursor simultaneous edit, atomic undo/redo, code fold/unfold navigation and save", flush=True)


def verify_debug_breakpoints(tree, heading, bp_tree_label, expected_item, present=True):
    verify_page(tree, "debug", heading)
    outlines = [n for n in nodes(tree) if n.get("role") == "outline" and n.get("name") == bp_tree_label]
    if not outlines:
        if present:
            raise AssertionError(f"Missing localized Breakpoints tree {bp_tree_label!r}")
        return
    items = [n.get("name") or "" for n in nodes(outlines[0]) if n.get("role") in ("treeitem", "row")]
    has_item = any(expected_item in item for item in items)
    if has_item != present:
        raise AssertionError(f"Expected breakpoint {expected_item!r} present={present}, got {items!r}")


def check_debug(labels, expected_item, press, capture, scope):
    press("f2")
    press("f3")
    deadline = time.monotonic() + 10
    while True:
        tree = desktop("snapshot", *scope, "--include-bounds", "--max-depth", "48")["tree"]
        try:
            verify_debug_breakpoints(tree, labels["heading"], labels["breakpoints"], expected_item, present=True)
            break
        except AssertionError:
            if time.monotonic() >= deadline:
                raise
            time.sleep(.25)
    verify_debug_breakpoints(capture("debug-breakpoint-added", bounds=True),
                             labels["heading"], labels["breakpoints"], expected_item, present=True)
    press("f4")
    deadline = time.monotonic() + 10
    while True:
        tree = desktop("snapshot", *scope, "--include-bounds", "--max-depth", "48")["tree"]
        try:
            verify_debug_breakpoints(tree, labels["heading"], labels["breakpoints"], expected_item, present=False)
            break
        except AssertionError:
            if time.monotonic() >= deadline:
                raise
            time.sleep(.25)
    verify_debug_breakpoints(capture("debug-breakpoint-cleared", bounds=True),
                             labels["heading"], labels["breakpoints"], expected_item, present=False)
    print("ok localized Debug view, breakpoint toggle, Breakpoints tree and removeAllBreakpoints", flush=True)


DEFAULT_PROFILE = {
    "editor.accessibilitySupport": "off", "update.mode": "none",
    "workbench.startupEditor": "welcomePage",
}


def check(locale, root, idea=False, recommendations=False, notifications=False, save_as=False, closing=False, walkthroughs=False, search=False, indent=None, terminal=False, find=False, klang=False, scm=False, terminal_run=False, diff=False, editor_ops=False, debug=False):
    suffix = {"zh-cn": "zh-hans", "zh-tw": "zh-hant", "pt-br": "pt-BR"}.get(locale, locale)
    pack = ROOT / f"port/extensions/vscode-language-pack-{suffix}/translations/main.i18n.json"
    messages = json.loads(pack.read_text())["contents"]
    expected = None
    user = root / "profile/User"
    user.mkdir(parents=True)
    (root / "home").mkdir()
    (user / "settings.json").write_text(json.dumps({
        **DEFAULT_PROFILE,
        **({"editor.detectIndentation": False, "editor.tabSize": 4, "editor.insertSpaces": True,
            "files.trimTrailingWhitespace": False, "files.autoSave": "off"} if (indent or klang or editor_ops) else {}),
        **({"files.autoSave": "off"} if (find or diff) else {}),
        **({"window.dialogStyle": "custom", "files.autoSave": "off"} if closing else {}),
    }))
    bindings = [{"key": "cmd+shift+a", "command": "editor.action.deleteLines"}] if idea else [
        {"key": KEYS[page], "command": command} for page, command in PAGES.items()
    ]
    if idea:
        expected = messages["vs/workbench/contrib/files/browser/views/explorerViewer"]["treeAriaLabel"]
        actions = ["splitEditorRight", "focusFirstEditorGroup", "showWindowLog",
                   "focusActiveEditorGroup", "focusLastEditorGroup",
                   "files.saveFiles", "files.newUntitledFile",
                   "toggleKeybindingsLog", "closePanel"]
        bindings.extend({"key": f"f{i}", "command": f"workbench.action.{action}"}
                        for i, action in enumerate(actions, 2))
    if not idea:
        # A query argument avoids injecting Latin keystrokes through the active input method.
        next(rule for rule in bindings if rule["key"] == KEYS["settings"])["args"] = "zoom"
        if recommendations:
            bindings.append({"key": "f9", "command": "notifications.showList"})
        bindings.append({"key": "f10", "command": PAGES["settings"], "args": "@id:window.zoomLevel"})
    if notifications:
        cases = notification_cases(locale, messages)
        bindings = [{"key": f"f{i}", "command": cmd} for i, (_, cmd, _) in enumerate(cases, 2)]
        bindings.extend([
            {"key": "f8", "command": "workbench.action.files.newUntitledFile"},
            {"key": "f9", "command": PAGES["settings"], "args": "@id:window.zoomLevel"},
            {"key": "f10", "command": "notifications.clearAll"},
            {"key": "f11", "command": "workbench.action.clearEditorHistory"},
            {"key": "f12", "command": "notifications.showList"},
        ])
    if save_as:
        bindings = [{"key": "f6", "command": "workbench.action.files.saveAs"}]
    if search:
        page = messages["vs/workbench/contrib/search/browser/searchView"]
        readonly = messages["vs/workbench/services/textfile/browser/textFileService"]["readonly"]
        failure = messages["vs/workbench/contrib/files/browser/editors/textFileSaveErrorHandler"]["genericSaveError"]
        expected = [(page["search.file.result"].replace("{0}", "1").replace("{1}", "1"), page["openInEditor.message"]),
                    (page["noResultsFound"], page["openSettings.message"]), failure.replace("{1}", readonly)]
        bindings = [
            {"key": "f2", "command": "workbench.action.findInFiles",
             "args": {"query": "beta", "replace": "delta", "isCaseSensitive": True,
                      "matchWholeWord": True, "triggerSearch": True}},
            {"key": "f3", "command": "search.action.focusSearchList"},
            {"key": "f4", "command": "search.action.replace"},
        ]
    if walkthroughs:
        content = messages["vs/workbench/contrib/welcomeGettingStarted/common/gettingStartedContent"]
        page = messages["vs/workbench/contrib/welcomeGettingStarted/browser/gettingStarted"]
        bindings = [
            {"key": "f2", "command": "workbench.action.openWalkthrough",
             "args": {"category": "Setup", "step": "videoTutorial"}},
            {"key": "f3", "command": "walkthroughs.selectStep", "args": "Setup#pickColorTheme"},
            {"key": "f4", "command": "walkthroughs.selectStep", "args": "videoTutorial"},
        ]
        expected = [
            (item["key"], name, content[button], page["stepNotDone"].replace("{0}", content[title]))
            for item, (name, title, button) in zip(bindings, [
                ("video", "gettingStarted.videoTutorial.title", "watch"),
                ("theme", "gettingStarted.pickColor.title", "titleID"),
                ("video-return", "gettingStarted.videoTutorial.title", "watch"),
            ])
        ]
    if closing:
        bindings = [{"key": "f2", "command": "editor.action.deleteLines"},
                    {"key": "f3", "command": "workbench.action.closeActiveEditor"}]
    if terminal:
        bindings = [
            {"key": "f2", "command": "workbench.action.terminal.selectDefaultShell"},
            {"key": "f3", "command": "workbench.action.terminal.newWithProfile"},
        ]
    if find:
        fw = messages["vs/editor/contrib/find/browser/findWidget"]
        expected = {
            "dialog": fw["label.findDialog"],
            "matches": fw["label.matchesLocation"],
            "noResults": fw["label.noResults"],
            "replaceAll": fw["label.replaceAllButton"],
        }
        bindings = [
            {"key": "f2", "command": "actions.find"},
            {"key": "f3", "command": "editor.action.startFindReplaceAction"},
            {"key": "f4", "command": "editor.action.replaceAll"},
        ]
    if klang:
        bindings = []
    if scm:
        expected = {
            "heading": messages["vs/workbench/contrib/scm/browser/scm.contribution"]["source control"],
            "tree": messages["vs/workbench/contrib/scm/browser/scmViewPane"]["scm"],
        }
        bindings = [{"key": "f2", "command": "workbench.view.scm"}]
    if terminal_run:
        bindings = [
            {"key": "f2", "command": "workbench.action.terminal.new"},
            {"key": "f3", "command": "workbench.action.terminal.sendSequence",
             "args": {"text": "echo KSTUDIO_TERM_OK_42 && printf 'KSTUDIO_TERM_FILE_42' > term-out.txt\n"}},
            {"key": "f4", "command": "workbench.action.terminal.focusAccessibleBuffer"},
            {"key": "f5", "command": "workbench.action.terminal.kill"},
        ]
    if diff:
        bindings = [
            {"key": "f2", "command": "toggle.diff.renderSideBySide"},
            {"key": "f3", "command": "workbench.action.compareEditor.nextChange"},
        ]
    if editor_ops:
        bindings = [
            {"key": "f2", "command": "editor.action.insertCursorBelow"},
            {"key": "f3", "command": "editor.fold"},
            {"key": "f4", "command": "editor.unfold"},
        ]
    if debug:
        dbg = messages["vs/workbench/contrib/debug/browser/debug.contribution"]
        expected = {
            "heading": dbg["run and debug"],
            "breakpoints": dbg["breakpoints"],
        }
        bindings = [
            {"key": "f2", "command": "editor.debug.action.toggleBreakpoint"},
            {"key": "f3", "command": "workbench.view.debug"},
            {"key": "f4", "command": "workbench.debug.viewlet.action.removeAllBreakpoints"},
        ]
    (user / "keybindings.json").write_text(json.dumps(bindings))
    env = dict(os.environ, HOME=str(root / "home"), KSTUDIO_HOME=str(root / "config"),
               VSCODE_CLI="1", SHELL="/bin/sh")
    env.pop("VSCODE_GPUI_EXTENSIONS", None)
    args = [APP, "--locale", locale, "--user-data-dir", user.parent,
            "--shared-data-dir", root / "shared", "--extensions-dir", root / "extensions",
            "--skip-release-notes", "--disable-workspace-trust"]
    if terminal:
        labels = messages["vs/workbench/contrib/terminal/browser/terminalProfileQuickpick"]
        expected = [labels["terminal.integrated." + key] for key in ("chooseDefaultProfile", "selectProfileToCreate")]
        return launch(locale, root, [*args, "--skip-welcome"], env, expected, idea, reopen=False, terminal=True)
    if find:
        source = root / "home" / "find-notes.txt"
        source.write_text("111 222\n333 111\n")
        return launch(locale, root, [*args, "--skip-welcome", "--goto", f"{source}:1:1"],
                      env, expected, idea, reopen=False, find_case=source)
    if klang:
        project = root / "project"
        project.mkdir()
        source = project / "main.k"
        source.write_text("fun main() {}")
        return launch(locale, root, [*args, "--skip-welcome", project, "--goto", f"{source}:1:13"],
                      env, expected, idea, reopen=False, klang_case=source)
    if scm:
        project = root / "project"
        project.mkdir()
        source = project / "app.txt"
        source.write_text("v1\n")
        git_env = dict(os.environ, GIT_AUTHOR_NAME="KStudio", GIT_AUTHOR_EMAIL="test@example.com",
                       GIT_COMMITTER_NAME="KStudio", GIT_COMMITTER_EMAIL="test@example.com")
        subprocess.run(["git", "init", "-q"], cwd=project, env=git_env, check=True)
        subprocess.run(["git", "add", "app.txt"], cwd=project, env=git_env, check=True)
        subprocess.run(["git", "commit", "-q", "-m", "init"], cwd=project, env=git_env, check=True)
        source.write_text("v1\nv2\n")
        return launch(locale, root, [*args, "--skip-welcome", project],
                      env, expected, idea, reopen=False, scm_case=source.name)
    if terminal_run:
        project = root / "project"
        project.mkdir()
        return launch(locale, root, [*args, "--skip-welcome", project],
                      env, expected, idea, reopen=False, terminal_run_case=project / "term-out.txt")
    if diff:
        project = root / "project"
        project.mkdir()
        orig_file = project / "orig.txt"
        mod_file = project / "mod.txt"
        orig_file.write_text("line1\norig2\nline3\n")
        mod_file.write_text("line1\nmod2\nline3\n")
        return launch(locale, root, [*args, "--skip-welcome", "--diff", orig_file, mod_file],
                      env, expected, idea, reopen=False, diff_case=(orig_file, mod_file))
    if editor_ops:
        project = root / "project"
        project.mkdir()
        source = project / "ops.k"
        source.write_text("fun demo() {\n    let a = 1\n    let b = 2\n}\nlet tail = 3\n")
        return launch(locale, root, [*args, "--skip-welcome", project, "--goto", f"{source}:1:1"],
                      env, expected, idea, reopen=False, editor_ops_case=source)
    if debug:
        project = root / "project"
        project.mkdir()
        source = project / "app.k"
        source.write_text("fun main() {\n    let x = 1\n    let y = x + 2\n}\n")
        return launch(locale, root, [*args, "--skip-welcome", project, "--goto", f"{source}:2:1"],
                      env, expected, idea, reopen=False, debug_case="app.k:2")
    if indent:
        source = root / "home" / indent
        return launch(locale, root, [*args, "--skip-welcome", "--goto", indent_input(source)],
                      env, expected, idea, reopen=False, indent=source)
    if search:
        project = root / "project"
        project.mkdir()
        (project / "notes.txt").write_text("😀 beta\n")
        (project / "other.txt").write_text("Beta betamax\n")
        return launch(locale, root, [*args, "--skip-welcome", project], env, expected, idea, reopen=False, search=True)
    if walkthroughs:
        return launch(locale, root, args, env, expected, idea, reopen=False, walkthroughs=True)
    if closing:
        source = root / "home" / "close-check.txt"
        source.write_text("first\nsecond")
        template = messages["vs/workbench/services/dialogs/browser/abstractFileDialogService"]["saveChangesMessage"]
        conflict = messages["vs/workbench/contrib/files/browser/editors/textFileSaveErrorHandler"]["staleSaveError"]
        expected = [" ".join(text.replace("{0}", source.name).split()) for text in (template, conflict)]
        return launch(locale, root, [*args, "--skip-welcome", source], env, expected, idea,
                      reopen=False, close_case=source)
    if save_as:
        source = root / "home" / uuid.uuid4().hex[:12] / "probe"
        source.parent.mkdir()
        source.write_text("KStudio 中文 日本語\n")
        return launch(locale, root, [*args, "--skip-welcome", source], env, expected, idea, reopen=False,
                      save_case=(source, messages))
    if notifications:
        expected = messages["vs/workbench/services/configuration/common/configurationEditing"]["errorInvalidConfiguration"]
        editor = messages["vs/workbench/browser/parts/editor/editorActions"]
        cancel = messages["vs/platform/windows/electron-main/windowsMainService"]["cancel"]
        dialog = [editor["confirmClearEditorHistoryMessage"], editor["confirmClearDetail"], editor["clearButtonLabel"], cancel]
        hints = messages["vs/workbench/contrib/codeEditor/browser/emptyTextEditorHint/emptyEditorHintActions"]
        return launch(locale, root, [*args, "--skip-welcome"], env, expected, idea, reopen=False,
                      cases=cases, center=center_labels(messages), dialog=dialog, close_label=messages["vs/base/browser/ui/dialog/dialog"]["dialogClose"], hint=hints["emptyEditorHintActions.selectLanguage"])
    if recommendations:
        # Opt-in. This sends public extension IDs to Open VSX, never installs them.
        project = root / "project"
        (project / ".vscode").mkdir(parents=True)
        (project / ".vscode/extensions.json").write_text(json.dumps({"recommendations": [
            "ms-vscode.extension-test-runner", "oxc.oxc-vscode",
            "github.vscode-pull-request-github", "redhat.vscode-yaml", "esbenp.prettier-vscode",
        ]}))
        texts = messages["vs/workbench/contrib/extensions/browser/extensionRecommendationNotificationService"]
        actions = messages["vs/workbench/browser/parts/notifications/notificationsActions"]
        aria = messages["vs/workbench/browser/parts/notifications/notificationsList"]
        # "notification" is also French. Check the localized hint in context.
        hint = max(aria["notificationAccessibleViewHint"].split("{0}"), key=len).strip()
        required = [texts["install"], actions["clearNotification"], actions["configureNotification"], hint]
        overrides = json.loads((ROOT / "native/crates/app/src/nls/recommendations.json").read_text())
        wording = overrides.get(locale, texts)
        required.extend([wording["this repository"], wording["show recommendations"]])
        args.extend(["--skip-welcome", project])
        return launch(locale, root, args, env, expected, idea, reopen=False, required=required, center=center_labels(messages))
    if idea:
        project = root / "project"
        project.mkdir()
        (project / "notes.txt").write_text("123\n456")
        (project / "987.txt").write_text("789")
        # Exercise the largest Material SVG design grid alongside common file types.
        (project / "src").mkdir()
        (project / ".editorconfig").write_text("root = true\n")
        (project / "schema.json").write_text("{}")
        (project / "demo.k").touch()
        (project / "main.ts").touch()
        args.extend(["--skip-welcome", project, project / "notes.txt"])
        # Reuse the same profile to prove that the CLI opt-out lasts one launch.
        disabled = [*args, "--disable-extension", "kense-labs.idea-keymap"]
        launch(locale, root, disabled, env, expected, idea, reopen=False)
    else:
        expected = workbench_labels(messages)
    baseline = launch(locale, root, args, env, expected, idea, reopen=False)
    if not idea:
        launch(locale, root, args, env, expected, idea, reopen=True, baseline=baseline)


def launch(locale, root, args, env, expected, idea, reopen, required=None, cases=None, hint=None, dialog=None, close_label=None, save_case=None, close_case=None, walkthroughs=False, baseline=None, search=False, indent=None, terminal=False, center=None, find_case=None, klang_case=None, scm_case=None, terminal_run_case=None, diff_case=None, editor_ops_case=None, debug_case=None):
    with (root / "log").open("a") as log:
        app = subprocess.Popen(args, env=env, stdout=log, stderr=subprocess.STDOUT)
        try:
            for _ in range(60):
                time.sleep(.25)
                if app.poll() is not None:
                    raise RuntimeError("Test process stopped before opening a window")
                try:
                    windows = desktop("list-windows", "--app", APP_NAME)
                except RuntimeError as error:
                    if error.args[0]["code"] == "APP_NOT_FOUND":
                        continue
                    raise
                window = next((item for item in windows if item["pid"] == app.pid), None)
                if window:
                    break
            else:
                raise RuntimeError("No window for isolated process")
            scope = ["--app", APP_NAME, "--window-id", window["id"]]

            def press(key):
                if app.poll() is not None:
                    raise RuntimeError("Lost isolated process")
                press_in_process(app, window["id"], key)
                time.sleep(.13)

            seen_alerts = {}

            def capture(page, bounds=False, message=None, mode="toast"):
                time.sleep(.7)
                target = OUT / f"{locale}-{page}.png"
                # A slow screencapture can time out after writing the file. Only
                # repeat the read, never the key that led to this state.
                for attempt in range(3):
                    if app.poll() is not None:
                        raise RuntimeError("Lost isolated process before screenshot")
                    try:
                        observed = capture_window(scope, target, message, seen_alerts, center, mode)
                        if message:
                            return observed
                        options = ["--include-bounds", "--max-depth", "30"] if bounds else ["--compact"]
                        return desktop("snapshot", *scope, *options)["tree"]
                    except (FramePending, RuntimeError, subprocess.TimeoutExpired) as error:
                        if attempt == 2:
                            raise
                        if isinstance(error, RuntimeError):
                            if not isinstance(error.args[0], dict):
                                raise
                            code = error.args[0]["code"]
                            if code == "WINDOW_NOT_FOUND":
                                owned = [item for item in desktop("list-windows", "--app", APP_NAME) if item["pid"] == app.pid]
                                if len(owned) != 1 or app.poll() is not None:
                                    raise
                                window["id"] = scope[-1] = owned[0]["id"]
                            elif code != "TIMEOUT":
                                raise
                        time.sleep(1)

            def scoped_key(key):
                # Only retry a key when agent-desktop confirms it was never sent.
                for attempt in range(4):
                    try:
                        return press(key)
                    except RuntimeError as error:
                        detail = error.args[0] if error.args else None
                        if not isinstance(detail, dict):
                            raise
                        disposition = detail.get("disposition")
                        if (attempt == 3 or not isinstance(disposition, dict)
                                or disposition.get("retry") != "safe"
                                or disposition.get("delivery") != "not_delivered"):
                            raise
                        stale = detail.get("code") == "STALE_REF"
                        focus_changed = (detail.get("code") == "APP_UNRESPONSIVE"
                                         and "Foreground application changed" in str(detail.get("message", "")))
                        if not (stale or focus_changed):
                            raise
                    time.sleep(.4 * (attempt + 1))
                    if focus_changed:
                        desktop("snapshot", *scope)
                        continue
                    owned = [item for item in desktop("list-windows", "--app", APP_NAME) if item["pid"] == app.pid]
                    # A native confirmation sheet can be listed as a second
                    # window. Keep the original window if it is still present.
                    original = [item for item in owned if item["id"] == window["id"]]
                    if original:
                        owned = original
                    if len(owned) != 1 or app.poll() is not None:
                        raise RuntimeError("Lost isolated test window")
                    window["id"] = scope[-1] = owned[0]["id"]
                    desktop("snapshot", *scope)

            time.sleep(1)
            if terminal:
                check_terminal_pickers(expected, scoped_key, capture)
                print("ok", locale, "terminal profile pickers and cancellation", flush=True)
                return
            if find_case:
                return check_find(find_case, expected, scoped_key, capture)
            if klang_case:
                return check_klang(klang_case, scoped_key, capture)
            if scm_case:
                return check_scm(expected, scm_case, scoped_key, capture, scope)
            if terminal_run_case:
                return check_terminal_run(terminal_run_case, scoped_key, capture, scope)
            if diff_case:
                return check_diff(*diff_case, scoped_key, capture)
            if editor_ops_case:
                return check_editor_ops(editor_ops_case, scoped_key, capture)
            if debug_case:
                return check_debug(expected, debug_case, scoped_key, capture, scope)
            if indent:
                check_indent(indent, scoped_key, capture)
                print("ok", locale, indent.name, "Enter, undo, redo and saved bytes", flush=True)
                return
            if search:
                def search_status(stage, labels):
                    scoped_key("f2")
                    for attempt in range(12):
                        tree = desktop("snapshot", *scope, "--max-depth", "48")["tree"]
                        try:
                            verify_search(tree, *labels)
                            break
                        except AssertionError:
                            if attempt == 11:
                                raise
                            time.sleep(.25)
                    verify_search(capture(stage, bounds=True), *labels)

                search_status("search-found", expected[0])
                for key in ("f3", "down"):
                    scoped_key(key)
                target = root / "project/notes.txt"
                check_readonly_search(target, scoped_key, capture, expected[0], expected[2])
                scoped_key("f4")
                for _ in range(30):
                    if target.read_text() == "😀 delta\n":
                        break
                    time.sleep(.1)
                else:
                    raise AssertionError("Search replacement was not saved at the UTF-16 match range")
                search_status("search-empty", expected[1])
                if (root / "project/other.txt").read_text() != "Beta betamax\n" or target.read_text() != "😀 delta\n":
                    raise AssertionError("Unexpected edit outside the selected whole-word match")
                print("ok", locale, "search, replace, disk contents and empty results", flush=True)
                return
            if walkthroughs:
                for key, page, button, status in expected:
                    scoped_key(key)
                    capture("walkthrough-" + page)
                    tree = desktop("snapshot", *scope, "--max-depth", "48")["tree"]
                    verify_walkthrough(tree, button, status)
                    print("ok", locale, "walkthrough", page, flush=True)
                return
            if close_case:
                def visible(message):
                    tree = desktop("snapshot", *scope, "--max-depth", "48")["tree"]
                    return any(message in line for line in accessible_text(tree))

                return check_close_conflict(close_case, scoped_key, capture,
                                            lambda: visible(expected[0]), lambda: visible(expected[1]))
            if save_case:
                return check_save_as(locale, *save_case, capture, scoped_key, scope)
            if cases:
                # Use an untitled editor in an isolated, empty window. No real file runs.
                scoped_key("f8")
                for index, (name, _, expected_text) in enumerate(cases, 2):
                    scoped_key(f"f{index}")
                    page = "alert-" + name
                    # Capture only when the expected label brackets the rendered frame.
                    tree = capture(page, message=expected_text)
                    if index == 2 and not any(hint in line for line in accessible_text(tree)):
                        raise AssertionError(f"{locale} missing localized empty editor action {hint!r}")
                    if index == 2:
                        check_alert_center(scoped_key, capture, expected_text, center)
                    else:
                        scoped_key("f10")
                    print("ok", locale, page, flush=True)
                # A malformed user file must be reported in the display language and left intact.
                settings = root / "profile/User/settings.json"
                original = json.loads(settings.read_text())
                invalid = "{broken"
                settings.write_text(invalid)
                time.sleep(.5)
                scoped_key("f9")
                time.sleep(.8)
                for key in ("return", "return", "1", "cmd+s"):
                    scoped_key(key)
                time.sleep(.6)
                capture("alert-settings")
                tree = desktop("snapshot", *scope)["tree"]
                if not any(" ".join(expected.split()) in line for line in accessible_text(tree)):
                    raise AssertionError(f"{locale} missing localized invalid settings warning")
                if settings.read_text() != invalid:
                    raise AssertionError("Overwrote invalid settings")
                print("ok", locale, "alert-settings", flush=True)
                scoped_key("f10")
                # A repair should not implicitly apply the previous draft.
                repaired = {**original, "editor.lineHeight": 34}
                settings.write_text(json.dumps(repaired))
                time.sleep(1.2)
                if json.loads(settings.read_text()) != repaired:
                    raise AssertionError("Failed input replayed without an explicit save")
                scoped_key("cmd+s")
                capture("alert-settings-retry")
                if json.loads(settings.read_text()) != {**repaired, "window.zoomLevel": 1}:
                    raise AssertionError("Retry lost the edit or modified another setting")
                print("ok", locale, "alert-settings-retry", flush=True)
                scoped_key("escape")
                for style in ("native", "custom"):
                    settings.write_text(json.dumps({**original, "window.dialogStyle": style}))
                    time.sleep(1)
                    scoped_key("f11")
                    page = "alert-dialog-" + style
                    capture(page)
                    lines = list(accessible_text(desktop("snapshot", *scope, "--max-depth", "48")["tree"]))
                    if (close_label in lines) != (style == "custom"):
                        raise AssertionError(f"{locale} expected {style} dialog")
                    for label in dialog:
                        expected_label = " ".join(re.sub(r"\(&&[A-Za-z0-9_]\)|&&", "", label).split())
                        if not any(expected_label in line for line in lines):
                            raise AssertionError(f"{locale} missing {style} dialog label {expected_label!r}")
                    scoped_key("escape")
                    time.sleep(.35)
                    remaining = accessible_text(desktop("snapshot", *scope, "--max-depth", "48")["tree"])
                    if any(" ".join(dialog[0].split()) in line for line in remaining):
                        raise AssertionError(f"{locale} Escape did not dismiss the {style} dialog")
                    print("ok", locale, page, flush=True)
                return
            if required:
                time.sleep(5)
                for elapsed in range(62):
                    tree = desktop("snapshot", *scope)["tree"]
                    text = json.dumps(tree, ensure_ascii=False)
                    if "[extensions] workspace recommendations:" in (root / "log").read_text(errors="replace"):
                        raise ConnectionError("Open VSX recommendation lookup failed")
                    if required[0] in text or "Show Recommendations" in text:
                        break
                    time.sleep(1)
                for page in ["recommendations", "notification-center"]:
                    if page == "notification-center":
                        scoped_key("f9")
                    mode = "center" if page == "notification-center" else "recommendation"
                    tree = capture(page, message=required[-2], mode=mode)
                    text = json.dumps(verify_center(tree, center, mode == "center"), ensure_ascii=False)
                    missing = [part for part in required if part not in text]
                    if missing or any(english in text for english in [
                        "Do you want to install the recommended", "Show Recommendations",
                        "Inspect the response in the accessible view",
                    ]):
                        raise AssertionError(f"{locale} {page} missing {missing} or has English fallback")
                print("ok", locale, "repository recommendation notification", flush=True)
                return
            if idea:
                disabled = "--disable-extension" in args
                # Verify the actual editor before sending the first shortcut.
                verify_editor(capture("idea-ready-disabled" if disabled else "idea-ready"), "notes.txt", "123\n456")
                editing_key = editing_input(root, scoped_key, disabled)
                if disabled:
                    for key in ("cmd+up", "cmd+backspace", "cmd+s"):
                        editing_key(key)
                    verify_editor(capture("idea-disabled"), "notes.txt", "123\n456")
                    if (root / "project/notes.txt").read_text() != "123\n456":
                        raise AssertionError("Disabled IDEA keymap still deletes a line")
                    print("ok temporary IDEA opt-out", flush=True)
                    return
                return check_idea(root / "project", editing_key, capture, expected)
            def check_saved_zoom(page):
                time.sleep(1)
                tree = capture(page, bounds=True)
                if baseline is None:
                    raise AssertionError("Missing original UI measurements")
                verify_zoom(tree, expected, root / "profile/User/settings.json", baseline)

            if reopen:
                capture("zoom-restart")
                scoped_key("f10")
                check_saved_zoom("zoom-reopened")
                print("ok saved window zoom after restart", flush=True)
                return
            capture("welcome")
            for page in ("search", "extensions", "debug", "scm", "palette", "shortcuts"):
                scoped_key(KEYS[page])
                verify_page(capture(page, bounds=True), page, expected[page])
                if page in ("palette", "shortcuts"):
                    scoped_key("escape")
            scoped_key(KEYS["settings"])
            time.sleep(.45)
            tree = capture("zoom", bounds=True)
            verify_page(tree, "settings", expected["settings"])
            if expected["browser"] not in json.dumps(tree, ensure_ascii=False):
                raise AssertionError(f"{locale} missing translated page zoom description in settings")
            scoped_key("f10")
            before = capture("zoom-before", bounds=True)
            verify_progress(before, expected)
            baseline = verify_zoom(before, expected, root / "profile/User/settings.json")
            for key in ("return", "return", "1", "cmd+s"):
                scoped_key(key)
            check_saved_zoom("zoom-saved")
            return baseline
        finally:
            if app.poll() is None:
                app.terminate()
                app.wait(timeout=12)


def require_background_support():
    # Probe without opening a window. An older binary would activate on launch.
    os.environ["KSTUDIO_BACKGROUND_DESKTOP_CHECK"] = "1"
    probe = subprocess.run([APP, "--version"], capture_output=True, text=True, check=True, timeout=15)
    if "background-desktop-check-v1" not in probe.stdout.splitlines():
        raise RuntimeError("Rebuild KStudio before running background desktop checks")


def main():
    OUT.mkdir(parents=True, exist_ok=False)
    languages = json.loads((ROOT / "native/crates/app/src/nls/settings.json").read_text())
    recommended = "--recommendations" in sys.argv[1:]
    alerts = "--notifications" in sys.argv[1:]
    save_as = "--save-as" in sys.argv[1:]
    startup = "--startup" in sys.argv[1:]
    terminal = "--terminal" in sys.argv[1:]
    indent = "--indent" in sys.argv[1:]
    editing = "--editing" in sys.argv[1:]
    closing = "--closing" in sys.argv[1:]
    search = "--search" in sys.argv[1:]
    walkthroughs = "--walkthroughs" in sys.argv[1:]
    find = "--find" in sys.argv[1:]
    klang = "--klang" in sys.argv[1:]
    scm = "--scm" in sys.argv[1:]
    terminal_run = "--terminal-run" in sys.argv[1:]
    diff = "--diff" in sys.argv[1:]
    editor_ops = "--editor-ops" in sys.argv[1:]
    debug = "--debug" in sys.argv[1:]
    suite_flags = ("--recommendations", "--notifications", "--save-as", "--startup", "--editing", "--closing", "--walkthroughs", "--search", "--indent", "--terminal", "--find", "--klang", "--scm", "--terminal-run", "--diff", "--editor-ops", "--debug")
    if sum([alerts, recommended, save_as, startup, editing, closing, walkthroughs, search, indent, terminal, find, klang, scm, terminal_run, diff, editor_ops, debug]) > 1:
        raise ValueError("Choose one desktop suite per run")
    for language in [arg for arg in sys.argv[1:] if arg not in suite_flags] or languages:
        if language not in languages:
            raise ValueError(language)
        if terminal:
            with tempfile.TemporaryDirectory(prefix="kstudio-terminal-") as directory:
                check(language, Path(directory), terminal=True)
            continue
        if find:
            with tempfile.TemporaryDirectory(prefix="kstudio-find-") as directory:
                check(language, Path(directory), find=True)
            continue
        if klang:
            with tempfile.TemporaryDirectory(prefix="kstudio-klang-") as directory:
                check(language, Path(directory), klang=True)
            continue
        if scm:
            with tempfile.TemporaryDirectory(prefix="kstudio-scm-") as directory:
                check(language, Path(directory), scm=True)
            continue
        if terminal_run:
            with tempfile.TemporaryDirectory(prefix="kstudio-term-run-") as directory:
                check(language, Path(directory), terminal_run=True)
            continue
        if diff:
            with tempfile.TemporaryDirectory(prefix="kstudio-diff-") as directory:
                check(language, Path(directory), diff=True)
            continue
        if editor_ops:
            with tempfile.TemporaryDirectory(prefix="kstudio-ops-") as directory:
                check(language, Path(directory), editor_ops=True)
            continue
        if debug:
            with tempfile.TemporaryDirectory(prefix="kstudio-debug-") as directory:
                check(language, Path(directory), debug=True)
            continue
        if indent:
            for name in INDENT_CASES:
                with tempfile.TemporaryDirectory(prefix="kstudio-indent-") as directory:
                    check(language, Path(directory), indent=name)
            continue
        if search:
            with tempfile.TemporaryDirectory(prefix="kstudio-search-") as directory:
                check(language, Path(directory), search=True)
            continue
        if walkthroughs:
            with tempfile.TemporaryDirectory(prefix="kstudio-walkthrough-") as directory:
                check(language, Path(directory), walkthroughs=True)
            continue
        if closing:
            with tempfile.TemporaryDirectory(prefix="kstudio-closing-") as directory:
                check(language, Path(directory), closing=True)
            continue
        if editing:
            with tempfile.TemporaryDirectory(prefix="kstudio-idea-") as directory:
                check(language, Path(directory), idea=True)
            continue
        if startup:
            with tempfile.TemporaryDirectory(prefix="kstudio-restore-") as directory:
                check_startup(language, Path(directory))
            continue
        for attempt in range(2):
            try:
                with tempfile.TemporaryDirectory(prefix="kstudio-desktop-") as directory:
                    check(language, Path(directory), recommendations=recommended, notifications=alerts, save_as=save_as)
                break
            except ConnectionError:
                if attempt:
                    raise
                print("retry", language, "Open VSX lookup", flush=True)
                time.sleep(3)
        if language == "zh-cn" and not recommended and not alerts and not save_as:
            with tempfile.TemporaryDirectory(prefix="kstudio-idea-") as directory:
                check(language, Path(directory), idea=True)


if __name__ == "__main__":
    require_background_support()
    with tempfile.TemporaryDirectory(prefix="kstudio-ui-") as directory:
        FRAME_CHECK = Path(directory) / "studio-frame"
        subprocess.run(["swiftc", "-O", ROOT / "port/tools/studio-frame.swift", "-o", FRAME_CHECK], check=True)
        APP = private_app(APP, Path(directory))
        with APP.open("rb") as binary:
            digest = hashlib.sha256()
            for block in iter(lambda: binary.read(1024 * 1024), b""):
                digest.update(block)
            build = digest.hexdigest()
        print("Evidence", OUT, flush=True)
        main()
        frames = {frame.name: hashlib.sha256(frame.read_bytes()).hexdigest() for frame in OUT.glob("*.png")}
        if not frames:
            raise AssertionError("No desktop frames captured")
        evidence = {"executable_sha256": build, "arguments": sys.argv[1:], "frames": frames}
        (OUT / "passed.json").write_text(json.dumps(evidence, indent=2, sort_keys=True) + "\n")
