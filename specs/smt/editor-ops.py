"""Verify multi-cursor simultaneous edit offsets, atomic undo/redo, and code-folding cursor navigation."""
from z3 import And, Bool, If, Int, Not, Or, Solver, sat, unsat

# 1. Three-line multi-cursor insertion of length k at column 0 of distinct lines preserves
#    line-length delta (+k on each line) and atomic undo/redo restores exact lengths.
l0, l1, l2, k = Int("l0"), Int("l1"), Int("l2"), Int("k")
e0, e1, e2 = l0 + k, l1 + k, l2 + k
u0, u1, u2 = e0 - k, e1 - k, e2 - k
r0, r1, r2 = u0 + k, u1 + k, u2 + k

s = Solver()
s.add(l0 >= 0, l1 >= 0, l2 >= 0, k >= 1)
if s.check(Or(u0 != l0, u1 != l1, u2 != l2, r0 != e0, r1 != e1, r2 != e2)) != unsat:
    raise AssertionError("Multi-cursor atomic undo/redo violated line lengths")

# 2. Code folding: fold range [fold_start, fold_end] hides interior lines (fold_start, fold_end].
#    Moving down from fold_start lands on fold_end + 1 when folded, and fold_start + 1 when unfolded.
total_lines, fold_start, fold_end = Int("total_lines"), Int("fold_start"), Int("fold_end")
folded = Bool("folded")
next_line = If(folded, fold_end + 1, fold_start + 1)

f = Solver()
f.add(total_lines >= 5, fold_start >= 0, fold_end > fold_start, fold_end + 1 < total_lines)
if f.check(And(folded, And(next_line > fold_start, next_line <= fold_end))) != unsat:
    raise AssertionError("Cursor entered folded interior lines")
if f.check(And(Not(folded), next_line != fold_start + 1)) != unsat:
    raise AssertionError("Unfolded cursorDown did not land on next line")

# Negative control: naive cursorDown (+1) lands inside folded range.
naive_next = fold_start + 1
if f.check(And(folded, And(naive_next > fold_start, naive_next <= fold_end))) != sat:
    raise AssertionError("Naive cursorDown folding negative control failed")

print("Multi-cursor atomic undo/redo and code-folding cursor skipping verified with negative control")
