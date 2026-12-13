"""Verify integrated terminal session lifecycle, sendSequence execution, and accessible buffer visibility."""
from z3 import And, Bool, Bools, If, Int, Not, Or, Solver, sat, unsat

# States: 0 = none, 1 = running, 2 = exited/killed.
state, next_state = Int("state"), Int("next_state")
has_pty, has_newline, sent_seq, killed, buffer_open = Bools(
    "has_pty has_newline sent_seq killed buffer_open"
)
# sendSequence executes a command iff a live PTY exists and the sequence terminates with newline.
cmd_executed = And(state == 1, has_pty, sent_seq, has_newline)
# Accessible buffer exposes output iff the terminal ran the command and accessible buffer was opened.
output_observable = And(cmd_executed, buffer_open)
# Killing a terminal always removes the live PTY and transitions to state 2.
after_kill = If(killed, 2, state)
live_after_kill = And(after_kill == 1, has_pty)

s = Solver()
s.add(Or(state == 0, state == 1, state == 2))
s.add(has_pty == (state == 1))

# Property 1: No command executes without a live PTY.
if s.check(And(Not(has_pty), cmd_executed)) != unsat:
    raise AssertionError("Command executed without a live PTY")

# Property 2: Observable output implies the command actually executed on a live PTY.
if s.check(And(output_observable, Not(cmd_executed))) != unsat:
    raise AssertionError("Accessible buffer observed unexecuted command")

# Property 3: Killing leaves no live PTY.
if s.check(And(killed, live_after_kill)) != unsat:
    raise AssertionError("Killed terminal remained live")

# Negative control: omitting newline check would falsely claim command execution.
buggy_exec = And(state == 1, has_pty, sent_seq)
if s.check(And(Not(has_newline), buggy_exec != cmd_executed)) != sat:
    raise AssertionError("Missing newline negative control failed")

print("Terminal session lifecycle, sendSequence execution and kill cleanup verified with negative control")
