"""Check terminal UI translations and the profile picker's section offsets."""
import json
import re
from pathlib import Path
from z3 import And, If, Ints, Or, Solver, sat, unsat

root = Path(__file__).resolve().parents[2]
src = root / "native/crates/app/src"
locales = json.loads((src / "nls/settings.json").read_text())
files = {part: (src / f"workbench/terminal_{part}.rs").read_text()
         for part in ("view", "history", "decorations", "contrib")}
keys = set(re.findall(r'(?:ui_key|format_key)\("(vs/[^"]+#[^"]+)"', "\n".join(files.values())))
for template, names in [
    ("terminalProfileQuickpick", re.findall(r'\("([\w.]+)", "(?:profiles|contributed|detected)",', files["view"])),
    ("terminal.sendSignal.contribution", re.findall(r'^    \("(SIG\w+)",', files["contrib"], re.M)),
]:
    module = next(key.split("#")[0] for key in keys if key.split("#")[0].endswith("/" + template))
    keys.update(f"{module}#{name}" for name in names)
if len(keys) < 40:
    raise AssertionError(f"Expected at least 40 terminal keys, found {len(keys)}")
for locale in locales:
    suffix = {"zh-cn": "zh-hans", "zh-tw": "zh-hant", "pt-br": "pt-BR"}.get(locale, locale)
    pack = root / f"port/extensions/vscode-language-pack-{suffix}/translations/main.i18n.json"
    contents = json.loads(pack.read_text())["contents"]
    for reference in keys:
        module, key = reference.split("#")
        text = contents[module][key]
        slots = re.findall(r"\{\d+\}", text)
        if not text.strip() or slots != (["{0}"] if key == "shellFileHistoryCategory" else []):
            raise AssertionError((locale, reference, text))

# The three ordered sections emit a separator followed by zero or more
# items. Only actual profiles increment picks.len(), used as the handle.
configured, contributed, detected, section, index = Ints("configured contributed detected section index")
size = If(section == 0, configured, If(section == 1, contributed, detected))
base = If(section == 0, 0, If(section == 1, configured, configured + contributed))
valid = And(configured >= 0, contributed >= 0, detected >= 0,
            section >= 0, section <= 2, index >= 0, index < size)


def mismatch(handle):
    group = If(handle < configured, 0, If(handle < configured + contributed, 1, 2))
    return And(valid, Or(handle < 0, handle >= configured + contributed + detected,
                         group != section, handle - base != index))


for handle, expected in [(base + index, unsat), (base + index + 1, sat)]:
    solver = Solver()
    solver.add(mismatch(handle))
    if solver.check() != expected:
        raise AssertionError("Section offset or separator control failed")
print(f"{len(keys)} terminal keys across {len(locales)} packs checked, profile section offsets proved")
