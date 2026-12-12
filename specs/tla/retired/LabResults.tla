---- MODULE LabResults ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — control from source sample to attempted display
\* anchor Done: model-only — control from source sample to attempted display
\* anchor invalid: model-only — observed invalidations at publication checks
\* anchor Change: model-only — observed invalidations at publication checks
\* anchor Sample: port/extensions/studio/workflows.js:179-188@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor expected: port/extensions/studio/lab.js:139-166@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor expected: port/extensions/studio/lab.js:184-197@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor observed: port/extensions/studio/lab.js:139-166@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor observed: port/extensions/studio/lab.js:184-197@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Run: port/extensions/studio/lab.js:139-166@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Run: port/extensions/studio/lab.js:184-197@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Open: port/extensions/studio/documents.js:16-25@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor reported: port/extensions/studio/documents.js:25-30@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor reported: port/extensions/studio/workflows.js:170-188@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Reveal: port/extensions/studio/documents.js:25-30@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Reveal: port/extensions/studio/workflows.js:170-188@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor matched: port/extensions/studio/lab.js:160-166@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor matched: port/extensions/studio/lab.js:193-197@cd5461a909e891ba118974eafe9589509f92f5e8
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES pc, invalid, expected, observed, matched, reported
vars == <<pc, invalid, expected, observed, matched, reported>>
Fields == {"source","tool","authority","generation","project"}
Init == /\ pc = "sample" /\ invalid = {} /\ expected = 0 /\ observed = 0
        /\ matched = FALSE /\ reported = FALSE
Sample == /\ pc = "sample" /\ expected' \in 1..N /\ pc' = "run"
          /\ UNCHANGED <<invalid,observed,matched,reported>>
Change(f) == /\ pc \in {"run","open","verify"} /\ Cardinality(invalid) < N
             /\ f \notin invalid /\ invalid' = invalid \cup {f}
             /\ UNCHANGED <<pc,expected,observed,matched,reported>>
Run == /\ pc = "run" /\ observed' \in 0..N
       /\ matched' = (observed' = expected) /\ pc' = "open"
       /\ UNCHANGED <<invalid,expected,reported>>
Open == /\ pc = "open" /\ pc' = "verify"
        /\ UNCHANGED <<invalid,expected,observed,matched,reported>>
Reveal == /\ pc = "verify" /\ reported' = (invalid = {}) /\ pc' = "done"
          /\ UNCHANGED <<invalid,expected,observed,matched>>
Done == /\ pc = "done" /\ UNCHANGED vars
Next == \/ Sample \/ Run \/ Open \/ Reveal \/ Done
        \/ \E f \in Fields : Change(f)
CurrentLab == reported => invalid = {}
SameDiagnostic == (reported /\ matched) => (expected # 0 /\ observed = expected)
====
