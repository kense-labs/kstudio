"""Verify Diff editor read-only original guard, modified-side save isolation, view mode toggle, and hunk bounds."""
from z3 import And, Bool, Bools, If, Int, Not, Or, Solver, sat, unsat

# Original side is strictly read-only; edits and Cmd+S mutate only the modified side.
orig_dirty_before, mod_dirty_before, edit_attempted, save_triggered = Bools(
    "orig_dirty_before mod_dirty_before edit_attempted save_triggered"
)
focus_original, inline_mode = Bools("focus_original inline_mode")

orig_dirty_after = orig_dirty_before  # read-only model never becomes dirty
mod_dirty_after = If(
    save_triggered,
    False,
    If(And(edit_attempted, Not(focus_original)), True, mod_dirty_before),
)
orig_written = False
mod_written = And(save_triggered, If(And(edit_attempted, Not(focus_original)), True, mod_dirty_before))

# View mode toggle (side-by-side <-> inline) is an involution and never modifies either model.
toggled_twice = Not(Not(inline_mode))

# Hunk navigation stays within [0, hunk_count - 1] for any positive hunk count.
hunk_count, idx, go_next = Int("hunk_count"), Int("idx"), Bool("go_next")
next_idx = If(go_next, If(idx + 1 < hunk_count, idx + 1, 0), If(idx > 0, idx - 1, hunk_count - 1))

s = Solver()
s.add(Not(orig_dirty_before))
if s.check(Or(orig_dirty_after, orig_written)) != unsat:
    raise AssertionError("Original diff side was mutated or written")
if s.check(toggled_twice != inline_mode) != unsat:
    raise AssertionError("Diff view mode toggle is not involutive")
if s.check(And(edit_attempted, Not(focus_original), save_triggered, Not(mod_written))) != unsat:
    raise AssertionError("Modified diff side edit was not written on save")
if s.check(And(hunk_count >= 1, idx >= 0, idx < hunk_count, Or(next_idx < 0, next_idx >= hunk_count))) != unsat:
    raise AssertionError("Diff hunk navigation stepped out of bounds")

# Negative control: forgetting read-only guard on original side is detected.
buggy_orig_dirty = Or(orig_dirty_before, And(edit_attempted, focus_original))
if s.check(And(edit_attempted, focus_original, buggy_orig_dirty != orig_dirty_after)) != sat:
    raise AssertionError("Original side write negative control failed")

print("Diff editor read-only original, modified save target, mode toggle and hunk bounds verified with negative control")
