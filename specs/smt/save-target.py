"""Model modal_editor_group.rs with_save_target and virtual save dispatch.

Only single-editor saves are considered. An explicit index is resolved in
the caller's group. An invalid index yields no action. Save All is separate.
"""
from z3 import And, Bools, EnumSort, If, Implies, Not, Or, Solver, Consts, sat, unsat

Editor, (empty, file, settings, preferences, welcome) = EnumSort(
    "Editor", ["empty", "file", "settings", "preferences", "welcome"])
grid, modal, tab = Consts("grid modal tab", Editor)
active, explicit, pending = Bools("modal_active explicit_tab pending_edit")
opened = modal != empty
current = If(active, modal, grid)


def verify(redirect, skip_welcome, expected):
    selected = If(explicit, tab, If(And(redirect, Not(active), opened), modal, current))
    write_file = And(selected != empty, selected != preferences, selected != settings,
                     Or(Not(skip_welcome), selected != welcome))
    flush = And(selected == settings, pending)
    visible = If(opened, modal, grid)
    target = If(explicit, tab, visible)
    solver = Solver()
    solver.add(Implies(active, opened))
    solver.add(Or(selected != target, write_file != (target == file),
                  flush != And(target == settings, pending)))
    if solver.check() != expected:
        raise AssertionError(solver.sexpr())


verify(True, True, unsat)
verify(False, True, sat)
verify(True, False, sat)
print("Save target and virtual editor dispatch proved, both negative controls detected")
