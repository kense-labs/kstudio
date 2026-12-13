#!/usr/bin/env python3
"""Formal Z3 verification of KStudio custom installer safety invariants:
1. License agreement gate: installation cannot start unless the user agreed.
2. Hybrid source priority & trust boundary: explicit local > bundled offline > online feed;
   online downloads require HTTPS (or loopback HTTP) and a verified SHA-256 digest before extraction.
3. Atomic swap & rollback: failed replacement restores the previous KStudio bundle (no partial loss).
4. Target directory fallback: writable target -> direct; unwritable system dir -> elevate or user dir.
"""

from z3 import Bool, Int, Implies, And, Or, Not, If, Solver, sat, unsat

# States: 0=Welcome, 1=Installing, 2=Completed, 3=Failed
WELCOME, INSTALLING, COMPLETED, FAILED = 0, 1, 2, 3
# Sources: 0=ExplicitLocal, 1=BundledOffline, 2=OnlineFeed
SRC_EXPLICIT, SRC_BUNDLED, SRC_ONLINE = 0, 1, 2


def prove_unsat(solver: Solver, name: str):
    res = solver.check()
    if res != unsat:
        raise AssertionError(f"{name} violated: {solver.model()}")


def check_agreement_gate():
    agreed = Bool("agreed")
    click_cta = Bool("click_cta")
    next_state = If(And(click_cta, agreed), INSTALLING, WELCOME)
    show_hint = And(click_cta, Not(agreed))

    s = Solver()
    # Property: cannot reach Installing without agreed == True
    s.add(next_state == INSTALLING, Not(agreed))
    prove_unsat(s, "agreement gate")

    # Property: clicking CTA without agreeing shows inline hint
    s2 = Solver()
    s2.add(click_cta, Not(agreed), Not(show_hint))
    prove_unsat(s2, "agreement hint")

    # Negative control: broken gate ignoring `agreed` must be caught
    bad_next = If(click_cta, INSTALLING, WELCOME)
    s_neg = Solver()
    s_neg.add(bad_next == INSTALLING, Not(agreed))
    assert s_neg.check() == sat, "negative control for agreement gate failed"


def check_hybrid_source_and_trust():
    has_explicit = Bool("has_explicit")
    has_bundled = Bool("has_bundled")
    is_https_or_loopback = Bool("is_https_or_loopback")
    sha256_valid = Bool("sha256_valid")

    source = If(has_explicit, SRC_EXPLICIT, If(has_bundled, SRC_BUNDLED, SRC_ONLINE))
    online_allowed = And(is_https_or_loopback, sha256_valid)
    extract_allowed = If(source == SRC_ONLINE, online_allowed, True)

    # Priority: explicit overrides bundled and online
    s1 = Solver()
    s1.add(has_explicit, source != SRC_EXPLICIT)
    prove_unsat(s1, "explicit payload priority")

    # Priority: bundled overrides online when no explicit payload
    s2 = Solver()
    s2.add(Not(has_explicit), has_bundled, source != SRC_BUNDLED)
    prove_unsat(s2, "bundled payload priority")

    # Security: online feed cannot extract without HTTPS/loopback AND valid SHA-256
    s3 = Solver()
    s3.add(source == SRC_ONLINE, extract_allowed, Or(Not(is_https_or_loopback), Not(sha256_valid)))
    prove_unsat(s3, "online trust boundary")

    # Negative control: skipping SHA-256 check on online download must be caught
    bad_extract = If(source == SRC_ONLINE, is_https_or_loopback, True)
    s_neg = Solver()
    s_neg.add(source == SRC_ONLINE, bad_extract, Not(sha256_valid))
    assert s_neg.check() == sat, "negative control for SHA-256 check failed"


def check_atomic_swap_and_fallback():
    # Bundle content version at target: 0=absent, 1=old, 2=new
    had_old = Bool("had_old")
    backup_ok = Bool("backup_ok")
    move_new_ok = Bool("move_new_ok")

    # Model atomic_install_into:
    # - If had_old and !backup_ok: target stays old (1)
    # - If backup_ok (or !had_old) and move_new_ok: target becomes new (2)
    # - If had_old and backup_ok and !move_new_ok: rollback restores old (1)
    # - If !had_old and !move_new_ok: target stays absent (0)
    final_target = If(
        had_old,
        If(Not(backup_ok), 1, If(move_new_ok, 2, 1)),
        If(move_new_ok, 2, 0),
    )

    # Invariant: if an old installation existed, failure NEVER leaves target absent (0)
    s1 = Solver()
    s1.add(had_old, final_target == 0)
    prove_unsat(s1, "atomic swap rollback preserves existing install")

    # Permission fallback model (macOS):
    # target_loc: 0=none/error, 1=/Applications, 2=~/Applications
    sys_writable = Bool("sys_writable")
    can_elevate = Bool("can_elevate")
    elevate_ok = Bool("elevate_ok")
    has_user_fallback = Bool("has_user_fallback")

    chosen = If(
        sys_writable,
        1,
        If(And(can_elevate, elevate_ok), 1, If(has_user_fallback, 2, 0)),
    )
    # Invariant: whenever user fallback exists, install never fails solely due to unwritable /Applications
    s2 = Solver()
    s2.add(has_user_fallback, chosen == 0)
    prove_unsat(s2, "permission fallback availability")

    # Negative control: failing to roll back leaves target absent (0)
    broken_final = If(had_old, If(Not(backup_ok), 1, If(move_new_ok, 2, 0)), If(move_new_ok, 2, 0))
    s_neg = Solver()
    s_neg.add(had_old, broken_final == 0)
    assert s_neg.check() == sat, "negative control for atomic rollback failed"


if __name__ == "__main__":
    check_agreement_gate()
    check_hybrid_source_and_trust()
    check_atomic_swap_and_fallback()
    print("Custom installer agreement gate, hybrid trust boundary, atomic rollback and fallback verified with negative controls")
