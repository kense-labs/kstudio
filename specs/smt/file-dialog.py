"""Check the macOS format picker model against its layout and selection requirements.

The input width is AppKit's intrinsic measurement in points. The panel and
popup dimensions are modeled here, actual accessibility bounds are checked by
studio-desktop-check.py --save-as. This model does not simulate NSSavePanel.
"""
from z3 import And, Bools, If, Not, Or, Reals, Solver, ToInt, sat, unsat

label, intrinsic = Reals("label intrinsic")
label_right = -ToInt(-label)
popup_width = -ToInt(-intrinsic)
width = If(popup_width < 180, 180, If(popup_width > 280, 280, popup_width))


def layout_error(x):
    accessory = x + width
    return Or(x < label + 8, width < 180, width > 280, accessory < label + width + 8)


geometry = Solver()
geometry.add(label > 0, intrinsic > 0)
if geometry.check(layout_error(label_right + 8)) != unsat or geometry.check(layout_error(50)) != sat:
    raise AssertionError("Format label overlap or fixed-width control not detected")

# None is an unrestricted filter. A valid selection replaces both the types
# and allowsOtherFileTypes, regardless of the previous selection.
valid, previous_any, selected_any, matches = Bools("valid previous_any selected_any matches")
expected = If(valid, Or(selected_any, matches), Or(previous_any, matches))
allowed = If(valid, selected_any, previous_any)
stale = If(And(valid, selected_any), True, previous_any)
selection = Solver()
if selection.check(Or(allowed, matches) != expected) != unsat:
    raise AssertionError("File filter depends on a previous selection")
if selection.check(And(valid, previous_any, Not(selected_any), Or(stale, matches) != expected)) != sat:
    raise AssertionError("Stale All Files control was not detected")

# Sheet target selection (file_dialog/macos.rs `select_sheet_window`): prefer keyWindow,
# then mainWindow, then frontmost visible non-minimized main-capable ordered window so
# background/accessory mode attaches the dialog as a sheet instead of a detached panel.
has_key, has_main, ordered_visible, ordered_minimized, ordered_can_main = Bools(
    "has_key has_main ordered_visible ordered_minimized ordered_can_main"
)
ordered_eligible = And(ordered_visible, Not(ordered_minimized), ordered_can_main)
attaches_sheet = Or(has_key, has_main, ordered_eligible)
legacy_attaches = Or(has_key, has_main)

sheet = Solver()
if sheet.check(And(Not(has_key), Not(has_main), ordered_eligible, Not(attaches_sheet))) != unsat:
    raise AssertionError("Visible main-capable window in background mode did not attach sheet")
if sheet.check(And(Not(has_key), Not(has_main), Not(ordered_eligible), attaches_sheet)) != unsat:
    raise AssertionError("Ineligible window attached a sheet")
if sheet.check(And(Not(has_key), Not(has_main), ordered_eligible, Not(legacy_attaches))) != sat:
    raise AssertionError("Legacy keyWindow/mainWindow-only negative control failed")

print("Format picker gap, width bounds, file type transitions and sheet parent selection verified with negative controls")
