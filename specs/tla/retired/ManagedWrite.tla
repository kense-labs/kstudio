---- MODULE ManagedWrite ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — per-file publication including undo and aborted attempts
\* anchor Done: model-only — per-file publication including undo and aborted attempts
\* anchor approved: port/extensions/studio/plan.js:102-112@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor approved: port/extensions/studio/workflows.js:114-120@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Decide: port/extensions/studio/plan.js:102-112@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Decide: port/extensions/studio/workflows.js:114-120@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor saved: port/extensions/studio/checkpoints.js:88-97@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Save: port/extensions/studio/checkpoints.js:88-97@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor disk: port/extensions/studio/checkpoints.js:51-68@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor held: port/extensions/studio/checkpoints.js:51-68@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Capture: port/extensions/studio/checkpoints.js:51-68@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Publish: port/extensions/studio/checkpoints.js:65-75@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor written: port/extensions/studio/checkpoints.js:65-75@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Restore: port/extensions/studio/checkpoints.js:76-83@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Change: model-only — competing writer replaces or creates an entry
\* anchor lost: model-only — record overwriting a foreign revision
EXTENDS Naturals
CONSTANT N
VARIABLES pc, approved, saved, disk, held, written, lost
vars == <<pc, approved, saved, disk, held, written, lost>>
Vacant == N+1
New == N+2
Init == /\ pc = "review" /\ approved = FALSE /\ saved = FALSE
        /\ disk = 0 /\ held = Vacant /\ written = FALSE /\ lost = FALSE
Decide == /\ pc = "review" /\ approved' \in BOOLEAN
          /\ pc' = IF approved' THEN "save" ELSE "done"
          /\ UNCHANGED <<saved, disk, held, written, lost>>
Save == /\ pc = "save" /\ saved' \in BOOLEAN
        /\ pc' = IF saved' THEN "capture" ELSE "done"
        /\ UNCHANGED <<approved, disk, held, written, lost>>
Change(r) == /\ pc # "done" /\ disk # r /\ disk' = r
             /\ UNCHANGED <<pc, approved, saved, held, written, lost>>
Capture == /\ pc = "capture" /\ held' = disk /\ disk' = Vacant
           /\ pc' = IF disk = 0 THEN "publish" ELSE "restore"
           /\ UNCHANGED <<approved, saved, written, lost>>
Publish == /\ pc = "publish" /\ written' = (disk = Vacant)
           /\ disk' = IF written' THEN New ELSE disk
           /\ pc' = IF written' THEN "done" ELSE "restore"
           /\ lost' = (written' /\ (disk # Vacant \/ held # 0))
           /\ UNCHANGED <<approved, saved, held>>
Restore == /\ pc = "restore" /\ pc' = "done"
           /\ disk' = IF disk = Vacant THEN held ELSE disk
           /\ UNCHANGED <<approved, saved, held, written, lost>>
Done == /\ pc = "done" /\ UNCHANGED vars
Next == \/ Decide \/ Save \/ Capture \/ Publish \/ Restore \/ Done
        \/ \E r \in 1..N : Change(r)
ApprovedWrite == written => (approved /\ saved)
NoClobber == ~lost /\ (pc = "done" /\ held \in 1..N => disk \in 1..N)
====
