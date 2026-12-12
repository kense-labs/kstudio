"""Check argument use in bundled recommendation strings and nested templates.

Each vector counts opaque occurrences of a name, publisher or repository
argument. The model never inspects inserted text. Rust tests exercise the
one-pass formatter, including placeholder-looking extension names.
"""
import json
import re
from pathlib import Path

from z3 import If, Ints, Or, Solver, sat, unsat

root = Path(__file__).resolve().parents[2]
locales = json.loads((root / 'native/crates/app/src/nls/settings.json').read_text())
module = 'vs/workbench/contrib/extensions/browser/extensionRecommendationNotificationService'
arity = dict(extensionFromPublisher=2, extensionsFromPublisher=1,
             extensionsFromPublishers=2, extensionsFromMultiplePublishers=2, recommended=2)
extensions, publishers = Ints('extensions publishers')


def verify(messages, expected):
    # Distinct publishers never outnumber extensions. Check the nested
    # recommendation for unbounded counts, including a single shared publisher.
    def count(key, index):
        return messages[key].count('{' + str(index) + '}')

    def inner(index):
        return If(extensions == 1, count('extensionFromPublisher', index),
                  If(publishers == 1, count('extensionsFromPublisher', index),
                     If(publishers == 2, count('extensionsFromPublishers', index),
                        count('extensionsFromMultiplePublishers', index))))

    solver = Solver()
    solver.add(publishers >= 1, extensions >= publishers)
    solver.add(Or(count('recommended', 1) != 1,
                  count('recommended', 0) * inner(0) != 1,
                  count('recommended', 0) * inner(1) != If(Or(extensions == 1, publishers > 1), 1, 0)))
    if solver.check() != expected:
        raise AssertionError((messages, solver.sexpr()))


overrides = json.loads((root / "native/crates/app/src/nls/recommendations.json").read_text())
if set(overrides) != {"zh-cn", "zh-tw"}:
    raise AssertionError("Expected both scoped Chinese overrides")

for locale in locales:
    suffix = {'zh-cn': 'zh-hans', 'zh-tw': 'zh-hant', 'pt-br': 'pt-BR'}.get(locale, locale)
    path = root / f'port/extensions/vscode-language-pack-{suffix}/translations/main.i18n.json'
    messages = json.loads(path.read_text())["contents"][module]
    verify(messages, unsat)
    messages.update(overrides.get(locale, {}))
    for key, n in arity.items():
        if sorted(re.findall(r'\{(\d+)\}', messages[key])) != list(map(str, range(n))):
            raise AssertionError((locale, key, messages[key]))
    verify(messages, unsat)
    verify(dict(messages, extensionsFromMultiplePublishers='{0}'), sat)
print(f'{len(locales)} recommendation packs checked for nested argument use, missing publisher controls detected')
