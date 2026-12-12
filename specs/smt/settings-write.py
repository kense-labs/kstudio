"""Check the settings input write protocol for arbitrary event sequences.

A draft has one destination (key, target, folder, language). The model treats
the write result and validity as external inputs. Check preservation of the
idle / scheduled / failed correspondence by induction over a single event.
GPUI tests exercise the configuration service and real file writes.
"""
from z3 import And, Bools, Const, EnumSort, If, Ints, Not, Or, Solver, sat, unsat


Phase, (idle, scheduled, failed) = EnumSort("Phase", ["idle", "scheduled", "failed"])
Event, (type_value, timer, save, leave, change_scope) = EnumSort(
    "Event", ["type_value", "timer", "save", "leave", "change_scope"])

phase, event = Const("phase", Phase), Const("event", Event)
pending, armed, valid, writable, success = Bools("pending armed valid writable success")
draft = Ints("draftKey draftTarget draftFolder draftLanguage")
current = Ints("key target folder language")
same = And(*[x == y for x, y in zip(draft, current)])


def corresponds(state, has_input, has_timer):
    return And(has_input == (state != idle), has_timer == (state == scheduled))


def verify(mutation=None):
    # Independent specification. The first attempt can come from Save, a
    # timer, or navigation. Failed attempts need explicit consent to retry.
    leave_input = Or(event == leave, event == change_scope)
    first = And(phase == scheduled, Or(event == timer, event == save, leave_input))
    retry = And(phase == failed, event == save)
    attempt = And(Or(first, retry), same, valid, writable)
    spec = If(event == type_value, scheduled,
              If(leave_input, idle,
                 If(And(phase == failed, event == timer), failed,
                    If(And(attempt, Not(success)), failed, idle))))

    # settings_editor_view.rs: pending Option, timer Option, scope check,
    # take before write, restore on failure, drop on end_setting_edit.
    flush = Or(event == timer, event == change_scope, And(event == leave, mutation != "discard"))
    take = And(pending, Or(event == save, And(flush, Or(armed, mutation == "auto"))))
    matches = And(*[x == y for i, (x, y) in enumerate(zip(draft, current)) if i != mutation])
    write = And(take, matches, valid, writable)
    keep = And(write, Not(success), mutation != "lost")
    remaining = Or(event == type_value, And(Not(leave_input), Or(keep, And(pending, Not(take)))))
    next_timer = Or(event == type_value, And(armed, Not(take), Not(leave_input)))

    solver = Solver()
    solver.add(corresponds(phase, pending, armed))
    solver.add(Or(write != attempt, Not(corresponds(spec, remaining, next_timer))))
    expected = unsat if mutation is None else sat
    if solver.check() != expected:
        raise AssertionError((mutation, solver.sexpr()))


verify()
for control in ["discard", "lost", "auto", 0, 1, 2, 3]:
    verify(control)
print("Settings write and retry transitions checked, all seven negative controls detected")
