"""Abstract save queue and close decision in workbench/actions.rs.

One parallel write phase and four draft slots. A skipped slot had already
closed or become clean. The final tab can have moved, changed, or become a
saved replacement. The model doesn't simulate the file system or the UI.
"""
from z3 import And, Bools, Implies, Not, Or, Solver, sat, unsat


def verify(fault=None):
    parallel_done, parallel_ok = Bools("parallel_done parallel_ok")
    ready = parallel_done
    success = parallel_ok
    eligible = parallel_done
    required = [parallel_done, parallel_ok]
    bad = []
    for i in range(4):
        dirty, done, ok = Bools(f"dirty{i} done{i} ok{i}")
        start = And(ready, dirty)
        bad.append(start != And(eligible, dirty))
        complete = Or(Not(dirty), And(done, ok))
        ready = And(ready, Or(Not(dirty), And(Or(done, fault == "race"), Or(ok, fault == "continue"))))
        eligible = And(eligible, complete)
        success = And(success, complete)
        required.append(complete)

    save, discard, confirmed, current = Bools("save discard confirmed current")
    original, replacement, same_slot = Bools("original replacement same_slot")
    dirty_now, shared = Bools("dirty_now shared")
    accepted = And(confirmed, Or(current, fault == "stale"))
    identified = same_slot if fault == "index" else Or(original, replacement)
    clean = Or(Not(dirty_now), shared, fault == "dirty")
    finished = Or(And(parallel_done, success), fault == "early")
    close = And(accepted, Or(And(discard, original), And(save, identified, clean, finished)))
    expected = And(confirmed, current, Or(And(discard, original),
                   And(save, Or(original, replacement), Or(Not(dirty_now), shared), *required)))
    bad.append(close != expected)
    solver = Solver()
    solver.add(Not(And(save, discard)), Implies(replacement, And(save, Not(original))))
    solver.add(Or(*bad))
    if solver.check() != (sat if fault else unsat):
        raise AssertionError(fault or solver.sexpr())


verify()
for mutation in ("race", "continue", "early", "index", "dirty", "stale"):
    verify(mutation)
print("Batch save and close transitions checked, six negative controls detected")
