---- MODULE TriggerGrant ----
\* sync: cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor phase: port/extensions/studio/automation.js:61-74@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor invalid: port/extensions/studio/automation.js:76-79@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor used: port/extensions/studio/automation.js:92-101@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor errors: model-only — log illegal dispatch, late delivery or automatic publication
\* anchor Authorize: port/extensions/studio/automation.js:55-62@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Change: port/extensions/studio/automation.js:66-79@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Dispatch: port/extensions/studio/automation.js:92-119@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Cancel: port/extensions/studio/automation.js:67-75@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Deliver: port/extensions/studio/automation.js:122-134@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Deliver: port/extensions/studio/automation.js:107-122@cd5461a909e891ba118974eafe9589509f92f5e8
\* anchor Idle: model-only — no event
EXTENDS Naturals, FiniteSets
CONSTANT N
VARIABLES phase, invalid, used, errors
vars == <<phase,invalid,used,errors>>
Changes == {"expiry","input","adapter","trust","checkout"}
Init == /\ phase="new" /\ invalid={} /\ used=0 /\ errors={}
Authorize == /\ phase="new" /\ phase'="armed" /\ UNCHANGED <<invalid,used,errors>>
Change(f) == /\ Cardinality(invalid)<N /\ invalid'=invalid \cup {f}
             /\ UNCHANGED <<phase,used,errors>>
Dispatch ==
    /\ phase="armed" /\ used<N /\ invalid={}
    /\ phase'="running" /\ used'=used+1
    /\ errors'=IF phase#"armed" \/ used>=N \/ invalid#{} THEN errors \cup {"grant"} ELSE errors
    /\ UNCHANGED invalid
Cancel == /\ phase'="stopped" /\ UNCHANGED <<invalid,used,errors>>
Deliver(target) ==
    /\ phase="running" /\ invalid={}
    /\ target="candidate"
    /\ phase'="armed"
    /\ errors'=IF phase#"running" \/ invalid#{} \/ target="source" THEN errors \cup {"delivery"} ELSE errors
    /\ UNCHANGED <<invalid,used>>
Idle == UNCHANGED vars
Next == \/ Idle \/ Authorize \/ Dispatch \/ Cancel
        \/ \E f \in Changes : Change(f)
        \/ \E t \in {"candidate","source"} : Deliver(t)
ValidGrant == used<=N /\ "grant" \notin errors
NoLatePublish == "delivery" \notin errors
====
