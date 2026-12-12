"""Model search_actions.rs replace_all and text_files.rs write_text_file.

Two file targets and one confirmation. Open models are compared against
their disk baselines before editing. The later save guard sees metadata
changes. Digest equality models identical bytes. The model does not cover
a concurrent write between the last validation and the OS write.
"""
from z3 import And, Bool, Bools, Ints, Not, Or, Solver, sat, unsat


def check(name, condition, expected=unsat):
    solver = Solver()
    solver.add(condition)
    if solver.check() != expected:
        raise AssertionError((name, solver.sexpr()))


approved, same_query, same_value, same_case, active, idle = Bools(
    "approved same_query same_value same_case active idle")
shown, confirmed, receipt, latest = Ints("shown confirmed receipt latest")
ready = And(active, idle, approved, shown == confirmed, same_query, same_value, same_case)
valid = [And(Bool(f"resolved{i}"), Bool(f"range_matches{i}")) for i in range(2)]
preflight = []
for i in range(2):
    exists, writable, opened, baseline_matches, overwrite = (
        Bool(f"{field}{i}") for field in ("exists", "writable", "opened", "baseline_matches", "override"))
    preflight.append(And(exists, writable, Or(Not(opened), baseline_matches, overwrite)))

legacy_apply = And(ready, *valid)
apply = And(legacy_apply, *preflight)
for i in range(2):
    missing = Not(Bool(f"exists{i}"))
    readonly = Not(Bool(f"writable{i}"))
    changed_open = And(Bool(f"opened{i}"), Not(Bool(f"baseline_matches{i}")), Not(Bool(f"override{i}")))
    for rejection in (missing, readonly, changed_open):
        check("a blocked target prevents editing its sibling", And(rejection, apply))
        check("old range-only guard misses a blocked target", And(legacy_apply, preflight[1-i], rejection), sat)
    check("unsaved model with intact disk baseline", And(apply, Bool(f"opened{i}"), Bool(f"baseline_matches{i}"),
                                                        Not(Bool(f"override{i}"))), sat)
    check("explicit overwrite cannot lift read-only", And(apply, readonly, Bool(f"override{i}")))

check("stale confirmation", And(apply, Or(shown != confirmed, Not(same_query), Not(same_value), Not(same_case))))
check("one bad range prevents both edits", And(apply, Not(valid[1])))
check("old unguarded confirmation", And(approved, shown != confirmed, *valid), sat)

saves = []
for i in range(2):
    newer, different_size, changed, same_output, override, io_ok, acknowledged = (
        Bool(f"{field}{i}") for field in ("newer", "size", "changed", "same_output", "override", "io", "ack"))
    needs_comparison = Or(newer, different_size, Bool(f"older{i}"), Bool(f"identity_changed{i}"),
                          Bool(f"ctime_changed{i}"), Bool(f"coarse_or_unavailable{i}"))
    conflict = And(Not(override), needs_comparison, changed, Not(same_output))
    written = And(apply, Not(conflict), io_ok)
    saves.append(And(written, acknowledged))
    external = And(newer, Not(different_size), changed, Not(same_output), Not(override))
    check("same-size external change", And(external, written))
    check("legacy time and size guard permits loss", And(external, apply, io_ok, Not(And(newer, different_size))), sat)
    check("touch only", And(apply, newer, Not(changed), io_ok, Not(written)))
    check("explicit overwrite", And(apply, override, changed, io_ok, written), sat)

published = And(*saves, latest == receipt, Bool("inputs_still_current"))
check("superseded completion", And(published, latest != receipt))
check("one missing receipt", And(published, Or(Not(saves[0]), Not(saves[1]))))
check("partial save possible", And(saves[0], Not(saves[1]), Not(published)), sat)
check("successful replacement reachable", published, sat)
print("Search replacement preflight, two-file save outcomes and equal-size overwrite control checked")
