"""Run with Python and z3-solver. Check the shipped rules before any user overrides."""
import json
import re
from pathlib import Path

from z3 import And, Bool, BoolVal, Not, Or, Solver, sat, unsat

rules = json.loads((Path(__file__).resolve().parents[2] /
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
    for rule in reversed(rules):
        key = rule.get(platform, rule.get('key'))
        if not key:
            continue
        condition = predicate(rule['when']) if 'when' in rule else BoolVal(True)
        previous = covered.get(key, BoolVal(False))
        selected = And(condition, Not(previous))
        covered[key] = Or(condition, previous)
        command = rule['command']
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
    print(platform, len(covered), 'key sequences checked')
