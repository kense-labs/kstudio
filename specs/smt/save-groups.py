"""Bounded split-editor save model. Slots are ordered by group recency.
Each slot says whether this resource is open in the corresponding group.
"""
from z3 import And, Bool, Bools, If, Not, Or, Solver, Sum, sat, unsat

views = [Bool(f"open_{i}") for i in range(4)]
dirty, draft, include, explicit = Bools("dirty draft include explicit")
written, same_source, same_version, same_target = Bools("written same_source same_version same_target")


def check(fault=None):
    eligible = Or(explicit, And(dirty, Or(Not(draft), include, fault == "include")))
    routes = []
    for i, view in enumerate(views):
        reachable = i == 0 or fault != "active"
        routes.append(And(view, reachable, eligible, Or(fault == "duplicate", Not(Or(*views[:i])))))
    commit = And(Or(*routes), written, same_source, Or(same_version, fault == "stale"), same_target)
    replaced = [And(view, commit, Or(route, And(draft, fault != "single")))
                for view, route in zip(views, routes)]

    needed = And(Or(*views), Or(explicit, And(dirty, Not(And(draft, Not(include))))))
    bad = [Sum([If(route, 1, 0) for route in routes]) != If(needed, 1, 0)]
    for i, view in enumerate(views):
        first = And(view, *[Not(prev) for prev in views[:i]])
        expected = And(needed, written, same_source, same_version, same_target, If(draft, view, first))
        bad.extend([And(routes[i], Not(first)), replaced[i] != expected])
    solver = Solver()
    solver.add(Or(*bad))
    if solver.check() != (sat if fault else unsat):
        raise AssertionError(fault or solver.sexpr())


check()
for mutation in ("active", "include", "duplicate", "single", "stale"):
    check(mutation)
print("Four-group save model passed, five negative controls detected")
