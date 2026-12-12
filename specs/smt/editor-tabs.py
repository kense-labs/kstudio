"""Run with Python and z3-solver. Symbolic tab counts, up to eight grid groups.

Rotate the grid so group zero is active. Compare editor_groups.rs adjacent_tab
with a flat cyclic sequence, including an empty active group and empty grids.
"""
from z3 import And, If, Int, Or, Solver, unsat


def check(groups, forward, local):
    counts = [Int(f'count{i}') for i in range(groups)]
    index = Int('active')
    solver = Solver()
    solver.add(*(count >= 0 for count in counts))
    solver.add(If(counts[0] == 0, index == -1, And(index >= 0, index < counts[0])))
    total = counts[0] if local else sum(counts)
    # -1 denotes no target. Fold in reverse to choose the first occupied group.
    target = -1
    order = [0] if local else [(i if forward else -i) % groups for i in range(1, groups + 1)]
    for group in reversed(order):
        first = sum(counts[:group])
        edge = first if forward else first + counts[group] - 1
        target = If(counts[group] > 0, edge, target)
    if forward:
        selected = If(index + 1 < counts[0], index + 1, target)
        expected = If(index + 1 < total, index + 1, 0)
    else:
        selected = If(index > 0, index - 1, target)
        expected = If(index > 0, index - 1, total - 1)
    solver.add(Or(selected != If(total == 0, -1, expected), selected >= total))
    if solver.check() != unsat:
        raise AssertionError((groups, forward, local, solver.model()))


for size in range(1, 9):
    for direction in (True, False):
        for group_only in (True, False):
            check(size, direction, group_only)
print('32 tab navigation cases proved, arbitrary nonnegative tab counts')
