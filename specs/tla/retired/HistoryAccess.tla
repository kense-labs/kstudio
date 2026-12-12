---- MODULE HistoryAccess ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor generation: port/extensions/studio/project.js:22-29@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Begin: port/extensions/studio/project.js:22-29@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor grant: port/extensions/studio/project.js:12-28@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor grant: port/extensions/studio/project.js:156-162@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Cancel: port/extensions/studio/project.js:12-28@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Cancel: port/extensions/studio/project.js:156-162@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — each query suspended during IO or selection
\* anchor same: port/extensions/studio/history.js:16-31@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor body: port/extensions/studio/project.js:146-151@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Load: port/extensions/studio/history.js:43-61@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Pick: port/extensions/studio/project.js:162-169@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Open: port/extensions/studio/project.js:169-172@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Show: port/extensions/studio/documents.js:17-30@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor violation: model-only — ghost records a result dispatched after losing its grant
\* anchor leak: model-only — ghost records a foreign result or text without consent
\* anchor Done: model-only — all search requests settled
EXTENDS Naturals
CONSTANT N
VARIABLES generation, grant, pc, same, body, violation, leak
vars == <<generation, grant, pc, same, body, violation, leak>>
Ids == 1..N
Init == /\ generation = 0 /\ grant = TRUE
        /\ pc = [i \in Ids |-> "idle"] /\ same \in BOOLEAN /\ body \in BOOLEAN
        /\ violation = FALSE /\ leak = FALSE
Begin == /\ generation < N
         /\ generation' = generation + 1 /\ grant' = TRUE
         /\ pc' = [pc EXCEPT ![generation + 1] = "read"]
         /\ UNCHANGED <<same, body, violation, leak>>
Cancel == /\ grant /\ grant' = FALSE
          /\ UNCHANGED <<generation, pc, same, body, violation, leak>>
Active(i) == grant /\ i = generation
Load(i) == /\ pc[i] = "read"
           /\ pc' = [pc EXCEPT ![i] = IF same /\ Active(i) THEN "picker" ELSE "done"]
           /\ UNCHANGED <<generation, grant, same, body, violation, leak>>
Pick(i) == /\ pc[i] = "picker"
           /\ pc' = [pc EXCEPT ![i] = IF Active(i) THEN "validate" ELSE "done"]
           /\ leak' = (leak \/ (Active(i) /\ ~same))
           /\ UNCHANGED <<generation, grant, same, body, violation>>
Open(i) == /\ pc[i] = "validate"
           /\ pc' = [pc EXCEPT ![i] = IF Active(i) THEN "reveal" ELSE "done"]
           /\ UNCHANGED <<generation, grant, same, body, violation, leak>>
Show(i) == /\ pc[i] = "reveal"
           /\ pc' = [pc EXCEPT ![i] = "done"]
           /\ LET dispatch == Active(i)
                  excerpt == body
              IN /\ violation' = (violation \/ (dispatch /\ (~grant \/ i # generation)))
                 /\ leak' = (leak \/ (dispatch /\ (~same \/ (excerpt /\ ~body))))
           /\ UNCHANGED <<generation, grant, same, body>>
Done == /\ \A i \in Ids : pc[i] = "done"
        /\ UNCHANGED vars
Next == \/ Begin \/ Cancel \/ Done
        \/ \E i \in Ids : Load(i) \/ Pick(i) \/ Open(i) \/ Show(i)
LiveSearch == ~violation
ScopedText == ~leak
====
