"""Check text_files.rs Stat::can_reuse, write_text_file and reload_model.

Each integer content identity denotes the bytes of one stable snapshot.
Digests distinguish different contents. Validation and the following write
are modeled without an intervening writer. An explicit counterexample below
covers providers that mask all changes even with precise-looking timestamps.
"""
from z3 import And, Bools, Function, IntSort, Ints, Not, Or, Solver, sat, unsat


def check(name, condition, expected=unsat):
    solver = Solver()
    solver.add(condition)
    if solver.check() != expected:
        raise AssertionError(f"{name}: {solver.sexpr()}")


base, disk, output = Ints("base disk output")
size = Function("size", IntSort(), IntSort())
device, inode, modified, changed, nanos = Ints("device inode modified changed nanos")
new_device, new_inode, new_modified, new_changed, new_nanos = Ints("new_device new_inode new_modified new_changed new_nanos")
has_unix_stat, configured, explicit, dirty = Bools("has_unix_stat configured explicit dirty")
same_metadata = And(modified == new_modified, size(base) == size(disk))
same_identity = And(device == new_device, inode == new_inode)
same_change = And(changed == new_changed, nanos == new_nanos)
precise = And(has_unix_stat, nanos % 1_000_000 != 0)
reuse = And(same_metadata, same_identity, same_change, precise)
size_reject = And(size(disk) != size(base), size(disk) != size(output))
content_reject = And(disk != base, disk != output)
protect = Not(Or(configured, explicit))
reject = And(protect, Not(reuse), Or(size_reject, content_reject))
reload_model = And(Not(dirty), Not(reuse), disk != base)
external = And(same_metadata, content_reject, protect)

for signal in (Not(same_identity), Not(same_change), Not(precise)):
    check("preserved mtime cannot bypass save guard", And(external, signal, Not(reject)))
    check("clean model refreshes", And(external, signal, Not(dirty), Not(reload_model)))
    check("observable case reachable", And(external, signal, reject, reload_model), sat)
check("dirty buffer cannot reload", And(dirty, reload_model))
check("touch does not reload or block saving", And(disk == base, Or(reject, reload_model)))
check("already saved bytes cause no conflict", And(output == disk, reject))
check("explicit overwrite", And(Or(explicit, configured), reject))
check("unchanged precise file avoids reread", And(reuse, disk == base), sat)
check("legacy mtime and size miss a replaced inode", And(external, Not(same_identity), same_metadata), sat)
check("unobservable rewrite is outside the guarantee", And(external, reuse, Not(reject)), sat)
print("File identity, preserved mtime, save and reload guards verified with unobservable rewrite control")
