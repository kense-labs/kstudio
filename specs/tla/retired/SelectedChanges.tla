---- MODULE SelectedChanges ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — one review and one attempted undo
\* anchor chosen: port/extensions/studio/parallel.js:212-218@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor invalid: model-only — changes observed before the last validation
\* anchor charged: port/extensions/studio/parallel.js:113-128@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor version: port/extensions/studio/parallel.js:100-111@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor writes: port/extensions/studio/parallel.js:212-224@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor errors: model-only — errors observed at the point of mutation
\* anchor Select: port/extensions/studio/parallel.js:212-217@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Change: model-only — competing modifications before publication
\* anchor Revise: port/extensions/studio/parallel.js:199-211@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Revise: port/extensions/studio/parallel.js:113-154@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Publish: port/extensions/studio/parallel.js:212-224@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Publish: port/extensions/studio/review-parts.js:62-77@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Replay: port/extensions/studio/parallel.js:57-61@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Replay: port/extensions/studio/parallel-board.js:88-96@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Undo: port/extensions/studio/parallel.js:226-236@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Undo: port/extensions/studio/checkpoints.js:91-106@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Done: model-only — final review state
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES pc, chosen, invalid, charged, version, writes, errors
vars == <<pc,chosen,invalid,charged,version,writes,errors>>
Flags == {"source","candidate","range","parent","authority"}
Init == /\ pc="ready" /\ chosen=0 /\ invalid={} /\ charged=0 /\ version=0 /\ writes=0 /\ errors={}
Select(i) == /\ pc="ready" /\ chosen'=i /\ pc'="review"
             /\ UNCHANGED <<invalid,charged,version,writes,errors>>
Change(f) == /\ pc="review" /\ Cardinality(invalid)<N /\ invalid'=invalid \cup {f}
             /\ UNCHANGED <<pc,chosen,charged,version,writes,errors>>
Revise(ok,success) ==
    /\ pc="ready" /\ charged < N /\ ok
    /\ charged'=charged+1 /\ version'=IF success THEN version+1 ELSE version
    /\ errors'=IF ~ok \/ (~success /\ version'#version) THEN errors \cup {"revision"} ELSE errors
    /\ UNCHANGED <<pc,chosen,invalid,writes>>
Publish(i,v,approval) ==
    /\ pc="review"
    /\ LET allowed == i=chosen /\ v=version /\ invalid={} /\ approval
       IN /\ writes'=IF allowed THEN 1 ELSE 0
          /\ errors'=IF writes'=1 /\ (i#chosen \/ v#version \/ invalid#{} \/ ~approval)
                     THEN errors \cup {"publish"} ELSE errors
    /\ pc'=IF writes'=1 THEN "applied" ELSE "done"
    /\ UNCHANGED <<chosen,invalid,charged,version>>
Replay == /\ pc="applied" /\ writes'=IF writes=0 THEN 1 ELSE writes
          /\ UNCHANGED <<pc,chosen,invalid,charged,version,errors>>
Undo(overlap,approved) ==
    /\ pc="applied" /\ pc'="done"
    /\ LET restore == approved /\ ~overlap
       IN errors'=IF restore /\ (overlap \/ ~approved) THEN errors \cup {"undo"} ELSE errors
    /\ UNCHANGED <<chosen,invalid,charged,version,writes>>
Done == /\ pc="done" /\ UNCHANGED vars
Next == \/ Done \/ Replay
        \/ \E i \in 1..2 : Select(i)
        \/ \E f \in Flags : Change(f)
        \/ \E ok \in BOOLEAN, s \in BOOLEAN : Revise(ok,s) \/ Undo(ok,s)
        \/ \E i \in 1..2, v \in 0..N, a \in BOOLEAN : Publish(i,v,a)
OnlySelection == writes<=1 /\ "publish" \notin errors
RevisionAndUndo == version<=charged /\ charged<=N /\ errors \cap {"revision","undo"}={}
====
