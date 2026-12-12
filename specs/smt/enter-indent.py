"""Local Enter decisions over preclassified tokens. TextMate is exercised in Rust."""
from z3 import And, Bool, If, Ints, Not, Or, Solver, sat, unsat


def prove(label, formula, expected=unsat):
    solver = Solver()
    solver.add(formula)
    if solver.check() != expected:
        raise AssertionError(label)


# Scan from right to left. A parenthesis in a comment or literal contributes
# nothing. While scanning a signature, the suffix still has unmatched closes.
depth, opens, closes, kind, used, amount = Ints("depth opens closes kind used amount")
code = Bool("code")
valid = And(opens >= 0, closes > opens, depth == closes - opens,
            used >= depth, amount > 0, used + amount <= 8192, -1 <= kind, kind <= 1)
step = If(code, kind, 0)
new_depth = depth + step
balance = closes + If(And(code, kind == 1), 1, 0) - opens - If(And(code, kind == -1), 1, 0)
prove("suffix balance and byte bound", And(valid, Or(new_depth != balance, new_depth < 0,
                                                   new_depth > used + amount)))
prove("only an outer code opener completes the pair",
      And(valid, (new_depth == 0) != And(code, depth == 1, kind == -1)))
prove("unfiltered literal would stop early", And(valid, Not(code), depth + kind == 0, new_depth > 0), sat)

# A right-to-left search keeps the first boundary it encounters. Compare
# with applying the same suffix to an arbitrary preformatted starting state.
# 0 = no boundary, 1 = opening tag, 2 = closing tag.
suffix, older = Ints("suffix older")
inside = Bool("inside")


def apply(tag, state):
    return If(tag == 0, state, tag == 1)


tags = And(0 <= suffix, suffix <= 2, 0 <= older, older <= 2)
nearest = If(suffix == 0, older, suffix)
prove("empty suffix", apply(0, inside) != inside)
prove("prepend older tag", And(tags, apply(nearest, inside) != apply(suffix, apply(older, inside))))
prove("older open cannot override newer close", And(tags, suffix == 2, apply(nearest, inside)))
prove("forward first-match control", And(tags, older == 1, suffix == 2, apply(older, inside) != apply(nearest, inside)), sat)

line, row = Ints("line row")
lower = If(line < 63, 0, line - 63)
prove("local lookup window", And(line >= 0, lower <= row, row <= line,
                                 Or(row < 0, line - row >= 64)))
print("Enter suffix balance, nearest HTML boundary and local lookup bounds verified")
