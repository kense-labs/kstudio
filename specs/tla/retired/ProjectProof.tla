---- MODULE ProjectProof ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor mode: port/extensions/studio/project.js:65-78@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor mode: port/extensions/studio/project.js:188-216@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — asynchronous inspection or evidence association
\* anchor changes: model-only — external replacement or change to sampled fields
\* anchor Change: model-only — external replacement or change to sampled fields
\* anchor Open: port/extensions/studio/documents.js:17-29@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Check: port/extensions/studio/inspection.js:26-44@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Check: port/extensions/studio/project.js:212-216@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Publish: port/extensions/studio/project.js:76-78@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Publish: port/extensions/studio/project.js:206-216@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Publish: port/extensions/studio/documents.js:25-29@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor released: model-only — evidence at final validation, not edits after display
\* anchor Done: model-only — report displayed or abandoned
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES mode, pc, changes, released
vars == <<mode, pc, changes, released>>
Git == {"identity", "branch", "head", "index"}
Output == {"digest", "receipt", "dirty"}
Init == /\ mode \in {"risk","output"} /\ pc = "sample"
        /\ changes = {} /\ released = FALSE
Change(f) == /\ pc # "done" /\ Cardinality(changes) < N
             /\ f \notin changes /\ changes' = changes \cup {f}
             /\ UNCHANGED <<pc, mode, released>>
Check == /\ pc = "sample"
         /\ pc' = IF changes \cap Git = {} /\ (mode = "risk" \/ changes \cap Output = {})
                  THEN "open" ELSE "done"
         /\ UNCHANGED <<changes, mode, released>>
Open == /\ pc = "open" /\ pc' = "verify"
        /\ UNCHANGED <<mode, changes, released>>
Publish == /\ pc = "verify" /\ pc' = "done"
           /\ released' = (changes \cap Git = {}
                           /\ (mode = "risk" \/ changes \cap Output = {}))
           /\ UNCHANGED <<mode, changes>>
Done == /\ pc = "done" /\ UNCHANGED vars
Next == \/ Check \/ Open \/ Publish \/ Done
        \/ \E f \in Git \cup Output : Change(f)
StableInspection == (released /\ mode = "risk") => changes \cap Git = {}
BoundOutput == (released /\ mode = "output") => changes = {}
====
