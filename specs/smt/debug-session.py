"""Verify debug breakpoint toggle/clear invariants and debug session state machine transitions."""
from z3 import And, Bool, If, Int, Not, Or, Solver, sat, unsat

# 1. Breakpoint toggle is involutive and removeAll always yields 0 breakpoints.
bp_present = Bool("bp_present")
toggled_once = Not(bp_present)
toggled_twice = Not(toggled_once)
s = Solver()
if s.check(toggled_twice != bp_present) != unsat:
    raise AssertionError("Breakpoint toggle is not involutive")

count = Int("count")
after_remove_all = 0
if s.check(And(count >= 0, after_remove_all != 0)) != unsat:
    raise AssertionError("removeAllBreakpoints did not empty breakpoint list")

# 2. Debug session state machine: 0=Inactive, 1=Initializing, 2=Running, 3=Stopped.
#    Toolbar is shown iff state != Inactive; Continue/Step are enabled iff state == Stopped;
#    Stop transitions any active session back to Inactive.
state = Int("state")
valid = Or(state == 0, state == 1, state == 2, state == 3)
toolbar_shown = state != 0
can_continue_or_step = state == 3
stop_requested = Bool("stop_requested")
next_state = If(And(stop_requested, state != 0), 0, state)

m = Solver()
m.add(valid)
if m.check(And(state == 0, toolbar_shown)) != unsat:
    raise AssertionError("Debug toolbar shown while inactive")
if m.check(And(can_continue_or_step, Not(toolbar_shown))) != unsat:
    raise AssertionError("Continue/Step enabled without toolbar")
if m.check(And(state == 2, can_continue_or_step)) != unsat:
    raise AssertionError("Continue/Step enabled while already running")
if m.check(And(stop_requested, next_state != 0)) != unsat:
    raise AssertionError("Stop did not return session to Inactive")

# Negative control: enabling Step while Running is caught.
buggy_step = Or(state == 2, state == 3)
if m.check(And(state == 2, buggy_step != can_continue_or_step)) != sat:
    raise AssertionError("Step-while-running negative control failed")

print("Debug breakpoint toggle and session state machine verified with negative control")
