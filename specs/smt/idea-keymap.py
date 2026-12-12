"""Run with Python and z3-solver. Check the shipped rules before any user overrides."""
import json
import re
from pathlib import Path

from z3 import And, Bool, BoolVal, Not, Or, Solver, sat, unsat

root = Path(__file__).resolve().parents[2]
rules = json.loads((root /
                    'port/extensions/idea-keymap/package.json').read_text())['contributes']['keybindings']


def predicate(text):
    # Only the subset used by this manifest. Reject unknown syntax.
    if ' && ' in text:
        return And(*(predicate(term) for term in text.split(' && ')))
    if text == '(!inputFocus || editorTextFocus)':
        return Or(Not(Bool('inputFocus')), Bool('editorTextFocus'))
    if text.startswith('!'):
        return Not(predicate(text[1:]))
    if re.fullmatch(r'[a-zA-Z.]+( == [a-zA-Z]+)?', text):
        return Bool(text)
    raise ValueError(text)


def check(formula, expected, label):
    solver = Solver()
    solver.add(formula)
    result = solver.check()
    if result != expected:
        raise AssertionError((label, result, solver.model() if result == sat else None))


focus, terminal, readonly = map(Bool, ['editorTextFocus', 'terminalFocus', 'editorReadonly'])
for platform in ['mac', 'win', 'linux']:
    # Built-in weight increases with declaration order. Later rules win.
    covered = {}
    save_key = "cmd+s" if platform == "mac" else "ctrl+s"
    os_name = "macos" if platform == "mac" else platform
    defaults = json.loads((root / f"native/crates/app/src/keybindings/default-{os_name}.json").read_text())
    baseline = [r for r in defaults if r["key"] == save_key]
    if baseline != [{"key": save_key, "command": "workbench.action.files.save"}]:
        raise AssertionError((platform, baseline))
    save_all = BoolVal(False)
    for rule in reversed(rules):
        key = rule.get(platform, rule.get('key'))
        if not key:
            continue
        condition = predicate(rule['when']) if 'when' in rule else BoolVal(True)
        previous = covered.get(key, BoolVal(False))
        selected = And(condition, Not(previous))
        covered[key] = Or(condition, previous)
        command = rule['command']
        if key == save_key and command == "workbench.action.files.saveAll":
            save_all = Or(save_all, selected)
        check(selected, sat, (platform, key, command, 'unreachable'))
        if command in ('editor.action.duplicateSelection', 'editor.action.deleteLines'):
            check(selected != And(focus, Not(terminal), Not(readonly)), unsat, command)
        if command in ('klang.run', 'klang.build'):
            allowed = And(focus, Not(terminal), Bool('editorLangId == klang'),
                          Bool('isWorkspaceTrusted'), Bool('config.klang.useRunKeybindings'))
            if command == 'klang.run':
                allowed = And(allowed, Bool('debugState == inactive'))
            check(selected != allowed, unsat, command)
        if command in ('workbench.action.debug.run', 'workbench.action.debug.start'):
            check(And(selected, Or(terminal, And(Bool('inputFocus'), Not(focus)),
                                   Not(Bool('debugState == inactive')))), unsat, command)
    enabled = Bool("ideaEnabled")
    selected_all = And(enabled, save_all)
    selected_current = Not(And(enabled, covered.get(save_key, BoolVal(False))))
    check(Or(selected_all != And(enabled, focus), selected_all == selected_current),
          unsat, (platform, "save dispatch"))
    check(And(enabled, focus, selected_all, Not(selected_current)), sat, (platform, "IDEA save"))
    check(And(Not(enabled), focus, selected_current), sat, (platform, "default save"))
    print(platform, len(covered), 'key sequences checked')
