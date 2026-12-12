---- MODULE ReviewFresh ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor started: port/extensions/studio/review.js:64-68@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Start: port/extensions/studio/review.js:64-68@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — suspended snapshot and check requests for A
\* anchor saved: port/extensions/studio/review.js:71-78@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Capture: port/extensions/studio/review.js:71-78@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Finish: port/extensions/studio/review.js:82-84@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Deliver: port/extensions/studio/review.js:85-97@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor receipt: port/extensions/studio/review.js:85-97@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Edit: model-only — one persistent external edit to either checkout
\* anchor changed: model-only — one persistent external edit to either checkout
\* anchor Review: port/extensions/studio/evidence.js:134-148@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor wrong: model-only — observed stale flags disagree with edit history at sampling
\* anchor Done: model-only — all check callbacks drained
EXTENDS Naturals, TLC
CONSTANT N
VARIABLES started, pc, saved, receipt, changed, wrong
vars == <<started, pc, saved, receipt, changed, wrong>>
Runs == 1..N
Cursor == CHOOSE i \in 0..N : ToString(i) = started
\* A initially has receipt 0. B retains its initial receipt throughout.
Init == /\ started = "0" /\ receipt = "0" /\ changed = "none" /\ wrong = FALSE
        /\ pc = [i \in Runs |-> "idle"] /\ saved = [i \in 0..N |-> FALSE]
Start == /\ Cursor < N
         /\ started' = ToString(Cursor + 1) /\ receipt' = "absent"
         /\ pc' = [pc EXCEPT ![Cursor+1] = "capture"]
         /\ UNCHANGED <<saved, changed, wrong>>
Capture(i) == /\ pc[i] = "capture"
              /\ saved' = [saved EXCEPT ![i] = (changed = "A")]
              /\ pc' = [pc EXCEPT ![i] = "running"]
              /\ UNCHANGED <<started, receipt, changed, wrong>>
Finish(i) == /\ pc[i] = "running"
             /\ pc' = [pc EXCEPT ![i] = "validate"]
             /\ UNCHANGED <<started, saved, receipt, changed, wrong>>
Deliver(i) == /\ pc[i] = "validate"
              /\ pc' = [pc EXCEPT ![i] = "done"]
              /\ receipt' = IF ToString(i) = started /\ saved[i] = (changed = "A") THEN ToString(i) ELSE receipt
              /\ UNCHANGED <<started, saved, changed, wrong>>
Edit == /\ changed = "none" /\ changed' \in {"A", "B"}
        /\ UNCHANGED <<started, pc, saved, receipt, wrong>>
Review == /\ receipt # "absent"
          /\ LET staleA == saved[Cursor] # (changed = "A")
                 staleB == changed = "B"
             IN wrong' = (wrong \/ staleA # (changed = "A" /\ ~saved[Cursor])
                                \/ staleB # (changed = "B"))
          /\ UNCHANGED <<started, pc, saved, receipt, changed>>
Done == /\ \A i \in Runs : pc[i] = "done"
        /\ UNCHANGED vars
Next == \/ Start \/ Edit \/ Review \/ Done
        \/ \E i \in Runs : Capture(i) \/ Finish(i) \/ Deliver(i)
FreshResults == (receipt = "absent" \/ receipt = started) /\ ~wrong
====
