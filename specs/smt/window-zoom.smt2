; Run z3 specs/smt/window-zoom.smt2. Expected unsat, unsat, unsat, unsat, unsat, unsat, sat.
; One axis, in exact real arithmetic. Rust tests cover floating point conversion.
(set-logic QF_NRA)
(declare-const zoom Real)
(declare-const otherZoom Real)
(declare-const dpi Real)
(declare-const width Real)
(declare-const logical Real)
(declare-const sourceOrigin Real)
(declare-const targetOrigin Real)
(assert (and (> zoom 0) (> otherZoom 0) (> dpi 0) (> width 0)))
(define-fun viewport () Real (/ width zoom))
(define-fun scale () Real (* dpi zoom))
(define-fun screen () Real (+ sourceOrigin (* logical zoom)))
(define-fun target () Real (/ (- screen targetOrigin) otherZoom))
; Layout fills exactly the device viewport after any resize or DPI change.
(push)
(assert (distinct (* viewport scale) (* width dpi)))
(check-sat)
(pop)
; Device paint and the inverse platform event mapping agree.
(push)
(assert (distinct (/ (/ (* logical scale) dpi) zoom) logical))
(check-sat)
(pop)
; A forwarded drag lands at the same screen position across differently zoomed windows.
(push)
(assert (distinct (+ targetOrigin (* target otherZoom)) screen))
(check-sat)
(pop)
; The Manage button's two rounded edges can change its measured extent
; by at most one point per snapshot. Check one axis at a time.
(declare-const before Real)
(declare-const after Real)
(define-fun rounded ((actual Real) (measured Real)) Bool
  (<= (- actual 1) measured (+ actual 1)))
(define-fun accepted () Bool
  (<= (- (* 1.2 before) 2.25) after (+ (* 1.2 before) 2.25)))
(push)
(assert (and (>= before 24) (rounded width before)))
; A correct 120% extent passes for every permitted rounding.
(push)
(assert (and (rounded (* 1.2 width) after) (not accepted)))
(check-sat)
(pop)
; Applying the saved level twice on restart must also fail.
(push)
(assert (and (rounded (* 1.44 width) after) accepted))
(check-sat)
(pop)
; An unchanged extent cannot pass even if rounding changes on restart.
(assert (and (rounded width after) accepted))
(check-sat)
(pop)
; Negative control. Omitting zoom in the paint scale can leave an uncovered strip.
(assert (> zoom 1))
(assert (< (* viewport dpi) (* width dpi)))
(check-sat)
