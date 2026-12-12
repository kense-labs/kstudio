"""Arithmetic of Model::paste_edits and the final empty caret.

Indent runs use only tabs and spaces, so each code point occupies one byte.
The branch for a surviving suffix applies to multiline paste into existing
indentation with a nonzero adjustment. Rust tests cover tokenization, undo
and the actual selection tracking implementation.
"""
from z3 import And, Bool, If, Ints, Or, Solver, sat, unsat


def check(name, condition, expected=unsat):
    solver = Solver()
    solver.add(condition)
    if solver.check() != expected:
        raise AssertionError(name)


# At the last line, whitespace before the caret came from the clipboard.
# Everything from the caret to the first code character belongs to the suffix.
prefix, old, code, index = Ints("prefix old code index")
caret, reported, shift, tab = Ints("caret reported shift tab")
end = If(caret < reported, caret, reported)
bounds = And(prefix > 0, code > 0, 0 <= caret, caret <= reported,
             caret <= old, shift != 0)
rest = old - end
out = prefix + rest + code
check("safe suffix slice", And(bounds, Or(end < 0, end > old)))
# For each character in the retained suffix, compare its position after
# concatenating prefix + old[end:] + code against the original suffix.
source_index = If(index < prefix + rest, end + index - prefix,
                  old + index - (prefix + rest))
check("only the pasted indentation is discarded",
      And(bounds, prefix <= index, index < out, source_index != caret + index - prefix))
check("suffix length", And(bounds, out - prefix != old + code - caret))
check("old offset double-counts trailing whitespace",
      And(bounds, shift == prefix, caret == 1, old == 1, old + shift != prefix + rest), sat)

# Initial blank lines receive the same signed shift as the first code line.
width, first, last, row = Ints("width first last row")
inside = And(0 <= first, first < row, row <= last, width >= 0, tab > 0)
target = If(width + shift < 0, 0, width + shift)
spaces = Bool("spaces")
tabs = If(spaces, 0, target / tab)
padding = If(spaces, target, target % tab)
# Check concrete tab sizes to keep div/mod arithmetic linear.
for size in (1, 2, 3, 4, 8):
    check("indent width", And(inside, tab == size, tabs * size + padding != target))
    final_blank = And(inside, row == last, width == 0, shift > 0, tab == size)
    previous = If(And(row == last, width == 0), False, True)
    column = If(previous, 0, tabs + padding)
    check("empty terminal caret must move after indentation", And(final_blank, column <= 0))
    check("old line-end affinity stays at column zero", And(final_blank, tabs + padding > 0), sat)

print("Paste suffix bounds and blank-line indent widths checked for spaces and five tab sizes")
