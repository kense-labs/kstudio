---- MODULE ReviewAccess ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor count: port/extensions/studio/review.js:102-114@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor matching: port/extensions/studio/review.js:102-114@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Offer: port/extensions/studio/review.js:102-114@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor connected: port/extensions/studio/review.js:46-50@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Revoke: port/extensions/studio/review.js:46-50@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor pc: model-only — suspended user and IO operations
\* anchor Select: port/extensions/studio/review.js:117-124@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Sessions: port/extensions/studio/review.js:125-130@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Snapshot: port/extensions/studio/review.js:131-148@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Reveal: port/extensions/studio/documents.js:17-29@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Pick: port/extensions/studio/review.js:149-154@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Read: port/extensions/studio/review.js:155-159@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Diff: port/extensions/studio/review.js:161-162@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor bad: model-only — unauthorized offer or dispatch, or forbidden effect in the modeled trace
\* anchor Done: model-only — review closed or abandoned
EXTENDS Naturals
CONSTANT N
VARIABLES count, matching, connected, pc, bad
vars == <<count, matching, connected, pc, bad>>
Init == /\ count \in 1..N /\ matching \in SUBSET (2..count)
        /\ connected \in BOOLEAN /\ pc = "start" /\ bad = FALSE
\* matching contains distinct sessions with a different root and the same goal.
Eligible == connected /\ matching # {}
Revoke == /\ connected /\ connected' = FALSE
          /\ UNCHANGED <<count, matching, pc, bad>>
Unsafe(effect) == count < 2 \/ matching = {} \/ ~connected \/ effect \in {"connect","run","write"}
Offer ==     /\ pc = "start"
             /\ pc' = IF Eligible THEN "choose" ELSE "done"
             /\ bad' = (bad \/ (Eligible /\ Unsafe("offer")))
             /\ UNCHANGED <<count, matching, connected>>
Select ==    /\ pc = "choose"
             /\ pc' = IF Eligible THEN "list" ELSE "done"
             /\ bad' = (bad \/ (Eligible /\ Unsafe("list")))
             /\ UNCHANGED <<count, matching, connected>>
Sessions ==  /\ pc = "list"
             /\ pc' = IF Eligible THEN "capture" ELSE "done"
             /\ bad' = (bad \/ (Eligible /\ Unsafe("read")))
             /\ UNCHANGED <<count, matching, connected>>
Snapshot ==  /\ pc = "capture"
             /\ pc' = IF Eligible THEN "document" ELSE "done"
             /\ bad' = (bad \/ (Eligible /\ Unsafe("open")))
             /\ UNCHANGED <<count, matching, connected>>
Reveal ==    /\ pc = "document"
             /\ pc' = IF Eligible THEN "pick" ELSE "done"
             /\ bad' = (bad \/ (Eligible /\ Unsafe("show")))
             /\ UNCHANGED <<count, matching, connected>>
Pick ==      /\ pc = "pick"
             /\ pc' = IF Eligible THEN "verify" ELSE "done"
             /\ bad' = (bad \/ (Eligible /\ Unsafe("read")))
             /\ UNCHANGED <<count, matching, connected>>
Read ==      /\ pc = "verify"
             /\ pc' = IF Eligible THEN "diff" ELSE "done"
             /\ bad' = (bad \/ (Eligible /\ Unsafe("open")))
             /\ UNCHANGED <<count, matching, connected>>
Diff ==      /\ pc = "diff"
             /\ pc' = IF Eligible THEN "done" ELSE "done"
             /\ bad' = (bad \/ (Eligible /\ Unsafe("show")))
             /\ UNCHANGED <<count, matching, connected>>
Done ==      /\ pc = "done" /\ UNCHANGED vars
Next == Offer \/ Select \/ Sessions \/ Snapshot \/ Reveal \/ Pick \/ Read \/ Diff \/ Revoke \/ Done
AuthorizedOnly == ~bad
====
