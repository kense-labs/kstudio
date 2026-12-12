---- MODULE PageCapture ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — phases of an attempted top-frame capture
\* anchor Done: model-only — phases of an attempted top-frame capture
\* anchor unsafe: model-only — cancellation, document change, lost access or observed private area
\* anchor Change: model-only — cancellation, document change, lost access or observed private area
\* anchor Arm: port/page-evidence/worker.js:64-70@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Select: port/page-evidence/worker.js:18-46@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Capture: port/page-evidence/worker.js:72-84@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Convert: port/page-evidence/worker.js:85-102@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Preview: port/page-evidence/worker.js:103-116@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor offered: port/page-evidence/worker.js:103-116@cd5461a909e891ba118974eafe9589509f92f5e8
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES pc, unsafe, offered
vars == <<pc, unsafe, offered>>
Reasons == {"cancel","document","access","sensitive","mask"}
Init == /\ pc = "action" /\ unsafe = {} /\ offered = FALSE
Change(r) == /\ pc # "done" /\ Cardinality(unsafe) < N /\ r \notin unsafe
             /\ unsafe' = unsafe \cup {r} /\ UNCHANGED <<pc,offered>>
Arm == /\ pc = "action" /\ pc' = IF "access" \in unsafe THEN "done" ELSE "pick"
       /\ UNCHANGED <<unsafe,offered>>
Select == /\ pc = "pick" /\ pc' = IF unsafe = {} THEN "capture" ELSE "done"
          /\ UNCHANGED <<unsafe,offered>>
Capture == /\ pc = "capture" /\ pc' = IF unsafe = {} THEN "convert" ELSE "done"
           /\ UNCHANGED <<unsafe,offered>>
Convert == /\ pc = "convert" /\ pc' = IF unsafe = {} THEN "preview" ELSE "done"
           /\ UNCHANGED <<unsafe,offered>>
Preview == /\ pc = "preview" /\ offered' = (unsafe = {}) /\ pc' = "done"
           /\ UNCHANGED unsafe
Done == /\ pc = "done" /\ UNCHANGED vars
Next == \/ Arm \/ Select \/ Capture \/ Convert \/ Preview \/ Done
        \/ \E r \in Reasons : Change(r)
PrivatePreview == offered => unsafe = {}
====
