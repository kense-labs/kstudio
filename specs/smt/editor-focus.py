"""Check the temporary visit in Workbench::with_group for any stable set of groups.

Represent the MRU as active :: inactive. Choose an arbitrary original rank r and
track that member through both activations and the final inactive-list move.
Panel and side groups participate in the list before group_ids_mru filters it.
"""
from z3 import If, Ints, Or, Solver, sat, unsat

count, visit, member = Ints("count visit member")


def move_to_front(rank, selected):
    return If(rank == selected, 0, If(rank < selected, rank + 1, rank))


# Editors::activate_group promotes the visited group, then the previous active
# group. For a real visit the latter is now at rank one.
after_visit = move_to_front(member, visit)
after_return = move_to_front(after_visit, move_to_front(0, visit))
# Editors::restore_group_rank moves the visited member from the front of the
# inactive list to its former rank. The active member is outside that list.
restored = If(visit == 0, after_return,
              If(after_return == 1, visit,
                 If((after_return > 1) & (after_return <= visit), after_return - 1, after_return)))

solver = Solver()
solver.add(count >= 1, visit >= 0, visit < count, member >= 0, member < count)
solver.push()
solver.add(Or(restored != member, restored < 0, restored >= count))
if solver.check() != unsat:
    raise AssertionError("temporary visit changed group order")
solver.pop()
# Counterexample to the old implementation. An output panel at zero, the
# previous active editor at one and a repainted editor at two.
solver.add(count == 3, visit == 2, member == 1, after_return != member)
if solver.check() != sat:
    raise AssertionError("missed the panel focus regression")
print("Stable editor MRU restored for arbitrary group counts, old panel focus error detected")
