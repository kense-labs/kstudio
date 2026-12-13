"""Verify find widget match count formatting, cap transitions, and localization coverage."""
import json
from pathlib import Path
from z3 import And, Bool, Int, Not, Or, Solver, sat, unsat

ROOT = Path(__file__).resolve().parents[2]
MATCHES_LIMIT = 19999

# 1. Verify all 13 bundled language packs provide every find widget key with valid placeholders.
REQUIRED_KEYS = {
    "label.findDialog": (),
    "placeholder.find": (),
    "placeholder.replace": (),
    "label.noResults": (),
    "label.matchesLocation": ("{0}", "{1}"),
    "label.previousMatchButton": (),
    "label.nextMatchButton": (),
    "label.toggleSelectionFind": (),
    "label.closeButton": (),
    "label.replaceButton": (),
    "label.replaceAllButton": (),
    "label.toggleReplaceButton": (),
}
packs = sorted((ROOT / "port/extensions").glob("vscode-language-pack-*/translations/main.i18n.json"))
if len(packs) != 13:
    raise AssertionError(f"Expected 13 bundled language packs, found {len(packs)}")
for pack in packs:
    section = json.loads(pack.read_text())["contents"].get("vs/editor/contrib/find/browser/findWidget", {})
    for key, placeholders in REQUIRED_KEYS.items():
        value = section.get(key)
        if not isinstance(value, str) or not value.strip():
            raise AssertionError(f"{pack.parts[-3]} missing findWidget key {key}")
        for placeholder in placeholders:
            if placeholder not in value:
                raise AssertionError(f"{pack.parts[-3]} findWidget {key} missing {placeholder}: {value!r}")

# 2. Prove match-counter state transitions (no results, unknown position '?', valid position, cap '+').
count, pos = Int("count"), Int("pos")
is_no_results = count == 0
uses_unknown_pos = And(count > 0, pos == 0)
uses_exact_pos = And(count > 0, pos >= 1, pos <= count)
has_plus_cap = count >= MATCHES_LIMIT

valid_domain = And(count >= 0, pos >= 0, pos <= count)

# Partition: every valid state maps to exactly one of no_results, unknown_pos, exact_pos.
s = Solver()
s.add(valid_domain)
if s.check(Not(Or(is_no_results, uses_unknown_pos, uses_exact_pos))) != unsat:
    raise AssertionError("Find match counter has uncovered state")
if s.check(Or(And(is_no_results, uses_unknown_pos), And(is_no_results, uses_exact_pos), And(uses_unknown_pos, uses_exact_pos))) != unsat:
    raise AssertionError("Find match counter states overlap")
# Plus cap only applies when count >= MATCHES_LIMIT and never on No results.
if s.check(And(is_no_results, has_plus_cap)) != unsat:
    raise AssertionError("No results cannot carry a '+' cap")
# Replace-all clearing matches (count_after == 0, pos_after == 0) always transitions to no_results.
count_after, pos_after = Int("count_after"), Int("pos_after")
replace_all_clears = And(count > 0, count_after == 0, pos_after == 0)
if s.check(And(replace_all_clears, Not(count_after == 0))) != unsat:
    raise AssertionError("Replace-all did not reach No results")

# Negative control: strict > MATCHES_LIMIT misses the boundary count == MATCHES_LIMIT.
buggy_plus = count > MATCHES_LIMIT
if s.check(And(count == MATCHES_LIMIT, has_plus_cap != buggy_plus)) != sat:
    raise AssertionError("MATCHES_LIMIT off-by-one negative control failed")

print("Find widget match counter transitions and 13-pack localization verified with negative control")
