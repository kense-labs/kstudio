---- MODULE PanelReads ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor phase: model-only — overlapping sidebar summary reads, delivered at most once
\* anchor Done: model-only — overlapping sidebar summary reads, delivered at most once
\* anchor Start: port/extensions/studio/panel-state.js:39-43@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor generation: port/extensions/studio/panel-state.js:39-43@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Clear: port/extensions/studio/panel-state.js:35-38@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Clear: port/extensions/studio/panels.js:72-79@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor live: port/extensions/studio/panels.js:67-70@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor live: port/extensions/studio/panels.js:254-260@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Invalidate: port/extensions/studio/panels.js:67-70@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Invalidate: port/extensions/studio/panels.js:254-260@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Finish: port/extensions/studio/panel-state.js:43-46@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Finish: port/extensions/studio/panels.js:43-70@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor visible: port/extensions/studio/panel-state.js:43-46@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor visible: port/extensions/studio/panels.js:43-70@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor stale: model-only — records publishing stale state at delivery time
EXTENDS Naturals
CONSTANT N
VARIABLES phase, generation, live, visible, stale
vars == <<phase, generation, live, visible, stale>>
Init == /\ phase = [i \in 1..N |-> "idle"] /\ generation = 0
        /\ live = TRUE /\ visible = 0 /\ stale = FALSE
Start(i) == /\ live /\ i = generation + 1
            /\ phase' = [phase EXCEPT ![i] = "reading"]
            /\ generation' = i /\ UNCHANGED <<live,visible,stale>>
Clear == /\ generation < N /\ generation' = generation + 1
         /\ visible' = 0 /\ UNCHANGED <<phase,live,stale>>
Invalidate == /\ live /\ live' = FALSE
              /\ UNCHANGED <<phase,generation,visible,stale>>
Finish(i) ==
    /\ phase[i] = "reading"
    /\ phase' = [phase EXCEPT ![i] = "done"]
    /\ LET deliver == i = generation /\ live
       IN /\ visible' = IF deliver THEN i ELSE visible
          /\ stale' = (stale \/ (deliver /\ (i # generation \/ ~live)))
    /\ UNCHANGED <<generation,live>>
Done == /\ (generation = N \/ ~live) /\ \A i \in 1..N : phase[i] # "reading"
        /\ UNCHANGED vars
Next == \/ Clear \/ Invalidate \/ Done
        \/ \E i \in 1..N : Start(i) \/ Finish(i)
FreshSummary == ~stale
====
