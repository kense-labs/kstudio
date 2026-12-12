---- MODULE HostK ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor generation: port/extensions/studio/host-k.js:47-51@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — continuations suspended on compiler, import read, or preview
\* anchor Start: port/extensions/studio/host-k.js:65-75@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Invalidate: port/extensions/studio/host-k.js:49-63@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Compiler: port/extensions/studio/host-k.js:75-92@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor ImportRead: port/extensions/studio/host-k.js:92-95@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Publish: port/extensions/studio/host-k.js:95-110@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor shown: port/extensions/studio/host-k.js:95-110@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor started: model-only — finite number of check requests
\* anchor edits: model-only — finite number of edit and configuration events
\* anchor Done: model-only — all callbacks finished
EXTENDS Naturals
CONSTANTS N, Edits
VARIABLES started, edits, generation, pc, shown
vars == <<started, edits, generation, pc, shown>>
Runs == 1..(N + Edits)
Init == /\ started = 0 /\ edits = 0 /\ generation = 0
        /\ pc = [r \in Runs |-> "idle"] /\ shown = 0

Start ==
    /\ started < N
    /\ started' = started + 1 /\ generation' = generation + 1
    /\ pc' = [pc EXCEPT ![generation'] = "compiler"]
    /\ shown' = 0 /\ UNCHANGED edits
Invalidate ==
    /\ edits < Edits /\ edits' = edits + 1
    /\ generation' = generation + 1 /\ shown' = 0
    /\ UNCHANGED <<started, pc>>

\* Dirty/closed checks may also reject. Consider a saved open document
\* after invalidation, where equality of generations is necessary.
Compiler(r) ==
    /\ pc[r] = "compiler"
    /\ pc' = [pc EXCEPT ![r] = IF r = generation THEN "import" ELSE "idle"]
    /\ UNCHANGED <<started, edits, generation, shown>>
ImportRead(r) ==
    /\ pc[r] = "import"
    /\ pc' = [pc EXCEPT ![r] = IF r = generation THEN "snapshot" ELSE "idle"]
    /\ UNCHANGED <<started, edits, generation, shown>>
\* Snapshot failure enters catch, bypassing the check at line 96.
\* Either way the final check and collection.set run synchronously.
Publish(r) ==
    /\ pc[r] = "snapshot"
    /\ pc' = [pc EXCEPT ![r] = "idle"]
    /\ shown' = IF r = generation THEN r ELSE shown
    /\ UNCHANGED <<started, edits, generation>>
Done == /\ started = N /\ edits = Edits /\ \A r \in Runs : pc[r] = "idle"
        /\ UNCHANGED vars
Next == \/ Start \/ Invalidate
        \/ \E r \in Runs : Compiler(r) \/ ImportRead(r) \/ Publish(r)
        \/ Done

FreshDiagnostics == shown = 0 \/ shown = generation
====
