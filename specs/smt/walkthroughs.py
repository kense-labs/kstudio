"""Check the shipped walkthrough placeholders and the single-use link model.

A slot consumes one application-owned link. A repeated or unknown slot rejects
the translation. Install Git also wraps its reload label with two delimiters.
"""
import json
import re
from pathlib import Path

from z3 import And, Distinct, If, Ints, Not, Or, Solver, Sum, sat, unsat

root = Path(__file__).resolve().parents[2]
src = root / "native/crates/app/src"
locales = json.loads((src / "nls/settings.json").read_text())
module = "vs/workbench/contrib/welcomeGettingStarted/common/gettingStartedContent"
entries = re.findall(r'description\("(gettingStarted\.[^"]+)", "((?:[^"\\]|\\.)*)", &\[(.*?)\]\)',
                     (src / "walkthroughs.rs").read_text())
if len(entries) != 25:
    raise AssertionError("Review walkthrough coverage after changing the built-in steps")
arities = set()
for locale in locales:
    folder = {"zh-cn": "zh-hans", "zh-tw": "zh-hant", "pt-br": "pt-BR"}.get(locale, locale)
    pack = root / f"port/extensions/vscode-language-pack-{folder}/translations/main.i18n.json"
    messages = json.loads(pack.read_text())["contents"]
    for key, source, links in entries:
        buttons = re.findall(r'\("([^"]+)", "', links)
        reload_link = key == "gettingStarted.installGit.description.interpolated"
        arities.add(len(buttons) + int(reload_link))
        expected = list(range(len(buttons) + 2 * int(reload_link)))
        for template in (source, messages[module][key]):
            if sorted(map(int, re.findall(r"\{(\d+)\}", template))) != expected:
                raise AssertionError((locale, key, template))
            if reload_link and not re.search(r"\{1\}[^\r\n]+?\{2\}", template):
                raise AssertionError((locale, key, "reload link delimiters"))
        if any(not messages[module][button].strip() for button in buttons):
            raise AssertionError((locale, key, "empty button"))
    prompt = messages["vs/workbench/browser/parts/editor/editorDropTarget"]["dropIntoEditorPrompt"]
    if prompt.count("__{0}__") != 1:
        raise AssertionError((locale, prompt))


def verify(n, fault, expected):
    # The consumed set must be empty after the last slot. A model with n
    # slots and n destinations accepts every permutation exactly once.
    slots = Ints(" ".join(f"slot{i}" for i in range(n)))
    available = [True] * n
    checks = []
    for slot in slots:
        checks.append(Or(*[And(slot == i, available[i]) for i in range(n)]))
        if fault != "reuse":
            available = [And(flag, slot != i) for i, flag in enumerate(available)]
    if fault != "reuse":
        checks.append(Not(Or(*available)))
    accepted = And(*checks)
    output = [slots[0] if fault == "swap" else slot for slot in slots]
    correct = And(Distinct(*slots), *[And(slot >= 0, slot < n) for slot in slots])
    counts = [Sum([If(slot == i, 1, 0) for slot in output]) for i in range(n)]
    solver = Solver()
    solver.add(Or(accepted != correct, And(accepted, Or(*[count != 1 for count in counts]))))
    if solver.check() != expected:
        raise AssertionError((n, fault))


for n in sorted(arities - {0}):
    verify(n, None, unsat)
    if n > 1:
        verify(n, "reuse", sat)
        verify(n, "swap", sat)
print(f"{len(entries)} walkthrough steps across {len(locales)} languages checked, link arities {sorted(arities)}")
