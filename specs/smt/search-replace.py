"""Model search_actions.rs replace_all and text_files.rs write_text_file.

Two file targets, one confirmation and arbitrary completion order. Metadata
changes are observable. Digest equality models identical bytes. The model
does not cover a concurrent write between validation and the OS write.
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
apply = And(ready, *valid)
check("stale confirmation", And(apply, Or(shown != confirmed, Not(same_query), Not(same_value), Not(same_case))))
check("one bad range prevents both edits", And(apply, Not(valid[1])))
check("old unguarded confirmation", And(approved, shown != confirmed, *valid), sat)

saves = []
for i in range(2):
    newer, different_size, changed, same_output, override, io_ok, acknowledged = (
        Bool(f"{field}{i}") for field in ("newer", "size", "changed", "same_output", "override", "io", "ack"))
    metadata_changed = Or(newer, different_size, Bool(f"older{i}"))
    conflict = And(Not(override), metadata_changed, changed, Not(same_output))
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
print("Search replacement guards, two-file save outcomes and equal-size overwrite control checked")
