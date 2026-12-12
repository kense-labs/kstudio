"""Check native alert templates and the language-independent delivery policy.

Model each format argument as an arbitrary nonnegative length. Subtract
literal prose, which varies across languages. Dropping, duplicating or
introducing a slot changes the resulting linear expression. This does not
check the meaning of translated prose.
"""
import json
import re
from pathlib import Path

from z3 import And, Bools, If, Int, Ints, Not, Or, Solver, sat, unsat

directory = Path(__file__).resolve().parents[2] / "native/crates/app/src/nls"
packs = json.loads((directory / "notifications.json").read_text())
languages = json.loads((directory / "settings.json").read_text())
if packs.keys() != languages.keys():
    raise AssertionError("Missing language")

lengths = {}


def argument_length(template):
    slots = re.findall(r"\{([0-9]+)\}", template)
    return sum((lengths.setdefault(i, Int("length_" + i)) for i in slots), 0)


errors = []
for language, messages in packs.items():
    if messages.keys() != packs["zh-cn"].keys():
        raise AssertionError(language)
    for source, translated in messages.items():
        if not translated.strip() or source == translated:
            raise AssertionError((language, source))
        errors.append(argument_length(source) != argument_length(translated))

# Dialog arguments are defined in the upstream pack, not in notifications.json.
# Check the filename, count, folder, timestamp and product slots against the
# workbench call sites, including two-argument dialogs.
dialogs = {
    "vs/workbench/services/dialogs/browser/abstractFileDialogService": {
        "saveChangesMessage": 1, "saveChangesMessages": 1,
    },
    "vs/workbench/services/textfile/browser/textFileService": {
        "confirmMakeWriteable": 1, "confirmOverwrite": 1, "overwriteIrreversible": 2,
    },
    "vs/workbench/contrib/localHistory/browser/localHistoryCommands": {
        "confirmDeleteMessage": 2, "confirmDeleteMultipleMessage": 1, "confirmRestoreMessage": 1,
    },
    "vs/workbench/contrib/terminalContrib/clipboard/browser/terminalClipboard": {
        "confirmMoveTrashMessageFilesAndDirectories": 1,
    },
    "vs/workbench/contrib/url/browser/trustedDomainsValidator": {"openExternalLinkAt": 1},
    "vs/platform/windows/electron-main/windowsMainService": {"pathNotExistDetail": 1},
}
extensions = Path(__file__).resolve().parents[2] / "port/extensions"
for language in languages:
    suffix = {"zh-cn": "zh-hans", "zh-tw": "zh-hant", "pt-br": "pt-BR"}.get(language, language)
    pack = extensions / f"vscode-language-pack-{suffix}/translations/main.i18n.json"
    contents = json.loads(pack.read_text())["contents"]
    for module, keys in dialogs.items():
        for key, count in keys.items():
            expected = "".join(f"{{{i}}}" for i in range(count))
            errors.append(argument_length(contents[module][key]) != argument_length(expected))

solver = Solver()
solver.add(*(length >= 0 for length in lengths.values()))
if solver.check(Or(*errors)) != unsat or solver.check(argument_length("{0}") != argument_length("{1}")) != sat:
    raise AssertionError("Alert argument preservation failed")
print(f"{len(errors)} localized templates preserve argument multiplicities, swapped argument control detected")

# notifications.rs Notifications::add. An explicit silent or urgent request
# keeps its priority. The language, labels and source display name do not
# determine whether a message passes through Do Not Disturb.
priority, severity = Ints("priority severity")
dnd, source_present, muted = Bools("dnd source_present muted")
default, silent, urgent = range(3)
error = 3
actual = If(And(priority == default, severity != error, Or(dnd, And(source_present, muted))), silent, priority)
visible = Or(priority == urgent, And(priority == default, Or(severity == error, And(Not(dnd), Or(Not(source_present), Not(muted))))))
solver = Solver()
solver.add(priority >= default, priority <= urgent, severity >= 1, severity <= error)
if solver.check((actual != silent) != visible) != unsat or solver.check(And(dnd, priority == default, visible)) != sat:
    raise AssertionError("Alert priority or its error control failed")
print("Notification priority model checked for every severity, priority and mute state")

# An entrance animation is permitted only while a toast has continuously
# been displayed in an active window with motion allowed. Induction step
# over retained toast state, independent of the purge timer.
active, reduced, previous, fresh = Bools("active reduced previous fresh")
can_animate = And(active, Not(reduced))
animate = If(fresh, can_animate, And(previous, can_animate))
motion = Solver()
if motion.check(And(animate, Or(Not(active), reduced))) != unsat:
    raise AssertionError("An inactive or reduced-motion toast can start transparent")
if motion.check(And(Not(fresh), Not(previous), animate)) != unsat:
    raise AssertionError("A settled toast can start animating again")
if motion.check(And(fresh, active, Not(reduced), animate)) != sat:
    raise AssertionError("Active entrance unreachable")
if motion.check(And(Not(active), Not(reduced), Not(animate))) != sat:
    raise AssertionError("Old motion-only rule no longer distinguishes inactive windows")
print("Background notification visibility and non-replay transition checked")

# notifications_view.rs show_notifications_center, hide_notifications_center
# and clear_all_notifications for one persistent recommendation, no progress.
# A hidden center retains the item until cleared, but the toast is consumed.
show, hide, clear = range(3)
event, = Ints("event")
item, toast, center = Bools("item toast center")
state = And(Or(Not(toast), item), Not(And(center, toast)))
after_center = event == show
after_item = And(item, event != clear)
after_toast = And(toast, event == hide)
transition = Solver()
transition.add(state, event >= show, event <= clear)
bad = Or(And(after_center, after_toast),
         And(event == show, item, Not(And(after_item, after_center))),
         And(event == hide, center, Or(after_toast, after_center, after_item != item)),
         And(event == clear, Or(after_toast, after_item, after_center)))
if transition.check(bad) != unsat:
    raise AssertionError("Notification center transition")
if transition.check(And(event == show, toast, after_center, after_item)) != sat:
    raise AssertionError("No transition from a visible toast to the center")
print("Notification center open, dismiss and clear checked for one recommendation")
