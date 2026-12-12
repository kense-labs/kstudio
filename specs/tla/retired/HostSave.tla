---- MODULE HostSave ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — one pending request per editor
\* anchor remaining: model-only — lost acknowledgement replays identical input
\* anchor Retry: model-only — lost acknowledgement replays identical input
\* anchor owner: port/tools/studio-editor.py:154-155@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Lock: port/tools/studio-editor.py:154-155@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor original: port/tools/studio-editor.py:156@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor disk: port/tools/studio-editor.py:156-168@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Read: port/tools/studio-editor.py:156-168@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Recheck: port/tools/studio-editor.py:102-105@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Replace: port/tools/studio-editor.py:106-114@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor counts: model-only — successful link publications by editor
\* anchor lost: model-only — a replacement overwrote an external file
\* anchor External: model-only — independent editor ignores the directory lock
\* anchor Release: port/tools/studio-editor.py:180-183@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Done: model-only — all requests completed
\* anchor Capture: port/tools/studio-editor.py:96-100@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor held: port/tools/studio-editor.py:99-102@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Restore: port/tools/studio-editor.py:122-129@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Interrupt: port/tools/studio-editor.py:122-129@cd5461a909e891ba118974eafe9589509f92f5e8
EXTENDS Naturals, FiniteSets
CONSTANTS N, Retries
Editors == 1..N
Other == N + 1
Vacant == N + 2
VARIABLES pc, remaining, owner, disk, counts, lost, original, held
vars == <<pc, remaining, owner, disk, counts, lost, original, held>>

\* All editors expect content 0 and submit distinct content w. A single
\* external writer can install new content Other at any time.
Init == /\ pc = [w \in Editors |-> "wait"]
        /\ remaining = [w \in Editors |-> Retries]
        /\ owner = 0 /\ disk = 0 /\ original = 0 /\ held = Vacant
        /\ counts = [w \in Editors |-> 0] /\ lost = FALSE
Lock(w) ==
    /\ pc[w] = "wait" /\ owner = 0 /\ owner' = w
    /\ pc' = [pc EXCEPT ![w] = "read"]
    /\ UNCHANGED <<remaining, disk, counts, lost, original, held>>
Read(w) ==
    /\ pc[w] = "read"
    /\ pc' = [pc EXCEPT ![w] = IF disk = w THEN "release"
                               ELSE IF disk = 0 THEN "capture" ELSE "release"]
    /\ original' = disk
    /\ UNCHANGED <<owner, remaining, disk, counts, lost, held>>
Capture(w) ==
    /\ pc[w] = "capture"
    /\ held' = disk /\ disk' = Vacant
    /\ pc' = [pc EXCEPT ![w] = "stage"]
    /\ UNCHANGED <<owner, remaining, counts, lost, original>>
Recheck(w) ==
    /\ pc[w] = "stage"
    /\ pc' = [pc EXCEPT ![w] = IF held = original THEN "replace" ELSE "restore"]
    /\ UNCHANGED <<owner, remaining, disk, counts, lost, original, held>>
Interrupt(w) ==
    /\ pc[w] \in {"stage", "replace"}
    /\ pc' = [pc EXCEPT ![w] = "restore"]
    /\ UNCHANGED <<owner, remaining, disk, counts, lost, original, held>>
Restore(w) ==
    /\ pc[w] = "restore"
    /\ disk' = IF disk = Vacant THEN held ELSE disk
    /\ lost' = (lost \/ (disk = Other /\ disk' # Other))
    /\ held' = Vacant /\ pc' = [pc EXCEPT ![w] = "release"]
    /\ UNCHANGED <<owner, remaining, counts, original>>
Replace(w) ==
    /\ pc[w] = "replace"
    /\ LET install == disk = Vacant IN
        /\ counts' = IF install THEN [counts EXCEPT ![w] = @ + 1] ELSE counts
        /\ disk' = IF install THEN w ELSE disk
    /\ lost' = (lost \/ ((disk = Other \/ held = Other) /\ disk' # Other))
    /\ held' = Vacant /\ pc' = [pc EXCEPT ![w] = "release"]
    /\ UNCHANGED <<owner, remaining, original>>
Release(w) ==
    /\ pc[w] = "release" /\ owner = w /\ owner' = 0
    /\ pc' = [pc EXCEPT ![w] = "done"]
    /\ UNCHANGED <<remaining, disk, counts, lost, original, held>>
Retry(w) ==
    /\ pc[w] = "done" /\ remaining[w] > 0
    /\ remaining' = [remaining EXCEPT ![w] = @ - 1]
    /\ pc' = [pc EXCEPT ![w] = "wait"]
    /\ UNCHANGED <<owner, disk, counts, lost, original, held>>
External ==
    /\ disk # Other /\ held # Other /\ ~lost /\ disk' = Other
    /\ UNCHANGED <<owner, pc, remaining, counts, lost, original, held>>
Done == /\ \A w \in Editors : pc[w] = "done"
        /\ UNCHANGED vars
Next == \/ \E w \in Editors : Lock(w) \/ Read(w) \/ Capture(w) \/ Recheck(w) \/ Replace(w)
                              \/ Interrupt(w) \/ Restore(w) \/ Release(w) \/ Retry(w)
        \/ External \/ Done
SingleWinner == Cardinality({w \in Editors : counts[w] > 0}) <= 1
RetrySafe == \A w \in Editors : counts[w] <= 1
ExternalSafe == ~lost
====
