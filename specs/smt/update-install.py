"""Bounded ShipIt transaction model. A rename is exclusive and atomic.

Failures may occur on any move, including rollback. Process death freezes
the state at any operation boundary. External removal of files and crashes
after a successful spawn are outside this model.
"""
from z3 import And, Bool, If, Not, Or, Solver, sat, unsat


def check(label, condition, result=unsat):
    solver = Solver()
    solver.add(condition)
    if solver.check() != result:
        raise AssertionError(label)


empty, old, new, prior = range(4)
live, backup, staged, failed = range(4)
present, occupied, collision, verified, restart, spawned = [
    Bool(name) for name in "present occupied collision verified restart spawned".split()
]
initial = [If(present, old, empty), If(occupied, prior, empty), new, If(collision, prior, empty)]
states = [initial]


def move(label, enabled, source, target):
    state = states[-1]
    moved = And(enabled, state[source] != empty, state[target] == empty, Bool(label))
    after = state.copy()
    after[source] = If(moved, empty, state[source])
    after[target] = If(moved, state[source], state[target])
    states.append(after)
    return moved


saved = move("save", verified, live, backup)
published = move("publish", saved, staged, live)
restored = move("rollback", And(saved, Not(published)), backup, live)
retry = And(published, restart, Not(spawned))
parked = move("park failed build", retry, live, failed)
recovered = move("restore original", parked, backup, live)
move("undo failed restore", And(parked, Not(recovered)), failed, live)
committed = And(published, Or(Not(restart), spawned))
final = states[-1].copy()
final[backup] = If(committed, empty, final[backup])
final[failed] = If(And(recovered, Bool("original restarted")), empty, final[failed])
states.append(final)

for i, state in enumerate(states):
    check(f"prior backup survives {i}", And(occupied, state[backup] != prior))
    check(f"unrelated failed build survives {i}", And(collision, state[failed] != prior))
    check(f"original recoverable {i}", And(present, Not(committed) if i == len(states) - 1 else True,
                                           state[live] != old, state[backup] != old))
    check(f"only verified update can appear {i}", And(Not(verified), state[live] == new))
check("committed state", And(committed, Or(final[live] != new, final[backup] != empty)))
check("rollback returns original", And(Or(restored, recovered), final[live] != old))
check("success reachable", committed, sat)
check("failed spawn rollback reachable", recovered, sat)
legacy = initial.copy()
legacy[backup] = empty
check("previous unconditional cleanup loses recovery copy",
      And(occupied, Not(present), legacy[backup] != initial[backup], legacy[live] == empty), sat)
print(f"Update recovery checked at {len(states)} boundaries including rollback failures")
