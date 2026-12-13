"""Model menubar.rs native menu click vs keyboard accelerator dispatch.

Verifies upstream menubar.ts `createMenuItem` / `runActionInRenderer` parity:
- A keyboard accelerator with an open window dispatches through KeybindingService
  so user `args`, `when` clauses, overrides and troubleshooting logs apply.
- A menu click (or Return/Space confirming a highlighted item while a menu is open)
  executes the menu command directly with `{ from: 'menu' }`.
- Windowless app-level actions (`quit`, `newWindow`, or opening an empty window)
  still run when no window is open.
"""
from z3 import And, Bool, Not, Or, Solver, sat, unsat


def check(name, condition, expected=unsat):
    solver = Solver()
    solver.add(condition)
    if solver.check() != expected:
        raise AssertionError((name, solver.sexpr()))


has_accelerator = Bool("has_accelerator")
key_down = Bool("key_down")
mods_match = Bool("mods_match")
is_return_or_space = Bool("is_return_or_space")
accelerator_is_return_or_space = Bool("accelerator_is_return_or_space")
has_window = Bool("has_window")
user_has_args = Bool("user_has_args")
when_matches = Bool("when_matches")
is_quit = Bool("is_quit")

# Matching rule in event_matches_accelerator + menu_accelerator_keystroke.
triggered_by_accel = And(
    has_accelerator,
    key_down,
    mods_match,
    Or(Not(is_return_or_space), accelerator_is_return_or_space),
)
# Naive rule that only checks NSEventType::KeyDown (negative control).
naive_triggered = And(has_accelerator, key_down)

# Fixed dispatch: accelerator with open window routes to Window::dispatch_keystroke.
routes_to_keybinding_service = And(has_window, triggered_by_accel)
runs_direct_menu_command = And(has_window, Not(triggered_by_accel))
runs_windowless_fallback = Not(has_window)

# Legacy behavior: always called run_menu_command directly.
legacy_runs_direct_menu = has_window

# Effects of each path.
# KeybindingService evaluates `when_matches` before invoking and carries user args + log receipt.
kb_invoked = And(routes_to_keybinding_service, when_matches)
preserves_user_args = Or(Not(user_has_args), Not(kb_invoked), routes_to_keybinding_service)
logs_keybinding_receipt = routes_to_keybinding_service

# 1. Partition: exactly one dispatch outcome holds.
check("no double dispatch", Or(
    And(routes_to_keybinding_service, runs_direct_menu_command),
    And(routes_to_keybinding_service, runs_windowless_fallback),
    And(runs_direct_menu_command, runs_windowless_fallback),
))
check("always dispatched", Not(Or(routes_to_keybinding_service, runs_direct_menu_command, runs_windowless_fallback)))

# 2. Real keyboard accelerator on an open window always routes through KeybindingService,
# preserving user args, respecting `when`, and logging troubleshooting receipts.
check("accelerator never drops user args", And(has_window, triggered_by_accel, user_has_args, Not(preserves_user_args)))
check("accelerator always logs receipt", And(has_window, triggered_by_accel, Not(logs_keybinding_receipt)))
check("accelerator never invokes when false", And(has_window, triggered_by_accel, Not(when_matches), Or(kb_invoked, runs_direct_menu_command)))

# 3. Negative control: legacy direct menu dispatch ignores `when` and drops user args.
check("legacy bypasses when and drops user args", And(has_window, triggered_by_accel, user_has_args, Not(when_matches), legacy_runs_direct_menu), sat)

# 4. Menu click (not key_down) never routes to keybinding service.
check("mouse click always runs direct menu command", And(has_window, Not(key_down), Not(runs_direct_menu_command)))

# 5. Menu Return/Space confirmation for non-Enter/Space accelerator runs direct menu command.
menu_return_confirm = And(has_window, has_accelerator, key_down, mods_match, is_return_or_space, Not(accelerator_is_return_or_space))
check("menu return confirmation is not hijacked as accelerator", And(menu_return_confirm, routes_to_keybinding_service))
check("naive KeyDown check misclassifies menu return", And(menu_return_confirm, naive_triggered), sat)

# 6. Windowless Cmd+Q still reaches windowless fallback.
check("windowless quit reachable", And(Not(has_window), is_quit, triggered_by_accel, runs_windowless_fallback), sat)

print("Menubar accelerator vs menu click dispatch proved, both negative controls detected")
